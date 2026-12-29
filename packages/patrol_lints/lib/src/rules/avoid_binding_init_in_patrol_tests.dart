import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/test_declarations.dart';
import 'package:patrol_lints/src/utils.dart';

/// Flags `IntegrationTestWidgetsFlutterBinding.ensureInitialized()` and other
/// bindings initialized in a Patrol test file (see [isPatrolTestLibrary]).
/// `patrolTest` initializes `PatrolBinding`, and another binding breaks it.
class AvoidBindingInitInPatrolTests extends AnalysisRule {
  AvoidBindingInitInPatrolTests()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'avoid_binding_init_in_patrol_tests',
    "Don't initialize `{0}` in Patrol tests.",
    correctionMessage:
        'Remove this call: `patrolTest` initializes the Patrol binding.',
    severity: DiagnosticSeverity.WARNING,
  );

  static const _bindings = {
    'IntegrationTestWidgetsFlutterBinding': 'integration_test',
    'WidgetsFlutterBinding': 'flutter',
    'TestWidgetsFlutterBinding': 'flutter_test',
    'AutomatedTestWidgetsFlutterBinding': 'flutter_test',
    'LiveTestWidgetsFlutterBinding': 'flutter_test',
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

  /// Returns the name of the binding [node] initializes, or null.
  static String? bindingName(MethodInvocation node) {
    if (node.methodName.name != 'ensureInitialized') {
      return null;
    }
    final element = switch (node.target) {
      SimpleIdentifier(:final element) => element,
      // With an import prefix, like `m.WidgetsFlutterBinding`.
      PrefixedIdentifier(:final identifier) => identifier.element,
      _ => null,
    };
    if (element is! InterfaceElement) {
      return null;
    }
    final package = _bindings[element.name];
    final uri = element.library.uri;
    if (package == null ||
        uri.scheme != 'package' ||
        uri.pathSegments.first != package) {
      return null;
    }
    return element.name;
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (AvoidBindingInitInPatrolTests.bindingName(node) case final name?) {
      rule.reportAtNode(node, arguments: [name]);
    }
  }
}

class AvoidBindingInitInPatrolTestsFix extends ReplacementFix {
  AvoidBindingInitInPatrolTestsFix({required super.context});

  @override
  String get id => 'removeBindingInit';

  @override
  String get message => 'Remove the binding initialization';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) {
    final statement = reported.parent;
    if (statement is! ExpressionStatement) {
      return const [];
    }
    return [statementRemoval(statement, content)];
  }
}
