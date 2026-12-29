import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:patrol_lints/src/utils.dart';

/// Flags `Future.delayed()` and `sleep()` where a `$` is in scope. A fixed
/// delay is too short on a slow device and wastes time on a fast one.
class AvoidHardcodedDelays extends AnalysisRule {
  AvoidHardcodedDelays()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'avoid_hardcoded_delays',
    "Don't wait for a fixed time in Patrol tests.",
    correctionMessage:
        'Wait for what the test needs instead, for example with '
        r'`$(...).waitUntilVisible()`. Patrol actions already wait for their '
        'widget.',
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
      ..addInstanceCreationExpression(this, visitor)
      ..addMethodInvocation(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final constructor = node.constructorName;
    final type = constructor.type.element;
    if (constructor.name?.name == 'delayed' &&
        type?.name == 'Future' &&
        (type?.library?.isDartAsync ?? false) &&
        patrolTesterInScope(node) != null) {
      rule.reportAtNode(node);
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final element = node.methodName.element;
    final uri = element?.library?.uri;
    if (node.target == null &&
        node.methodName.name == 'sleep' &&
        uri != null &&
        uri.toString() == 'dart:io' &&
        patrolTesterInScope(node) != null) {
      rule.reportAtNode(node);
    }
  }
}
