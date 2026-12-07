import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dispose_scope/dispose_scope.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:patrol_cli/src/web/web_test_backend.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';
import '../src/self_signed_certificate.dart';

const _webDevice = Device(
  name: 'Chrome',
  id: 'chrome',
  targetPlatform: TargetPlatform.web,
  real: false,
);

const _options = WebAppOptions(
  flutter: FlutterAppOptions(
    command: FlutterCommand('flutter'),
    target: 'patrol_test/app_test.dart',
    buildMode: BuildMode.debug,
    flavor: null,
    buildName: null,
    buildNumber: null,
    dartDefines: {},
    dartDefineFromFilePaths: [],
  ),
);

void main() {
  setUpAll(() => registerFallbackValue(ProcessSignal.sigterm));

  group('WebTestBackend.execute', () {
    late DisposeScope parentDisposeScope;
    late MockProcessManager processManager;
    late MockProcess flutterProcess;
    late Completer<int> flutterExitCode;
    late WebTestBackend webTestBackend;

    setUp(() {
      parentDisposeScope = DisposeScope();
      processManager = MockProcessManager();
      flutterExitCode = Completer<int>();
      flutterProcess = _killableProcess(flutterExitCode);
      final logger = MockLogger();
      when(() => logger.info(any())).thenReturn(null);
      when(() => logger.detail(any())).thenReturn(null);

      when(
        () => processManager.start(any()),
      ).thenAnswer((_) async => flutterProcess);

      webTestBackend = WebTestBackend(
        processManager: processManager,
        parentDisposeScope: parentDisposeScope,
        logger: logger,
      );
    });

    test(
      'stops the Flutter web server when interrupted while it builds',
      () async {
        final execution = webTestBackend.execute(_options, _webDevice);
        await untilCalled(() => processManager.start(any()));

        await parentDisposeScope.dispose();

        await expectLater(execution, throwsA(isA<ToolInterrupted>()));
        verify(() => flutterProcess.kill(any())).called(greaterThan(0));
        verify(() => processManager.start(any())).called(1);
      },
    );

    test('does not start the Flutter web server when interrupted before '
        'execution', () async {
      await parentDisposeScope.dispose();

      await expectLater(
        webTestBackend.execute(_options, _webDevice),
        throwsA(isA<ToolInterrupted>()),
      );
      verifyNever(() => processManager.start(any()));
    });

    test('fails when Flutter exits with code 0 before serving', () async {
      final execution = webTestBackend.execute(_options, _webDevice);
      await untilCalled(() => processManager.start(any()));

      flutterExitCode.complete(0);

      await expectLater(
        execution,
        throwsA(contains('Flutter process exited unexpectedly with code 0')),
      );
    });
  });

  group('playwrightUnsupportedPlatformHint', () {
    test('suggests an update and the matching override on Ubuntu', () {
      final hint = WebTestBackend.playwrightUnsupportedPlatformHint(
        'Error: ERROR: Playwright does not support chromium on '
        'ubuntu26.04-arm64\n    at Registry._installExecutables',
      );

      expect(hint, contains('cannot install Chromium on ubuntu26.04-arm64'));
      expect(hint, contains('Update the patrol package'));
      expect(
        hint,
        contains('PLAYWRIGHT_HOST_PLATFORM_OVERRIDE=ubuntu24.04-arm64'),
      );
    });

    test('says the OS is too old on Ubuntu older than 20.04', () {
      final hint = WebTestBackend.playwrightUnsupportedPlatformHint(
        'Playwright does not support chromium on ubuntu18.04-x64',
      );

      expect(hint, contains('too old'));
      expect(hint, isNot(contains('Update the patrol package')));
      expect(hint, isNot(contains('PLAYWRIGHT_HOST_PLATFORM_OVERRIDE')));
    });

    test('suggests only an update on other platforms', () {
      final hint = WebTestBackend.playwrightUnsupportedPlatformHint(
        'Playwright does not support chromium on <unknown>',
      );

      expect(hint, contains('Update the patrol package'));
      expect(hint, isNot(contains('PLAYWRIGHT_HOST_PLATFORM_OVERRIDE')));
    });

    test('returns null for an unrelated failure', () {
      expect(
        WebTestBackend.playwrightUnsupportedPlatformHint('ECONNRESET'),
        isNull,
      );
    });
  });

  group('WebTestBackend.execute in the Playwright phase', () {
    late DisposeScope parentDisposeScope;
    late MockProcessManager processManager;
    late MockLogger logger;
    late MockProcess playwrightProcess;
    late Completer<int> playwrightExitCode;
    late Directory projectDir;
    late WebTestBackend webTestBackend;

    /// A project whose package config resolves `patrol` to a web_runner with
    /// the files the backend requires.
    Directory createProject() {
      final dir = Directory.systemTemp.createTempSync('patrol_web_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      for (final file in [
        'package.json',
        'playwright.config.ts',
        'tests/test.spec.ts',
        'tests/develop.ts',
      ]) {
        File('${dir.path}/patrol/web_runner/$file').createSync(recursive: true);
      }
      File('${dir.path}/.dart_tool/package_config.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          jsonEncode({
            'configVersion': 2,
            'packages': [
              {
                'name': 'patrol',
                'rootUri': Directory('${dir.path}/patrol').uri.toString(),
                'packageUri': 'lib/',
              },
            ],
          }),
        );
      return dir;
    }

    Future<void> execute() => IOOverrides.runZoned(
      () => webTestBackend.execute(_options, _webDevice),
      getCurrentDirectory: () => projectDir,
    );

    Future<Process> startPlaywright() => processManager.start(
      any(that: contains('playwright')),
      workingDirectory: any(named: 'workingDirectory'),
      environment: any(named: 'environment'),
      runInShell: any(named: 'runInShell'),
    );

    setUp(() {
      parentDisposeScope = DisposeScope();
      processManager = MockProcessManager();
      logger = MockLogger();
      when(() => logger.info(any())).thenReturn(null);
      when(() => logger.detail(any())).thenReturn(null);
      when(() => logger.warn(any())).thenReturn(null);
      projectDir = createProject();

      final flutterProcess = _killableProcess(
        Completer<int>(),
        stdout: 'lib/main.dart is being served at http://localhost:8080\n',
      );
      when(
        () => processManager.start(any(that: contains('web-server'))),
      ).thenAnswer((_) async => flutterProcess);
      when(
        () => processManager.run(
          any(),
          workingDirectory: any(named: 'workingDirectory'),
          runInShell: any(named: 'runInShell'),
        ),
      ).thenAnswer((_) async => ProcessResult(0, 0, '', ''));

      playwrightExitCode = Completer<int>();
      playwrightProcess = _killableProcess(playwrightExitCode);

      webTestBackend = _ReadyWebTestBackend(
        processManager: processManager,
        parentDisposeScope: parentDisposeScope,
        logger: logger,
      );
    });

    test(
      'kills Playwright and reports the interrupt after the summary',
      () async {
        when(startPlaywright).thenAnswer((_) async => playwrightProcess);
        final execution = execute();
        await untilCalled(() => playwrightProcess.exitCode);
        final interrupted = expectLater(
          execution,
          throwsA(isA<ToolInterrupted>()),
        );

        await parentDisposeScope.dispose();

        await interrupted;
        verify(() => playwrightProcess.kill(any())).called(1);
        verify(
          () => logger.info(any(that: contains('Test summary:'))),
        ).called(1);
      },
    );

    test('kills Playwright when interrupted while it starts', () async {
      final playwrightStarted = Completer<Process>();
      when(startPlaywright).thenAnswer((_) => playwrightStarted.future);
      final execution = execute();
      await untilCalled(startPlaywright);

      await parentDisposeScope.dispose();
      playwrightStarted.complete(playwrightProcess);

      await expectLater(execution, throwsA(isA<ToolInterrupted>()));
      verify(() => playwrightProcess.kill(any())).called(1);
    });
  });

  group('extractWebServerUrl', () {
    test('returns the http URL of the web server', () {
      const line = 'lib/main.dart is being served at http://localhost:62133';
      expect(
        WebTestBackend.extractWebServerUrl(line),
        'http://localhost:62133',
      );
    });

    test('returns the https URL when the web server serves TLS', () {
      const line =
          '/project/test_bundle.dart is being served at https://localhost:8443';
      expect(
        WebTestBackend.extractWebServerUrl(line),
        'https://localhost:8443',
      );
    });

    test('returns null for a line without a URL', () {
      const line = 'Launching test_bundle.dart on Web Server in debug mode...';
      expect(WebTestBackend.extractWebServerUrl(line), isNull);
    });

    test('returns null for the DevTools websocket URL', () {
      const line =
          '[CHROME]: DevTools listening on '
          'ws://127.0.0.1:38861/devtools/browser/431953d3-ef67-428f-9321';
      expect(WebTestBackend.extractWebServerUrl(line), isNull);
    });
  });

  group('verifyServerReady', () {
    late MockLogger logger;
    late WebTestBackend backend;

    /// Starts a server on 127.0.0.1 that responds with 200, or redirects
    /// requests for `/` to the URI that [redirect] returns for them. With
    /// [secure], it serves https with a self-signed certificate.
    Future<HttpServer> startServer({
      bool secure = false,
      Uri Function(Uri requestedUri)? redirect,
    }) async {
      final server = secure
          ? await HttpServer.bindSecure(
              InternetAddress.loopbackIPv4,
              0,
              selfSignedSecurityContext(),
            )
          : await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        if (redirect != null && request.uri.path == '/') {
          request.response.redirect(redirect(request.requestedUri));
        } else {
          request.response.close();
        }
      });
      return server;
    }

    setUp(() {
      logger = MockLogger();
      backend = WebTestBackend(
        processManager: MockProcessManager(),
        parentDisposeScope: DisposeScope(),
        logger: logger,
      );
    });

    /// Fails unless the check failed on the TLS handshake, so that any other
    /// error (e.g. `localhost` not reaching the server) can't pass for it.
    void expectCertificateRejected() => verify(
      () => logger.detail(any(that: contains('HandshakeException'))),
    ).called(1);

    test('returns true for a responding http server', () async {
      final server = await startServer();

      expect(
        await backend.verifyServerReady('http://127.0.0.1:${server.port}'),
        isTrue,
      );
    });

    test(
      'accepts the self-signed certificate of the https server it checks',
      () async {
        final server = await startServer(secure: true);

        expect(
          await backend.verifyServerReady('https://127.0.0.1:${server.port}'),
          isTrue,
        );
      },
    );

    test('follows a redirect to the same host and port', () async {
      final server = await startServer(
        secure: true,
        redirect: (uri) => uri.replace(path: '/redirected'),
      );

      expect(
        await backend.verifyServerReady('https://127.0.0.1:${server.port}'),
        isTrue,
      );
    });

    test(
      'rejects a self-signed certificate after a redirect to another host',
      () async {
        // The same server, reached as localhost instead of 127.0.0.1.
        final server = await startServer(
          secure: true,
          redirect: (uri) =>
              uri.replace(host: 'localhost', path: '/redirected'),
        );

        expect(
          await backend.verifyServerReady('https://127.0.0.1:${server.port}'),
          isFalse,
        );
        expectCertificateRejected();
      },
    );

    test(
      'rejects a self-signed certificate after a redirect to another port',
      () async {
        final otherServer = await startServer(secure: true);
        final server = await startServer(
          secure: true,
          redirect: (uri) => uri.replace(port: otherServer.port),
        );

        expect(
          await backend.verifyServerReady('https://127.0.0.1:${server.port}'),
          isFalse,
        );
        expectCertificateRejected();
      },
    );
  });

  group('watchPlaywrightProcess', () {
    late MockLogger logger;
    late WebTestBackend backend;
    late DisposeScope scope;
    late _FakeProcess process;

    setUp(() {
      logger = MockLogger();
      backend = WebTestBackend(
        processManager: MockProcessManager(),
        parentDisposeScope: DisposeScope(),
        logger: logger,
      );
      scope = DisposeScope();
      process = _FakeProcess();
    });

    tearDown(() async {
      if (!scope.disposed) {
        await scope.dispose();
      }
    });

    Future<void> watch({
      Duration outputDrainTimeout = const Duration(minutes: 1),
    }) => backend.watchPlaywrightProcess(
      process,
      scope: scope,
      reportDir: 'playwright-report',
      showFlutterLogs: false,
      hideTestSteps: true,
      clearTestSteps: false,
      hideTestLifecycle: true,
      outputDrainTimeout: outputDrainTimeout,
    );

    List<String> errors() =>
        verify(() => logger.err(captureAny())).captured.cast<String>();

    test('completes when all tests passed', () async {
      final result = watch();
      process
        ..writeStdout('Running 1 test using 1 worker')
        ..exit(0);
      await process.closeStreams();

      await expectLater(result, completes);
      verifyNever(() => logger.err(any()));
    });

    test('shows output that arrives after the exit code', () async {
      final result = watch();
      process.exit(1);
      await pumpEventQueue();
      process
        ..writeStdout(
          'Error: browserType.launch: Unsupported chromium channel "bogus"',
        )
        ..writeStderr('Error: PATROL_WEB_VIEWPORT must be a valid JSON');
      await process.closeStreams();

      await expectLater(
        result,
        throwsA('Playwright process exited unexpectedly with code 1'),
      );
      expect(errors().single.split('\n'), [
        'Last lines of Playwright output:',
        'Error: browserType.launch: Unsupported chromium channel "bogus"',
        'Error: PATROL_WEB_VIEWPORT must be a valid JSON',
      ]);
    });

    test('stops waiting for a pipe that stays open', () async {
      final result = watch(
        outputDrainTimeout: const Duration(milliseconds: 50),
      );
      process
        ..writeStdout('Error: global setup failed')
        ..exit(1);
      // The streams stay open, e.g. a child process still holds the pipes.

      await expectLater(
        result.timeout(const Duration(seconds: 5)),
        throwsA('Playwright process exited unexpectedly with code 1'),
      );
      expect(errors().single, contains('Error: global setup failed'));
    });

    test(
      'stops waiting and prints no output when the run is interrupted',
      () async {
        final result = watch();
        process
          ..writeStdout('Running 17 tests using 1 worker')
          ..exit(-15);
        await pumpEventQueue();

        final expectation = expectLater(
          result.timeout(const Duration(seconds: 5)),
          throwsA('Playwright process exited unexpectedly with code -15'),
        );
        await scope.dispose();

        await expectation;
        verifyNever(() => logger.err(any()));
      },
    );

    test('prints no output when a test failed', () async {
      final result = watch();
      process
        ..writeStdout(
          'PATROL_LOG {"type":"test","name":"cookies","status":"start"}',
        )
        ..writeStdout(
          'PATROL_LOG {"type":"test","name":"web.cookies_test cookies",'
          '"status":"failure"}',
        )
        ..writeStdout('  1 failed')
        ..exit(1);
      await process.closeStreams();

      await expectLater(result, throwsA('Some tests failed.'));
      verifyNever(() => logger.err(any()));
    });
  });
}

/// A Playwright process whose output and exit the test controls.
class _FakeProcess extends Fake implements Process {
  final _stdout = StreamController<List<int>>();
  final _stderr = StreamController<List<int>>();
  final _exitCode = Completer<int>();

  @override
  Stream<List<int>> get stdout => _stdout.stream;

  @override
  Stream<List<int>> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode => _exitCode.future;

  void writeStdout(String line) => _stdout.add(utf8.encode('$line\n'));

  void writeStderr(String line) => _stderr.add(utf8.encode('$line\n'));

  void exit(int code) => _exitCode.complete(code);

  Future<void> closeStreams() async {
    await _stdout.close();
    await _stderr.close();
  }
}

MockProcess _killableProcess(Completer<int> exitCode, {String? stdout}) {
  final process = MockProcess();
  when(() => process.stdout).thenAnswer(
    (_) => stdout == null
        ? const Stream.empty()
        : Stream<List<int>>.value(utf8.encode(stdout)),
  );
  when(() => process.stderr).thenAnswer((_) => const Stream.empty());
  when(() => process.exitCode).thenAnswer((_) => exitCode.future);
  when(() => process.kill(any())).thenAnswer((invocation) {
    final signal = invocation.positionalArguments.first as ProcessSignal;
    if (!exitCode.isCompleted) {
      exitCode.complete(-signal.signalNumber);
    }
    return true;
  });
  return process;
}

class _ReadyWebTestBackend extends WebTestBackend {
  _ReadyWebTestBackend({
    required super.processManager,
    required super.parentDisposeScope,
    required super.logger,
  });

  @override
  Future<bool> verifyServerReady(String url) => Future.value(true);
}
