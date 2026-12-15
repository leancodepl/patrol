// POC: runs Patrol Android tests on droidsim (`android apksim`), one
// `am instrument` per test, sharded over several droidsim instances.
//
// Usage: dart run dev/droidsim_poc/droidsim_runner.dart \
//   --app app-release.apk --test app-release-androidTest.apk \
//   --package pl.leancode.patrol.e2e_app [--shards 4] [--timeout 120]
//   [--filter regex] [--window] [--frames] [--json out.json]
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _runner = 'pl.leancode.patrol.PatrolJUnitRunner';

Future<void> main(List<String> argv) async {
  final args = _parseArgs(argv);
  final app = args['app']!;
  final test = args['test']!;
  final package = args['package']!;
  final shards = int.parse(args['shards'] ?? '1');
  final timeout = args['timeout'] ?? '120';
  final filter = args['filter'] == null ? null : RegExp(args['filter']!);
  final window = args.containsKey('window');
  final frames = args.containsKey('frames');
  final instances = [for (var i = 0; i < shards; i++) 'patrol-$i'];
  final total = Stopwatch()..start();

  final install = Stopwatch()..start();
  await Future.wait([
    for (final instance in instances)
      () async {
        await _apksim(['install', '--instance', instance, app]);
        await _apksim(['install', '--instance', instance, test]);
      }(),
  ]);
  stdout.writeln(
    'Installed on $shards instance(s) in ${_secs(install.elapsed)}',
  );

  final listing = Stopwatch()..start();
  final listed = await _instrument(instances.first, package, timeout, [
    '-e',
    'log',
    'true',
  ]);
  var tests = _parseTests(listed.output);
  if (filter != null) {
    tests = tests.where((t) => filter.hasMatch(t)).toList();
  }
  stdout.writeln('Found ${tests.length} test(s) in ${_secs(listing.elapsed)}');

  final queue = [...tests];
  final results = <_Result>[];
  await Future.wait([
    for (final instance in instances)
      () async {
        while (queue.isNotEmpty) {
          final name = queue.removeAt(0);
          final watch = Stopwatch()..start();
          final run = await _instrument(instance, package, timeout, [
            if (window) '--window',
            if (frames) ...['-e', 'droidsimFrames', 'true'],
            '-e',
            'class',
            name,
          ]);
          final result = _Result(
            name: name,
            instance: instance,
            duration: watch.elapsed,
            status: _status(run),
            error: _error(run.output),
          );
          results.add(result);
          stdout.writeln(
            '${result.status.padRight(7)} ${_secs(result.duration).padLeft(6)}'
            '  [$instance]  ${_short(name)}',
          );
        }
      }(),
  ]);

  final passed = results.where((r) => r.status == 'PASS').length;
  final skipped = results.where((r) => r.status == 'SKIP').length;
  final failed = results.length - passed - skipped;
  stdout.writeln(
    '\n$passed passed, $failed failed, $skipped skipped '
    'on $shards shard(s) in ${_secs(total.elapsed)}',
  );
  for (final r in results.where((r) => r.status == 'FAIL')) {
    stdout.writeln('FAIL ${_short(r.name)}\n     ${r.error}');
  }
  if (args['json'] case final path?) {
    File(path).writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'shards': shards,
        'totalSeconds': total.elapsed.inMilliseconds / 1000,
        'results': [for (final r in results) r.toJson()],
      }),
    );
  }
  exit(failed == 0 ? 0 : 1);
}

class _Result {
  _Result({
    required this.name,
    required this.instance,
    required this.duration,
    required this.status,
    required this.error,
  });

  final String name;
  final String instance;
  final Duration duration;
  final String status;
  final String? error;

  Map<String, Object?> toJson() => {
    'name': _short(name),
    'instance': instance,
    'seconds': duration.inMilliseconds / 1000,
    'status': status,
    'error': error,
  };
}

class _Run {
  _Run(this.exitCode, this.output);
  final int exitCode;
  final String output;
}

Future<_Run> _instrument(
  String instance,
  String package,
  String timeout,
  List<String> extra,
) => _apksim([
  'am',
  '--instance',
  instance,
  'instrument',
  '-w',
  '-r',
  '--timeout',
  timeout,
  ...extra,
  '$package.test/$_runner',
]);

Future<_Run> _apksim(List<String> args) async {
  final process = await Process.start(
    'android',
    ['apksim', '--', ...args],
    environment: {'ANDROID_CLI_APKSIM': '1', 'ANDROID_LOG_TAGS': '*:i'},
  );
  final out = StringBuffer();
  final done = Future.wait([
    process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach(out.write),
    process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach(out.write),
  ]);
  final code = await process.exitCode;
  await done;
  return _Run(code, out.toString());
}

List<String> _parseTests(String output) {
  final tests = <String>{};
  String? cls;
  for (final line in const LineSplitter().convert(output)) {
    if (line.startsWith('INSTRUMENTATION_STATUS: class=')) {
      cls = line.substring('INSTRUMENTATION_STATUS: class='.length);
    } else if (line.startsWith('INSTRUMENTATION_STATUS: test=') &&
        cls != null) {
      tests.add(
        '$cls#${line.substring('INSTRUMENTATION_STATUS: test='.length)}',
      );
    }
  }
  return tests.toList();
}

String _status(_Run run) {
  if (RegExp(r'^OK \(1 test\)', multiLine: true).hasMatch(run.output)) {
    // A skipped Dart test reports an assumption failure, which JUnit counts as OK.
    return run.output.contains('INSTRUMENTATION_STATUS_CODE: -4')
        ? 'SKIP'
        : 'PASS';
  }
  return 'FAIL';
}

String? _error(String output) {
  final lines = const LineSplitter().convert(output);
  for (final marker in [
    'INSTRUMENTATION_STATUS: stack=',
    'INSTRUMENTATION_RESULT: longMsg=',
    'INSTRUMENTATION_RESULT: shortMsg=',
    'Fatal signal',
  ]) {
    for (final line in lines) {
      final index = line.indexOf(marker);
      if (index >= 0) {
        final text = line.substring(index + marker.length);
        return text.length > 300 ? '${text.substring(0, 300)}...' : text;
      }
    }
  }
  return null;
}

String _short(String name) {
  final match = RegExp(r'#runDartTest\[(.*)\]$').firstMatch(name);
  return match?.group(1) ?? name;
}

String _secs(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(1)}s';

Map<String, String> _parseArgs(List<String> argv) {
  final args = <String, String>{};
  for (var i = 0; i < argv.length; i++) {
    final key = argv[i].replaceFirst('--', '');
    if (i + 1 < argv.length && !argv[i + 1].startsWith('--')) {
      args[key] = argv[++i];
    } else {
      args[key] = '';
    }
  }
  return args;
}
