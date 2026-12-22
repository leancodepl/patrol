import 'package:file/file.dart';
import 'package:patrol_cli/src/analytics/analytics.dart';
import 'package:patrol_cli/src/android/android_test_backend.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/commands/build_android.dart';
import 'package:patrol_cli/src/commands/build_ios.dart';
import 'package:patrol_cli/src/commands/build_linux.dart';
import 'package:patrol_cli/src/commands/build_macos.dart';
import 'package:patrol_cli/src/commands/build_web.dart';
import 'package:patrol_cli/src/compatibility_checker/compatibility_checker.dart';
import 'package:patrol_cli/src/dart_defines_reader.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/linux/linux_test_backend.dart';
import 'package:patrol_cli/src/macos/macos_test_backend.dart';
import 'package:patrol_cli/src/pubspec_reader.dart';
import 'package:patrol_cli/src/runner/patrol_command.dart';
import 'package:patrol_cli/src/test_bundler.dart';
import 'package:patrol_cli/src/test_finder.dart';
import 'package:patrol_cli/src/web/web_test_backend.dart';

class BuildCommand extends PatrolCommand {
  BuildCommand({
    required TestFinderFactory testFinderFactory,
    required TestBundler testBundler,
    required DartDefinesReader dartDefinesReader,
    required PubspecReader pubspecReader,
    required AndroidTestBackend androidTestBackend,
    required IOSTestBackend iosTestBackend,
    required MacOSTestBackend macosTestBackend,
    required WebTestBackend webTestBackend,
    required Directory projectRoot,
    required FileSystem fs,
    required LinuxTestBackend linuxTestBackend,
    required Analytics analytics,
    required CompatibilityChecker compatibilityChecker,
    required Logger logger,
  }) {
    addSubcommand(
      BuildAndroidCommand(
        testFinderFactory: testFinderFactory,
        testBundler: testBundler,
        dartDefinesReader: dartDefinesReader,
        pubspecReader: pubspecReader,
        androidTestBackend: androidTestBackend,
        compatibilityChecker: compatibilityChecker,
        analytics: analytics,
        logger: logger,
      ),
    );
    addSubcommand(
      BuildIOSCommand(
        testFinderFactory: testFinderFactory,
        testBundler: testBundler,
        dartDefinesReader: dartDefinesReader,
        pubspecReader: pubspecReader,
        iosTestBackend: iosTestBackend,
        compatibilityChecker: compatibilityChecker,
        analytics: analytics,
        logger: logger,
      ),
    );
    addSubcommand(
      BuildMacOSCommand(
        testFinderFactory: testFinderFactory,
        testBundler: testBundler,
        dartDefinesReader: dartDefinesReader,
        pubspecReader: pubspecReader,
        macosTestBackend: macosTestBackend,
        compatibilityChecker: compatibilityChecker,
        analytics: analytics,
        logger: logger,
      ),
    );
    addSubcommand(
      BuildWebCommand(
        testFinderFactory: testFinderFactory,
        testBundler: testBundler,
        dartDefinesReader: dartDefinesReader,
        pubspecReader: pubspecReader,
        webTestBackend: webTestBackend,
        compatibilityChecker: compatibilityChecker,
        projectRoot: projectRoot,
        fs: fs,
        analytics: analytics,
        logger: logger,
      ),
    );
    addSubcommand(
      BuildLinuxCommand(
        testFinderFactory: testFinderFactory,
        testBundler: testBundler,
        dartDefinesReader: dartDefinesReader,
        pubspecReader: pubspecReader,
        linuxTestBackend: linuxTestBackend,
        compatibilityChecker: compatibilityChecker,
        fs: fs,
        analytics: analytics,
        logger: logger,
      ),
    );
  }

  @override
  String get name => 'build';

  @override
  String get description => 'Build app binaries for integration testing.';
}
