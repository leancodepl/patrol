/// Which reports to write after a `patrol test` run, and where.
class ReportConfig {
  /// Creates a report configuration. A `null` path means no such report.
  const ReportConfig({
    this.htmlPath,
    this.junitPath,
    this.testDirectory,
    this.testFileSuffix = '_test.dart',
  });

  /// Default location of the HTML report, relative to the project root.
  static String defaultHtmlPath(String testDirectory) =>
      '$testDirectory/reports/patrol_report.html';

  /// Default location of the JUnit report, relative to the project root.
  static String defaultJUnitPath(String testDirectory) =>
      '$testDirectory/reports/patrol_junit.xml';

  /// Path of the HTML report, absolute or relative to the project root.
  final String? htmlPath;

  /// Path of the JUnit report, absolute or relative to the project root.
  final String? junitPath;

  /// Directory the test files live in, used to show each test's file path.
  final String? testDirectory;

  /// What the test files' names end with (`patrol.test_file_suffix`).
  final String testFileSuffix;

  /// Whether any report was asked for.
  bool get enabled => htmlPath != null || junitPath != null;
}
