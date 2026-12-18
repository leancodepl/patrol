import 'package:analysis_server_plugin/edit/dart/correction_producer.dart';
import 'package:analysis_server_plugin/edit/dart/dart_fix_kind_priority.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer_plugin/utilities/change_builder/change_builder_core.dart';
import 'package:analyzer_plugin/utilities/fixes/fixes.dart';
import 'package:patrol_lints/src/utils.dart';

/// A fix that applies the [Replacement]s a rule computes for the node it
/// reported.
abstract class ReplacementFix extends ResolvedCorrectionProducer {
  ReplacementFix({required super.context});

  /// Id of the fix, after `patrol_lints.fix.`.
  String get id;

  /// Message shown in the IDE.
  String get message;

  /// Computes the replacements for [reported], the node the rule reported.
  List<Replacement> computeReplacements(AstNode reported, String content);

  @override
  FixKind get fixKind =>
      FixKind('patrol_lints.fix.$id', DartFixKindPriority.standard, message);

  @override
  CorrectionApplicability get applicability =>
      CorrectionApplicability.acrossSingleFile;

  @override
  Future<void> compute(ChangeBuilder builder) async {
    final diagnostic = this.diagnostic;
    if (diagnostic == null) {
      return;
    }
    AstNode? reported;
    for (AstNode? current = node; current != null; current = current.parent) {
      if (current.offset == diagnostic.offset &&
          current.length == diagnostic.length) {
        reported = current;
      } else if (current.offset < diagnostic.offset ||
          current.end > diagnostic.offset + diagnostic.length) {
        break;
      }
    }
    if (reported == null) {
      return;
    }
    final replacements = computeReplacements(reported, unitResult.content);
    if (replacements.isEmpty) {
      return;
    }
    await builder.addDartFileEdit(file, (builder) {
      for (final replacement in replacements) {
        builder.addSimpleReplacement(
          replacement.range,
          replacement.replacement,
        );
      }
    });
  }
}
