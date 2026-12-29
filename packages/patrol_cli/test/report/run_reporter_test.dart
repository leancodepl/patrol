import 'package:file/memory.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/report/report_config.dart';
import 'package:patrol_cli/src/report/run_reporter.dart';
import 'package:patrol_log/patrol_log.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';

void main() {
  late MemoryFileSystem fileSystem;
  late MockLogger logger;

  setUp(() {
    fileSystem = MemoryFileSystem.test();
    fileSystem.directory('/project').createSync(recursive: true);
    logger = MockLogger();
  });

  RunReporter reporter({String outputPath = 'reports/report.html'}) =>
      RunReporter.maybe(
        rootDirectory: fileSystem.directory('/project'),
        logger: logger,
        config: ReportConfig(
          htmlPath: outputPath,
          testDirectory: 'integration_test',
        ),
      )!;

  const device = Device(
    name: 'Pixel 9',
    id: 'emulator-5554',
    targetPlatform: TargetPlatform.android,
    real: false,
  );

  group('RunReporter', () {
    test('writes the report under the root directory, creating its parent', () {
      final sut = reporter();
      sut.wrapOnLogEntry(null)(
        TestEntry(name: 'app_test signs in', status: TestEntryStatus.skip),
      );

      sut.writeAndLog(platform: 'Android', device: device, buildMode: 'debug');

      final file = fileSystem.file('/project/reports/report.html');
      expect(file.existsSync(), isTrue);
      final html = file.readAsStringSync();
      expect(html, contains('signs in'));
      expect(html, contains('Pixel 9'));
    });

    test('reports the test file paths of the config', () {
      final sut = RunReporter.maybe(
        rootDirectory: fileSystem.directory('/project'),
        logger: logger,
        config: const ReportConfig(
          junitPath: 'junit.xml',
          testDirectory: 'patrol_test',
        ).withTestFilePaths({'my_app_test': 'patrol_test/my-app_test.dart'}),
      )!;
      sut.wrapOnLogEntry(null)(
        TestEntry(name: 'my_app_test signs in', status: TestEntryStatus.skip),
      );

      sut.writeAndLog(platform: 'Android', device: device, buildMode: 'debug');

      expect(
        fileSystem.file('/project/junit.xml').readAsStringSync(),
        contains('file="patrol_test/my-app_test.dart"'),
      );
    });

    test('builds no reporter when the report is not asked for', () {
      RunReporter? build(ReportConfig? config) => RunReporter.maybe(
        rootDirectory: fileSystem.directory('/project'),
        logger: logger,
        config: config,
      );

      expect(build(null), isNull);
      expect(build(const ReportConfig()), isNull);
      expect(build(const ReportConfig(htmlPath: 'r.html')), isNotNull);
      expect(build(const ReportConfig(junitPath: 'r.xml')), isNotNull);
    });

    test('honors an absolute output path', () {
      reporter(
        outputPath: '/somewhere/else/patrol.html',
      ).writeAndLog(platform: 'iOS', device: device, buildMode: 'release');

      expect(fileSystem.file('/somewhere/else/patrol.html').existsSync(), true);
    });

    test('forwards log entries to the wrapped callback', () {
      final seen = <Entry>[];
      final entry = TestEntry(
        name: 'app_test signs in',
        status: TestEntryStatus.skip,
      );

      reporter().wrapOnLogEntry(seen.add)(entry);

      expect(seen, [entry]);
    });

    test('writes both reports, each even if the other fails', () {
      // A directory in place of the HTML file makes that write fail.
      fileSystem.directory('/project/out/r.html').createSync(recursive: true);

      RunReporter.maybe(
        rootDirectory: fileSystem.directory('/project'),
        logger: logger,
        config: const ReportConfig(
          htmlPath: 'out/r.html',
          junitPath: 'out/r.xml',
        ),
      )!.writeAndLog(
        platform: 'Android',
        device: device,
        buildMode: 'debug',
        failure: 'Gradle failed',
      );

      expect(
        fileSystem.file('/project/out/r.xml').readAsStringSync(),
        contains('Gradle failed'),
      );
    });

    test('deletes the reports of an earlier run', () {
      final old = fileSystem.file('/project/out/r.xml')
        ..createSync(recursive: true);
      final unrelated = fileSystem.file('/project/out/other.xml')..createSync();

      RunReporter.deleteOldReports(
        rootDirectory: fileSystem.directory('/project'),
        logger: logger,
        config: const ReportConfig(
          htmlPath: 'out/never_written.html',
          junitPath: 'out/r.xml',
        ),
      );

      expect(old.existsSync(), isFalse);
      expect(unrelated.existsSync(), isTrue);
    });

    test('reports a write failure as a warning instead of throwing', () {
      // A directory in place of the report file makes the write fail.
      fileSystem
          .directory('/project/reports/report.html')
          .createSync(recursive: true);

      expect(
        () => reporter().writeAndLog(
          platform: 'Android',
          device: device,
          buildMode: 'debug',
        ),
        returnsNormally,
      );
      verify(
        () => logger.warn(
          any(that: contains('Failed to write the Patrol HTML report')),
        ),
      ).called(1);
    });
  });
}
