import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';
import 'package:patrol_lints/src/rules/avoid_binding_init_in_patrol_tests.dart';
import 'package:patrol_lints/src/rules/avoid_flutter_error_override_in_patrol_tests.dart';
import 'package:patrol_lints/src/rules/avoid_hardcoded_delays.dart';
import 'package:patrol_lints/src/rules/avoid_redundant_waits.dart';
import 'package:patrol_lints/src/rules/avoid_run_app_in_patrol_tests.dart';
import 'package:patrol_lints/src/rules/avoid_test_widgets_in_patrol_tests.dart';
import 'package:patrol_lints/src/rules/await_patrol_actions.dart';
import 'package:patrol_lints/src/rules/patrol_test_file_not_found.dart';
import 'package:patrol_lints/src/rules/patrol_test_names.dart';
import 'package:patrol_lints/src/rules/patrol_tester_config_print_logs.dart';
import 'package:patrol_lints/src/rules/patrol_tester_named_dollar.dart';
import 'package:patrol_lints/src/rules/prefer_chained_patrol_actions.dart';
import 'package:patrol_lints/src/rules/prefer_cross_platform_selector.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_actions.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_finder_shorthand.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_finders.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_set_up.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_target_platform.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_widget_test.dart';
import 'package:patrol_lints/src/rules/prefer_permission_helpers.dart';
import 'package:patrol_lints/src/rules/scroll_view_needs_scrollable.dart';
import 'package:patrol_lints/src/rules/unique_test_keys.dart';
import 'package:patrol_lints/src/rules/valid_patrol_tags.dart';

/// The analyzer plugin. The analysis server looks it up by this name.
final plugin = PatrolLintsPlugin();

class PatrolLintsPlugin extends Plugin {
  @override
  String get name => 'patrol_lints';

  @override
  void register(PluginRegistry registry) {
    // Warning rules are on by default, lint rules are off. Either can be
    // turned on or off in the `diagnostics` section of the plugin in
    // analysis_options.yaml.
    registry
      ..registerWarningRule(AvoidTestWidgetsInPatrolTests())
      ..registerFixForRule(
        AvoidTestWidgetsInPatrolTests.code,
        AvoidTestWidgetsInPatrolTestsFix.new,
      )
      ..registerWarningRule(AvoidBindingInitInPatrolTests())
      ..registerFixForRule(
        AvoidBindingInitInPatrolTests.code,
        AvoidBindingInitInPatrolTestsFix.new,
      )
      ..registerWarningRule(AvoidRunAppInPatrolTests())
      ..registerFixForRule(
        AvoidRunAppInPatrolTests.code,
        AvoidRunAppInPatrolTestsFix.new,
      )
      ..registerWarningRule(AvoidFlutterErrorOverrideInPatrolTests())
      ..registerWarningRule(AvoidSlashInPatrolTestNames())
      ..registerWarningRule(UniquePatrolTestNames())
      ..registerWarningRule(PatrolTestFileNotFound())
      ..registerWarningRule(PatrolTestNameTooLong())
      ..registerWarningRule(PreferPatrolSetUp())
      ..registerFixForRule(PreferPatrolSetUp.code, PreferPatrolSetUpFix.new)
      ..registerWarningRule(AwaitPatrolActions())
      ..registerFixForRule(AwaitPatrolActions.code, AwaitPatrolActionsFix.new)
      ..registerWarningRule(PatrolTesterConfigPrintLogs())
      ..registerFixForRule(
        PatrolTesterConfigPrintLogs.code,
        PatrolTesterConfigPrintLogsFix.new,
      )
      ..registerWarningRule(ScrollViewNeedsScrollable())
      ..registerFixForRule(
        ScrollViewNeedsScrollable.code,
        ScrollViewNeedsScrollableFix.new,
      )
      ..registerWarningRule(ValidPatrolTags())
      ..registerWarningRule(UniqueTestKeys())
      ..registerWarningRule(PatrolTesterNamedDollar())
      ..registerFixForRule(
        PatrolTesterNamedDollar.code,
        PatrolTesterNamedDollarFix.new,
      )
      ..registerWarningRule(PreferPatrolWidgetTest())
      ..registerFixForRule(
        PreferPatrolWidgetTest.code,
        PreferPatrolWidgetTestFix.new,
      )
      ..registerWarningRule(PreferPatrolFinderShorthand())
      ..registerFixForRule(
        PreferPatrolFinderShorthand.code,
        PreferPatrolFinderShorthandFix.new,
      )
      ..registerWarningRule(PreferPatrolFinders())
      ..registerFixForRule(PreferPatrolFinders.code, PreferPatrolFindersFix.new)
      ..registerWarningRule(PreferPatrolActions())
      ..registerFixForRule(PreferPatrolActions.code, PreferPatrolActionsFix.new)
      ..registerWarningRule(AvoidRedundantWaits())
      ..registerFixForRule(AvoidRedundantWaits.code, AvoidRedundantWaitsFix.new)
      // Off by default: a test that waits for something outside the app (a
      // mocked location, a native screen) can have no better way to wait.
      ..registerLintRule(AvoidHardcodedDelays())
      ..registerWarningRule(PreferPermissionHelpers())
      ..registerFixForRule(
        PreferPermissionHelpers.code,
        PreferPermissionHelpersFix.new,
      )
      ..registerWarningRule(PreferChainedPatrolActions())
      ..registerFixForRule(
        PreferChainedPatrolActions.code,
        PreferChainedPatrolActionsFix.new,
      )
      ..registerWarningRule(PreferPatrolTargetPlatform())
      ..registerFixForRule(
        PreferPatrolTargetPlatform.code,
        PreferPatrolTargetPlatformFix.new,
      )
      ..registerWarningRule(PreferCrossPlatformSelector())
      ..registerFixForRule(
        PreferCrossPlatformSelector.code,
        PreferCrossPlatformSelectorFix.new,
      );
  }
}
