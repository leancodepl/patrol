# Contributing

If you're thinking about contributing to Patrol, thank you! We appreciate your help. Before you get started, we encourage you to read this document. It should make your contributing experience a bit better.

## Opening a PR

Before opening a PR with your changes, make sure you have updated the changelog for the package you modified.

In the PR description mention the issue that this PR resolves. If that issue doesn't exist, create one or describe in detail the changes introduced by this PR.

Use `## Unreleased` title if you're not sure what should be next version number.

The Android emulator tests on your PR start after a Patrol maintainer approves its workflows. Their results show up as `e2e android / …` checks, and the summary of the `run android emulator` run lists the failed tests.

## Setting up the repository

The repository is a [pub workspace](https://dart.dev/tools/pub/workspaces):
every package, example and dev app in it is a member of the workspace that's
defined in the root `pubspec.yaml`. All of them share a single resolution,
locked in the root `pubspec.lock`, and the packages depend on each other's
local versions. Run `flutter pub get` once in the repository root, or in any of
the packages, to resolve all of them.

[Melos](https://melos.invertase.dev) runs scripts across the packages. Its
configuration lives under the `melos:` key in the root `pubspec.yaml`. Activate
it with `dart pub global activate melos`, then run for example `melos bootstrap`,
`melos run analyze`, `melos run format` or `melos run test`.

## Running patrol_cli locally

If you want to work with a local version of patrol_cli, you can pick one of two approaches:

Activate patrol_cli locally by typing `dart pub global activate --source path [path to packages/patrol_cli]`. After that you can use `patrol` command exactly the same as any other pub package.

OR

Use `dart run [path to packages/patrol_cli] <command you want to test>`.

## Debugging patrol_cli

Changes to Patrol CLI can be debugged using the following configuration:

### Visual Studio Code

Use our `.vscode/launch.json` configuration changing the `cwd` value to the path of the project you
want to test and updating paths to the target tests in `args`.

```json
{
  "version": "0.1.0",
  "configurations": [
    {
      "name": "Patrol CLI",
      "request": "launch",
      "type": "dart",
      "program": "patrol/packages/patrol_cli/bin/main.dart",
      "cwd": "dev/e2e_app",
      "args": ["test", "-t", "patrol_test/example_test.dart"]
    }
  ]
}
```

### Android Studio

Use our `.run/patrol_cli.run.xml` configuration changing the `working directory` value to the path of the
project you want to test and updating paths to the target tests in `arguments`.

```xml
<component name="ProjectRunConfigurationManager">
  <configuration default="false" name="patrol_cli" type="DartCommandLineRunConfigurationType" factoryName="Dart Command Line Application">
    <option name="arguments" value="test -t patrol_test/example_test.dart" />
    <option name="filePath" value="$PROJECT_DIR$/packages/patrol_cli/bin/main.dart" />
    <option name="workingDirectory" value="$PROJECT_DIR$/dev/e2e_app" />
    <method v="2" />
  </configuration>
</component>
```

## Implementing native interactions

Native methods API is generated from a schema. If you wish to modify any of these methods, follow steps from below:

1. Go to `schema.dart` in the root directory of the repository.
2. If You want to add a new method, add it.
3. Run `./gen_from_schema` script to regenerate the contracts.
4. Implement these methods on the native side.

Note: On iOS, during development you should remove `#if PATROL_ENABLED` from `AutomatorServer.swift` and `Automator.swift` to make code completion work.

## Working with patrol_devtools_extension

If you plan to use the local version of Patrol to test/modify the Patrol DevTools extension, you need to deploy it first. To do this, navigate to the `patrol_devtools_extension` folder and run the `./publish_to_patrol_extension` script.

## Adding a new language or new strings to existing language for native OS interactions

### iOS

1. Go to `packages/patrol/darwin/Resources/` folder.
2. Add a new language folder with the name of the language or use existing one.
3. Add a new `Localizable.strings` or add strings to the existing file.
4. Add the new language to the `getLocalizedStrings` function in `IOSAutomator.swift` file.
5. If you added new strings, you need to find all functions where these strings are used and add them to the function. For example "labels" in `allowPermissionOnce()` in IOSAutomator.swift file.
6. Add the new language to the `supportedLanguages` array in `Localization.swift` file.

### Android

1. Go to `packages/patrol/android/src/main/res/values-<language>/` folder.
2. Add a new `strings.xml` with language folder name or add strings to the existing file.
3. If you added a new string, you need to add it to proper function in Automator.kt, for example look at the `toggleAirplaneMode()` function.
4. Add the new language to the `getLocalizedString` function in `Localization.kt` file. 
