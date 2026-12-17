import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/utils.dart';

const _waits = {'waitUntilVisible', 'waitUntilExists'};
const _actionsThatWait = {'tap', 'enterText', 'longPress'};

/// Returns the finder call of `await finder.method(...);`, or null.
MethodInvocation? _awaitedFinderCall(Statement statement) {
  if (statement case ExpressionStatement(
    expression: AwaitExpression(expression: final MethodInvocation call),
  ) when isPatrolFinder(call.realTarget?.staticType)) {
    return call;
  }
  return null;
}

/// Flags `await finder.waitUntilVisible();` right before
/// `await finder.tap();`, `enterText()` or `longPress()` on the same finder.
/// The action already waits until the widget is visible.
class AvoidRedundantWaits extends AnalysisRule {
  AvoidRedundantWaits()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'avoid_redundant_waits',
    "This wait is redundant: '{0}' waits until the widget is visible.",
    correctionMessage: 'Remove this wait.',
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addBlock(this, _Visitor(this));
  }

  /// Returns the action that makes [statement], a wait, redundant.
  static String? redundantBecauseOf(Statement statement) {
    final wait = _awaitedFinderCall(statement);
    final block = statement.parent;
    if (wait == null ||
        block is! Block ||
        !_waits.contains(wait.methodName.name) ||
        wait.argumentList.arguments.isNotEmpty) {
      return null;
    }
    final index = block.statements.indexOf(statement);
    if (index + 1 >= block.statements.length) {
      return null;
    }
    final action = _awaitedFinderCall(block.statements[index + 1]);
    // An action with its own `visibleTimeout` can wait less than the wait.
    final hasOwnTimeout = action?.argumentList.arguments.any(
      (a) => a is NamedArgument && a.name.lexeme == 'visibleTimeout',
    );
    if (action == null ||
        hasOwnTimeout! ||
        !_actionsThatWait.contains(action.methodName.name) ||
        action.realTarget?.toSource() != wait.realTarget?.toSource()) {
      return null;
    }
    return '${action.methodName.name}()';
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitBlock(Block node) {
    for (final statement in node.statements) {
      if (AvoidRedundantWaits.redundantBecauseOf(statement)
          case final action?) {
        rule.reportAtNode(statement, arguments: [action]);
      }
    }
  }
}

class AvoidRedundantWaitsFix extends ReplacementFix {
  AvoidRedundantWaitsFix({required super.context});

  @override
  String get id => 'removeRedundantWait';

  @override
  String get message => 'Remove the redundant wait';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) {
    if (reported is! Statement ||
        AvoidRedundantWaits.redundantBecauseOf(reported) == null) {
      return const [];
    }
    return [Replacement(statementDeletionRange(reported, content), '')];
  }
}
