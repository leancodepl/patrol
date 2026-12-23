import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/utils.dart';

/// Flags an argument of `$()` that `$()` can take in a shorter form:
/// `$(find.byKey(key))` is `$(key)`, `$(Key('name'))` is `$(#name)`,
/// `$(find.text('a'))` is `$('a')`, `$(find.byType(T))` is `$(T)`,
/// `$(find.descendant(of: a, matching: b))` is `$(a).$(b)` and `$($(a))` is
/// `$(a)`.
class PreferPatrolFinderShorthand extends AnalysisRule {
  PreferPatrolFinderShorthand()
    : super(name: code.lowerCaseName, description: _description);

  static const _description =
      r'Use the shortest form of a finder passed to `$()`.';

  static const code = LintCode(
    'prefer_patrol_finder_shorthand',
    '{0}',
    correctionMessage: '{1}',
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
      ..addFunctionExpressionInvocation(this, visitor)
      ..addMethodInvocation(this, visitor);
  }

  /// Returns the replacement for [argument], an argument of a Patrol finder
  /// call, or null when it is already as short as it gets.
  static Replacement? replacementFor(Expression argument) {
    final call = argument.parent?.parent;
    final isTesterCall = switch (call) {
      FunctionExpressionInvocation(:final function) => isPatrolTester(
        function.staticType,
      ),
      _ => false,
    };
    if (call is! InvocationExpression || !_isPatrolFinderCall(call)) {
      return null;
    }

    if (shorterMatching(argument) case final shorter?) {
      return Replacement(
        SourceRange(argument.offset, argument.length),
        shorter,
      );
    }
    if (!isTesterCall) {
      return null;
    }
    final tester = (call as FunctionExpressionInvocation).function.toSource();
    final callRange = SourceRange(call.offset, call.length);
    if (argument is MethodInvocation) {
      if (descendantParts(argument) != null) {
        return Replacement(
          callRange,
          patrolFinderFor(argument, tester: tester)!,
        );
      }
    }
    if (isPatrolFinder(argument.staticType)) {
      return Replacement(callRange, receiverSource(argument));
    }
    return null;
  }
}

/// Whether [call] is `$(x)` on a `PatrolTester`, or `.$(x)` or
/// `.containing(x)` on a `PatrolFinder`, with a single argument.
bool _isPatrolFinderCall(InvocationExpression call) {
  if (call.argumentList.arguments.length != 1 ||
      call.argumentList.arguments.single is NamedArgument) {
    return false;
  }
  return switch (call) {
    FunctionExpressionInvocation(:final function) => isPatrolTester(
      function.staticType,
    ),
    MethodInvocation(:final methodName, :final realTarget?) =>
      (methodName.name == r'$' || methodName.name == 'containing') &&
          isPatrolFinder(realTarget.staticType),
    _ => false,
  };
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  void _check(InvocationExpression node) {
    if (!_isPatrolFinderCall(node)) {
      return;
    }
    final argument = node.argumentList.arguments.single.argumentExpression;
    final replacement = PreferPatrolFinderShorthand.replacementFor(argument);
    if (replacement == null) {
      return;
    }
    final shorter = replacement.replacement;
    final isUnwrapped =
        replacement.range.offset == node.offset &&
        isPatrolFinder(argument.staticType);
    final (problem, correction) = isUnwrapped
        ? (
            '`${argument.toSource()}` is already a `PatrolFinder`, use it '
                r'without `$()`.',
            'Replace `${node.toSource()}` with `$shorter`.',
          )
        : (
            'Pass this to `\$()` in its shorter form: `$shorter`.',
            'Replace it with `$shorter`.',
          );
    rule.reportAtNode(argument, arguments: [problem, correction]);
  }

  @override
  void visitFunctionExpressionInvocation(FunctionExpressionInvocation node) =>
      _check(node);

  @override
  void visitMethodInvocation(MethodInvocation node) => _check(node);
}

class PreferPatrolFinderShorthandFix extends ReplacementFix {
  PreferPatrolFinderShorthandFix({required super.context});

  @override
  String get id => 'preferPatrolFinderShorthand';

  @override
  String get message => 'Use the shorter form';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) => [
    if (reported is Expression)
      ?PreferPatrolFinderShorthand.replacementFor(reported),
  ];
}
