import 'package:args/command_runner.dart';
import 'package:patrol_cli/src/report/report_config.dart';
import 'package:patrol_cli/src/runner/patrol_command.dart';
import 'package:test/test.dart';

void main() {
  Future<ReportConfig> parse(List<String> args) async {
    final command = _ReportCommand();
    await (CommandRunner<int>(
      'patrol',
      '',
    )..addCommand(command)).run([command.name, ...args]);
    return command.config;
  }

  group('report options', () {
    test('write no report by default', () async {
      expect((await parse([])).enabled, isFalse);
    });

    test('write each report into the test directory', () async {
      final html = await parse(['--html-report']);
      expect(html.htmlPath, 'patrol_test/reports/patrol_report.html');
      expect(html.junitPath, isNull);

      final junit = await parse(['--junit-report']);
      expect(junit.htmlPath, isNull);
      expect(junit.junitPath, 'patrol_test/reports/patrol_junit.xml');
      expect(junit.enabled, isTrue);
    });

    test('write a report when only its path is given', () async {
      final config = await parse([
        '--html-report-path=out/report.html',
        '--junit-report-path=out/junit.xml',
      ]);

      expect(config.htmlPath, 'out/report.html');
      expect(config.junitPath, 'out/junit.xml');
    });
  });
}

class _ReportCommand extends PatrolCommand {
  _ReportCommand() {
    usesReportOptions();
  }

  late ReportConfig config;

  @override
  String get name => 'fake';

  @override
  String get description => 'Parses the report options.';

  @override
  Future<int> run() async {
    config = parseReportConfig(
      testDirectory: 'patrol_test',
      testFileSuffix: '_test.dart',
    );
    return 0;
  }
}
