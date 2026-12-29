// This file wraps the Invoker API, which is internal to package:test.

import 'dart:convert';

import 'package:patrol/src/common.dart';
import 'package:patrol/src/constants.dart' as constants;
import 'package:patrol/src/platform/current.dart' as current_platform;

/// We need [Group] to check test hierarchy.
// ignore: implementation_imports
import 'package:test_api/src/backend/group.dart';

/// We need [GroupEntry] to check test hierarchy.
// ignore: implementation_imports
import 'package:test_api/src/backend/group_entry.dart';

/// We need [Invoker] to get the current test.
// ignore: implementation_imports
import 'package:test_api/src/backend/invoker.dart';

/// We need [LiveTest] to check test hierarchy.
// ignore: implementation_imports
import 'package:test_api/src/backend/live_test.dart';

/// Maximum test case length for ATO, after transformations.
///
/// See https://github.com/leancodepl/patrol/issues/1725
const maxTestLength = 190;

/// Cuts [name] to [maxLength].
///
/// ATO puts the test name in a file name, which Android limits in bytes, so on
/// Android the limit counts UTF-8 bytes. A Korean or Japanese character takes 3.
///
/// Build-time test discovery runs on the host and must cut names like the
/// device will, so there the platform the build targets decides.
String truncateTestName(
  String name, {
  int maxLength = maxTestLength,
  bool? countBytes,
}) {
  final forAndroid = constants.testDiscoveryEnabled
      ? constants.testDiscoveryPlatform == 'android'
      : current_platform.isAndroid;
  if (!(countBytes ?? forAndroid)) {
    return name.length > maxLength ? name.substring(0, maxLength) : name;
  }

  var bytes = 0;
  var end = 0;
  for (final rune in name.runes) {
    final character = String.fromCharCode(rune);
    bytes += utf8.encode(character).length;
    if (bytes > maxLength) {
      return name.substring(0, end);
    }
    end += character.length;
  }
  return name;
}

/// The name of the special internal test used to explore the test hierarchy.
/// This is a hack around https://github.com/dart-lang/test/issues/1998.
const _patrolTestExplorerName = 'patrol_test_explorer';

/// Returns true if the given test/entry name is the internal patrol test explorer.
bool isInternalTestExplorer(String name) {
  return name == _patrolTestExplorerName;
}

/// Returns true if the given entry is the internal patrol test explorer.
bool isInternalTestExplorerEntry(GroupEntry entry) {
  return isInternalTestExplorer(entry.name);
}

/// This file wraps the [Invoker] API, which is internal to package:test. We
/// want to minimize the usage of internal APIs to a minimum.

/// Returns the full name of the current test (names of all ancestor groups +
/// name of the current test).
String get currentTestFullName {
  final invoker = Invoker.current!;

  final parentGroupName = invoker.liveTest.groups.last.name;
  final testName = invoker.liveTest.individualName;

  return truncateTestName('$parentGroupName $testName');
}

/// Returns the individual name of the current test. Omits all ancestor groups.
String get currentTestIndividualName {
  return Invoker.current!.liveTest.individualName;
}

/// Returns whether the current test is passing.
bool get isCurrentTestPassing {
  return Invoker.current!.liveTest.state.result.isPassing;
}

LiveTest? _failureReportedFor;

/// Records that the develop log already has a failure entry for the current
/// test.
void markCurrentTestFailureReported() {
  _failureReportedFor = Invoker.current!.liveTest;
  markDevelopRunOutcomeReported();
}

var _developRunOutcomeReported = false;

/// Records that the develop log has the end of the run or a failure entry,
/// either of which ends the wait of `patrol mcp`.
void markDevelopRunOutcomeReported() => _developRunOutcomeReported = true;

/// Whether the develop log has the end of the run or a failure entry.
bool get isDevelopRunOutcomeReported => _developRunOutcomeReported;

var _developTestRan = false;

/// Records that a test of this develop run reached its tearDown, which a test
/// skipped by a failed `setUpAll` never does.
void markDevelopTestRan() => _developTestRan = true;

/// Whether any test of this develop run reached its tearDown.
bool get didDevelopTestRun => _developTestRan;

/// Whether the current test failed without a failure entry in the develop log,
/// which happens when a `setUp` throws and the test body never runs.
bool get isCurrentTestFailureUnreported =>
    !isCurrentTestPassing &&
    !identical(_failureReportedFor, Invoker.current!.liveTest);

/// The errors the current test has failed with so far.
List<Object> get currentTestErrors => [
  for (final error in Invoker.current!.liveTest.errors) error.error,
];

/// Whether [entry] runs: a test that is not skipped, or a group with such a
/// test. The test explorer does not count.
///
/// The end of a develop run is reported by the last entry that runs, because a
/// skipped test's body never runs.
bool isRunnable(GroupEntry entry) =>
    !isInternalTestExplorerEntry(entry) &&
    !entry.metadata.skip &&
    (entry is! Group || entry.entries.any(isRunnable));

/// Whether any test of the current suite runs.
bool get anyTestRuns {
  final groups = Invoker.current!.liveTest.groups;
  return groups.isNotEmpty && isRunnable(groups.first);
}

/// Resets the timeout of the current test, setUpAll or tearDownAll.
void heartbeat() => Invoker.current!.heartbeat();

/// Returns whether the current test is the last test in its immediate group.
bool get isCurrentTestLastInGroup {
  final currentTest = Invoker.current!.liveTest;

  // If no groups, this test is not considered "last" for our purposes
  if (currentTest.groups.isEmpty) {
    return false;
  }

  // Check if current test is last in the entire hierarchy
  return _isLastInHierarchy(currentTest);
}

/// Recursively checks if the current test is the last entry in the hierarchy
bool _isLastInHierarchy(LiveTest currentTest) {
  // Start from the most immediate group (last in the groups list)
  for (
    var groupIndex = currentTest.groups.length - 1;
    groupIndex >= 0;
    groupIndex--
  ) {
    final currentGroup = currentTest.groups[groupIndex];

    if (groupIndex == currentTest.groups.length - 1) {
      // This is the immediate parent group - check if current test is last test
      if (!_isLastTestInGroup(currentTest, currentGroup)) {
        return false;
      }
    } else {
      // This is a higher-level group - check if the child group is last entry
      final childGroup = currentTest.groups[groupIndex + 1];
      if (!_isLastEntryInGroup(childGroup, currentGroup)) {
        return false;
      }
    }
  }

  // If we get here, the test is last at every level of the hierarchy
  return true;
}

/// Checks if the current test is the last test in the given group
bool _isLastTestInGroup(LiveTest currentTest, Group group) {
  final lastEntryName = lastRunnableEntryName(group);
  // The current test is last only if it's the very last entry (not just last test)
  return lastEntryName != null && currentTest.individualName == lastEntryName;
}

/// Checks if the given entry (group or test) is the last entry in the parent group
bool _isLastEntryInGroup(Group entry, Group parentGroup) {
  final lastEntryName = lastRunnableEntryName(parentGroup);
  return lastEntryName != null &&
      deduplicateGroupEntryName(parentGroup.name, entry.name) == lastEntryName;
}

/// The name of the last entry of [group] that runs, relative to [group], or
/// null when none of them runs.
String? lastRunnableEntryName(Group group) {
  for (final entry in group.entries.reversed) {
    if (isRunnable(entry)) {
      return deduplicateGroupEntryName(group.name, entry.name);
    }
  }
  return null;
}
