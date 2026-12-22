// TODO: manage immutable classes
// ignore_for_file: must_be_immutable

import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:file/file.dart';
import 'package:yaml/yaml.dart';

class PatrolPubspecConfig with Equatable {
  PatrolPubspecConfig({
    required this.flutterPackageName,
    required this.android,
    required this.ios,
    required this.macos,
    this.testDirectory = 'patrol_test',
    this.testFileSuffix = '_test.dart',
    this.screenshotOnFailure = false,
    this.emitTestManifest,
  });

  PatrolPubspecConfig.empty({required String flutterPackageName})
    : this(
        flutterPackageName: flutterPackageName,
        android: AndroidPubspecConfig.empty(),
        ios: IOSPubspecConfig.empty(),
        macos: MacOSPubspecConfig.empty(),
      );

  final String flutterPackageName;
  AndroidPubspecConfig android;
  IOSPubspecConfig ios;
  MacOSPubspecConfig macos;
  String testDirectory;
  String testFileSuffix;

  /// [testDirectory] relative to the project root, also when pubspec.yaml gives
  /// it as an absolute path or through `..`. Unchanged when it points outside
  /// the project.
  String get projectTestDirectory => _projectTestDirectory ?? testDirectory;
  String? _projectTestDirectory;

  /// Whether patrol captures a native screenshot when a test fails (Android).
  bool screenshotOnFailure;

  /// `patrol.emit_test_manifest` from pubspec.yaml: whether build-time test
  /// discovery is on. `null` when unset, so the command's default applies.
  bool? emitTestManifest;

  @override
  // flutterPackageName has never been part of equality; adding it would
  // change how configs compare.
  // ignore: leancode_lint/missing_equatable_props
  List<Object?> get props => [
    android,
    ios,
    macos,
    testDirectory,
    testFileSuffix,
    screenshotOnFailure,
    emitTestManifest,
  ];
}

class AndroidPubspecConfig with Equatable {
  AndroidPubspecConfig({this.packageName, this.appName, this.flavor});

  AndroidPubspecConfig.empty()
    : this(packageName: null, appName: null, flavor: null);

  String? packageName;
  String? appName;
  String? flavor;

  @override
  List<Object?> get props => [packageName, appName, flavor];
}

class IOSPubspecConfig with Equatable {
  IOSPubspecConfig({this.bundleId, this.appName, this.flavor});

  IOSPubspecConfig.empty() : this(bundleId: null, appName: null, flavor: null);

  String? bundleId;
  String? appName;
  String? flavor;

  @override
  List<Object?> get props => [bundleId, appName, flavor];
}

class MacOSPubspecConfig with Equatable {
  MacOSPubspecConfig({this.bundleId, this.appName, this.flavor});

  MacOSPubspecConfig.empty()
    : this(bundleId: null, appName: null, flavor: null);

  String? bundleId;
  String? appName;
  String? flavor;

  @override
  List<Object?> get props => [bundleId, appName, flavor];
}

/// Reads Patrol CLI configuration block from pubspec.yaml.
class PubspecReader {
  PubspecReader({required Directory projectRoot})
    : _projectRoot = projectRoot,
      _fs = projectRoot.fileSystem;

  final Directory _projectRoot;
  final FileSystem _fs;

  String? _relativeToProject(String directory) {
    final path = _fs.path;
    final root = path.normalize(path.absolute(_projectRoot.path));
    final absolute = path.normalize(
      path.isAbsolute(directory) ? directory : path.join(root, directory),
    );
    if (!path.isWithin(root, absolute)) {
      return null;
    }
    return path.relative(absolute, from: root);
  }

  /// Gets the resolved version of the patrol package used in the project.
  ///
  /// Reads the project's pubspec.lock. A project that is a member of a pub
  /// workspace has no pubspec.lock of its own, and the workspace's lockfile
  /// doesn't list packages that are workspace members, so the version is then
  /// read from the pubspec.yaml of the patrol package that the workspace's
  /// package configuration points to.
  String? getPatrolVersion() {
    return getLockedVersion('patrol') ?? _getPatrolVersionFromPackageConfig();
  }

  /// The version of [package] that pubspec.lock resolves, if it lists one.
  String? getLockedVersion(String package) {
    final filePath = _fs.path.join(_projectRoot.path, 'pubspec.lock');
    final file = _fs.file(filePath);

    if (!file.existsSync()) {
      return null;
    }

    final contents = file.readAsStringSync();
    if (contents.isEmpty) {
      return null;
    }

    try {
      final yaml = loadYaml(contents) as Map?;
      if (yaml == null) {
        return null;
      }

      final packages = yaml['packages'] as Map?;
      if (packages == null) {
        return null;
      }

      final entry = packages[package] as Map?;
      if (entry == null) {
        return null;
      }

      final version = entry['version'];
      if (version == null) {
        return null;
      }

      return version.toString();
    } catch (err) {
      // Handle YAML parsing errors
      return null;
    }
  }

  /// Gets the app's `version` from pubspec.yaml.
  String? getAppVersion() {
    final file = _fs.file(_fs.path.join(_projectRoot.path, 'pubspec.yaml'));
    final yaml = loadYaml(file.readAsStringSync()) as Map;
    return yaml['version']?.toString();
  }

  /// Gets the app's `flutter: default-flavor` from pubspec.yaml.
  String? getDefaultFlavor() {
    final file = _fs.file(_fs.path.join(_projectRoot.path, 'pubspec.yaml'));
    final yaml = loadYaml(file.readAsStringSync()) as Map;
    return (yaml['flutter'] as Map?)?['default-flavor']?.toString();
  }

  String? _getPatrolVersionFromPackageConfig() {
    // The package configuration of a workspace is in the workspace root, so
    // look for it in the project root and its parent directories.
    var directory = _projectRoot.absolute;
    while (true) {
      final packageConfig = directory
          .childDirectory('.dart_tool')
          .childFile('package_config.json');
      if (packageConfig.existsSync()) {
        return _readPatrolVersionFromPackageConfig(packageConfig);
      }
      final parent = directory.parent;
      if (parent.path == directory.path) {
        return null;
      }
      directory = parent;
    }
  }

  String? _readPatrolVersionFromPackageConfig(File packageConfig) {
    try {
      final json = jsonDecode(packageConfig.readAsStringSync()) as Map?;
      final packages = json?['packages'] as List?;
      final patrol = packages
          ?.whereType<Map<dynamic, dynamic>>()
          .where((package) => package['name'] == 'patrol')
          .firstOrNull;
      final rootUri = patrol?['rootUri'] as String?;
      if (rootUri == null) {
        return null;
      }

      // `rootUri` is relative to the package configuration file.
      final packageRoot = _fs.path.fromUri(
        _fs.path
            .toUri(packageConfig.path)
            .resolve(rootUri.endsWith('/') ? rootUri : '$rootUri/'),
      );
      final pubspec = _fs.directory(packageRoot).childFile('pubspec.yaml');
      if (!pubspec.existsSync()) {
        return null;
      }

      final yaml = loadYaml(pubspec.readAsStringSync()) as Map?;
      return yaml?['version']?.toString();
    } catch (err) {
      // Handle JSON and YAML parsing errors
      return null;
    }
  }

  PatrolPubspecConfig read() {
    final filePath = _fs.path.join(_projectRoot.path, 'pubspec.yaml');
    final file = _fs.file(filePath);

    if (!file.existsSync()) {
      throw FileSystemException("pubspec.yaml doesn't exist", filePath);
    }

    final contents = file.readAsStringSync();
    final yaml = loadYaml(contents) as Map;

    final androidConfig = AndroidPubspecConfig();
    final iosConfig = IOSPubspecConfig();
    final macosConfig = MacOSPubspecConfig();
    final config = PatrolPubspecConfig(
      flutterPackageName: yaml['name'] as String,
      android: androidConfig,
      ios: iosConfig,
      macos: macosConfig,
    );

    final patrol = yaml['patrol'] as Map?;
    if (patrol == null) {
      return config;
    }

    final dynamic appName = patrol['app_name'];
    if (appName != null && appName is String?) {
      androidConfig.appName = appName;
      iosConfig.appName = appName;
      macosConfig.appName = appName;
    }
    final dynamic flavor = patrol['flavor'];
    if (flavor != null && flavor is String?) {
      config.android.flavor = flavor;
      config.ios.flavor = flavor;
    }

    final dynamic testDirectory = patrol['test_directory'];
    if (testDirectory != null && testDirectory is String) {
      config
        ..testDirectory = testDirectory
        .._projectTestDirectory = _relativeToProject(testDirectory);
    }

    final dynamic testFileSuffix = patrol['test_file_suffix'];
    if (testFileSuffix != null && testFileSuffix is String) {
      config.testFileSuffix = testFileSuffix;
    }

    final dynamic screenshotOnFailure = patrol['screenshot_on_failure'];
    if (screenshotOnFailure != null && screenshotOnFailure is bool) {
      config.screenshotOnFailure = screenshotOnFailure;
    }

    final dynamic emitTestManifest = patrol['emit_test_manifest'];
    if (emitTestManifest != null && emitTestManifest is bool) {
      config.emitTestManifest = emitTestManifest;
    }

    final android = patrol['android'] as Map?;
    if (android != null) {
      config.android = androidConfig;

      final dynamic packageName = android['package_name'];
      if (packageName != null && packageName is String?) {
        androidConfig.packageName = packageName;
      }
      final dynamic appName = android['app_name'];
      if (appName != null && appName is String?) {
        androidConfig.appName = appName;
      }
      final dynamic flavor = android['flavor'];
      if (flavor != null && flavor is String?) {
        androidConfig.flavor = flavor;
      }
    }

    final ios = patrol['ios'] as Map?;
    if (ios != null) {
      config.ios = iosConfig;

      final dynamic bundleId = ios['bundle_id'];
      if (bundleId != null && bundleId is String?) {
        iosConfig.bundleId = bundleId;
      }
      final dynamic appName = ios['app_name'];
      if (appName != null && appName is String?) {
        iosConfig.appName = appName;
      }
      final dynamic flavor = ios['flavor'];
      if (flavor != null && flavor is String?) {
        iosConfig.flavor = flavor;
      }
    }

    final macos = patrol['macos'] as Map?;
    if (macos != null) {
      config.macos = macosConfig;

      final dynamic bundleId = macos['bundle_id'];
      if (bundleId != null && bundleId is String?) {
        macosConfig.bundleId = bundleId;
      }
      final dynamic appName = macos['app_name'];
      if (appName != null && appName is String?) {
        macosConfig.appName = appName;
      }
      final dynamic flavor = macos['flavor'];
      if (flavor != null && flavor is String?) {
        macosConfig.flavor = flavor;
      }
    }

    return config;
  }
}
