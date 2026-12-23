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

/// Flags `runApp()` in a Patrol test file (see [isPatrolTestLibrary]). A test
/// pumps the app with `$.pumpWidgetAndSettle()` instead.
class AvoidRunAppInPatrolTests extends AnalysisRule {
  AvoidRunAppInPatrolTests()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'avoid_run_app_in_patrol_tests',
    "Don't call `runApp()` in Patrol tests.",
    correctionMessage:
        r'Pass the same widget to `await $.pumpWidgetAndSettle()` instead.',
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

  static bool isRunApp(MethodInvocation node) =>
      isTopLevelFunction(node.methodName.element, 'runApp', 'flutter');

  static Replacement? replacementFor(MethodInvocation node) {
    final arguments = node.argumentList.arguments;
    if (!isRunApp(node) ||
        node.parent is! ExpressionStatement ||
        arguments.length != 1 ||
        !(node.thisOrAncestorOfType<FunctionBody>()?.isAsynchronous ?? false) ||
        patrolTesterInScope(node) == null) {
      return null;
    }
    return Replacement(
      SourceRange(node.offset, node.length),
      'await \$.pumpWidgetAndSettle(${arguments.single.toSource()})',
    );
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (AvoidRunAppInPatrolTests.isRunApp(node)) {
      rule.reportAtNode(node);
    }
  }
}

class AvoidRunAppInPatrolTestsFix extends ReplacementFix {
  AvoidRunAppInPatrolTestsFix({required super.context});

  @override
  String get id => 'replaceRunAppWithPumpWidgetAndSettle';

  @override
  String get message => r'Replace with $.pumpWidgetAndSettle()';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) => [
    if (reported is MethodInvocation)
      ?AvoidRunAppInPatrolTests.replacementFor(reported),
  ];
}
