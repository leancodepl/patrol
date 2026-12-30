import 'package:file/file.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/base/process.dart';
import 'package:process/process.dart';

/// Where `patrol build <platform> --kernel-only` writes `app.dill`.
Directory kernelOutputDirectory(Directory rootDirectory, String platform) =>
    rootDirectory
        .childDirectory('build')
        .childDirectory('patrol')
        .childDirectory('kernel')
        .childDirectory(platform);

/// Runs a `flutter assemble` [invocation], which compiles [subject].
Future<void> runFlutterAssemble(
  List<String> invocation, {
  required String subject,
  required Directory rootDirectory,
  required ProcessManager processManager,
  required Logger logger,
}) async {
  final task = logger.task('Compiling $subject');

  // `flutter assemble` reads the project from its working directory.
  final result = await processManager.run(
    invocation,
    runInShell: true,
    workingDirectory: rootDirectory.path,
  );
  if (result.exitCode != 0) {
    final cause = '`flutter assemble` exited with code ${result.exitCode}';
    task.fail('Failed to compile $subject ($cause)');
    logger
      ..err(result.stdOut)
      ..err(result.stdErr);
    throwToolExit(cause);
  }
  task.complete('Compiled $subject');
}

/// Runs a `flutter assemble` [invocation] whose `--output` is [outputDir], and
/// copies the compiled `app.dill` there.
Future<File> assembleKernel(
  List<String> invocation, {
  required Directory outputDir,
  required Directory rootDirectory,
  required ProcessManager processManager,
  required Logger logger,
}) async {
  outputDir.createSync(recursive: true);
  await runFlutterAssemble(
    invocation,
    subject: 'Dart kernel',
    rootDirectory: rootDirectory,
    processManager: processManager,
    logger: logger,
  );

  // `--build-outputs` leaves out everything under .dart_tool, app.dill
  // included, so find the build directory by the id assemble records in
  // `--output`.
  final buildId = outputDir
      .childFile('.last_build_id')
      .readAsStringSync()
      .trim();
  return rootDirectory
      .childDirectory('.dart_tool')
      .childDirectory('flutter_build')
      .childDirectory(buildId)
      .childFile('app.dill')
      .copySync(outputDir.childFile('app.dill').path);
}
