import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/utils.dart';

/// Flags a `PatrolTesterConfig` passed to `patrolTest` without
/// `printLogs: true`. The default config of `patrolTest` prints the test
/// steps, but a new `PatrolTesterConfig` doesn't, so the steps disappear from
/// the logs.
class PatrolTesterConfigPrintLogs extends AnalysisRule {
  PatrolTesterConfigPrintLogs()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'patrol_tester_config_print_logs',
    'This config turns off the logs of test steps.',
    correctionMessage:
        'Add `printLogs: true`, which the default config of `patrolTest` has.',
    severity: DiagnosticSeverity.WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addInstanceCreationExpression(this, _Visitor(this));
  }

  static bool isConfigWithoutLogs(InstanceCreationExpression node) {
    final type = node.constructorName.type;
    if (type.element?.name != 'PatrolTesterConfig' ||
        type.element?.library?.uri.pathSegments.firstOrNull !=
            'patrol_finders' ||
        node.argumentList.arguments.any(
          (a) => a is NamedArgument && a.name.lexeme == 'printLogs',
        )) {
      return false;
    }
    // Only a config passed to `patrolTest(config: ...)`.
    final parent = node.parent;
    final invocation = parent?.parent?.parent;
    return parent is NamedArgument &&
        parent.name.lexeme == 'config' &&
        invocation is MethodInvocation &&
        isTopLevelFunction(
          invocation.methodName.element,
          'patrolTest',
          'patrol',
        );
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (PatrolTesterConfigPrintLogs.isConfigWithoutLogs(node)) {
      rule.reportAtNode(node);
    }
  }
}

class PatrolTesterConfigPrintLogsFix extends ReplacementFix {
  PatrolTesterConfigPrintLogsFix({required super.context});

  @override
  String get id => 'addPrintLogs';

  @override
  String get message => "Add 'printLogs: true'";

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) {
    if (reported is! InstanceCreationExpression ||
        !PatrolTesterConfigPrintLogs.isConfigWithoutLogs(reported)) {
      return const [];
    }
    final arguments = reported.argumentList;
    final insert = arguments.arguments.isEmpty
        ? 'printLogs: true'
        : 'printLogs: true, ';
    return [Replacement(SourceRange(arguments.leftParenthesis.end, 0), insert)];
  }
}
