import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_log/patrol_log_reader.dart';

extension LogReaderOutput on PatrolLogReader {
  /// [PatrolLogReader.listen], with the reader's own terminal writes going
  /// through [logger], so they wait while [logger] holds its output.
  void listenThrough(Logger logger) => logger.routeStdout(listen);
}
