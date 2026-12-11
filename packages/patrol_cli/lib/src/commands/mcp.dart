import 'dart:async';
import 'dart:io' as io;

import 'package:mcp_dart/mcp_dart.dart' hide Logger;
import 'package:meta/meta.dart';
import 'package:patrol_cli/src/analytics/analytics.dart';
import 'package:patrol_cli/src/base/command_line.dart';
import 'package:patrol_cli/src/base/constants.dart' as constants;
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/base/process.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/mcp/mcp_analytics.dart';
import 'package:patrol_cli/src/mcp/mcp_tools.dart';
import 'package:patrol_cli/src/mcp/patrol_session.dart';
import 'package:patrol_cli/src/mcp/project_resolver.dart';
import 'package:patrol_cli/src/runner/patrol_command.dart';
import 'package:process/process.dart';

/// How long the client has to answer `roots/list`.
const _rootsTimeout = Duration(seconds: 5);

const _instructions =
    'Patrol MCP lets AI agents run and control Patrol develop sessions.\n\n'
    'Usage workflow:\n'
    '1. Use run with testFile (for example: {"testFile":"patrol_test/login_test.dart"}) '
    'to start a test run.\n'
    '2. Use screenshot to capture the current app screen.\n'
    '3. Use native-tree to fetch the current native UI tree '
    '(requires an active session/device).\n'
    '4. Use quit to gracefully stop the active session when done.\n'
    '5. Use test to run the whole suite, or a chosen set of test files, with '
    '`patrol test` once a change is done.\n\n'
    'Behavior notes:\n'
    '- run waits for test completion.\n'
    '- If no session is running, run starts a new session.\n'
    '- If a session is already running, run hot-restarts it into the requested '
    'test, another test file of the same project included, without a rebuild. '
    'The app keeps the state the previous test left; pass reset: true for a '
    'fresh install with clean app data.\n'
    '- A test file that does not compile leaves the session running the '
    'previous test, and run returns the compiler output.\n'
    '- run auto-selects a device; to target a specific one, call devices and pass its id as run\'s "device".\n'
    '- status is optional and mainly useful for debugging session state and recent output.\n'
    '- native-tree is intended for native interactions and cross-app/native context inspection.\n'
    '- test refuses while a develop session runs, and run refuses while a '
    'suite runs: both hold the device. quit stops either.\n'
    '- test waits up to waitMinutes, then returns the progress so far; call '
    'status with waitMinutes to keep waiting.\n'
    '- run and status carry logFile, the whole log of the session; follow it '
    'with tail -F in a terminal the user can see to show a run live.\n'
    '- every result carries projectRoot, the project the run happened in. testFile is '
    'relative to it or to the workspace the client opened. To work in another checkout, '
    'quit the session and pass projectRoot to run.';

/// Runs the MCP server that lets AI agents drive `patrol develop` sessions.
///
/// The process's real stdout is the JSON-RPC channel, so it is handed to the
/// transport directly while every other write is redirected — see
/// [PatrolSession.capturingStdout] and the guard in `patrolCommandRunner`.
class McpCommand extends PatrolCommand {
  McpCommand({
    required this._deviceFinder,
    required this._processManager,
    required this._analytics,
    required this._logger,
  }) : _protocolStdout = io.stdout {
    argParser
      ..addOption(
        'project-root',
        help:
            'Flutter project to operate on. Defaults to PROJECT_ROOT, the '
            'directory the client launched the server in, or the nearest '
            'ancestor with a pubspec.yaml.',
        valueHelp: './app',
      )
      ..addOption(
        'log-file',
        help:
            'Where to write session logs. Defaults to patrol.log in the '
            'project root.',
        valueHelp: 'path',
      )
      ..addFlag(
        'pin-project',
        negatable: false,
        help:
            'Serve only the app package --project-root or PROJECT_ROOT '
            'names: refuse a projectRoot on a request and a test target '
            'outside that package instead of moving the server there. For a '
            'client that must not choose which project patrol builds.',
      )
      ..addFlag(
        'show-terminal',
        help: 'Open a macOS Terminal tailing the session log.',
      );
  }

  static const commandName = 'mcp';

  /// How long a closing server waits for the session teardown before it exits.
  /// It covers the slowest Android teardown: Gradle's exit grace, stopping the
  /// instrumentation and uninstalling the app.
  static const _shutdownBudget = Duration(seconds: 60);

  final DeviceFinder _deviceFinder;
  final ProcessManager _processManager;
  final Analytics _analytics;
  final Logger _logger;

  /// The real stdout, captured at construction — that is, before [run] installs
  /// the [io.IOOverrides] zone that sends every other write to stderr. Only the
  /// JSON-RPC transport may write here.
  final io.Stdout _protocolStdout;

  @override
  String get name => commandName;

  @override
  bool get takesArguments => true;

  @override
  String get description =>
      '(Experimental) Run an MCP server so AI agents can run and control '
      'patrol develop sessions. Flags for the develop session go after `--`, '
      'e.g. `patrol mcp -- --flavor dev`.';

  @override
  String? get usageFooter =>
      'Read detailed docs at https://patrol.leancode.co/documentation/other/patrol-mcp';

  /// Set once the server exists, so the resolver can ask the client for its
  /// roots. They are only answerable after the initialize handshake.
  McpServer? _server;

  late final ProjectResolver _projectResolver = ProjectResolver(
    readRoots: _clientRoots,
    projectRootOverride: stringArg('project-root'),
    pinned: boolArg('pin-project'),
  );

  @override
  Future<int> run() async {
    final env = io.Platform.environment;
    if (boolArg('pin-project') &&
        (stringArg('project-root')?.trim() ?? '').isEmpty &&
        (env['PROJECT_ROOT']?.trim() ?? '').isEmpty) {
      usageException(
        '--pin-project needs the project to serve: pass --project-root or '
        'set PROJECT_ROOT.',
      );
    }

    final session = PatrolSession(
      resolveProjectRoot: _projectResolver.resolve,
      targetRefusal: _projectResolver.pinnedTargetRefusal,
      listAttachedDevices: _deviceFinder.getAttachedDevices,
      processManager: _processManager,
      logger: _logger,
      developArgs: _developArgs(env),
      logFile: stringArg('log-file'),
      showTerminal:
          boolArg('show-terminal') ||
          env['SHOW_TERMINAL']?.toLowerCase() == 'true',
    );

    final server = _server = _buildServer(session);
    final transport = StdioServerTransport(stdout: _protocolStdout);

    return io.IOOverrides.runZoned(
      stdout: () => session.capturingStdout,
      stderr: () => session.capturingStderr,
      () => _serve(server, session, transport),
    );
  }

  /// The workspace directories the client advertises, or none when it does not
  /// support `roots/list`.
  ///
  /// A client that never answers counts as one with no roots, since the tool
  /// call waiting for a project waits on this request.
  Future<List<String>> _clientRoots() async {
    final server = _server;
    if (server == null) {
      return const [];
    }
    try {
      final result = await server.server.listRoots().timeout(_rootsTimeout);
      return [for (final root in result.roots) ?_rootPath(root.uri)];
    } on Object {
      return const [];
    }
  }

  /// The local path a root points at, or null for one that names no local
  /// directory: an editor working over a remote or virtual filesystem
  /// advertises roots this server cannot open, alongside ones it can.
  static String? _rootPath(String uri) {
    try {
      return Uri.parse(uri).toFilePath();
    } on Object {
      return null;
    }
  }

  List<String> _developArgs(Map<String, String> env) =>
      developArgsFrom(argResults?.rest ?? const [], env['PATROL_FLAGS']);

  /// Flags forwarded to `patrol develop`: the arguments after `--`
  /// (`patrol mcp -- --flavor dev`), or else [patrolFlags] split as
  /// [splitCommandLine] does, so a quoted value keeps its spaces.
  @visibleForTesting
  static List<String> developArgsFrom(
    List<String> passedThrough,
    String? patrolFlags,
  ) {
    if (passedThrough.isNotEmpty) {
      return passedThrough;
    }
    return splitCommandLine(patrolFlags ?? '');
  }

  McpServer _buildServer(PatrolSession session) {
    final tools = McpTools(
      session: session,
      deviceFinder: _deviceFinder,
      processManager: _processManager,
      analytics: McpAnalytics(
        // A failed send logs nothing: the session's output would take the
        // line as word from the run and reset its quiet clock.
        send: (version, name, {eventData = const {}}) => _analytics.sendCommand(
          version,
          name,
          eventData: eventData,
          logger: Logger(level: Level.quiet),
        ),
        consented: () => _analytics.willSend,
        cliSource: session.cliOrigin.source,
        // The runner's process manager logs each command in verbose mode, and
        // the session's output would take that line as word from the run.
        processManager: const LocalProcessManager(),
      ),
    );
    return McpServer(
        const Implementation(name: 'patrol_mcp', version: constants.version),
        options: const McpServerOptions(
          capabilities: ServerCapabilities(tools: ServerCapabilitiesTools()),
          instructions: _instructions,
        ),
      )
      ..registerTool(
        'run',
        description:
            'Run a patrol test file and wait for completion. Starts a new '
            'session, or hot-restarts a running one into the file without a '
            'rebuild.',
        inputSchema: const ToolInputSchema(
          properties: {
            'testFile': JsonString(
              description:
                  'Path to the test file, relative to the project root or to '
                  'the workspace the client opened, which is how a project in a '
                  "subdirectory is reached: 'patrol_test/login_test.dart' or "
                  "'app/patrol_test/login_test.dart'. The project it belongs to "
                  'is reported back as projectRoot.',
            ),
            'timeoutMinutes': JsonNumber(
              description: 'Optional timeout in minutes (default: 5)',
            ),
            'reset': JsonBoolean(
              description:
                  'Optional. When true, quits a running session and starts a '
                  'new one, which reinstalls the app with clean data unless '
                  'the server runs with --no-uninstall. Without it, a running '
                  'session hot-restarts into testFile and the app keeps its '
                  'state.',
            ),
            'dartDefines': JsonObject(
              additionalProperties: JsonString(),
              description:
                  'Optional --dart-define values for this run, e.g. '
                  '{"API_URL":"https://staging.example.com"}, on top of the '
                  "session's own. On a running session other than web, a "
                  'changed value reattaches to the app in seconds, without a '
                  'rebuild, and stays for later runs. On web a changed value '
                  'takes reset, and so do removing one and defines read by '
                  'native code.',
            ),
            'projectRoot': JsonString(
              description:
                  'Optional project to run in, for work spanning more than one '
                  'checkout. Accepted while no session is running; a running '
                  'session must be quit first. The test file has to be inside '
                  'it. Omit to use the project the server resolved.',
            ),
            'device': JsonString(
              description:
                  'Optional device id or name to run on (from the '
                  '`devices` tool). Omit to auto-select (Android device '
                  '> Android emulator > iOS device > iOS simulator); web is '
                  'never auto-selected, pass e.g. `chrome` to run in a '
                  'browser. A `--device` in PATROL_FLAGS takes precedence.',
            ),
          },
          required: ['testFile'],
        ),
        outputSchema: sessionStatusSchema,
        annotations: const ToolAnnotations(title: 'Run Patrol Tests'),
        callback: tools.run,
      )
      ..registerTool(
        'test',
        description:
            'Run the whole suite, or the given test files, with `patrol test` '
            '(no hot restart: every file is built into one app and run in '
            'order, and the app is uninstalled at the end). Waits up to '
            'waitMinutes and returns the counts and every failure with its '
            'error; a suite still running then is reported as running.',
        inputSchema: const ToolInputSchema(
          properties: {
            'targets': JsonArray(
              items: JsonString(),
              description:
                  'Test files or directories relative to the project root, '
                  "e.g. ['patrol_test/login_test.dart']. Omit to run every "
                  'test.',
            ),
            'tags': JsonString(
              description: "Run only tests with these tags, e.g. 'smoke'.",
            ),
            'excludeTags': JsonString(
              description: "Skip tests with these tags, e.g. 'slow'.",
            ),
            waitMinutesArg: JsonNumber(
              description:
                  'How long to wait for the suite before returning its '
                  'progress (default: 5). The suite keeps running.',
            ),
            'projectRoot': JsonString(
              description:
                  'Optional project to run in, as for run. Omit to use the '
                  'project the server resolved.',
            ),
            'device': JsonString(
              description:
                  'Optional device id or name, as for run. Omit to '
                  'auto-select.',
            ),
          },
        ),
        outputSchema: suiteStatusSchema,
        annotations: const ToolAnnotations(title: 'Run Patrol Suite'),
        callback: tools.test,
      )
      ..registerTool(
        'devices',
        description:
            'List attached devices patrol can run on (Android, iOS, web). '
            'Use to resolve a device name/id to pass as `device` to run. '
            'Web (e.g. `chrome`) is listed but never auto-selected: pass it '
            'as `device` to run tests in a browser.',
        annotations: const ToolAnnotations(title: 'List Devices'),
        callback: (args, extra) => tools.devices(),
      )
      ..registerTool(
        'quit',
        description:
            'Quit the active patrol session gracefully, or stop a running '
            'suite',
        annotations: const ToolAnnotations(title: 'Quit Patrol'),
        callback: (args, extra) => tools.quit(),
      )
      ..registerTool(
        'status',
        description:
            'Get the current status of the patrol session and recent output, '
            'and of the last suite run',
        inputSchema: const ToolInputSchema(
          properties: {
            waitMinutesArg: JsonNumber(
              description:
                  'Wait up to this long for a running suite to finish before '
                  'answering. Omit to answer at once.',
            ),
          },
        ),
        outputSchema: sessionStatusSchema,
        annotations: const ToolAnnotations(
          title: 'Get Status',
          readOnlyHint: true,
          idempotentHint: true,
        ),
        callback: (args, extra) => tools.status(args),
      )
      ..registerTool(
        'screenshot',
        description:
            'Capture a screenshot of the current device/simulator screen. '
            'Platform is auto-detected from the active patrol session.',
        annotations: const ToolAnnotations(
          title: 'Capture Screenshot',
          readOnlyHint: true,
        ),
        callback: (args, extra) => tools.screenshot(),
      )
      ..registerTool(
        'native-tree',
        description:
            'Fetch the native UI tree. '
            'Requires an active patrol develop session.',
        annotations: const ToolAnnotations(
          title: 'Get Native UI Tree',
          readOnlyHint: true,
        ),
        callback: (args, extra) => tools.nativeTree(),
      );
  }

  Future<int> _serve(
    McpServer server,
    PatrolSession session,
    StdioServerTransport transport,
  ) async {
    // A client disconnects by closing stdin as often as by a signal, and either
    // one ends the server.
    final closed = Completer<void>();
    server.server.onclose = () {
      if (!closed.isCompleted) {
        closed.complete();
      }
    };

    try {
      await server.connect(transport);
      _logger.info('MCP server started on stdio');
    } catch (err, st) {
      _logger
        ..err('Failed to start the MCP stdio transport: $err')
        ..detail('$st');
      return 1;
    }

    final exitSignal = _ExitSignal();
    await Future.any([exitSignal.wait, closed.future]);
    // ProcessSignal.watch() keeps the VM alive until it is cancelled.
    exitSignal.cancel();
    _logger.info('Shutting down (signal or client disconnect)');

    // Tear down the active session and close the transport, but never block
    // forever: a stalled teardown (e.g. a run cancelled mid-build) would orphan
    // the server process. Force-exit if it doesn't finish in time.
    Future<void> shutdown() async {
      await session.dispose();
      await server.close(); // closes the transport too
    }

    await shutdown().timeout(
      _shutdownBudget,
      onTimeout: () {
        _logger.err(
          'Session teardown did not finish in ${_shutdownBudget.inSeconds} s. '
          'Exiting anyway; Gradle, logcat or flutter attach may be left running.',
        );
        io.exit(0);
      },
    );
    return 0;
  }
}

class _ExitSignal {
  _ExitSignal() {
    _subscriptions = watchStopSignals((_) {
      if (!_completer.isCompleted) {
        _completer.complete();
        cancel();
      }
    });
  }

  final _completer = Completer<void>();
  late final List<StreamSubscription<io.ProcessSignal>> _subscriptions;

  Future<void> get wait => _completer.future;

  /// Cancels the signal subscriptions. Idempotent.
  void cancel() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
  }
}
