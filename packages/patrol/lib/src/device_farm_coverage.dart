import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:vm_service/vm_service.dart' as vms;
import 'package:vm_service/vm_service_io.dart' as vms;

/// Collects Dart line coverage from inside the running app and writes one
/// cumulative LCOV file per app process into a directory the patrol native
/// runner picks up after every test (it appends it to JaCoCo's `coverage.ec` so
/// the device farm returns a merged report).
///
/// The VM service reports coverage cumulatively per isolate, so each snapshot
/// is a superset of the previous one. We overwrite one file per process rather
/// than emitting one file per test: keeping every per-test snapshot would
/// duplicate earlier coverage in every later record and grow the appended
/// payload roughly quadratically, risking the farm's coverage size limit on
/// large suites. A restarted process (test orchestrator on, or the app
/// relaunching mid-suite) starts a fresh isolate, so it gets its own file.
///
/// With the self-instrumenting `:patrolTest` layout the runner lives in another
/// process and can't read that directory, so it asks for the coverage over the
/// app service instead (see [collectLcov] and [jacocoExecutionData]).
///
/// Activated by `--dart-define=PATROL_FARM_COVERAGE=true`. Optional
/// `--dart-define=PATROL_FARM_COVERAGE_PACKAGES=foo,bar` restricts collection
/// to a comma-separated set of package regexps (matched against the package
/// name from `package_config.json`). Defaults to including everything except
/// `dart:`/`package:flutter/`/`package:flutter_test/`/`package:patrol`.
class DeviceFarmCoverage {
  DeviceFarmCoverage._();

  /// Whether the coverage hook is enabled. Wired via `--dart-define`.
  ///
  /// The `PATROL_BS_COVERAGE*` names from patrol 4.x still work; the
  /// `PATROL_FARM_COVERAGE*` ones win when both are set.
  static const enabled = bool.hasEnvironment('PATROL_FARM_COVERAGE')
      ? bool.fromEnvironment('PATROL_FARM_COVERAGE')
      : bool.fromEnvironment('PATROL_BS_COVERAGE');

  static const _packagesEnv =
      bool.hasEnvironment('PATROL_FARM_COVERAGE_PACKAGES')
      ? String.fromEnvironment('PATROL_FARM_COVERAGE_PACKAGES')
      : String.fromEnvironment('PATROL_BS_COVERAGE_PACKAGES');

  static const _forceCompileSet =
      bool.hasEnvironment('PATROL_FARM_COVERAGE_FORCE_COMPILE') ||
      bool.hasEnvironment('PATROL_BS_COVERAGE_FORCE_COMPILE');
  static const _forceCompileEnv =
      bool.hasEnvironment('PATROL_FARM_COVERAGE_FORCE_COMPILE')
      ? bool.fromEnvironment('PATROL_FARM_COVERAGE_FORCE_COMPILE')
      : bool.fromEnvironment('PATROL_BS_COVERAGE_FORCE_COMPILE');

  /// Whether never-executed lines are reported too, like `flutter test
  /// --coverage`. `PATROL_FARM_COVERAGE_FORCE_COMPILE` wins when set; unset, it
  /// is on only if [_libraryFilters] keep the compile to the app's own code.
  static final bool _forceCompile = _forceCompileSet
      ? _forceCompileEnv
      : _libraryFilters.isNotEmpty;

  /// Package-name regexps from [_packagesEnv], compiled once (this is consulted
  /// for every source range in every report).
  static final List<RegExp> _packagePatterns = _packagesEnv
      .split(',')
      .where((s) => s.isNotEmpty)
      .map(RegExp.new)
      .toList();

  /// Matches any character that makes a pattern a real regexp rather than a
  /// plain literal.
  static final _regexpMeta = RegExp(r'[\\$.|?*+()\[\]{}]');

  /// Library URI prefixes handed to the VM's own `libraryFilters`, so that
  /// force-compilation and report generation never touch the Flutter framework
  /// or the SDK in the first place. Only plain anchored prefixes such as
  /// `^package:my_app/` can be pushed down; if any pattern uses real regexp
  /// syntax we send nothing and fall back to filtering after the fact, because
  /// a partial filter set would silently drop the other patterns' coverage.
  static final List<String> _libraryFilters = _deriveLibraryFilters();

  static List<String> _deriveLibraryFilters() {
    final patterns = _packagesEnv.split(',').where((s) => s.isNotEmpty);
    final filters = <String>[];
    for (final pattern in patterns) {
      if (!pattern.startsWith('^')) {
        return const [];
      }
      final literal = pattern.substring(1);
      if (literal.isEmpty || _regexpMeta.hasMatch(literal)) {
        return const [];
      }
      filters.add(literal);
    }
    return filters;
  }

  /// Libraries already force-compiled in this process, per isolate. Passing
  /// them back to the VM is what keeps repeat collections cheap: the first call
  /// in a process pays the compile, the rest skip it. Without this every test
  /// re-pays it, which is what made `forceCompile` unaffordable on large apps.
  static final Map<String, Set<String>> _compiledLibraries = {};

  /// Names this process's file so a restarted process can't overwrite the
  /// previous one's snapshot. `pid` alone could be reused within a session.
  static final _runId = '${DateTime.now().millisecondsSinceEpoch}_$pid';

  /// Identifies this app process to a runner that collects coverage from it.
  static String get processId => _runId;

  static const _channel = MethodChannel('pl.leancode.patrol/main');

  static var _forceCompileModeLogged = false;
  static var _missingDirLogged = false;
  static String? _cachedDir;
  static vms.VmService? _service;
  static Future<vms.VmService>? _serviceFuture;

  /// Connects (or returns the cached connection) to this app's VM service. The
  /// service URL is exposed by the SDK; tests always run in debug-mode binaries
  /// so it's available.
  static Future<vms.VmService> _connect() {
    return _serviceFuture ??= () async {
      final info = await Service.getInfo();
      var uri = info.serverUri;
      if (uri == null) {
        throw StateError(
          'VM service URI unavailable. Patrol device-farm coverage requires the app to '
          'be built in debug mode (which patrol does by default).',
        );
      }
      if (uri.scheme == 'http' || uri.scheme == 'https') {
        uri = uri.replace(
          scheme: uri.scheme == 'https' ? 'wss' : 'ws',
          path: '${uri.path.endsWith('/') ? uri.path : '${uri.path}/'}ws',
        );
      }
      _service = await vms.vmServiceConnectUri(uri.toString());
      return _service!;
    }();
  }

  /// Records that the named test finished by capturing a coverage snapshot
  /// from every running isolate and writing it as LCOV, overwriting the single
  /// cumulative file from earlier tests. Safe to call when [enabled] is false
  /// (no-op). Errors are swallowed and logged.
  static Future<void> recordTestCompleted({
    required String testName,
    required String testFilePath,
    required bool passed,
  }) async {
    if (!enabled) {
      return;
    }
    if (!Platform.isAndroid) {
      return;
    }

    final stopwatch = Stopwatch()..start();

    try {
      final outDir = await _resolveOutputDir();
      if (outDir == null) {
        return;
      }

      final snapshot = await _snapshot(testName: testName);
      if (snapshot == null) {
        return;
      }

      // One file per process, overwritten each test: VM coverage accumulates
      // per isolate, so the latest snapshot already contains every prior test
      // run in this process.
      final file = File('$outDir/coverage_$_runId.lcov');
      await file.writeAsString(snapshot.lcov, flush: true);
      _logCollected(
        'wrote ${file.path}',
        files: snapshot.files,
        elapsed: stopwatch.elapsed,
        details: 'passed=$passed',
      );
    } catch (err, st) {
      // ignore: avoid_print -- coverage failure must not fail the test.
      print('DeviceFarmCoverage: failed to record $testName: $err\n$st');
    }
  }

  /// Returns this process's cumulative Dart coverage as LCOV, or `null` when
  /// coverage is off or nothing was collected. Errors are swallowed and logged.
  ///
  /// The self-instrumenting Android runner calls this through the app service
  /// before it kills the app, so it never throws.
  static Future<String?> collectLcov() async {
    if (!enabled || !Platform.isAndroid) {
      return null;
    }

    final stopwatch = Stopwatch()..start();
    try {
      final snapshot = await _snapshot(testName: 'patrol');
      if (snapshot == null) {
        return null;
      }
      _logCollected(
        'collected ${snapshot.lcov.length} chars for the runner',
        files: snapshot.files,
        elapsed: stopwatch.elapsed,
      );
      return snapshot.lcov;
    } catch (err, st) {
      // ignore: avoid_print -- coverage failure must not fail the test.
      print('DeviceFarmCoverage: failed to collect coverage: $err\n$st');
      return null;
    }
  }

  /// Returns the JaCoCo execution data of this app process, or `null` when the
  /// app isn't instrumented or the Patrol plugin isn't registered in it.
  static Future<Uint8List?> jacocoExecutionData() async {
    if (!Platform.isAndroid) {
      return null;
    }
    try {
      return await _channel.invokeMethod<Uint8List>('getJacocoExecutionData');
    } on MissingPluginException {
      // ignore: avoid_print -- coverage diagnostics go through stdout/logcat.
      print(
        'DeviceFarmCoverage: PatrolPlugin is not registered in the app, so '
        'JaCoCo coverage cannot be read. Build the app with a patrol_cli that '
        'matches this patrol version.',
      );
      return null;
    } catch (err) {
      // ignore: avoid_print -- coverage failure must not fail the test.
      print('DeviceFarmCoverage: reading JaCoCo coverage failed: $err');
      return null;
    }
  }

  static void _logCollected(
    String what, {
    required int files,
    required Duration elapsed,
    String? details,
  }) {
    // The timing and the filter state are the two things worth having in a
    // device-farm log: they say whether force-compile is being scoped to the
    // app's own libraries or is walking the whole program.
    final scope = _libraryFilters.isEmpty
        ? 'none (whole program)'
        : _libraryFilters.join(' ');
    // ignore: avoid_print -- coverage diagnostics go through stdout/logcat.
    print(
      'DeviceFarmCoverage: $what '
      '($files files, ${elapsed.inMilliseconds}ms, '
      'forceCompile=$_forceCompile, libraryFilters=$scope'
      '${details == null ? '' : ', $details'})',
    );
  }

  /// Captures a coverage snapshot from every running isolate. Returns `null`
  /// when no line was reported.
  static Future<({String lcov, int files})?> _snapshot({
    required String testName,
  }) async {
    _logForceCompileModeOnce();

    final service = await _connect();
    final vm = await service.getVM();
    final hitMap = <String, Map<int, int>>{};

    for (final isolateRef in vm.isolates ?? const <vms.IsolateRef>[]) {
      final id = isolateRef.id;
      if (id == null) {
        continue;
      }
      try {
        final alreadyCompiled = _compiledLibraries[id];
        final report = await service.getSourceReport(
          id,
          const ['Coverage'],
          forceCompile: _forceCompile,
          reportLines: true,
          libraryFilters: _libraryFilters.isEmpty ? null : _libraryFilters,
          librariesAlreadyCompiled:
              _forceCompile &&
                  alreadyCompiled != null &&
                  alreadyCompiled.isNotEmpty
              ? alreadyCompiled.toList()
              : null,
        );
        _mergeReport(report, hitMap);
        if (_forceCompile) {
          // Recomputed every time rather than cached once, so libraries
          // loaded later (deferred imports) still get compiled once.
          _compiledLibraries[id] = await _collectedLibrariesOf(service, id);
        }
      } catch (_) {
        // Isolate may have gone away mid-collection; ignore.
      }
    }

    if (hitMap.isEmpty) {
      return null;
    }

    return (
      lcov: _formatLcov(testName: testName, hitMap: hitMap),
      files: hitMap.length,
    );
  }

  /// Explains, once per process, a force-compile mode that is slow or that
  /// differs from the default users may expect.
  static void _logForceCompileModeOnce() {
    if (_forceCompileModeLogged) {
      return;
    }
    _forceCompileModeLogged = true;

    final String message;
    if (_forceCompile && _libraryFilters.isEmpty) {
      message =
          'PATROL_FARM_COVERAGE_FORCE_COMPILE=true without plain-prefix '
          'PATROL_FARM_COVERAGE_PACKAGES (e.g. ^package:my_app/) force-compiles '
          'the whole program, Flutter and the SDK included, on every '
          'collection. Large suites will hit the device-farm session limit.';
    } else if (!_forceCompile && !_forceCompileSet) {
      message =
          'force-compile is off because PATROL_FARM_COVERAGE_PACKAGES is not a '
          'list of plain prefixes (e.g. ^package:my_app/), so only executed '
          'code is reported. Set it to also count never-executed lines.';
    } else {
      return;
    }
    // ignore: avoid_print -- coverage diagnostics go through stdout/logcat.
    print('DeviceFarmCoverage: $message');
  }

  /// The in-scope libraries currently loaded in [isolateId] — i.e. the ones a
  /// `forceCompile` pass has just compiled.
  static Future<Set<String>> _collectedLibrariesOf(
    vms.VmService service,
    String isolateId,
  ) async {
    final isolate = await service.getIsolate(isolateId);
    final libraries = isolate.libraries ?? const <vms.LibraryRef>[];
    return {
      for (final library in libraries)
        if (library.uri case final uri?)
          if (_shouldInclude(uri)) uri,
    };
  }

  static void _mergeReport(
    vms.SourceReport report,
    Map<String, Map<int, int>> hitMap,
  ) {
    final scripts = report.scripts ?? const <vms.ScriptRef>[];
    for (final range in report.ranges ?? const <vms.SourceReportRange>[]) {
      final coverage = range.coverage;
      if (coverage == null) {
        continue;
      }
      final scriptIndex = range.scriptIndex;
      if (scriptIndex == null) {
        continue;
      }
      if (scriptIndex < 0 || scriptIndex >= scripts.length) {
        continue;
      }
      final uriStr = scripts[scriptIndex].uri;
      if (uriStr == null) {
        continue;
      }
      if (!_shouldInclude(uriStr)) {
        continue;
      }

      final perFile = hitMap.putIfAbsent(uriStr, () => <int, int>{});
      for (final hit in coverage.hits ?? const <int>[]) {
        perFile[hit] = (perFile[hit] ?? 0) + 1;
      }
      for (final miss in coverage.misses ?? const <int>[]) {
        perFile.putIfAbsent(miss, () => 0);
      }
    }
  }

  static bool _shouldInclude(String uri) {
    if (_packagePatterns.isNotEmpty) {
      return _packagePatterns.any((p) => p.hasMatch(uri));
    }
    // Default: skip SDK/flutter framework noise.
    if (uri.startsWith('dart:')) {
      return false;
    }
    if (uri.startsWith('package:flutter/')) {
      return false;
    }
    if (uri.startsWith('package:flutter_test/')) {
      return false;
    }
    if (uri.startsWith('package:patrol/')) {
      return false;
    }
    if (uri.startsWith('package:patrol_finders/')) {
      return false;
    }
    return true;
  }

  static String _formatLcov({
    required String testName,
    required Map<String, Map<int, int>> hitMap,
  }) {
    final buf = StringBuffer();
    final sortedFiles = hitMap.keys.toList()..sort();
    for (final file in sortedFiles) {
      final lines = hitMap[file]!;
      final sortedLines = lines.keys.toList()..sort();
      buf
        ..writeln('TN:$testName')
        ..writeln('SF:$file');
      var hit = 0;
      for (final line in sortedLines) {
        final count = lines[line]!;
        buf.writeln('DA:$line,$count');
        if (count > 0) {
          hit++;
        }
      }
      buf
        ..writeln('LF:${sortedLines.length}')
        ..writeln('LH:$hit')
        ..writeln('end_of_record');
    }
    return buf.toString();
  }

  static void _logMissingDirOnce() {
    if (_missingDirLogged) {
      return;
    }
    _missingDirLogged = true;
    // ignore: avoid_print -- coverage diagnostics go through stdout/logcat.
    print(
      'DeviceFarmCoverage: PATROL_COVERAGE_DIR is not set, so nothing is '
      'written after each test. That is expected with the :patrolTest layout, '
      'where the runner asks for coverage itself. With the in-app layout it '
      'means the runner is not collecting: pass coverage=true to the '
      'instrumentation (BrowserStack "coverage": true, emulator.wtf '
      '--with-coverage, Firebase Test Lab --environment-variables '
      'coverage=true).',
    );
  }

  static Future<String?> _resolveOutputDir() async {
    if (_cachedDir != null) {
      return _cachedDir;
    }
    try {
      // Exported by the native runner (DeviceFarmCoverage.kt) only when the
      // instrumentation runs with coverage=true.
      final dir = Platform.environment['PATROL_COVERAGE_DIR'];
      if (dir == null) {
        _logMissingDirOnce();
        return null;
      }
      final coverageDir = Directory(dir);
      if (!coverageDir.existsSync()) {
        coverageDir.createSync(recursive: true);
      }
      _cachedDir = coverageDir.path;
      return _cachedDir;
    } catch (err) {
      // ignore: avoid_print -- coverage diagnostics must not fail the test.
      print('DeviceFarmCoverage: creating the coverage dir failed: $err');
      return null;
    }
  }
}
