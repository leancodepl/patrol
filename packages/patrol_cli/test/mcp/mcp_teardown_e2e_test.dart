@TestOn('mac-os || linux')
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Drives a real `patrol mcp` server over stdio through an Android develop
/// session whose toolchain (`flutter`, `adb`, Gradle) is made of shell scripts.
/// Every long-lived fake keeps a child of its own alive, so a teardown that
/// kills only the direct child leaves a process behind.
void main() {
  late Directory snapshotDir;
  late String snapshot;

  setUpAll(() async {
    snapshotDir = Directory.systemTemp.createTempSync('patrol_mcp_snapshot');
    snapshot = p.join(snapshotDir.path, 'patrol.dill');
    final result = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      p.join('bin', 'main.dart'),
      '-o',
      snapshot,
    ]);
    if (result.exitCode != 0) {
      fail('Compiling patrol_cli failed:\n${result.stdout}\n${result.stderr}');
    }
  });

  tearDownAll(() => snapshotDir.deleteSync(recursive: true));

  for (final flutter in FlutterSetup.values) {
    group('with ${flutter.description}', () {
      late Toolchain toolchain;
      late McpServerProcess server;

      setUp(() async {
        toolchain = Toolchain.create(flutter);
        server = await McpServerProcess.start(snapshot, toolchain);
        await server.initialize();
      });

      tearDown(() async {
        await server.kill();
        await toolchain.dispose();
      });

      test('a server killed with SIGKILL leaves its session behind', () async {
        server.startRun(toolchain);
        await toolchain.waitUntilAttached();

        server.signal(ProcessSignal.sigkill);
        await server.exitCode;

        expect(toolchain.survivors, isNotEmpty);
      });

      test('stdin EOF ends the session and the server', () async {
        server.startRun(toolchain);
        await toolchain.waitUntilAttached();

        await server.closeStdin();

        expect(await server.exitCode, 0);
        await toolchain.expectNoSurvivors();
      });

      test('SIGTERM ends the session and the server', () async {
        server.startRun(toolchain);
        await toolchain.waitUntilAttached();

        server.signal(ProcessSignal.sigterm);

        expect(await server.exitCode, 0);
        await toolchain.expectNoSurvivors();
      });

      test('SIGINT ends the session and the server', () async {
        server.startRun(toolchain);
        await toolchain.waitUntilAttached();

        server.signal(ProcessSignal.sigint);

        expect(await server.exitCode, 0);
        await toolchain.expectNoSurvivors();
      });

      test('cancelling an attached run ends the session', () async {
        final run = server.startRun(toolchain);
        await toolchain.waitUntilAttached();

        server.cancel(run);

        await toolchain.expectNoSurvivors();
        expect(server.hasExited, isFalse);
        await server.closeStdin();
        expect(await server.exitCode, 0);
      });

      test('cancelling a run that is still building ends the build', () async {
        toolchain.hangBuild();
        final run = server.startRun(toolchain);
        await toolchain.waitFor(['gradle-assemble', 'hold-assemble']);

        server.cancel(run);

        await toolchain.expectNoSurvivors();
        expect(server.hasExited, isFalse);
        await server.closeStdin();
        expect(await server.exitCode, 0);
      });

      test('quit ends the session and the server stays up', () async {
        server.startRun(toolchain);
        await toolchain.waitUntilAttached();

        final quit = await server.callTool('quit');

        expect(quit['isError'], isNot(isTrue));
        await toolchain.expectNoSurvivors();
        expect(server.hasExited, isFalse);
        await server.closeStdin();
        expect(await server.exitCode, 0);
      });
    });
  }
}

/// How the server finds the fake `flutter`.
enum FlutterSetup {
  /// `flutter` on PATH.
  path('flutter on PATH'),

  /// `PATROL_FLUTTER_COMMAND="<bin>/fvm flutter"`, a wrapper that spawns the
  /// fake `flutter` as its child and waits for it, as `fvm` does.
  wrapper('an fvm-style wrapper'),

  /// An FVM pin whose `.fvm/flutter_sdk` is a symlink to the fake SDK.
  symlink('an FVM flutter_sdk symlink');

  const FlutterSetup(this.description);

  final String description;
}

/// How long the server takes to tear a session down and exit. It matches the
/// shutdown budget of `McpCommand`, after which the server exits regardless.
const _shutdownBudget = Duration(seconds: 60);

/// How long a killed process tree may take to disappear.
const _reapTimeout = Duration(seconds: 15);

const _attachTimeout = Duration(seconds: 60);

const _deviceId = 'emulator-5554';

/// The fake toolchain and the Flutter project it builds, all under one
/// temporary directory whose path is in the command line of every fake.
class Toolchain {
  Toolchain._(this.root, this.setup);

  factory Toolchain.create(FlutterSetup setup) {
    final root = Directory.systemTemp.createTempSync('patrol_mcp_teardown');
    return Toolchain._(p.canonicalize(root.path), setup).._write();
  }

  final String root;
  final FlutterSetup setup;

  /// What the server wrote to stderr, for failure messages.
  StringBuffer serverStderr = StringBuffer();

  String get _bin => p.join(root, 'bin');
  String get _sdk => p.join(root, 'sdk');
  String get project => p.join(root, 'app');
  String get _pids => p.join(root, 'pids');

  Map<String, String> get environment => {
    'PATH': [
      _bin,
      if (setup == FlutterSetup.path) p.join(_sdk, 'bin'),
      Platform.environment['PATH'] ?? '',
    ].join(':'),
    'PATROL_FLUTTER_COMMAND': setup == FlutterSetup.wrapper
        ? '${p.join(_bin, 'fvm')} flutter'
        : '',
    'PATROL_FLAGS': '',
    'PATROL_ANALYTICS_ENABLED': 'false',
    'SHOW_TERMINAL': 'false',
    'FAKE_BIN': _bin,
    'FAKE_SDK_BIN': p.join(_sdk, 'bin'),
    'FAKE_PIDS': _pids,
    'FAKE_STOPPED': p.join(root, 'stopped'),
    'FAKE_HANG_BUILD': p.join(root, 'hang_build'),
  };

  void hangBuild() => File(p.join(root, 'hang_build')).createSync();

  void _write() {
    File(_pids).createSync();
    _script(p.join(_bin, 'hold'), _holdScript);
    _script(p.join(_bin, 'adb'), _adbScript);
    _script(p.join(_bin, 'fvm'), _fvmScript);
    _script(p.join(_sdk, 'bin', 'flutter'), _flutterScript);

    _file(p.join(project, 'pubspec.yaml'), '''
name: app
environment:
  sdk: ^3.0.0
patrol:
  app_name: App
  android:
    package_name: com.example.app
''');
    _file(
      p.join(project, 'patrol_test', 'app_test.dart'),
      "import 'package:patrol/patrol.dart';\n\n"
      "void main() => patrolTest('works', (\$) async {});\n",
    );
    final sdkDir = Directory(p.join(root, 'android_sdk'))..createSync();
    _file(
      p.join(project, 'android', 'local.properties'),
      'sdk.dir=${sdkDir.path}\n',
    );
    _script(p.join(project, 'android', 'gradlew'), _gradlewScript);

    if (setup == FlutterSetup.symlink) {
      _file(p.join(project, '.fvmrc'), '{"flutter": "stable"}\n');
      Link(
        p.join(project, '.fvm', 'flutter_sdk'),
      ).createSync(_sdk, recursive: true);
    }
  }

  static void _file(String path, String contents) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(contents);

  static void _script(String path, String contents) {
    // The shebang has to be the first line.
    _file(path, contents.trimLeft());
    final result = Process.runSync('chmod', ['+x', path]);
    if (result.exitCode != 0) {
      throw StateError('chmod $path failed: ${result.stderr}');
    }
  }

  /// The fakes that have started, by role.
  Map<String, int> get _started => {
    for (final line in File(_pids).readAsLinesSync())
      if (line.split(' ') case [final pid, final role]) role: int.parse(pid),
  };

  /// Waits until a process of every one of [roles] has started and is alive.
  Future<void> waitFor(List<String> roles) async {
    final deadline = DateTime.now().add(_attachTimeout);
    while (DateTime.now().isBefore(deadline)) {
      final started = _started;
      bool up(String role) => switch (started[role]) {
        final pid? => _alive(pid),
        null => false,
      };
      if (roles.every(up)) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail(
      'Waited ${_attachTimeout.inSeconds}s for ${roles.join(', ')}; started: '
      '$_started\n--- patrol.log ---\n$_log\n--- stderr ---\n$serverStderr',
    );
  }

  /// Waits until the session runs Gradle, logcat, `flutter logs` and
  /// `flutter attach`, each with its own child.
  Future<void> waitUntilAttached() => waitFor([
    'gradle-connected',
    'hold-gradle',
    'adb-logcat',
    'hold-logcat',
    'flutter-logs',
    'hold-logs',
    'flutter-attach',
    'hold-attach',
    if (setup == FlutterSetup.wrapper) ...['fvm-logs', 'fvm-attach'],
  ]);

  /// Fails unless every process started from this toolchain is gone within
  /// [_reapTimeout].
  Future<void> expectNoSurvivors() async {
    final deadline = DateTime.now().add(_reapTimeout);
    var survivors = <String>[];
    while (DateTime.now().isBefore(deadline)) {
      survivors = this.survivors;
      if (survivors.isEmpty) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail(
      '${survivors.length} process(es) outlived the teardown by '
      '${_reapTimeout.inSeconds}s:\n${survivors.join('\n')}\n'
      'started: $_started',
    );
  }

  /// `pid command` of each live process whose command line names [root].
  List<String> get survivors {
    final result = Process.runSync('ps', [
      '-A',
      '-ww',
      '-o',
      'pid=,stat=,command=',
    ]);
    return [
      for (final line in LineSplitter.split(result.stdout as String))
        if (line.contains(root) &&
            !line.trim().split(RegExp(r'\s+'))[1].startsWith('Z'))
          line.trim(),
    ];
  }

  static bool _alive(int pid) {
    final result = Process.runSync('ps', ['-o', 'stat=', '-p', '$pid']);
    final stat = (result.stdout as String).trim();
    return result.exitCode == 0 && stat.isNotEmpty && !stat.startsWith('Z');
  }

  String get _log {
    final log = File(p.join(project, 'patrol.log'));
    return log.existsSync() ? log.readAsStringSync() : '(no patrol.log)';
  }

  Future<void> dispose() async {
    // A failed test must not leave its fakes running.
    for (final survivor in survivors) {
      Process.killPid(
        int.parse(survivor.split(' ').first),
        ProcessSignal.sigkill,
      );
    }
    Directory(root).deleteSync(recursive: true);
  }
}

/// A `patrol mcp` server process and a minimal JSON-RPC client for it.
class McpServerProcess {
  McpServerProcess._(this._process, this._stderr) {
    unawaited(_process.stdin.done.catchError((Object _) {}));
    _process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(_stderr.write);
    _process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_onLine);
    unawaited(_process.exitCode.then((_) => hasExited = true));
  }

  static Future<McpServerProcess> start(
    String snapshot,
    Toolchain toolchain,
  ) async {
    final process = await Process.start(
      Platform.resolvedExecutable,
      [snapshot, 'mcp'],
      workingDirectory: toolchain.project,
      environment: toolchain.environment,
    );
    return McpServerProcess._(process, toolchain.serverStderr);
  }

  final Process _process;
  final StringBuffer _stderr;
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  var _nextId = 1;
  bool hasExited = false;

  void _onLine(String line) {
    final Object? message;
    try {
      message = jsonDecode(line);
    } on FormatException {
      return;
    }
    if (message case {
      'id': final int id,
    } when message is Map<String, dynamic>) {
      _pending.remove(id)?.complete(message);
    }
  }

  int _send(String method, [Map<String, dynamic>? params]) {
    final id = _nextId++;
    _write({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': ?params});
    return id;
  }

  void _write(Map<String, dynamic> message) =>
      _process.stdin.writeln(jsonEncode(message));

  Future<Map<String, dynamic>> _request(
    String method, [
    Map<String, dynamic>? params,
  ]) {
    final answer = Completer<Map<String, dynamic>>();
    _pending[_send(method, params)] = answer;
    return answer.future.timeout(
      _shutdownBudget,
      onTimeout: () => fail('No answer to $method.\n--- stderr ---\n$_stderr'),
    );
  }

  Future<void> initialize() async {
    await _request('initialize', {
      'protocolVersion': '2024-11-05',
      'capabilities': <String, dynamic>{},
      'clientInfo': {'name': 'patrol_mcp_teardown_test', 'version': '1.0.0'},
    });
    _write({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
  }

  Future<Map<String, dynamic>> callTool(
    String name, [
    Map<String, dynamic> arguments = const {},
  ]) async {
    final response = await _request('tools/call', {
      'name': name,
      'arguments': arguments,
    });
    return response['result'] as Map<String, dynamic>;
  }

  /// Calls `run` without waiting for its answer, and returns its request id.
  int startRun(Toolchain toolchain) => _send('tools/call', {
    'name': 'run',
    'arguments': {
      'testFile': 'patrol_test/app_test.dart',
      'projectRoot': toolchain.project,
      'device': _deviceId,
      'timeoutMinutes': 5,
    },
  });

  void cancel(int requestId) => _write({
    'jsonrpc': '2.0',
    'method': 'notifications/cancelled',
    'params': {'requestId': requestId, 'reason': 'test cancelled the run'},
  });

  Future<void> closeStdin() async {
    try {
      await _process.stdin.close();
    } on IOException catch (err) {
      // A server that already exited has closed its end of the pipe.
      _stderr.writeln('[test] closing stdin failed: $err');
    }
  }

  void signal(ProcessSignal signal) => _process.kill(signal);

  /// The server's exit code, once it exits within [_shutdownBudget].
  Future<int> get exitCode => _process.exitCode.timeout(
    _shutdownBudget,
    onTimeout: () => fail(
      'The server did not exit within ${_shutdownBudget.inSeconds}s.\n'
      '--- stderr ---\n$_stderr',
    ),
  );

  Future<void> kill() async {
    if (!hasExited) {
      _process.kill(ProcessSignal.sigkill);
    }
    await _process.exitCode;
  }
}

/// Stands for any long-lived child of a toolchain process.
const _holdScript = r'''
#!/bin/sh
echo "$$ hold-$1" >> "$FAKE_PIDS"
while :; do sleep 1; done
''';

/// Spawns the fake `flutter` as its child and waits for it.
const _fvmScript = r'''
#!/bin/sh
shift
for arg in "$@"; do
  case "$arg" in -*) ;; *) echo "$$ fvm-$arg" >> "$FAKE_PIDS"; break ;; esac
done
"$FAKE_SDK_BIN/flutter" "$@"
''';

/// `flutter attach` and `flutter logs` run until killed, each holding a child.
const _flutterScript = r'''
#!/bin/sh
for arg in "$@"; do
  case "$arg" in -*) ;; *) command="$arg"; break ;; esac
done
case "$command" in
  devices)
    echo '[{"name":"Fake emulator","id":"emulator-5554","targetPlatform":"android-arm64","emulator":true}]'
    ;;
  attach)
    echo "$$ flutter-attach" >> "$FAKE_PIDS"
    "$FAKE_BIN/hold" attach > /dev/null 2>&1 &
    echo 'Flutter run key commands.'
    wait
    ;;
  logs)
    echo "$$ flutter-logs" >> "$FAKE_PIDS"
    "$FAKE_BIN/hold" logs > /dev/null 2>&1 &
    echo 'Showing Fake emulator logs:'
    wait
    ;;
esac
''';

/// `adb logcat` runs until killed; `am force-stop` ends the instrumentation.
const _adbScript = r'''
#!/bin/sh
case " $* " in
  *" logcat "*)
    echo "$$ adb-logcat" >> "$FAKE_PIDS"
    "$FAKE_BIN/hold" logcat > /dev/null 2>&1 &
    wait
    ;;
  *" force-stop "*)
    touch "$FAKE_STOPPED"
    ;;
  *" service list "*)
    echo 'package: [android.content.pm.IPackageManager]'
    echo 'activity: [android.app.IActivityManager]'
    ;;
esac
''';

/// The connected test task runs until the instrumentation is stopped, as the
/// Android Gradle plugin does.
const _gradlewScript = r'''
#!/bin/sh
case "$1" in
  *:connected*)
    rm -f "$FAKE_STOPPED"
    echo "$$ gradle-connected" >> "$FAKE_PIDS"
    "$FAKE_BIN/hold" gradle > /dev/null 2>&1 &
    child=$!
    while [ ! -f "$FAKE_STOPPED" ]; do sleep 0.2; done
    kill "$child"
    ;;
  *:assemble*)
    if [ -f "$FAKE_HANG_BUILD" ]; then
      echo "$$ gradle-assemble" >> "$FAKE_PIDS"
      "$FAKE_BIN/hold" assemble > /dev/null 2>&1 &
      wait
    fi
    ;;
esac
''';
