import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/test_declarations.dart';
import 'package:patrol_lints/src/utils.dart';

const _replacements = {'setUp': 'patrolSetUp', 'tearDown': 'patrolTearDown'};

/// Flags `setUp` and `tearDown` in a Patrol test file (see
/// [isPatrolTestLibrary]). They run for every test of the app bundle, also the
/// tests the native runner didn't ask for, while `patrolSetUp` and `patrolTearDown` run only for the
/// test that runs.
class PreferPatrolSetUp extends AnalysisRule {
  PreferPatrolSetUp()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'prefer_patrol_set_up',
    'Use `{0}` instead of `{1}` in Patrol tests: `{1}` runs for every test in '
        'the app, also those that are not run.',
    correctionMessage: 'Replace `{1}` with `{0}`.',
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

  /// Returns the Patrol replacement of the `setUp` or `tearDown` that [name]
  /// calls, or null.
  static String? replacementName(SimpleIdentifier name) {
    final replacement = _replacements[name.name];
    final element = name.element;
    if (replacement == null ||
        !{
          'flutter_test',
          'test_api',
          'test_core',
        }.any((package) => isTopLevelFunction(element, name.name, package))) {
      return null;
    }
    return replacement;
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final replacement = PreferPatrolSetUp.replacementName(node.methodName);
    if (replacement != null) {
      rule.reportAtNode(
        node.methodName,
        arguments: [replacement, node.methodName.name],
      );
    }
  }
}

class PreferPatrolSetUpFix extends ReplacementFix {
  PreferPatrolSetUpFix({required super.context});

  @override
  String get id => 'usePatrolSetUp';

  @override
  String get message => 'Replace with the Patrol variant';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) {
    final invocation = reported.parent;
    if (reported is! SimpleIdentifier || invocation is! MethodInvocation) {
      return const [];
    }
    final replacement = PreferPatrolSetUp.replacementName(reported);
    return [
      if (replacement != null)
        ?calleeReplacement(invocation, replacement, {'patrol'}),
    ];
  }
}
