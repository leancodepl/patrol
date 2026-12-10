import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:io';

import 'package:dispose_scope/dispose_scope.dart';
import 'package:meta/meta.dart';
import 'package:package_config/package_config.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/base/process.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/crossplatform/flutter_tool.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_log/patrol_log_reader.dart';
import 'package:process/process.dart';

const _kDefaultWebServerTimeoutSeconds = 120;

class WebTestBackend {
  WebTestBackend({
    required ProcessManager processManager,
    required DisposeScope parentDisposeScope,
    required Logger logger,
  }) : _processManager = processManager,
       _logger = logger,
       _disposeScope = DisposeScope() {
    _disposeScope.disposedBy(parentDisposeScope);
  }

  final ProcessManager _processManager;
  final Logger _logger;
  final DisposeScope _disposeScope;

  Future<void> build(WebAppOptions options) async {
    _logger.detail('Building web app for testing...');

    final result = await _processManager.run(
      options.toFlutterBuildInvocation(),
    );

    if (result.exitCode != 0) {
      throw ProcessException(
        options.flutter.command.executable,
        ['build', 'web'],
        'Failed to build web app: ${result.stderr}',
        result.exitCode,
      );
    }
  }

  Future<void> buildForDevelop(WebAppOptions options) async {
    // this is just noop, because `flutter run` already builds the web app
  }

  Future<void> execute(
    WebAppOptions options,
    Device device, {
    bool showFlutterLogs = false,
    bool hideTestSteps = false,
    bool clearTestSteps = false,
  }) async {
    _logger
      ..detail('Starting web test execution...')
      ..info('Building Flutter web app...');

    _throwIfInterrupted();

    // Start Flutter web server
    final flutterProcess = await _startFlutterWebServer(
      options,
      develop: false,
    );

    try {
      _killOnDispose(flutterProcess);

      // Wait for server to be ready and get the URL
      final baseUrl = await _waitForWebServer(
        flutterProcess,
        serverTimeout: options.serverTimeout,
      );

      // Run Playwright tests
      await _runPlaywrightTests(
        baseUrl,
        options,
        showFlutterLogs: showFlutterLogs,
        hideTestSteps: hideTestSteps,
        clearTestSteps: clearTestSteps,
      );
    } catch (_) {
      _throwIfInterrupted();
      rethrow;
    } finally {
      // Clean up Flutter process gracefully
      _logger.detail('Stopping Flutter web server...');

      // Try graceful shutdown first
      flutterProcess.kill();

      // Wait a bit for graceful shutdown
      try {
        await flutterProcess.exitCode.timeout(const Duration(seconds: 5));
      } on TimeoutException {
        // Timeout occurred, force kill
        _logger.detail(
          'Graceful shutdown timed out, force killing Flutter process...',
        );
        flutterProcess.kill(ProcessSignal.sigkill);
        await flutterProcess.exitCode;
      }
    }
  }

  /// [_disposeScope] is disposed mid-run only by SIGINT.
  void _throwIfInterrupted() {
    if (_disposeScope.disposed) {
      throwToolInterrupted('web test run was interrupted');
    }
  }

  /// Kills [process] when the run is interrupted, including while [process]
  /// was starting.
  void _killOnDispose(Process process) {
    if (_disposeScope.disposed) {
      process.kill();
      _throwIfInterrupted();
    }
    process.disposedBy(_disposeScope);
  }

  Future<void> develop(
    FlutterTool flutterTool,
    WebAppOptions options,
    Device device, {
    bool showFlutterLogs = false,
    bool hideTestSteps = false,
    bool clearTestSteps = false,
    required Stream<List<int>> stdin,
  }) async {
    _logger.detail('Starting web develop execution...');

    // Start Flutter web server
    final flutterProcess = await _startFlutterWebServer(options, develop: true);

    StdinModes? previousStdinModes;
    if (io.stdin.hasTerminal) {
      previousStdinModes = flutterTool.enableInteractiveMode();
    }

    try {
      // Wait for server to be ready and get the URL
      final port = await _waitForWebDebugger(
        flutterProcess,
        serverTimeout: options.serverTimeout,
      );

      _attachForHotRestart(flutterProcess, switch (previousStdinModes) {
        final stdinModes? => () => flutterTool.revertInteractiveMode(
          stdinModes,
        ),
        _ => null,
      }, stdin: stdin);

      // Run Playwright tests
      await _runPlaywrightDevelop(port, options);
    } finally {
      if (previousStdinModes != null) {
        flutterTool.revertInteractiveMode(previousStdinModes);
      }

      // Clean up Flutter process gracefully
      _logger.detail('Stopping Flutter web server...');

      // Try graceful shutdown first
      flutterProcess.kill();

      // Wait a bit for graceful shutdown
      try {
        await flutterProcess.exitCode.timeout(const Duration(seconds: 5));
      } on TimeoutException {
        // Timeout occurred, force kill
        _logger.detail(
          'Graceful shutdown timed out, force killing Flutter process...',
        );
        flutterProcess.kill(ProcessSignal.sigkill);
        await flutterProcess.exitCode;
      }
    }
  }

  Future<Process> _startFlutterWebServer(
    WebAppOptions options, {
    required bool develop,
  }) async {
    _logger.detail('Starting Flutter web server...');

    final process = await _processManager.start([
      options.flutter.command.executable,
      ...options.flutter.command.arguments,
      'run',
      '-d',
      if (develop) 'chrome' else 'web-server',
      ...develop ? ['--verbose'] : [],
      if (options.webPort != null) '--web-port=${options.webPort}',
      '--target=${options.flutter.target}',
      '--${options.flutter.buildMode.name}',
      // Note: --flavor is not supported for web, so we don't include it
      ...options.flutter.dartDefines.entries.map(
        (e) => '--dart-define=${e.key}=${e.value}',
      ),
      ...options.flutter.dartDefineFromFilePaths.map(
        (e) => '--dart-define-from-file=$e',
      ),
    ]);

    return process;
  }

  Future<String> _waitForWebServer(
    Process flutterProcess, {
    int? serverTimeout,
  }) {
    final timeoutDuration = Duration(
      seconds: serverTimeout ?? _kDefaultWebServerTimeoutSeconds,
    );
    _logger.detail(
      'Waiting for web server to start (timeout: ${timeoutDuration.inSeconds}s)...',
    );

    final completer = Completer<String>();
    late StreamSubscription<String> stdoutSubscription;
    late StreamSubscription<String> stderrSubscription;

    stdoutSubscription = flutterProcess.stdout
        .transform(const SystemEncoding().decoder)
        .transform(const LineSplitter())
        .listen((line) {
          _logger.detail('Flutter: $line');

          // Look for the server URL in Flutter output
          final url = extractWebServerUrl(line);

          // [CHROME]: DevTools listening on ws://127.0.0.1:38861/devtools/browser/431953d3-ef67-428f-9321-9317256022d0
          if (url != null && !completer.isCompleted) {
            _logger.info('Web server started at: $url');

            // Verify server is actually responding before completing
            verifyServerReady(url)
                .then((isReady) {
                  if (!completer.isCompleted && isReady) {
                    // IMPORTANT: Do NOT cancel subscriptions here!
                    // Cancelling stdout/stderr subscriptions causes Flutter's
                    // web server to terminate unexpectedly. Keep them active
                    // so Flutter continues serving the app.
                    completer.complete(url);
                  }
                })
                .catchError((Object error) {
                  _logger.detail('Server verification failed: $error');
                  // Still complete with URL, let Playwright handle retries
                  if (!completer.isCompleted) {
                    stdoutSubscription.cancel();
                    stderrSubscription.cancel();
                    completer.complete(url);
                  }
                });
          }
        });

    // Listen to stderr for errors
    stderrSubscription = flutterProcess.stderr
        .transform(const SystemEncoding().decoder)
        .transform(const LineSplitter())
        .listen((line) {
          _logger.detail('Flutter stderr: $line');

          // Check for critical errors that would prevent server startup
          if (line.contains('FATAL') ||
              line.contains('Failed to bind') ||
              line.contains('Address already in use')) {
            if (!completer.isCompleted) {
              stdoutSubscription.cancel();
              stderrSubscription.cancel();
              completer.completeError(
                'Flutter web server failed to start: $line',
              );
            }
          }
        });

    // Check if process exits unexpectedly. `flutter` can exit with code 0 on
    // SIGINT.
    flutterProcess.exitCode.then((exitCode) {
      if (!completer.isCompleted) {
        stdoutSubscription.cancel();
        stderrSubscription.cancel();
        completer.completeError(
          'Flutter process exited unexpectedly with code $exitCode',
        );
      }
    }).ignore();

    // Timeout after configured duration (default: 2 minutes)
    Timer(timeoutDuration, () {
      if (!completer.isCompleted) {
        stdoutSubscription.cancel();
        stderrSubscription.cancel();
        completer.completeError(
          'Timeout waiting for web server to start '
          '(after ${timeoutDuration.inSeconds}s). '
          'Consider increasing the timeout with --web-server-timeout.',
        );
      }
    });

    return completer.future;
  }

  Future<String> _waitForWebDebugger(
    Process flutterProcess, {
    int? serverTimeout,
  }) {
    final timeoutDuration = Duration(
      seconds: serverTimeout ?? _kDefaultWebServerTimeoutSeconds,
    );
    _logger.detail(
      'Waiting for debugger to start (timeout: ${timeoutDuration.inSeconds}s)...',
    );

    final completer = Completer<String>();
    late StreamSubscription<String> stdoutSubscription;
    late StreamSubscription<String> stderrSubscription;

    stdoutSubscription = flutterProcess.stdout
        .transform(const SystemEncoding().decoder)
        .transform(const LineSplitter())
        .listen((line) {
          _logger.detail('Flutter: $line');

          // [CHROME]: DevTools listening on ws://127.0.0.1:38861/devtools/browser/431953d3-ef67-428f-9321-9317256022d0
          final urlMatch = RegExp(
            r'DevTools listening on ws://[^/]+:(\d+)',
          ).firstMatch(line);

          if (urlMatch != null && !completer.isCompleted) {
            final port = urlMatch.group(1)!;
            _logger.info('Debugger started at port: $port');
            completer.complete(port);
          }
        });

    // Listen to stderr for errors
    stderrSubscription = flutterProcess.stderr
        .transform(const SystemEncoding().decoder)
        .transform(const LineSplitter())
        .listen((line) {
          _logger.detail('Flutter stderr: $line');
        });

    // Check if process exits unexpectedly
    flutterProcess.exitCode.then((exitCode) {
      if (!completer.isCompleted && exitCode != 0) {
        stdoutSubscription.cancel();
        stderrSubscription.cancel();
        completer.completeError(
          'Flutter process exited unexpectedly with code $exitCode',
        );
      }
    }).ignore();

    // Timeout after configured duration (default: 2 minutes)
    Timer(timeoutDuration, () {
      if (!completer.isCompleted) {
        stdoutSubscription.cancel();
        stderrSubscription.cancel();
        completer.completeError(
          'Timeout waiting for web debugger to start '
          '(after ${timeoutDuration.inSeconds}s). '
          'Consider increasing the timeout with --web-server-timeout.',
        );
      }
    });

    return completer.future;
  }

  void _attachForHotRestart(
    Process flutterProcess,
    void Function()? revertInteractiveMode, {
    required Stream<List<int>> stdin,
  }) {
    final streamSubscription = stdin.listen((event) {
      final char = String.fromCharCode(event.first);

      _logger.detail('Flutter stdin: $char');

      if (char == 'r' || char == 'R') {
        // if (!_hotRestartActive) {
        //   _logger.warn('Hot Restart: not attached to the app yet!');
        //   return;
        // }

        // _logger.success(
        //   'Hot Restart for entrypoint ${basename(target)}...',
        // );
        flutterProcess.stdin.add('R'.codeUnits);
      } else if (char == 'h' || char == 'H') {
        final helpText = StringBuffer(
          'Patrol develop key commands:\n'
          'r Hot restart\n'
          'h Print this help message\n'
          'q Quit (terminate the process and application on the device)',
        );

        // if (_devtoolsUrl.isNotEmpty) {
        //   helpText.writeln('\nDevTools: $_devtoolsUrl');
        // } else {
        //   helpText.writeln('\nDevTools: not available yet');
        // }

        _logger.success(helpText.toString());
      } else if (char == 'q' || char == 'Q') {
        revertInteractiveMode?.call();

        _logger.success('Quitting process...');
        flutterProcess.kill();

        // Call the uninstall function if provided
        // if (onQuit != null) {
        //   try {
        //     await onQuit();
        //   } catch (err) {
        //     _logger.err('Failed to clean up app: $err');
        //   }
        // }

        exit(0);
      }
    });

    Timer(const Duration(minutes: 2), streamSubscription.cancel);
  }

  Future<void> _runPlaywrightTests(
    String baseUrl,
    WebAppOptions options, {
    required bool showFlutterLogs,
    required bool hideTestSteps,
    required bool clearTestSteps,
  }) async {
    _throwIfInterrupted();

    _logger.info('Running Playwright tests against: $baseUrl');
    final completer = Completer<void>();

    await _disposeScope.run((scope) async {
      // Ensure web_runner directory exists and is properly set up
      await _ensureWebRunnerExists();

      final webRunnerPath = await _getWebRunnerPath();

      final remoteEndpoint = remoteBrowserEndpoint(
        options,
        Platform.environment,
      );
      if (remoteEndpoint != null) {
        // An older `patrol` package ships a web runner that ignores the
        // endpoint and launches a local browser, which this run doesn't
        // install. Stop with a clear message instead.
        if (!runnerSupportsRemoteBrowser(webRunnerPath)) {
          throw Exception(
            "The web runner in this project's `patrol` package does not "
            'support remote browsers (--web-connect-ws-endpoint or '
            'PATROL_WEB_CONNECT_WS_ENDPOINT). Upgrade `patrol` to a version '
            'that supports them, or run without a remote endpoint.',
          );
        }
        _logger.info(
          'Using the remote browser at ${describeEndpoint(remoteEndpoint)}',
        );
      }

      // Install Node.js dependencies if needed. A remote browser server
      // brings its own browser, so there is none to install locally.
      await _ensureNodeDependencies(
        webRunnerPath,
        installBrowser: remoteEndpoint == null,
      );

      final testResultsDir =
          options.resultsDir ?? '${Directory.current.path}/test-results';
      final testReportDir =
          options.reportDir ?? '${Directory.current.path}/playwright-report';

      _logger
        ..detail('Test results will be saved to: $testResultsDir')
        ..detail('Test report will be saved to: $testReportDir');

      _throwIfInterrupted();
      final playwrightProcess = await _processManager.start(
        ['npx', 'playwright', 'test', 'tests/test.spec.ts'],
        workingDirectory: webRunnerPath,
        environment: {
          ...Platform.environment,
          'BASE_URL': baseUrl,
          'PATROL_TEST_RESULTS_DIR': testResultsDir,
          'PATROL_TEST_REPORT_DIR': testReportDir,
          ...options.toEnvironmentVariables(),
        },
        runInShell: true,
      );
      _killOnDispose(playwrightProcess);

      final isShardedRun = (options.workers ?? 0) > 1;
      if (isShardedRun) {
        _logger.warn(
          'Web sharding is enabled (workers: ${options.workers}). '
          'Patrol hides per-test and step logs to avoid interleaved output. '
          'Use the final summary/report for results.',
        );
      }

      final patrolLogReader =
          PatrolLogReader(
              listenStdOut: playwrightProcess.listenStdOut,
              scope: scope,
              log: _logger.info,
              reportPath: testReportDir,
              showFlutterLogs: showFlutterLogs,
              hideTestSteps: hideTestSteps || isShardedRun,
              clearTestSteps: clearTestSteps,
              hideTestLifecycle: isShardedRun,
            )
            ..listen()
            ..startTimer();

      // Listen to stderr for errors
      final stderrSubscription =
          playwrightProcess.stderr
              .transform(const SystemEncoding().decoder)
              .transform(const LineSplitter())
              .listen((line) {
                _logger.detail('Playwright stderr: $line');
              })
            ..disposedBy(scope);

      // Check if process exits unexpectedly
      playwrightProcess.exitCode.then((exitCode) {
        if (!completer.isCompleted) {
          stderrSubscription.cancel();
          patrolLogReader.stopTimer();
          // TODO: Don't print the summary in develop
          _logger.info(patrolLogReader.summary);

          if (patrolLogReader.failedTestsCount > 0) {
            completer.completeError('Some tests failed.');
          } else if (exitCode != 0) {
            completer.completeError(
              'Playwright process exited unexpectedly with code $exitCode',
            );
          } else {
            completer.complete();
          }
        }
      }).ignore();
    });

    return completer.future;
  }

  Future<void> _runPlaywrightDevelop(String port, WebAppOptions options) async {
    _logger.info('Running Playwright tests using debugger on port: $port');

    // Ensure web_runner directory exists and is properly set up
    await _ensureWebRunnerExists();

    final webRunnerPath = await _getWebRunnerPath();

    await _ensureNodeDependencies(webRunnerPath, installBrowser: true);

    final testResultsDir =
        options.resultsDir ?? '${Directory.current.path}/test-results';
    final testReportDir =
        options.reportDir ?? '${Directory.current.path}/playwright-report';

    _logger
      ..detail('Test results will be saved to: $testResultsDir')
      ..detail('Test report will be saved to: $testReportDir');

    final playwrightProcess = await _processManager.start(
      ['npx', 'ts-node', 'tests/develop.ts'],
      workingDirectory: webRunnerPath,
      environment: {
        'DEBUGGER_PORT': port,
        'PATROL_TEST_RESULTS_DIR': testResultsDir,
        'PATROL_TEST_REPORT_DIR': testReportDir,
        'PATROL_WEB_JSON_OUTPUT_NAME': 'results.json',
        'PATROL_WEB_JSON_OUTPUT_DIR': testReportDir,
        ...Platform.environment,
      },
      runInShell: true,
    );

    final completer = Completer<void>();
    late StreamSubscription<String> stdoutSubscription;
    late StreamSubscription<String> stderrSubscription;

    stdoutSubscription = playwrightProcess.stdout
        .transform(const SystemEncoding().decoder)
        .transform(const LineSplitter())
        .listen((line) {
          _logger.detail('Playwright: $line');
        });

    // Listen to stderr for errors
    stderrSubscription = playwrightProcess.stderr
        .transform(const SystemEncoding().decoder)
        .transform(const LineSplitter())
        .listen((line) {
          _logger.detail('Playwright stderr: $line');
        });

    // Check if process exits unexpectedly
    playwrightProcess.exitCode.then((exitCode) {
      if (!completer.isCompleted) {
        stdoutSubscription.cancel();
        stderrSubscription.cancel();
        if (exitCode != 0) {
          completer.completeError(
            'Playwright process exited unexpectedly with code $exitCode',
          );
        } else {
          completer.complete();
        }
      }
    }).ignore();

    return completer.future;
  }

  Future<String> _getWebRunnerPath() async {
    try {
      final packageConfig = await findPackageConfig(Directory.current);

      if (packageConfig == null) {
        throw Exception(
          'Package configuration not found.\n'
          'Please run "dart pub get" to generate the package configuration.',
        );
      }

      final patrolPackage = packageConfig['patrol'];
      if (patrolPackage == null) {
        throw Exception(
          'patrol package not found in package configuration.\n'
          'Please ensure patrol is added as a dependency and run "dart pub get".',
        );
      }

      final packagePath = patrolPackage.root.toFilePath();
      return '$packagePath/web_runner';
    } catch (err) {
      throw Exception(
        'Failed to locate patrol package: $err\n'
        'Please ensure your project dependencies are properly resolved by running "dart pub get".',
      );
    }
  }

  Future<void> _ensureWebRunnerExists() async {
    final webRunnerPath = await _getWebRunnerPath();
    final webRunnerDir = Directory(webRunnerPath);

    if (!webRunnerDir.existsSync()) {
      throw Exception(
        'web_runner directory not found at: $webRunnerPath\n'
        'This should be automatically resolved from the patrol package.\n'
        'Please ensure patrol is properly installed and try running "dart pub get".',
      );
    }

    // Verify required files exist
    final requiredFiles = [
      'package.json',
      'playwright.config.ts',
      'tests/test.spec.ts',
      'tests/develop.ts',
    ];

    for (final file in requiredFiles) {
      if (!File('$webRunnerPath/$file').existsSync()) {
        throw Exception(
          'Missing required file: $webRunnerPath/$file\n'
          'This file should be present in the patrol package.\n'
          'Please ensure patrol is properly installed.',
        );
      }
    }
  }

  /// Extracts the web server URL from a `flutter run` output line, e.g.
  /// "lib/main.dart is being served at https://localhost:8080". Returns null
  /// unless [line] contains an http or https URL with a port.
  @visibleForTesting
  static String? extractWebServerUrl(String line) =>
      RegExp(r'https?://[^/\s]+:\d+').firstMatch(line)?.group(0);

  /// Returns what to do when `npx playwright install chromium` failed because
  /// the bundled Playwright has no Chromium build for this OS, or null when
  /// [output] shows a different failure.
  @visibleForTesting
  static String? playwrightUnsupportedPlatformHint(String output) {
    final platform = RegExp(
      r'does not support chromium on (\S+)',
    ).firstMatch(output)?.group(1);
    if (platform == null) {
      return null;
    }

    final ubuntu = RegExp(
      r'^ubuntu(\d+)\.\d+-(x64|arm64)$',
    ).firstMatch(platform);
    final major = int.tryParse(ubuntu?.group(1) ?? '');
    if (major != null && major < 20) {
      return 'Playwright has no Chromium build for $platform because this '
          'Ubuntu version is too old. Run web tests on Ubuntu 20.04 or newer.';
    }

    final override = ubuntu == null
        ? ''
        : ', or set PLAYWRIGHT_HOST_PLATFORM_OVERRIDE=ubuntu24.04-${ubuntu.group(2)} '
              'to use a supported Chromium build';
    return 'The Playwright version bundled with the patrol package cannot '
        'install Chromium on $platform. Update the patrol package to the '
        'latest version$override.';
  }

  @visibleForTesting
  Future<bool> verifyServerReady(String url) async {
    try {
      _logger.detail('Verifying server is ready at: $url');

      // Try to make a simple HTTP request to verify server is responding.
      // Accepts a self-signed certificate only from this server; whether the
      // browser trusts it is up to --web-ignore-https-errors.
      final uri = Uri.parse(url);
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5)
        ..badCertificateCallback = (cert, host, port) =>
            host == uri.host && port == uri.port;

      final request = await client.getUrl(uri);
      final response = await request.close();

      client.close();

      final isReady = response.statusCode == 200;
      _logger.detail(
        'Server verification: ${isReady ? 'SUCCESS' : 'FAILED'} (status: ${response.statusCode})',
      );

      return isReady;
    } catch (err) {
      _logger.detail('Server verification failed: $err');
      return false;
    }
  }

  /// The WebSocket URL of the remote Playwright browser server to connect
  /// to, from `--web-connect-ws-endpoint` or the
  /// `PATROL_WEB_CONNECT_WS_ENDPOINT` environment variable, or null when the
  /// web runner launches a local browser. The flag wins, like in
  /// [_runPlaywrightTests], where it overrides the inherited environment.
  @visibleForTesting
  static String? remoteBrowserEndpoint(
    WebAppOptions options,
    Map<String, String> environment,
  ) {
    final endpoint =
        options.connectWsEndpoint ??
        environment['PATROL_WEB_CONNECT_WS_ENDPOINT'];
    return (endpoint == null || endpoint.isEmpty) ? null : endpoint;
  }

  /// Whether the web runner at [webRunnerPath] connects to a remote browser
  /// server, i.e. its Playwright config reads `PATROL_WEB_CONNECT_WS_ENDPOINT`.
  /// Runners from older `patrol` releases don't, and launch a local browser.
  @visibleForTesting
  static bool runnerSupportsRemoteBrowser(String webRunnerPath) {
    final config = File('$webRunnerPath/playwright.config.ts');
    return config.existsSync() &&
        config.readAsStringSync().contains('PATROL_WEB_CONNECT_WS_ENDPOINT');
  }

  /// Describes [endpoint] for logs without its user info, path or query,
  /// which often carry credentials for hosted browser grids.
  @visibleForTesting
  static String describeEndpoint(String endpoint) {
    final uri = Uri.tryParse(endpoint);
    if (uri == null || uri.host.isEmpty) {
      return 'the configured endpoint';
    }
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
  }

  Future<void> _ensureNodeDependencies(
    String webRunnerPath, {
    required bool installBrowser,
  }) async {
    _logger.info('Installing Node.js dependencies...');

    final nodeResult = await _processManager.run(
      ['npm', 'install'],
      workingDirectory: webRunnerPath,
      runInShell: true,
    );

    if (nodeResult.exitCode != 0) {
      throw ProcessException(
        'npm',
        ['install'],
        'Failed to install Node.js dependencies:\n'
            'STDOUT: ${nodeResult.stdout}\n'
            'STDERR: ${nodeResult.stderr}',
        nodeResult.exitCode,
      );
    }

    _logger.info('Node.js dependencies installed successfully.');

    if (!installBrowser) {
      return;
    }

    _logger.info('Installing Playwright dependencies...');
    final result = await _processManager.run(
      ['npx', 'playwright', 'install', 'chromium'],
      workingDirectory: webRunnerPath,
      runInShell: true,
    );

    if (result.exitCode != 0) {
      final hint = playwrightUnsupportedPlatformHint(
        '${result.stdout}\n${result.stderr}',
      );
      throw ProcessException(
        'npx',
        ['playwright', 'install', 'chromium'],
        '${hint == null ? '' : '$hint\n'}'
            'Failed to install Playwright dependencies:\n'
            'STDOUT: ${result.stdout}\n'
            'STDERR: ${result.stderr}',
        result.exitCode,
      );
    }
  }
}
