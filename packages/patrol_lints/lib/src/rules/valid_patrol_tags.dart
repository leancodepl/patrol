import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:patrol_lints/src/test_declarations.dart';
import 'package:patrol_lints/src/utils.dart';

final _validTag = RegExp(r'^[a-zA-Z_$][a-zA-Z0-9_$-]*$');

/// Flags a tag of a `patrolTest` or of a `group` in a Patrol test that isn't
/// a Dart identifier (hyphens allowed), which `--tags` can't select.
class ValidPatrolTags extends AnalysisRule {
  ValidPatrolTags()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'valid_patrol_tags',
    "'{0}' isn't a valid tag: tags must be Dart identifiers, which may also "
        'contain hyphens.',
    correctionMessage:
        r'Use letters, digits, `_`, `$` and `-` only, and '
        "don't start with a digit or `-`.",
    severity: DiagnosticSeverity.WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    if (!isPatrolTestLibrary(context)) {
      return;
    }
    registry.addMethodInvocation(this, _Visitor(this));
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final element = node.methodName.element;
    final isTestOrGroup =
        isTopLevelFunction(element, 'patrolTest', 'patrol') ||
        {
          'flutter_test',
          'test_api',
          'test_core',
        }.any((package) => isTopLevelFunction(element, 'group', package));
    if (!isTestOrGroup) {
      return;
    }
    for (final argument in node.argumentList.arguments) {
      if (argument is! NamedArgument || argument.name.lexeme != 'tags') {
        continue;
      }
      final tags = switch (argument.argumentExpression) {
        final SimpleStringLiteral tag => [tag],
        ListLiteral(:final elements) =>
          elements.whereType<SimpleStringLiteral>().toList(),
        _ => <SimpleStringLiteral>[],
      };
      for (final tag in tags) {
        if (!_validTag.hasMatch(tag.value)) {
          rule.reportAtNode(tag, arguments: [tag.value]);
        }
      }
    }
  }
}
