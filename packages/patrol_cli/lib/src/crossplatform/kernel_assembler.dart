import 'package:dispose_scope/dispose_scope.dart';
import 'package:file/file.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/base/process.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:process/process.dart';

/// Where `patrol build <platform> --kernel-only` writes `app.dill`.
Directory kernelOutputDirectory(Directory rootDirectory, String platform) =>
    rootDirectory
        .childDirectory('build')
        .childDirectory('patrol')
        .childDirectory('kernel')
        .childDirectory(platform);

/// Runs a `flutter assemble` [invocation] for [kernelAssembleTarget] whose
/// `--output` is [outputDir], and copies the compiled `app.dill` there.
Future<File> assembleKernel(
  List<String> invocation, {
  required Directory outputDir,
  required Directory rootDirectory,
  required ProcessManager processManager,
  required Logger logger,
  required DisposeScope scope,
}) async {
  outputDir.createSync(recursive: true);
  final task = logger.task('Compiling Dart kernel');

  // `flutter assemble` reads the project from its working directory.
  final process =
      await processManager.start(
          invocation,
          runInShell: true,
          workingDirectory: rootDirectory.path,
        )
        ..disposedBy(scope);
  process.listenStdOut((l) => logger.detail('\t$l')).disposedBy(scope);
  process.listenStdErr((l) => logger.err('\t$l')).disposedBy(scope);
  final exitCode = await process.exitCode;
  if (exitCode != 0) {
    final cause = '`flutter assemble` exited with code $exitCode';
    task.fail('Failed to compile Dart kernel ($cause)');
    throwToolExit(cause);
  }

  // `--build-outputs` leaves out everything under .dart_tool, app.dill
  // included, so find the build directory by the id assemble records in
  // `--output`.
  final buildId = outputDir
      .childFile('.last_build_id')
      .readAsStringSync()
      .trim();
  final kernel = rootDirectory
      .childDirectory('.dart_tool')
      .childDirectory('flutter_build')
      .childDirectory(buildId)
      .childFile('app.dill')
      .copySync(outputDir.childFile('app.dill').path);
  task.complete('Compiled Dart kernel');
  return kernel;
}
