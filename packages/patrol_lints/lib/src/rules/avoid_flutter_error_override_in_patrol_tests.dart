import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';
import 'package:patrol_lints/src/test_declarations.dart';

/// Flags an assignment to `FlutterError.onError` in a Patrol test file (see
/// [isPatrolTestLibrary]). The test framework reports failures through
/// `FlutterError.onError`, so a test that replaces it can't fail, or hangs.
class AvoidFlutterErrorOverrideInPatrolTests extends AnalysisRule {
  AvoidFlutterErrorOverrideInPatrolTests()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'avoid_flutter_error_override_in_patrol_tests',
    "Don't replace `FlutterError.onError` in Patrol tests: the test can't "
        'report failures without it.',
    correctionMessage:
        'Move the code that sets `FlutterError.onError` (for example '
        'Crashlytics setup) out of the code the test runs.',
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
    registry.addAssignmentExpression(this, _Visitor(this));
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    final element = node.writeElement;
    if (element is SetterElement &&
        element.name == 'onError' &&
        element.enclosingElement.name == 'FlutterError' &&
        element.library.uri.pathSegments.firstOrNull == 'flutter') {
      rule.reportAtNode(node.leftHandSide);
    }
  }
}
