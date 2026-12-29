import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/utils.dart';

/// Flags a call of a Patrol method that returns a `Future`, like
/// `$(#login).tap()`, when nothing awaits it. The test goes on before the
/// action ends, and its errors are lost.
class AwaitPatrolActions extends AnalysisRule {
  AwaitPatrolActions()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'await_patrol_actions',
    'Await this Patrol action: without `await` the test goes on before it '
        'ends, and its errors are lost.',
    correctionMessage: 'Add `await` before it.',
    severity: DiagnosticSeverity.WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addExpressionStatement(this, _Visitor(this));
  }

  /// Whether [expression], used as a statement, is an unawaited Patrol call.
  static bool isUnawaitedPatrolCall(Expression expression) {
    if (expression is! MethodInvocation ||
        !(expression.staticType?.isDartAsyncFuture ?? false)) {
      return false;
    }
    final package = expression.methodName.element?.library?.uri;
    return package != null &&
        package.scheme == 'package' &&
        {'patrol', 'patrol_finders'}.contains(package.pathSegments.first);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitExpressionStatement(ExpressionStatement node) {
    final expression = node.expression;
    if (AwaitPatrolActions.isUnawaitedPatrolCall(expression)) {
      rule.reportAtNode(expression);
    }
  }
}

class AwaitPatrolActionsFix extends ReplacementFix {
  AwaitPatrolActionsFix({required super.context});

  @override
  String get id => 'addAwait';

  @override
  String get message => "Add 'await'";

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) {
    if (reported is! Expression ||
        !AwaitPatrolActions.isUnawaitedPatrolCall(reported) ||
        !(reported.thisOrAncestorOfType<FunctionBody>()?.isAsynchronous ??
            false)) {
      return const [];
    }
    return [Replacement(SourceRange(reported.offset, 0), 'await ')];
  }
}
