import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dispose_scope/dispose_scope.dart';
import 'package:file/local.dart';
import 'package:file/memory.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/report/report_config.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:patrol_cli/src/web/web_test_backend.dart';
import 'package:patrol_log/patrol_log.dart';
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
        rootDirectory: MemoryFileSystem.test().currentDirectory,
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
      () => webTestBackend.execute(
        _options,
        _webDevice,
        reportConfig: ReportConfig(junitPath: '${projectDir.path}/junit.xml'),
      ),
      getCurrentDirectory: () => projectDir,
    );

    WebTestBackend createBackend(Duration stdoutDrainTimeout) =>
        _ReadyWebTestBackend(
          processManager: processManager,
          parentDisposeScope: parentDisposeScope,
          rootDirectory: const LocalFileSystem().directory(projectDir.path),
          logger: logger,
          stdoutDrainTimeout: stdoutDrainTimeout,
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

      webTestBackend = createBackend(const Duration(milliseconds: 200));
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

    group('waits for the last output', () {
      late StreamController<List<int>> stdout;
      late File junitReport;

      void addEntries(List<Entry> entries) => stdout.add(
        utf8.encode(
          [
            for (final entry in entries)
              'PATROL_LOG ${jsonEncode(entry.toJson())}\n',
          ].join(),
        ),
      );

      setUp(() {
        stdout = StreamController<List<int>>();
        when(() => playwrightProcess.stdout).thenAnswer((_) => stdout.stream);
        when(startPlaywright).thenAnswer((_) async => playwrightProcess);
        junitReport = File('${projectDir.path}/junit.xml');
      });

      test('that arrives after the exit code', () async {
        webTestBackend = createBackend(const Duration(minutes: 1));
        final failed = expectLater(execute(), throwsA('Some tests failed.'));
        await untilCalled(() => playwrightProcess.exitCode);

        addEntries([
          TestEntry(name: 'app_test opens', status: TestEntryStatus.start),
        ]);
        playwrightExitCode.complete(1);
        await pumpEventQueue();
        expect(junitReport.existsSync(), isFalse);
        addEntries([
          for (var i = 0; i < 50; i++) LogEntry(message: 'log $i'),
          TestEntry(name: 'app_test opens', status: TestEntryStatus.failure),
          ErrorEntry(message: 'last line of the exception'),
        ]);
        await stdout.close();

        await failed;
        expect(
          junitReport.readAsStringSync(),
          contains('last line of the exception'),
        );
        verify(() => logger.info(any(that: contains('Failed: 1')))).called(1);
      });

      test('but not forever when stdout stays open', () async {
        final execution = execute();
        await untilCalled(() => playwrightProcess.exitCode);

        playwrightExitCode.complete(0);

        await execution;
        expect(junitReport.existsSync(), isTrue);
      });

      test('but not when interrupted', () async {
        final stopwatch = Stopwatch()..start();
        webTestBackend = createBackend(const Duration(minutes: 1));
        final interrupted = expectLater(
          execute(),
          throwsA(isA<ToolInterrupted>()),
        );
        await untilCalled(() => playwrightProcess.exitCode);

        await parentDisposeScope.dispose();

        await interrupted;
        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 30)));
      });
    });

    test('reports a test retried by Playwright once', () async {
      final entries = [
        for (final status in [
          TestEntryStatus.start,
          TestEntryStatus.failure,
          TestEntryStatus.start,
          TestEntryStatus.success,
        ])
          TestEntry(name: 'app_test opens', status: status),
      ];
      final output = entries
          .map((entry) => 'PATROL_LOG ${jsonEncode(entry.toJson())}\n')
          .join();
      when(
        () => playwrightProcess.stdout,
      ).thenAnswer((_) => Stream.value(utf8.encode(output)));
      when(startPlaywright).thenAnswer((_) async => playwrightProcess);
      playwrightExitCode.complete(0);

      await expectLater(execute(), throwsA('Some tests failed.'));

      expect(
        File('${projectDir.path}/junit.xml').readAsStringSync(),
        contains('tests="1" failures="0"'),
      );
    });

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
        rootDirectory: MemoryFileSystem.test().currentDirectory,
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
    required super.rootDirectory,
    required super.logger,
    required super.stdoutDrainTimeout,
  });

  @override
  Future<bool> verifyServerReady(String url) => Future.value(true);
}
