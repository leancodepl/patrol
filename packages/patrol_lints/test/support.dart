// Test helpers based on the ones in leancode_lint.
// TODO: replace with first-party ones, see
// https://github.com/dart-lang/sdk/issues/61889
import 'package:analysis_server_plugin/edit/fix/dart_fix_context.dart';
import 'package:analysis_server_plugin/src/correction/dart_change_workspace.dart';
import 'package:analysis_server_plugin/src/correction/fix_generators.dart';
import 'package:analysis_server_plugin/src/correction/fix_processor.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer_plugin/protocol/protocol_common.dart';
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:analyzer_testing/src/test_instrumentation_service.dart';
import 'package:test/test.dart';

import 'mocks.dart';

/// Base of the rule tests: mocks of Flutter, flutter_test, integration_test,
/// patrol_finders and patrol, and helpers that assert diagnostics marked with
/// `[!...!]` and the result of their fixes.
abstract class PatrolRuleTest extends AnalysisRuleTest with MockPatrol {
  DiagnosticCode? _fixCode;

  /// Registers [fix] for [code] for this test.
  void registerFix(DiagnosticCode code, ProducerGenerator fix) {
    _fixCode = code;
    registeredFixGenerators.registerFixForLint(code as LintCode, fix);
  }

  @override
  Future<void> tearDown() async {
    if (_fixCode case final code?) {
      registeredFixGenerators.lintProducers.remove(code);
    }
    await super.tearDown();
  }

  /// Asserts that [content] has diagnostics exactly in the ranges marked
  /// with `[!` and `!]`.
  Future<void> assertMarked(String content) {
    final code = StringBuffer();
    final ranges = <(int, int)>[];
    int? start;
    for (var i = 0; i < content.length; i++) {
      if (content.startsWith('[!', i)) {
        start = code.length;
        i++;
      } else if (content.startsWith('!]', i)) {
        ranges.add((start!, code.length - start));
        i++;
      } else {
        code.write(content[i]);
      }
    }
    return assertDiagnostics(code.toString(), [
      for (final (offset, length) in ranges) lint(offset, length),
    ]);
  }

  /// Asserts the diagnostics marked in [content], like [assertMarked], and
  /// that applying the fix of every diagnostic results in [fixed].
  Future<void> assertFixed(String content, String fixed) async {
    await assertMarked(content);
    final library =
        await result.session.getResolvedLibrary(testFile.path)
            as ResolvedLibraryResult;
    final edits = <SourceEdit>[];
    for (final diagnostic in result.diagnostics) {
      final fixes = await computeFixes(
        DartFixContext(
          instrumentationService: TestInstrumentationService(),
          workspace: DartChangeWorkspace([await session]),
          libraryResult: library,
          unitResult: result,
          error: diagnostic,
        ),
      );
      final fix = fixes.singleWhere(
        (fix) => fix.kind.id.startsWith('patrol_lints.fix.'),
      );
      edits.addAll(fix.change.getFileEdit(testFile.path)!.edits);
    }
    // Apply later edits first so that earlier offsets stay valid.
    edits.sort((a, b) => b.offset.compareTo(a.offset));
    expect(SourceEdit.applySequence(result.content, edits), fixed);
  }

  /// Asserts the diagnostics marked in [content], and that none of them has a
  /// fix.
  Future<void> assertNoFix(String content) async {
    await assertMarked(content);
    final library =
        await result.session.getResolvedLibrary(testFile.path)
            as ResolvedLibraryResult;
    for (final diagnostic in result.diagnostics) {
      final fixes = await computeFixes(
        DartFixContext(
          instrumentationService: TestInstrumentationService(),
          workspace: DartChangeWorkspace([await session]),
          libraryResult: library,
          unitResult: result,
          error: diagnostic,
        ),
      );
      expect(
        fixes.where((fix) => fix.kind.id.startsWith('patrol_lints.fix.')),
        isEmpty,
      );
    }
  }
}
