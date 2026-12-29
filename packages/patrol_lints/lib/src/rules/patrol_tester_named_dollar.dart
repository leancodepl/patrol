import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/utils.dart';

/// Flags a `patrolTest` or `patrolWidgetTest` callback whose tester isn't
/// named `$`, the name all Patrol examples use, and which the other rules of
/// this package look for.
class PatrolTesterNamedDollar extends AnalysisRule {
  PatrolTesterNamedDollar()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'patrol_tester_named_dollar',
    r'Name the Patrol tester `$`.',
    correctionMessage: r'Rename `{0}` to `$`.',
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addMethodInvocation(this, _Visitor(this));
  }

  /// Returns the tester parameter of the callback of [node], a `patrolTest`
  /// or `patrolWidgetTest`, when it isn't named `$`.
  static RegularFormalParameter? misnamedTester(MethodInvocation node) {
    final element = node.methodName.element;
    if (!isTopLevelFunction(element, 'patrolTest', 'patrol') &&
        !isTopLevelFunction(element, 'patrolWidgetTest', 'patrol_finders')) {
      return null;
    }
    for (final argument in node.argumentList.arguments) {
      if (argument case FunctionExpression(
        parameters: FormalParameterList(parameters: [final parameter]),
      )) {
        final name = parameter.name?.lexeme;
        if (parameter is RegularFormalParameter &&
            name != null &&
            name != r'$' &&
            name != '_') {
          return parameter;
        }
      }
    }
    return null;
  }

  static List<Replacement> replacementsFor(RegularFormalParameter parameter) {
    final name = parameter.name;
    final element = parameter.declaredFragment?.element;
    final body = parameter.thisOrAncestorOfType<FunctionExpression>()?.body;
    if (name == null || element == null || body == null) {
      return const [];
    }
    final (references, usesDollar) = referencesTo(body, element);
    if (usesDollar) {
      return const [];
    }
    return [
      Replacement(SourceRange(name.offset, name.length), r'$'),
      for (final reference in references)
        Replacement(SourceRange(reference.offset, reference.length), r'$'),
    ];
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (PatrolTesterNamedDollar.misnamedTester(node) case final parameter?) {
      rule.reportAtNode(parameter, arguments: [parameter.name!.lexeme]);
    }
  }
}

class PatrolTesterNamedDollarFix extends ReplacementFix {
  PatrolTesterNamedDollarFix({required super.context});

  @override
  String get id => 'renameTesterToDollar';

  @override
  String get message => r"Rename to '$'";

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) =>
      reported is RegularFormalParameter
      ? PatrolTesterNamedDollar.replacementsFor(reported)
      : const [];
}
