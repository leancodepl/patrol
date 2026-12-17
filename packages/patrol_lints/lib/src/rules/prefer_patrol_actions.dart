import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/utils.dart';

/// Flags a `WidgetTester` action where a `$` is in scope and Patrol has the
/// same action, which also waits for the widget to be visible and settles
/// afterwards: `tester.tap(finder)` is `$(finder).tap()`,
/// `$.tester.pumpAndSettle()` is `$.pumpAndSettle()`.
class PreferPatrolActions extends AnalysisRule {
  PreferPatrolActions()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'prefer_patrol_actions',
    'Use the Patrol action `{0}` instead of the WidgetTester one.',
    correctionMessage:
        'Replace it with `{0}`. Patrol actions wait for the widget to be '
        'visible and settle afterwards.',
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

  static Replacement? replacementFor(MethodInvocation node) {
    if (!isWidgetTester(node.realTarget?.staticType)) {
      return null;
    }
    final arguments = node.argumentList.arguments;
    if (arguments.any((a) => a is NamedArgument)) {
      return null;
    }
    if (patrolTesterInScope(node) == null) {
      return null;
    }
    final positional = [for (final a in arguments) a.argumentExpression];
    final replacement = switch ((node.methodName.name, positional)) {
      ('tap' || 'longPress', [final finder]) =>
        '${_patrolFinder(finder)}.${node.methodName.name}()',
      ('enterText', [final finder, final text]) =>
        '${_patrolFinder(finder)}.enterText(${text.toSource()})',
      ('pumpAndSettle', []) when isResultUnused(node) => r'$.pumpAndSettle()',
      ('pump', [] || [_]) when isResultUnused(node) =>
        '\$.pump(${positional.map((e) => e.toSource()).join()})',
      ('pumpWidget', [final widget]) when isResultUnused(node) =>
        '\$.pumpWidget(${widget.toSource()})',
      _ => null,
    };
    if (replacement == null) {
      return null;
    }
    return Replacement(SourceRange(node.offset, node.length), replacement);
  }

  static String _patrolFinder(Expression finder) {
    if (isPatrolFinder(finder.staticType)) {
      return receiverSource(finder);
    }
    if (finder is MethodInvocation) {
      if (patrolFinderFor(finder) case final patrolFinder?) {
        return patrolFinder;
      }
    }
    return '\$(${finder.toSource()})';
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final replacement = PreferPatrolActions.replacementFor(node);
    if (replacement != null) {
      rule.reportAtNode(node, arguments: [replacement.replacement]);
    }
  }
}

class PreferPatrolActionsFix extends ReplacementFix {
  PreferPatrolActionsFix({required super.context});

  @override
  String get id => 'preferPatrolActions';

  @override
  String get message => 'Replace with the Patrol action';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) => [
    if (reported is MethodInvocation)
      ?PreferPatrolActions.replacementFor(reported),
  ];
}
