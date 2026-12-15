import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_actions.dart';
import 'package:patrol_lints/src/utils.dart';

/// Flags a `find.*` finder of `flutter_test` where a `$` is in scope and `$()`
/// finds the same widgets, as in `expect(find.text('a'), findsOneWidget)`.
class PreferPatrolFinders extends AnalysisRule {
  PreferPatrolFinders()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'prefer_patrol_finders',
    'Use the Patrol finder `{0}` instead of the flutter_test finder.',
    correctionMessage: 'Replace it with `{0}`.',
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
    if (!isFlutterTestFinderCall(node) || _isHandledElsewhere(node)) {
      return null;
    }
    if (patrolTesterInScope(node) == null) {
      return null;
    }
    final finder = patrolFinderFor(node);
    if (finder == null) {
      return null;
    }
    return Replacement(SourceRange(node.offset, node.length), finder);
  }

  /// Whether another rule reports [node], or the finder [node] is part of.
  static bool _isHandledElsewhere(MethodInvocation node) {
    final call = node.parent?.parent;
    if (node.parent is! ArgumentList && node.parent is! NamedArgument) {
      return false;
    }
    final enclosingCall = node.parent is NamedArgument
        ? node.parent?.parent?.parent
        : call;
    return switch (enclosingCall) {
      // `$(find.text('a'))`, reported by prefer_patrol_finder_shorthand.
      FunctionExpressionInvocation(:final function) => isPatrolTester(
        function.staticType,
      ),
      MethodInvocation(:final realTarget?, :final methodName) =>
        // `find.descendant(of: find.text('a'), ...)`, reported as a whole.
        (isFlutterTestFinderCall(enclosingCall) &&
                descendantParts(enclosingCall) != null) ||
            // `$(a).$(find.text('b'))`, reported by
            // prefer_patrol_finder_shorthand.
            (isPatrolFinder(realTarget.staticType) &&
                (methodName.name == r'$' || methodName.name == 'containing')) ||
            // `tester.tap(find.text('a'))`, reported by prefer_patrol_actions.
            PreferPatrolActions.replacementFor(enclosingCall) != null,
      _ => false,
    };
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final replacement = PreferPatrolFinders.replacementFor(node);
    if (replacement != null) {
      rule.reportAtNode(node, arguments: [replacement.replacement]);
    }
  }
}

class PreferPatrolFindersFix extends ReplacementFix {
  PreferPatrolFindersFix({required super.context});

  @override
  String get id => 'preferPatrolFinders';

  @override
  String get message => r'Replace with a $() finder';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) => [
    if (reported is MethodInvocation)
      ?PreferPatrolFinders.replacementFor(reported),
  ];
}
