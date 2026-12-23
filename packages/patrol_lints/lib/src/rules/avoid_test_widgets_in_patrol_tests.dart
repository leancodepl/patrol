import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/test_declarations.dart';
import 'package:patrol_lints/src/utils.dart';

/// Flags `testWidgets` in a Patrol test file (see [isPatrolTestLibrary]). A
/// plain
/// `testWidgets` among Patrol tests runs without the Patrol binding, and the
/// native test runner can hang on it.
class AvoidTestWidgetsInPatrolTests extends AnalysisRule {
  AvoidTestWidgetsInPatrolTests()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'avoid_test_widgets_in_patrol_tests',
    'Use `patrolTest` instead of `testWidgets` in Patrol tests.',
    correctionMessage:
        r'Replace `testWidgets` with `patrolTest`, and use `$.tester` where '
        'the test used its WidgetTester.',
    severity: DiagnosticSeverity.WARNING,
  );

  static const _patrolTestParameters = {
    'skip',
    'timeout',
    'semanticsEnabled',
    'variant',
    'tags',
  };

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

  static bool isTestWidgets(MethodInvocation node) => isTopLevelFunction(
    node.methodName.element,
    'testWidgets',
    'flutter_test',
  );

  /// Rewrites `testWidgets('name', (tester) async { tester.x; })` into
  /// `patrolTest('name', ($) async { $.tester.x; })`.
  static List<Replacement> replacementsFor(MethodInvocation node) {
    if (!isTestWidgets(node)) {
      return const [];
    }
    FunctionExpression? callback;
    for (final argument in node.argumentList.arguments) {
      switch (argument) {
        case NamedArgument(:final name)
            when !_patrolTestParameters.contains(name.lexeme):
          return const [];
        case FunctionExpression():
          callback = argument;
        case _:
      }
    }
    final parameters = callback?.parameters?.parameters;
    if (callback == null || parameters == null || parameters.length != 1) {
      return const [];
    }
    final parameter = parameters.single;
    final parameterElement = parameter.declaredFragment?.element;
    if (parameterElement == null) {
      return const [];
    }
    final (references, usesDollar) = referencesTo(
      callback.body,
      parameterElement,
    );
    final callee = calleeReplacement(node, 'patrolTest', {'patrol'});
    if (usesDollar || callee == null) {
      return const [];
    }
    return [
      callee,
      Replacement(SourceRange(parameter.offset, parameter.length), r'$'),
      for (final reference in references)
        Replacement(
          SourceRange(reference.offset, reference.length),
          r'$.tester',
        ),
    ];
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (AvoidTestWidgetsInPatrolTests.isTestWidgets(node)) {
      rule.reportAtNode(node.methodName);
    }
  }
}

class AvoidTestWidgetsInPatrolTestsFix extends ReplacementFix {
  AvoidTestWidgetsInPatrolTestsFix({required super.context});

  @override
  String get id => 'replaceTestWidgetsWithPatrolTest';

  @override
  String get message => 'Replace with patrolTest';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) {
    final invocation = reported.parent;
    return invocation is MethodInvocation
        ? AvoidTestWidgetsInPatrolTests.replacementsFor(invocation)
        : const [];
  }
}
