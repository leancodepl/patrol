// TODO: Use a logger instead of print
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http_multi_server/http_multi_server.dart';
import 'package:patrol/patrol.dart';
import 'package:patrol/src/common.dart';
import 'package:patrol/src/device_farm_coverage.dart';
import 'package:patrol/src/phases.dart';
import 'package:patrol/src/platform/contracts/contracts.dart';
import 'package:patrol/src/platform/contracts/patrol_app_service_server.dart';
import 'package:patrol/src/platform/mobile/patrol_runtime_ports.dart';
import 'package:patrol_log/patrol_log.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;

const _idleTimeout = Duration(hours: 2);

class _TestExecutionResult {
  const _TestExecutionResult({
    required this.passed,
    required this.details,
    required this.continuation,
  });

  final bool passed;
  final String? details;
  final PatrolPhaseContinuation? continuation;
}

/// Initializes the app service.
Future<void> initAppService() async {
  // No-op for IO.
}

/// @nodoc
///
/// Starts the HTTP server that runs the [PatrolAppService].
Future<void> runAppService(PatrolAppService service) async {
  final pipeline = const shelf.Pipeline()
      .addMiddleware(shelf.logRequests())
      .addHandler(service.handle);

  // On Android the engine takes a free port and reports it to the native
  // runner. A fixed port would not work when the app replaces its Flutter
  // engine: the new engine starts in the same process before the old one is
  // destroyed, so the old server still holds the port.
  final server = await HttpMultiServer.loopback(
    Platform.isAndroid ? 0 : service.port,
  );
  server.idleTimeout = _idleTimeout;
  PatrolRuntimePorts.boundAppServerPort = server.port;

  shelf_io.serveRequests(server, pipeline);

  final address = server.address;

  print(
    'PatrolAppService started, address: ${address.address}, host: ${address.host}, port: ${server.port}',
  );
}

/// Implements a stateful HTTP service for querying and executing Dart tests.
///
/// @nodoc
///
/// This is an internal class and you don't want to use it. It's public so that
/// the generated code can access it.
class PatrolAppService extends PatrolAppServiceServer {
  /// Creates a new [PatrolAppService].
  PatrolAppService({
    required this.topLevelDartTestGroup,
    this.reuseAcrossTests = _reuseAcrossTestsDefault,
    List<String>? manifestTests,
  }) : _missingFromManifest = switch (manifestTests) {
         null => const [],
         final tests => testsMissingFromManifest(topLevelDartTestGroup, tests),
       };

  /// Port the server will use to listen for incoming HTTP traffic.
  int get port => _resolveAppServerPort();

  static int _resolveAppServerPort() {
    final injectedPort = PatrolRuntimePorts.appServerPort();
    if (injectedPort != null) {
      return injectedPort;
    }
    return const int.fromEnvironment(
      'PATROL_APP_SERVER_PORT',
      defaultValue: 8082,
    );
  }

  /// The ambient test group that wraps all the other groups and tests in the
  /// bundled Dart test file.
  final DartGroupEntry topLevelDartTestGroup;

  /// Tests this app registered that the build-time manifest doesn't list.
  final List<String> _missingFromManifest;

  /// Whether one process serves more than one Dart test against this single
  /// [PatrolAppService] instance.
  ///
  /// Patrol's normal flow runs with the Android test orchestrator ON: every
  /// test gets a fresh process (and a fresh app service), so the per-test
  /// completers below are used exactly once. Device-farm Dart coverage runs
  /// with the orchestrator OFF so JaCoCo accumulates in a single process — then
  /// the same app service serves every `runDartTest`, and the completers must be
  /// recreated after each test (see [markDartTestAsCompleted]). Gated on the
  /// coverage dart-define so the normal flow is byte-for-byte unchanged.
  final bool reuseAcrossTests;

  static const _reuseAcrossTestsDefault = DeviceFarmCoverage.enabled;

  /// A completer that completes with the Dart test request made by the native
  /// side.
  var _testExecutionRequested = Completer<RunDartTestRequest>();

  /// A future that completes with the Dart test request made by the native
  /// side.
  Future<RunDartTestRequest> get testExecutionRequested =>
      _testExecutionRequested.future;

  var _testExecutionCompleted = Completer<_TestExecutionResult>();
  PatrolPhaseContinuation? _continuation;
  RunDartTestRequest? _currentRequest;

  /// The latest request from the native side to run a Dart test, or `null`
  /// before the native side asked for one.
  RunDartTestRequest? get currentRequest => _currentRequest;

  /// Whether the native side will kill the app and relaunch it for the next
  /// phase of a phased test.
  ///
  /// Stays `true` until the app is killed, so it also holds for the tests that
  /// run in this process after the phase that set it.
  bool get willRelaunchApp => _continuation != null;

  /// A future that completes when the Dart test file (whose execution was
  /// requested by the native side) completes.
  ///
  /// Returns true if the test passed, false otherwise.
  Future<_TestExecutionResult> get testExecutionCompleted {
    return _testExecutionCompleted.future;
  }

  final _patrolLog = PatrolLogWriter();

  /// Sets the native work that should follow the currently running Dart phase.
  void setContinuation(PatrolPhaseContinuation continuation) {
    _continuation = continuation;
  }

  /// Reports the end of the currently running Dart phase.
  ///
  /// If the next phase attaches to the running app, this answers the native
  /// side's request now and returns its request for the next phase, which runs
  /// in this engine. Otherwise the native side has to relaunch the app, so
  /// this returns `null` and the answer is sent when the test body completes.
  Future<RunDartTestRequest?> finishPhase(
    PatrolPhaseContinuation continuation,
  ) async {
    if (!continuation.keepsProcess) {
      setContinuation(continuation);
      return null;
    }

    // The next phase is requested through this service again.
    _completeExecution(
      _TestExecutionResult(
        passed: true,
        details: null,
        continuation: continuation,
      ),
      expectAnotherRequest: true,
    );

    return testExecutionRequested;
  }

  /// Marks [dartFileName] as completed with the given [passed] status.
  ///
  /// If an exception was thrown during the test, [details] should contain the
  /// useful information.
  Future<void> markDartTestAsCompleted({
    required String dartFileName,
    required bool passed,
    required String? details,
  }) async {
    print('PatrolAppService.markDartTestAsCompleted(): $dartFileName');
    assert(
      _testExecutionRequested.isCompleted,
      'Tried to mark a test as completed, but no tests were requested to run',
    );

    final request = await testExecutionRequested;
    assert(
      request.name == dartFileName,
      'Tried to mark test $dartFileName as completed, but the test '
      'that was most recently requested to run was ${request.name}',
    );

    // With the orchestrator off, this same app service serves the next test
    // too.
    _completeExecution(
      _TestExecutionResult(
        passed: passed,
        details: details,
        continuation: passed ? _continuation : null,
      ),
      expectAnotherRequest: reuseAcrossTests,
    );
  }

  /// Answers the in-flight [runDartTest] with [result].
  ///
  /// If [expectAnotherRequest] is true, fresh completers are swapped in
  /// *before* runDartTest is unblocked, so that the next request gets a clean
  /// pair. The in-flight runDartTest already holds a reference to the old
  /// completer, and this runs synchronously, so there is no race.
  void _completeExecution(
    _TestExecutionResult result, {
    required bool expectAnotherRequest,
  }) {
    final completed = _testExecutionCompleted;
    // A failure (even one reported after the phase body, e.g. in tearDown)
    // ends the test, so the app is not relaunched.
    _continuation = result.continuation;
    if (expectAnotherRequest) {
      _testExecutionRequested = Completer<RunDartTestRequest>();
      _testExecutionCompleted = Completer<_TestExecutionResult>();
      _continuation = null;
    }
    completed.complete(result);
  }

  /// Returns when the native side requests execution of a Dart test. If the
  /// native side requested execution of [dartTest], returns true. Otherwise
  /// returns false.
  ///
  /// It's used inside of [patrolTest] to halt execution of test body until
  /// [runDartTest] is called.
  ///
  /// The native side requests execution by RPC-ing [runDartTest] and providing
  /// name of a Dart test that it wants to currently execute [dartTest].
  Future<bool> waitForExecutionRequest(String dartTest) async {
    print('PatrolAppService: registered "$dartTest"');

    final request = await testExecutionRequested;
    if (request.name != dartTest) {
      // If the requested Dart test is not the one we're waiting for now, it
      // means that dartTest was already executed. Return false so that callers
      // can skip the already executed test.

      print(
        'PatrolAppService: registered test "$dartTest" was not matched by requested test "${request.name}"',
      );

      return false;
    }

    print('PatrolAppService: requested execution of test "$dartTest"');

    return true;
  }

  /// Finds the test the native side asked for by its flattened name (group
  /// names joined with spaces), the same shape the native runners build from
  /// [listDartTests]. Returns `null` when this app registered no such test.
  DartGroupEntry? _findTest(
    String flatName, {
    DartGroupEntry? group,
    String parentName = '',
  }) {
    for (final entry in (group ?? topLevelDartTestGroup).entries) {
      final name = parentName.isEmpty
          ? entry.name
          : '$parentName ${entry.name}';

      if (entry.type == GroupEntryType.test) {
        if (name == flatName) {
          return entry;
        }
      } else {
        final found = _findTest(flatName, group: entry, parentName: name);
        if (found != null) {
          return found;
        }
      }
    }

    return null;
  }

  @override
  Future<ListDartTestsResponse> listDartTests() async {
    print('PatrolAppService.listDartTests() called');

    final invalidNames = namesWithPathSeparator(topLevelDartTestGroup);
    if (invalidNames.isNotEmpty) {
      final message = pathSeparatorNameError(invalidNames);
      _patrolLog.log(ErrorEntry(message: message));

      throw StateError(message);
    }

    return ListDartTestsResponse(group: topLevelDartTestGroup);
  }

  /// Hands this app process's coverage to a runner that lives outside it (the
  /// Android `:patrolTest` layout), which asks before it kills the app.
  @override
  Future<CollectCoverageResponse> collectCoverage() async {
    print('PatrolAppService.collectCoverage() called');

    final jacoco = await DeviceFarmCoverage.jacocoExecutionData();
    return CollectCoverageResponse(
      processId: DeviceFarmCoverage.processId,
      dartLcov: await DeviceFarmCoverage.collectLcov(),
      jacocoExecutionData: jacoco == null ? null : base64Encode(jacoco),
    );
  }

  @override
  Future<RunDartTestResponse> runDartTest(RunDartTestRequest request) async {
    assert(_testExecutionCompleted.isCompleted == false);
    // patrolTest() always calls this method.

    print('PatrolAppService.runDartTest(${request.name}) called');

    // With build-time test discovery the native side asks by a name taken from a
    // manifest built on the host, which can disagree with what this app
    // registered (a `skip:` that depends on the platform, for example). Such a
    // test never runs, so nothing would ever complete the request and the native
    // runner would wait for it forever.
    // A test missing from the manifest has no native test, so it would never
    // run and the run would still pass.
    if (_missingFromManifest.isNotEmpty) {
      final message = missingFromManifestError(_missingFromManifest);
      _patrolLog
        ..log(TestEntry(name: request.name, status: TestEntryStatus.failure))
        ..log(ErrorEntry(message: message));
      return RunDartTestResponse(
        result: RunDartTestResponseResult.failure,
        details: message,
      );
    }

    final requestedTest = _findTest(request.name);
    if (requestedTest == null) {
      const hint =
          'Use patrolTargetPlatform for anything that decides whether a test '
          'is registered.';
      _patrolLog.log(
        TestEntry(name: request.name, status: TestEntryStatus.failure),
      );
      return RunDartTestResponse(
        result: RunDartTestResponseResult.failure,
        details: 'This app has no test named "${request.name}". $hint',
      );
    }
    if (requestedTest.skip) {
      print('PatrolAppService.runDartTest(${request.name}): skipped');
      _patrolLog.log(
        TestEntry(name: request.name, status: TestEntryStatus.skip),
      );
      return RunDartTestResponse(
        result: RunDartTestResponseResult.skipped,
        details: 'Test "${request.name}" is skipped in this app build',
      );
    }

    _currentRequest = request;
    _testExecutionRequested.complete(request);

    final testExecutionResult = await testExecutionCompleted;

    if (!testExecutionResult.passed) {
      _patrolLog.log(
        TestEntry(name: request.name, status: TestEntryStatus.failure),
      );
      testExecutionResult.details
          ?.split('\n')
          .forEach((e) => _patrolLog.log(ErrorEntry(message: e)));
    } else if (testExecutionResult.continuation == null) {
      _patrolLog.log(
        TestEntry(name: request.name, status: TestEntryStatus.success),
      );
    }

    final continuation = testExecutionResult.continuation;
    return RunDartTestResponse(
      result: !testExecutionResult.passed
          ? RunDartTestResponseResult.failure
          : continuation != null
          ? RunDartTestResponseResult.continuation
          : RunDartTestResponseResult.success,
      details: testExecutionResult.details,
      nextPhaseIndex: continuation?.nextPhaseIndex,
      nextPhaseLaunchUrl: continuation?.launchUrl,
      nextPhaseKeepsProcess: continuation?.keepsProcess,
      nextPhaseCleanInstall: continuation?.cleanInstall,
    );
  }
}
