import 'dart:async';
import 'dart:convert';

import 'package:mcp_dart/mcp_dart.dart';
import 'package:patrol_cli/src/base/extensions/completer.dart';
import 'package:patrol_cli/src/base/extensions/core.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/mcp/device_selection.dart';
import 'package:patrol_cli/src/mcp/flutter_command_resolver.dart';
import 'package:patrol_cli/src/mcp/mcp_analytics.dart';
import 'package:patrol_cli/src/mcp/native_tree_service.dart';
import 'package:patrol_cli/src/mcp/patrol_session.dart';
import 'package:patrol_cli/src/mcp/project_resolver.dart';
import 'package:patrol_cli/src/mcp/screenshot_service.dart';
import 'package:patrol_cli/src/mcp/suite_run.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:process/process.dart';

const _defaultTimeoutMinutes = 5.0;

/// The argument of `test` and `status` that says how long to wait for a suite.
const waitMinutesArg = 'waitMinutes';

/// Output schema for `run` and `status` -- a serialized [PatrolStatus].
/// Keys mirror `PatrolStatus.toMap`.
const sessionStatusSchema = JsonObject(
  properties: {
    'isDevelopRunning': JsonBoolean(),
    'projectRoot': JsonString(
      description:
          'Absolute path of the project this result came from. Check it before '
          'trusting a result if you work across checkouts.',
    ),
    'versionWarning': JsonString(
      description:
          "Present when the project's `patrol` version is not one this CLI can "
          'drive. Runs may fail for that reason alone; report it rather than '
          'debugging the test. `patrol mcp -- --no-check-compatibility` runs '
          'anyway.',
    ),
    'testState': JsonString(
      enumValues: ['idle', 'running', 'finishedPassed', 'finishedFailed'],
    ),
    'currentTestFile': JsonString(),
    'warning': JsonString(),
    'deviceSelectionNote': JsonString(),
    'deviceName': JsonString(),
    'deviceId': JsonString(),
    'devicePlatform': JsonString(),
    'quietForSeconds': JsonInteger(
      description:
          'How long the running session has heard nothing from the device '
          'since the app came up. Absent until the app has come up and when '
          'no run is in progress.',
    ),
    'lastTestEntry': JsonString(
      description: 'The last test the session saw start, pass or fail.',
    ),
    'stallNote': JsonString(
      description:
          'Present when the quiet has lasted long enough to be worth '
          'reporting. A run that goes quiet may be stuck; quit stops it.',
    ),
    'terminalWarning': JsonString(
      description:
          'Present when --show-terminal could not open a Terminal window for '
          'the session log, with the reason.',
    ),
    'error': JsonString(
      description:
          'Why the first failing test failed: its name and the error lines '
          'patrol reported for it. Absent unless a test failed.',
    ),
    'cli': JsonObject(
      description:
          'The patrol_cli serving this server, and where it comes from.',
      properties: {
        'version': JsonString(),
        'source': JsonString(enumValues: ['global', 'project', 'path']),
        'projectRoot': JsonString(),
      },
    ),
    'cliPinWarning': JsonString(
      description:
          'Present when the project pins a patrol_cli other than the one '
          'serving it; runs use the serving one. Report it when results '
          'differ from what the project sees elsewhere.',
    ),
    'logFile': JsonString(
      description:
          'The file holding the whole log of the session, build output '
          'included. Follow it with tail -F to show a run live.',
    ),
    'output': JsonString(),
    'summary': JsonString(),
    'suite': suiteStatusSchema,
  },
  required: ['isDevelopRunning', 'testState', 'output', 'summary'],
);

/// Output schema for `test`, and the `suite` of `status` -- a serialized
/// `SuiteRun`. Keys mirror `SuiteRun.toMap`.
const suiteStatusSchema = JsonObject(
  description:
      'The last suite run of this server. Present once a suite has started.',
  properties: {
    SuiteRun.stateKey: JsonString(
      enumValues: ['running', 'stopping', 'passed', 'failed', 'cancelled'],
    ),
    'summary': JsonString(),
    'targets': JsonArray(items: JsonString()),
    'passed': JsonInteger(),
    'failed': JsonInteger(),
    'skipped': JsonInteger(),
    'currentTest': JsonString(
      description: 'The test running now, absent between tests.',
    ),
    'elapsedSeconds': JsonInteger(),
    'failures': JsonArray(
      description:
          'The first failed tests, each with its error and the error lines '
          'patrol reported after it.',
      items: JsonObject(
        properties: {'name': JsonString(), 'error': JsonString()},
        required: ['name'],
      ),
    ),
    'failuresNotListed': JsonInteger(
      description: 'How many more tests failed than failures lists.',
    ),
    'warning': JsonString(
      description:
          'Present when the run failed without a test failing: the build, '
          'the install or the toolchain broke. output shows where.',
    ),
    'output': JsonString(
      description: 'The last lines the run printed. Absent unless warning is.',
    ),
    'droppedFlags': JsonString(),
    'deviceSelectionNote': JsonString(),
    'logFile': JsonString(
      description:
          'The file holding the whole log of the session the suite writes '
          'to. Follow it with tail -F to show the run live.',
    ),
    'projectRoot': JsonString(),
  },
  required: [
    SuiteRun.stateKey,
    'summary',
    'passed',
    'failed',
    'skipped',
    'elapsedSeconds',
  ],
);

/// The arguments of a `test` call.
class SuiteArgs {
  SuiteArgs.fromJson(Map<String, dynamic> json)
    : targets = [
        for (final target in json['targets'] as List? ?? const [])
          if (target is String && target.trim().isNotEmpty) target.trim(),
      ],
      tags = (json['tags'] as String?)?.trim().nullIfEmpty,
      excludeTags = (json['excludeTags'] as String?)?.trim().nullIfEmpty,
      wait = _parseWait(json[waitMinutesArg] as num?),
      device = (json['device'] as String?)?.trim().nullIfEmpty,
      projectRoot = (json['projectRoot'] as String?)?.trim().nullIfEmpty;

  final List<String> targets;
  final String? tags;
  final String? excludeTags;
  final Duration wait;
  final String? device;
  final String? projectRoot;
}

/// How long `test` or `status` waits, [_defaultTimeoutMinutes] when the call
/// does not say.
Duration _parseWait(num? minutes) => Duration(
  milliseconds: ((minutes?.toDouble() ?? _defaultTimeoutMinutes) * 60 * 1000)
      .round(),
);

/// The arguments of a `run` call.
class RunArgs {
  RunArgs.fromJson(Map<String, dynamic> json)
    : testFile = json['testFile'] as String,
      timeout = _parseWait(json['timeoutMinutes'] as num?),
      reset = json['reset'] == true,
      dartDefines = {
        if (json['dartDefines'] case final Map<String, dynamic> defines)
          for (final MapEntry(:key, :value) in defines.entries)
            if (value != null) key: '$value',
      },
      device = (json['device'] as String?)?.trim().nullIfEmpty,
      projectRoot = (json['projectRoot'] as String?)?.trim().nullIfEmpty;

  final String testFile;
  final Duration timeout;
  final bool reset;
  final Map<String, String> dartDefines;
  final String? device;
  final String? projectRoot;
}

/// What each MCP tool does once called. Separate from the server wiring so a
/// test can call a tool without a transport.
class McpTools {
  McpTools({
    required this._session,
    required this._deviceFinder,
    required this._processManager,
    this._analytics,
  });

  final PatrolSession _session;
  final DeviceFinder _deviceFinder;
  final ProcessManager _processManager;
  final McpAnalytics? _analytics;

  Future<CallToolResult> run(
    Map<String, dynamic> args,
    RequestHandlerExtra extra,
  ) => _tracked('run', () => _runTool(args, extra));

  Future<CallToolResult> devices() => _tracked('devices', _devicesTool);

  Future<CallToolResult> quit() => _tracked('quit', _quitTool);

  Future<CallToolResult> test(
    Map<String, dynamic> args,
    RequestHandlerExtra extra,
  ) => _tracked('test', () => _testTool(args, extra));

  /// Reports the session. With `waitMinutes`, first waits up to that long for
  /// a running suite to finish.
  Future<CallToolResult> status([Map<String, dynamic> args = const {}]) =>
      _tracked('status', () => _statusTool(args));

  Future<CallToolResult> screenshot() =>
      _tracked('screenshot', _screenshotTool);

  Future<CallToolResult> nativeTree() =>
      _tracked('native-tree', _nativeTreeTool);

  /// The tools whose events report the suite's platform when no develop
  /// session has a device.
  static const _suiteTools = {'test', 'status', 'quit'};

  /// Runs a tool and reports how it ended, without waiting for the report.
  Future<CallToolResult> _tracked(
    String tool,
    Future<CallToolResult> Function() body,
  ) async {
    final analytics = _analytics;
    if (analytics == null) {
      return await body();
    }
    final watch = Stopwatch()..start();
    void report(String outcome) => unawaited(
      analytics.toolCalled(
        tool: tool,
        outcome: outcome,
        duration: watch.elapsed,
        platform:
            _session.device?.targetPlatform ??
            (_suiteTools.contains(tool) && _session.suiteIsNewer
                ? _session.suitePlatform
                : null),
        flutterCommand: () => _session.flutterCommand,
        workingDirectory: _session.projectRoot,
      ),
    );
    final CallToolResult result;
    try {
      result = await body();
    } on Object {
      report('error');
      rethrow;
    }
    report(McpAnalytics.outcomeOf(tool, result));
    return result;
  }

  Future<CallToolResult> _runTool(
    Map<String, dynamic> args,
    RequestHandlerExtra extra,
  ) => withProject(
    () => _run(args, extra),
    testFile: (args['testFile'] as String?)?.trim().nullIfEmpty,
    requestedRoot: (args['projectRoot'] as String?)?.trim().nullIfEmpty,
  );

  Future<CallToolResult> _devicesTool() =>
      withProject(_devices, projectRequired: false);

  Future<CallToolResult> _quitTool() =>
      withProject(projectRequired: false, () async {
        if (!_session.isRunning && !_session.isSuiteRunning) {
          return const CallToolResult(
            content: [
              TextContent(
                text:
                    'No active patrol session or suite to quit. '
                    'Start one with the run or test tool first.',
              ),
            ],
            isError: true,
          );
        }
        return CallToolResult(
          content: [TextContent(text: await _session.quit())],
        );
      });

  Future<CallToolResult> _statusTool(Map<String, dynamic> args) =>
      withProject(projectRequired: false, () async {
        if (args[waitMinutesArg] case final num minutes) {
          await _session.waitForSuite(_parseWait(minutes));
        }
        return statusResult(_session.getStatus());
      });

  Future<CallToolResult> _testTool(
    Map<String, dynamic> args,
    RequestHandlerExtra extra,
  ) {
    final suiteArgs = SuiteArgs.fromJson(args);
    return withProject(
      () => _test(suiteArgs, extra),
      testFile: suiteArgs.targets.firstOrNull,
      requestedRoot: suiteArgs.projectRoot,
    );
  }

  Future<CallToolResult> _test(
    SuiteArgs args,
    RequestHandlerExtra extra,
  ) async {
    // A client that gives up on the call can still read the result with
    // status, so the suite keeps running.
    final cancelled = Completer<void>();
    final abortSub = extra.signal.onAbort.listen(
      (_) => cancelled.maybeComplete(),
    );
    try {
      final started = await _session.startSuite(
        targets: args.targets,
        tags: args.tags,
        excludeTags: args.excludeTags,
        device: args.device,
        projectRoot: args.projectRoot,
        wait: args.wait,
        stopWaiting: cancelled.future,
      );
      if (started.refusal case final refusal?) {
        return CallToolResult(
          content: [TextContent(text: refusal)],
          isError: true,
        );
      }
      final map = {...started.status!, 'projectRoot': ?_session.projectRoot};
      return CallToolResult(
        content: [TextContent(text: jsonEncode(map))],
        structuredContent: map,
      );
    } finally {
      await abortSub.cancel();
    }
  }

  Future<CallToolResult> _screenshotTool() => withProject(
    () => ScreenshotService.handleScreenshotRequest(
      _session.device,
      webDebuggerPort: _session.webDebuggerPort,
      webAppPageId: _session.webAppPageId,
      processManager: _processManager,
    ),
    projectRequired: false,
  );

  Future<CallToolResult> _nativeTreeTool() =>
      withProject(projectRequired: false, () async {
        if (_session.device?.targetPlatform == TargetPlatform.web) {
          return const CallToolResult(
            content: [
              TextContent(
                text:
                    'native-tree is not available for a web session: the '
                    "page's DOM is its view tree and nothing serves it here "
                    'yet. Use screenshot to see the page.',
              ),
            ],
            isError: true,
          );
        }
        try {
          await _session.ensureNativeAutomatorReachable();
        } catch (err) {
          return CallToolResult(
            content: [TextContent(text: 'Failed to fetch native tree: $err')],
            isError: true,
          );
        }
        return await NativeTreeService.handleGetNativeTreeRequest(
          _session.device,
          _session.testServerPort,
          processManager: _processManager,
        );
      });

  /// Resolves the project before a tool touches the session, and reports a
  /// resolution failure as the tool's error with the signals that were tried.
  ///
  /// [testFile] and [requestedRoot] are what the call itself said about the
  /// project; for a server started outside any Dart package they are the only
  /// signals.
  Future<CallToolResult> withProject(
    Future<CallToolResult> Function() body, {
    String? testFile,
    String? requestedRoot,
    bool projectRequired = true,
  }) async {
    try {
      await _session.ensureProjectResolved(
        testFile: testFile,
        requestedRoot: requestedRoot,
      );
    } on ProjectResolutionException catch (err) {
      if (projectRequired) {
        return CallToolResult(
          content: [TextContent(text: '$err')],
          isError: true,
        );
      }
      // Only a run needs a project. A tool that reports on the session, or lists
      // what is attached, answers without one.
      _session.noteProjectUnresolved('$err');
    }
    return await body();
  }

  Future<CallToolResult> _run(
    Map<String, dynamic> args,
    RequestHandlerExtra extra,
  ) async {
    final testFile = args['testFile'];
    if (testFile is! String || testFile.trim().isEmpty) {
      return const CallToolResult(
        content: [
          TextContent(
            text:
                'The "testFile" argument is required, e.g. '
                '{"testFile":"patrol_test/login_test.dart"}.',
          ),
        ],
        isError: true,
      );
    }

    final runArgs = RunArgs.fromJson(args);

    // If the client cancels the run (MCP notifications/cancelled), tear the
    // develop session down so it isn't left orphaned.
    final abortSub = extra.signal.onAbort.listen((_) {
      unawaited(_session.dispose());
    });
    try {
      final result = await _session.startAndWait(
        runArgs.testFile,
        timeout: runArgs.timeout,
        reset: runArgs.reset,
        dartDefines: runArgs.dartDefines,
        device: runArgs.device,
        projectRoot: runArgs.projectRoot,
      );
      return statusResult(result.status, isError: !result.started);
    } finally {
      await abortSub.cancel();
    }
  }

  Future<CallToolResult> _devices() async {
    // Resolve Flutter the same way `run` does (FVM autodetect,
    // `PATROL_FLUTTER_COMMAND` escape hatch) so device enumeration works in FVM
    // projects without a global `flutter` on PATH. A server that has no project
    // yet lists devices with the default `flutter`.
    final projectRoot = _session.projectRoot;
    final flutterCommand = projectRoot == null
        ? null
        : FlutterCommandResolver().resolve(projectRoot: projectRoot).command;
    try {
      final attached = await _deviceFinder.getAttachedDevices(
        flutterCommand: flutterCommand ?? const FlutterCommand('flutter'),
      );
      final payload = {
        'devices': [
          for (final d in supportedDevices(attached))
            {
              'id': d.id,
              'name': d.name,
              'platform': d.targetPlatform.name,
              'isEmulator': !d.real,
            },
        ],
      };
      return CallToolResult(
        content: [TextContent(text: jsonEncode(payload))],
        structuredContent: payload,
      );
    } catch (err) {
      return CallToolResult(
        content: [TextContent(text: 'Failed to list attached devices: $err')],
        isError: true,
      );
    }
  }

  CallToolResult statusResult(PatrolStatus status, {bool isError = false}) {
    final suite = _session.suiteStatus;
    final map = {
      ...status.toMap(),
      if (suite != null && _session.suiteIsNewer) 'summary': suite['summary']!,
      'suite': ?suite,
    };
    return CallToolResult(
      content: [TextContent(text: jsonEncode(map))],
      structuredContent: map,
      isError: isError,
    );
  }
}
