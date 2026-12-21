import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:patrol/src/bs_coverage.dart';
import 'package:patrol/src/constants.dart' as constants;
import 'package:patrol/src/devtools_service_extensions/devtools_service_extensions.dart';
import 'package:patrol/src/global_state.dart' as global_state;
import 'package:patrol_log/patrol_log.dart';

const _success = 'success';

bool get _isDevelopMode => constants.hotRestartEnabled;

/// Profile and release builds drop `toString()` from Flutter's own classes, so
/// there [FlutterErrorDetails.toString] returns
/// "Instance of 'FlutterErrorDetails'". Build the message from the exception
/// and the stack trace instead.
String _describeError(FlutterErrorDetails details) {
  if (kDebugMode) {
    return details.toString();
  }

  final stack = details.stack;
  return stack == null
      ? details.exceptionAsString()
      : '${details.exceptionAsString()}\n$stack';
}

void _defaultPrintLogger(String message) {
  // TODO: Use a logger instead of print
  // ignore: avoid_print
  print('PatrolBinding: $message');
}

/// Binding that enables some of Patrol's custom functionality, such as tapping
/// on WebViews during a test.
///
/// ### Reporting results of bundled tests
///
/// This binding is also responsible for reporting the results of the tests to
/// the native side of Patrol. It does so by registering a tearDown() callback
/// that is executed after each test. Inside that callback, the name of the Dart
/// test file being currently executed is retrieved.
///
/// At this point, the `PatrolAppService` is handling the gRPC `runDartTest()`
/// called by the native side.
///
/// [PatrolBinding] submits the Dart test file name that is being currently
/// executed to `PatrolAppService`. Once the name is submitted to it, that
/// pending `runDartTest()` method returns.
class PatrolBinding extends LiveTestWidgetsFlutterBinding {
  /// Creates a new [PatrolBinding].
  ///
  /// You most likely don't want to call it yourself.
  PatrolBinding(PlatformAutomator platform)
    : _serviceExtensions = DevtoolsServiceExtensions(platform) {
    // The test dispatcher drops this call, so the OS would never see the app's accessibility tree.
    addSemanticsEnabledListener(_sendSemanticsTreeEnabled);
    _sendSemanticsTreeEnabled();

    setUp(() {
      if (_isDevelopMode) {
        return;
      }

      if (global_state.currentTestIndividualName == 'patrol_test_explorer') {
        return;
      }

      _currentDartTest = global_state.currentTestFullName;
    });

    if (_isDevelopMode) {
      // The last patrolTest that runs reports the end of a develop run and
      // keeps the app alive for Hot Restart. This does both when no test did:
      // every test was skipped, or the last one is not a patrolTest. A failed
      // setUpAll skips the tests of its group but still runs this.
      tearDownAll(() async {
        if (global_state.isDevelopRunOutcomeReported) {
          return;
        }
        if (global_state.anyTestRuns && !global_state.didDevelopTestRun) {
          PatrolLogWriter().log(
            TestEntry(
              name: '(setUpAll)',
              status: TestEntryStatus.failure,
              error: 'a setUpAll failed, so its tests did not run',
            ),
          );
          global_state.markDevelopRunOutcomeReported();
          return;
        }
        logDevelopRunEnd(PatrolLogWriter());
        while (true) {
          global_state.heartbeat();
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      });
    }

    tearDown(() async {
      // _wrapTestBodyWithExceptionGatherer() intentionally leaves its
      // FlutterError.onError override installed past the end of the test
      // body: errors can still be reported asynchronously while the test
      // framework tears down the widget tree (e.g. a widget's dispose()
      // throwing, or an unmanaged RestorationBucket assertion firing once
      // its owner is unmounted). package:test's own LiveTest result already
      // reflects such late errors (see global_state.isCurrentTestPassing
      // below), but until this callback runs, Patrol's _testResults map -
      // used only to produce a human-readable `details` message - would
      // have missed them, silently reporting `details: null` for a test
      // that (correctly) failed. So we only stop gathering exceptions once
      // we're done reading _testResults, right before returning.
      try {
        if (_isDevelopMode) {
          if (!global_state.isInternalTestExplorer(
            global_state.currentTestIndividualName,
          )) {
            global_state.markDevelopTestRan();
          }
          _reportUnreportedDevelopFailure();
          // Sending results ends the test, which we don't want for Hot Restart
          return;
        }

        final testName = global_state.currentTestIndividualName;
        if (testName == 'patrol_test_explorer') {
          return;
        } else {
          logger(
            'tearDown(): count: ${_testResults.length}, results: $_testResults',
          );
        }

        final nameOfRequestedTest =
            await patrolAppService.testExecutionRequested;

        if (nameOfRequestedTest == _currentDartTest) {
          if (const bool.fromEnvironment('COVERAGE_ENABLED')) {
            postEvent('waitForCoverageCollection', {
              'mainIsolateId': Service.getIsolateId(Isolate.current),
            });

            final testCompleter = Completer<void>();

            registerExtension('ext.patrol.markTestCompleted', (
              method,
              parameters,
            ) async {
              testCompleter.complete();
              return ServiceExtensionResponse.result(jsonEncode({}));
            });

            await testCompleter.future;
          }

          logger(
            'finished test $_currentDartTest. Will report its status back to the native side',
          );

          final passed = global_state.isCurrentTestPassing;
          logger(
            'tearDown(): test "$testName" in group "$_currentDartTest", passed: $passed',
          );

          await BrowserStackCoverage.recordTestCompleted(
            testName: testName,
            testFilePath: _currentDartTest!,
            passed: passed,
          );

          await patrolAppService.markDartTestAsCompleted(
            dartFileName: _currentDartTest!,
            passed: passed,
            details: _testResults[_currentDartTest!] is Failure
                ? (_testResults[_currentDartTest!] as Failure?)?.details
                : null,
          );
        } else {
          logger(
            'finished test $_currentDartTest, but it was not requested, so its status will not be reported back to the native side',
          );
        }
      } finally {
        _stopGatheringExceptions();
      }
    });
  }

  /// Returns an instance of the [PatrolBinding], creating and initializing it
  /// if necessary.
  ///
  /// This method is idempotent.
  factory PatrolBinding.ensureInitialized(PlatformAutomator platform) {
    if (_instance == null) {
      PatrolBinding(platform);
    }
    return _instance!;
  }

  @override
  bool get overrideHttpClient => false;

  @override
  bool get registerTestTextInput => false;

  /// Logger used by this binding.
  void Function(String message) logger = _defaultPrintLogger;

  /// @nodoc
  late PatrolAppService patrolAppService;

  /// The singleton instance of this object.
  ///
  /// Provides access to the features exposed by this class. The binding must be
  /// initialized before using this getter; this is typically done by calling
  /// [PatrolBinding.ensureInitialized].
  static PatrolBinding get instance => BindingBase.checkInstance(_instance);
  static PatrolBinding? _instance;

  String? _currentDartTest;

  /// Keys are the test descriptions, and values are either [_success] or a
  /// [Failure].
  final _testResults = <String, Object>{};

  /// Restores whatever [FlutterError.onError] handler was installed before
  /// [_wrapTestBodyWithExceptionGatherer] ran for the current test.
  ///
  /// Defaults to a no-op because in Hot Restart / develop mode
  /// [_wrapTestBodyWithExceptionGatherer] is never invoked (see [runTest]).
  void Function() _stopGatheringExceptions = () {};

  final DevtoolsServiceExtensions _serviceExtensions;

  void _sendSemanticsTreeEnabled() {
    ui.PlatformDispatcher.instance.setSemanticsTreeEnabled(semanticsEnabled);
  }

  /// Logs the failure of a test whose body did not log it, such as one whose
  /// `setUp` threw: `patrol mcp` ends a develop run on a failure entry.
  void _reportUnreportedDevelopFailure() {
    if (global_state.isInternalTestExplorer(
          global_state.currentTestIndividualName,
        ) ||
        !global_state.isCurrentTestFailureUnreported) {
      return;
    }
    PatrolLogWriter().log(
      TestEntry(
        name: global_state.currentTestFullName,
        status: TestEntryStatus.failure,
        error: global_state.currentTestErrors.join('\n'),
      ),
    );
    global_state.markCurrentTestFailureReported();
  }

  /// Temporary workaround for DevTools extension changing this value and not
  /// resetting it.
  ///
  /// See https://github.com/flutter/devtools/issues/6719
  TargetPlatform? workaroundDebugDefaultTargetPlatformOverride;

  /// Allows for gestures made with human finger to be percevied as gestures
  /// made with [WidgetTester], allowing to interact with a running test.
  ///
  /// We thought we may replace this override by setting
  /// [shouldPropagateDevicePointerEvents] to true but it doesn't work.
  ///
  /// See also:
  ///
  ///  * https://github.com/leancodepl/patrol/issues/1956
  @override
  TestBindingEventSource get pointerEventSource {
    return TestBindingEventSource.test;
  }

  @override
  void initInstances() {
    super.initInstances();
    _instance = this;
  }

  @override
  void initServiceExtensions() {
    super.initServiceExtensions();

    logger('Register Patrol service extensions');

    registerServiceExtension(
      name: 'patrol.getNativeUITree',
      callback: _serviceExtensions.getNativeUITree,
    );
  }

  @override
  Future<void> runTest(
    Future<void> Function() testBody,
    VoidCallback invariantTester, {
    String description = '',
    @Deprecated(
      'This parameter has no effect. Use the `timeout` parameter on `testWidgets` instead. '
      'This feature was deprecated after v2.6.0-1.0.pre.',
    )
    Duration? timeout,
  }) async {
    await super.runTest(
      // If we're in develop mode, we cannot overwrite FlutterError.onError
      // will get "A test overrode FlutterError.onError" exception.
      _isDevelopMode
          ? testBody
          : () => _wrapTestBodyWithExceptionGatherer(testBody),
      invariantTester,
      description: description,
    );
    _testResults[description] ??= _success;
  }

  /// Wraps the test body with a function that gathers exceptions and reports
  /// them to the native side of Patrol.
  ///
  /// The installed [FlutterError.onError] override is deliberately *not*
  /// restored when [testBody] returns: errors reported after that point but
  /// before our `tearDown()` callback runs (e.g. during widget-tree
  /// disposal) must still be captured, or [Failure.details] silently ends up
  /// null for a test that otherwise correctly failed. See [_stopGatheringExceptions].
  Future<void> _wrapTestBodyWithExceptionGatherer(
    Future<void> Function() testBody,
  ) async {
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (_currentDartTest case final testName?) {
        final previousDetails = switch (_testResults[testName]) {
          Failure(:final details?) => _describeError(
            FlutterErrorDetails(exception: details),
          ),
          _ => null,
        };
        final detailsAsString = _describeError(details);

        _testResults[testName] = Failure(
          testName,
          '$detailsAsString${previousDetails != null ? '\n$previousDetails' : ''}',
        );

        previousOnError?.call(details);
      }
    };
    _stopGatheringExceptions = () => FlutterError.onError = previousOnError;

    await testBody();
  }

  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) {
    final view = renderView.flutterView;
    return TestViewConfiguration.fromView(
      size: view.physicalSize / view.devicePixelRatio,
      view: view,
    );
  }

  @override
  Widget wrapWithDefaultView(Widget rootWidget) {
    assert(
      (_currentDartTest != null) != _isDevelopMode,
      '_currentDartTest can be null if and only if Hot Restart is enabled',
    );

    const testLabelEnabled = bool.fromEnvironment('PATROL_TEST_LABEL_ENABLED');
    if (!testLabelEnabled || _isDevelopMode) {
      return super.wrapWithDefaultView(RepaintBoundary(child: rootWidget));
    } else {
      return super.wrapWithDefaultView(
        Stack(
          textDirection: TextDirection.ltr,
          children: [
            RepaintBoundary(child: rootWidget),
            // Prevents crashes when Android activity is resumed (see
            // https://github.com/leancodepl/patrol/issues/901)
            ExcludeSemantics(
              child: Builder(
                builder: (context) {
                  final view = View.of(context);
                  return Padding(
                    padding: EdgeInsets.only(
                      top: MediaQueryData.fromView(view).padding.top + 4,
                      left: 4,
                    ),
                    child: IgnorePointer(
                      child: Text(
                        _currentDartTest!,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(color: Color(0xFFF44336)),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
    }
  }

  @override
  void reportExceptionNoticed(FlutterErrorDetails exception) {
    // This override is copied from IntegrationTestWidgetsFlutterBinding. It may
    // be not needed.
    //
    // See: https://github.com/flutter/flutter/issues/81534

    // In develop (Hot Restart) mode the exception gatherer is off and the test
    // never completes, so exceptions the framework catches - e.g. thrown from a
    // widget's `onPressed` - would otherwise be printed nowhere. Dump them to
    // the console like a normal test failure, so `patrol develop` forwards the
    // full stack trace (file and line) instead of swallowing it.
    if (_isDevelopMode) {
      FlutterError.dumpErrorToConsole(exception, forceReport: true);
    }
  }
}

/// Representing a failure includes the method name and the failure details.
class Failure {
  /// Constructor requiring all fields during initialization.
  Failure(this.methodName, this.details);

  /// The name of the test method which failed.
  final String methodName;

  /// The details of the failure such as stack trace.
  final String? details;

  /// Serializes the object to JSON.
  String toJson() {
    return json.encode(<String, String?>{
      'methodName': methodName,
      'details': details,
    });
  }

  @override
  String toString() => toJson();

  /// Decode a JSON string to create a Failure object.
  // ignore: prefer_constructors_over_static_methods
  static Failure fromJsonString(String jsonString) {
    final failure = json.decode(jsonString) as Map<String, dynamic>;
    return Failure(
      failure['methodName'] as String,
      failure['details'] as String?,
    );
  }
}
