import 'package:file/file.dart';
import 'package:patrol_cli/src/base/constants.dart' as constants;
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/report/html_report_renderer.dart';
import 'package:patrol_cli/src/report/junit_report_renderer.dart';
import 'package:patrol_cli/src/report/report_collector.dart';
import 'package:patrol_cli/src/report/report_config.dart';
import 'package:patrol_log/patrol_log.dart';

/// Collects a `patrol test` run and writes the reports when it ends.
///
/// Every backend uses this class the same way: chain [wrapOnLogEntry] into the
/// `PatrolLogReader` callbacks, then call [writeAndLog] once the run finished.
class RunReporter {
  RunReporter._({
    required Directory rootDirectory,
    required Logger logger,
    required ReportConfig config,
    required bool interleaved,
    required bool mayRetry,
  }) : _rootDirectory = rootDirectory,
       _logger = logger,
       _config = config,
       _collector = ReportCollector(
         testDirectory: config.testDirectory,
         testFileSuffix: config.testFileSuffix,
         testFilePaths: config.testFilePaths,
         interleaved: interleaved,
         mayRetry: mayRetry,
       );

  /// A reporter for [config], or `null` when no report was asked for.
  ///
  /// Relative paths of [config] are resolved against [rootDirectory]. Pass
  /// [interleaved] when several workers write into the same log stream, and
  /// [mayRetry] when a failed test can run again.
  static RunReporter? maybe({
    required Directory rootDirectory,
    required Logger logger,
    required ReportConfig? config,
    bool interleaved = false,
    bool mayRetry = false,
  }) => config == null || !config.enabled
      ? null
      : RunReporter._(
          rootDirectory: rootDirectory,
          logger: logger,
          config: config,
          interleaved: interleaved,
          mayRetry: mayRetry,
        );

  /// Deletes what an earlier run wrote to the paths of [config].
  ///
  /// Call it first: when the build fails, no report is written, and CI must not
  /// pick up the old one.
  static void deleteOldReports({
    required Directory rootDirectory,
    required Logger logger,
    required ReportConfig config,
  }) {
    for (final outputPath in [?config.htmlPath, ?config.junitPath]) {
      final file = _reportFile(rootDirectory, outputPath);
      try {
        if (file.existsSync()) {
          file.deleteSync();
        }
      } catch (err) {
        logger.warn('Failed to delete the old report ${file.path}: $err');
      }
    }
  }

  /// The report file; joining keeps an absolute [outputPath] as it is.
  static File _reportFile(Directory rootDirectory, String outputPath) {
    final fs = rootDirectory.fileSystem;
    return fs.file(fs.path.join(rootDirectory.path, outputPath));
  }

  final Directory _rootDirectory;
  final Logger _logger;
  final ReportConfig _config;
  final ReportCollector _collector;

  final DateTime _startedAt = DateTime.now();

  /// Returns an `onLogEntry` callback that feeds the report and then delegates
  /// to [next].
  void Function(Entry entry) wrapOnLogEntry(void Function(Entry entry)? next) =>
      _collector.wrapOnLogEntry(next);

  /// Attaches a saved recording to its test. Shaped to be passed straight to
  /// the video recording manager's `onVideoSaved` hook.
  void registerVideo({required String testName, required String videoPath}) =>
      _collector.registerVideo(testName: testName, videoPath: videoPath);

  /// Writes the reports and prints a clickable link to each.
  ///
  /// [failure] says why the test process failed, or is `null` when it didn't.
  /// Never throws: a report must not change the result of the run.
  void writeAndLog({
    required String platform,
    required Device device,
    required String buildMode,
    String? appDescription,
    String? flavor,
    String? nativeReportPath,
    String? failure,
  }) {
    try {
      final run = _collector.build(
        platform: platform,
        deviceName: device.name,
        deviceId: device.id,
        buildMode: buildMode,
        startedAt: _startedAt,
        duration: DateTime.now().difference(_startedAt),
        cliVersion: constants.version,
        appDescription: appDescription,
        flavor: flavor,
        nativeReportPath: nativeReportPath,
        failure: failure,
      );

      _write(
        'HTML',
        _config.htmlPath,
        (reportPath) =>
            const HtmlReportRenderer().render(run, reportPath: reportPath),
      );
      _write(
        'JUnit',
        _config.junitPath,
        (_) => const JUnitReportRenderer().render(
          run,
          rootPath: _rootDirectory.path,
        ),
      );
    } catch (err) {
      _logger.warn('Failed to create the Patrol report: $err');
    }
  }

  /// Writes what [render] returns to [outputPath], unless it is `null`.
  void _write(
    String format,
    String? outputPath,
    String Function(String reportPath) render,
  ) {
    if (outputPath == null) {
      return;
    }
    final file = _reportFile(_rootDirectory, outputPath);

    try {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(render(file.path));
      _logger.info('📊 $format report: ${Uri.file(file.absolute.path)}');
    } catch (err) {
      _logger.warn('Failed to write the Patrol $format report: $err');
    }
  }
}
