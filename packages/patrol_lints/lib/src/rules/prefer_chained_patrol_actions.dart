import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/utils.dart';

/// The actions that `ActionCombiner` in patrol_finders adds to
/// `Future<PatrolFinder>`, with the named parameters they take. They are the
/// same as those of the `PatrolFinder` actions.
const _combinedActions = {
  'tap': {
    'settlePolicy',
    'visibleTimeout',
    'settleTimeout',
    'alignment',
    'description',
  },
  'enterText': {
    'settlePolicy',
    'visibleTimeout',
    'settleTimeout',
    'alignment',
    'hideKeyboard',
    'description',
  },
};

bool _isFuturePatrolFinder(DartType? type) =>
    type is InterfaceType &&
    type.isDartAsyncFuture &&
    isPatrolFinder(type.typeArguments.firstOrNull);

/// Whether [call] is `tap()` or `enterText()` with arguments that the
/// `Future<PatrolFinder>` versions take too.
bool _isCombinableAction(MethodInvocation call) {
  final parameters = _combinedActions[call.methodName.name];
  return parameters != null &&
      call.argumentList.arguments.every(
        (a) => a is! NamedArgument || parameters.contains(a.name.lexeme),
      );
}

/// Returns `finder.method(...)` of `await finder.method(...);`, or null.
MethodInvocation? _awaitedCall(Statement statement) {
  if (statement case ExpressionStatement(
    expression: AwaitExpression(expression: final MethodInvocation call),
  )) {
    return call;
  }
  return null;
}

/// Flags a `tap()` or `enterText()` that waits for a `Future<PatrolFinder>`
/// by hand: `await (await $(#save).scrollTo()).tap();`, and `scrollTo()`
/// followed by `tap()` or `enterText()` on the same finder in the next
/// statement. Both are `await $(#save).scrollTo().tap();`: patrol_finders
/// adds `tap()` and `enterText()` to `Future<PatrolFinder>`.
class PreferChainedPatrolActions extends AnalysisRule {
  PreferChainedPatrolActions()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'prefer_chained_patrol_actions',
    'Chain these Patrol actions: `{0}`.',
    correctionMessage:
        'Replace it with `{0}`. `tap()` and `enterText()` on a '
        '`Future<PatrolFinder>` wait for it first.',
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final visitor = _Visitor(this);
    registry
      ..addMethodInvocation(this, visitor)
      ..addBlock(this, visitor);
  }

  /// For `(await future).tap()`, the replacement of `(await future)` with
  /// `future`.
  static Replacement? awaitedTargetReplacement(MethodInvocation node) {
    if (!_isCombinableAction(node)) {
      return null;
    }
    if (node.target case ParenthesizedExpression(
      expression: AwaitExpression(expression: final future),
    ) when _isFuturePatrolFinder(future.staticType)) {
      final target = node.target!;
      return Replacement(
        SourceRange(target.offset, target.length),
        receiverSource(future),
      );
    }
    return null;
  }

  /// For `await finder.scrollTo();` as [statement], followed by
  /// `await finder.tap();`, returns both calls.
  static (MethodInvocation scroll, MethodInvocation action)? consecutive(
    Statement statement,
  ) {
    final scroll = _awaitedCall(statement);
    final block = statement.parent;
    if (scroll == null ||
        block is! Block ||
        scroll.methodName.name != 'scrollTo' ||
        !isPatrolFinder(scroll.realTarget?.staticType)) {
      return null;
    }
    final index = block.statements.indexOf(statement);
    if (index + 1 >= block.statements.length) {
      return null;
    }
    final action = _awaitedCall(block.statements[index + 1]);
    if (action == null ||
        action.target == null ||
        !_isCombinableAction(action) ||
        action.target!.toSource() != scroll.realTarget?.toSource()) {
      return null;
    }
    return (scroll, action);
  }

  /// The replacements that remove [statement], a `scrollTo()`, and chain the
  /// next action on it.
  static List<Replacement> consecutiveReplacements(
    Statement statement,
    String content,
  ) {
    final calls = consecutive(statement);
    if (calls == null) {
      return const [];
    }
    final (scroll, action) = calls;
    final target = action.target!;
    return [
      Replacement(statementDeletionRange(statement, content), ''),
      Replacement(SourceRange(target.offset, target.length), scroll.toSource()),
    ];
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final replacement = PreferChainedPatrolActions.awaitedTargetReplacement(
      node,
    );
    if (replacement != null) {
      rule.reportAtNode(
        node,
        arguments: [
          '${replacement.replacement}.${node.methodName.name}${node.argumentList.toSource()}',
        ],
      );
    }
  }

  @override
  void visitBlock(Block node) {
    for (final statement in node.statements) {
      if (PreferChainedPatrolActions.consecutive(statement) case (
        final scroll,
        final action,
      )) {
        rule.reportAtNode(
          statement,
          arguments: [
            '${scroll.toSource()}.${action.methodName.name}${action.argumentList.toSource()}',
          ],
        );
      }
    }
  }
}

class PreferChainedPatrolActionsFix extends ReplacementFix {
  PreferChainedPatrolActionsFix({required super.context});

  @override
  String get id => 'chainPatrolActions';

  @override
  String get message => 'Chain the actions';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) =>
      switch (reported) {
        final MethodInvocation node => [
          ?PreferChainedPatrolActions.awaitedTargetReplacement(node),
        ],
        final Statement statement =>
          PreferChainedPatrolActions.consecutiveReplacements(
            statement,
            content,
          ),
        _ => const [],
      };
}
