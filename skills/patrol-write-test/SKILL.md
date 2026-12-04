---
name: patrol-write-test
description: Write Patrol end-to-end (E2E) tests for a Flutter app — order of actions, Patrol API and assertion rules, native dialog handling, and test-key conventions. Use when adding or editing Patrol/integration tests, assigning widget keys for testing, or debugging a failing Patrol test.
---

If the project's Patrol tests use LeanCode's Modules/System/ApiClients architecture (e.g. a `patrol_test/modules/` directory and a `testApp` wrapper), also follow **patrol-test-architecture**, which builds on this skill and wins where the two differ.

# Order of actions when writing new tests

1. Inspect existing test code for functions that can be reused
2. Also think if one of existing functions can be adjusted to match its existing usage and new test
3. Assign test keys to required elements if they are not assigned yet
4. Start writing test: reuse existing functions + put new test steps in new test file
5. Write patrol actions directly in the test file, do not create new methods
6. Run the test frequently during development — don't wait until the full test is written. Run after completing each logical group of steps to catch failures early
7. After full test passes, reorganize new code into reusable functions
8. Rerun the test after reorganizing to confirm it still passes

# Patrol MCP Usage

When working with Patrol tests:

- Use `patrol-run({ "testFile": "patrol_test/your_test.dart" })` to run tests and wait for completion
- If no session running: starts new session with specified test file
- If session already running: automatically restarts current tests
- A session runs one test file. `patrol-run` with a different file while a session is open does not start that file: it returns the open session's status with a `warning`, so `currentTestFile` and `testState` there belong to the previous file. `patrol-quit` ends the session, and the next `patrol-run` starts the new file
- `patrol-run` returns when the test finishes or when `timeoutMinutes` (5 by default) passes. A run that outlasts it returns `testState: running` with a `warning` that starts with "Run timed out". The session is still running, and another `patrol-run` for the same file sends a hot restart into it
- A test file that stops compiling after an edit does not fail a restart. The hot restart is rejected and the program already on the device stays: with no test in flight the run ends as timed out, and with the previous run still in flight that run's end comes back as the result, a `finishedPassed` included
- Patrol prints the compiler's error to stderr, which reaches neither the result nor `patrol.log`. When a restarted run times out after an edit, or passes without the edit showing in its output, a compile error is a likely cause, and `flutter analyze` on the test file shows it
- A new session builds first, so there a compile error ends the run as `finishedFailed` with a failed build in the output and no `currentTestFile`, unless the session runs with `--use-prebuilt-apks`, which skips the build and starts the file through a hot restart
- The result carries the last 200 lines of output. `patrol.log` in the project root has all the current session printed to stdout: test steps and app logs, but not Patrol's own warnings and errors, which go to stderr
- A restart is a hot restart: app data and the answers given to permission dialogs stay from the previous run, so a rerun does not start from a fresh install. Suites deal with this in different ways: some reset what the app persists (secure storage, local databases, shared preferences) in the helper that starts the app, others have each test put back what it changed. Where a suite does neither, a test's result depends on what ran before it
- `patrol-quit` followed by `patrol-run` starts a new session. By default a new session uninstalls the app first, resetting app-sandbox data, but iOS Keychain entries can survive uninstall and still need an explicit reset in the app-start helper. If a failure disappears in a new session, investigate state left by the previous run
- A run also leaves what it changed outside the app, such as a record it created on the test backend, and a hot restart keeps a native screen the run left open. A run that failed halfway skipped any cleanup at its end, so the next run starts from that state
- When a rerun opens on a screen the test does not expect, or fails at a step that passed in the run before, the state the previous run left is a likely cause: a user still logged in, a permission dialog that no longer appears, a record that already exists, a native screen still open. Check where that run stopped
- Use `patrol-screenshot({ "platform": "android" })` or `patrol-screenshot({ "platform": "ios" })` to capture screenshots for debugging test failures
- Use `patrol-quit({})` to quit the session gracefully
- Use `patrol-status({})` to check current status and recent output
- Use `patrol-native-tree({})` to fetch the current native UI tree hierarchy for writing native interactions and interactions with apps other than the app under test.

# Patrol Tests Rules

## Patrol API

- Any file that directly uses Patrol APIs (`$()`, `.scrollTo()`, `.tap()`, `.enterText()`, `.waitUntilVisible()`, etc.) should `import 'package:patrol/patrol.dart';`
- ALWAYS inspect Patrol API before implementing test actions:
  - Search codebase for existing Patrol API usage patterns
  - Check $.platform APIs for the specific action
  - If method not found in codebase, check: https://patrol.leancode.co/
  - Only implement after confirming the correct API method
- ALWAYS inspect `$.platform` methods before implementing test actions
- Don't use flutter_test package. Use only patrol api
- Only run tests with Patrol MCP server for single test and `patrol test` for all tests. Never use `flutter test` command
- Do not write patrolSetUp and patrolTearDown methods on your own

## Action Rules

- Don't use `$.pump`, `waitUntilVisible` or `waitUntilExists` and other wait methods after or before tap, scrollTo and enterText. Patrol handles it automatically. Do this only at the end of the test
- To find widgets, use only keys
- Don't write try catch blocks unless absolutely necessary
- After writing test check if it works by running it with MCP server, fix it if it fails
- If test fails because element was not found, check if it need to be scrolled to in the app code and adjust the test if needed
- Give a test only the steps its journey needs. A step copied from another test, such as logging in, costs every run its time and can fail for reasons the test is not about
- On a screen with an animation that never ends (a spinner, a looping animation), every action waits out the settle timeout (10 seconds by default) and `$.pumpAndSettle` fails. Pass `settlePolicy: SettlePolicy.noSettle` to the actions on that screen instead of adding waits

## Assertion Rules

- Don't write assertions after actions, but do write them at the end of the test
- Prefer using `waitUntilVisible` as assertion at the end of the test
- Use `expect()` for assertions only when `waitUntilVisible` is not enough
- An assertion must be able to fail. Before asserting that something is not visible, assert something only the expected screen shows: an absence check also passes on the wrong screen
- Don't assert a value the app already had before the test acted: an action that does nothing would pass. Pick an expected value different from the starting one. When a flow returns to its starting value on purpose, also assert the value in between
- Assert something only the expected item has, such as its name. That the right kind of screen opened also holds when the screen shows the wrong item

## Native Dialog Handling

- ALWAYS handle native dialogs that appear during the flow:
  - Handle dialogs immediately after the action that triggers them
  - For native permissions prefer `$.platform.mobile.grantPermissionWhenInUse` over `$.platform.mobile.tap`
  - A restart of a running session does not reset permissions, so a dialog the previous run answered may not appear again. Check `$.platform.mobile.isPermissionDialogVisible()` before handling it

# Test Keys

- Assign a key ONLY to widgets involved in testing
- ONLY add the `key` parameter to existing widgets
- NEVER change widget signatures
- NEVER refactor existing code structure
- NEVER hardcode keys in the app, you must use keys from the keys file that is shared between app and tests
- NEVER create new widgets in the app
- NEVER create a key that is not assigned to a widget
- Always make sure that each key value is unique
- ALWAYS sort keys alphabetically
- Add keys as first parameter to the widget constructor

- If widget is not unique (for example generated from a list) use a parameterized key

  - ALWAYS prefer using enums or DTOs as the parameter if they already exist
  - Use existing widget properties for parameterized keys
  - NEVER assign a parameterized key in the app and then use fixed values for it in the keys file (and vice versa)
  - NEVER create helper methods, use parameterized keys instead
  - When widgets are generated from existing enums or DTOs, always use parameterized keys with the those enum/DTO values as the parameter

  Use individual keys when:

  - Widgets are hardcoded and known at compile time
  - Widgets have distinct, meaningful names

  Use parameterized keys when:

  - Widgets are generated from dynamic data
  - Widgets are generated from a DTO or enums
  - Number of widgets is variable or large
  - Widgets are generated in loops or from lists
