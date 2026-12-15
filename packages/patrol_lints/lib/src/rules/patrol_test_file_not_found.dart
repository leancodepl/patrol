import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:path/path.dart' as p;
import 'package:patrol_lints/src/utils.dart';

/// Flags a file in the Patrol test directory whose `main()` declares Patrol
/// tests, but whose name doesn't end with the test file suffix, so
/// `patrol test` and `patrol build` skip it.
class PatrolTestFileNotFound extends AnalysisRule {
  PatrolTestFileNotFound()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'patrol_test_file_not_found',
    "`patrol test` doesn't run the tests in this file: its name doesn't end "
        "with '{0}'.",
    correctionMessage: "Rename the file so that it ends with '{0}'.",
    severity: DiagnosticSeverity.WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final root = context.package?.root;
    if (root == null) {
      return;
    }
    registry.addFunctionDeclaration(
      this,
      _Visitor(this, context, PatrolConfig.read(root), root.path),
    );
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule, this.context, this.config, this.root);

  final AnalysisRule rule;
  final RuleContext context;
  final PatrolConfig config;
  final String root;

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final path = context.currentUnit?.file.path;
    if (node.parent is! CompilationUnit ||
        node.name.lexeme != 'main' ||
        path == null ||
        !p.isWithin(p.join(root, config.testDirectory), path) ||
        path.endsWith(config.testFileSuffix)) {
      return;
    }
    final finder = _PatrolTestFinder();
    node.functionExpression.body.accept(finder);
    if (finder.found) {
      rule.reportAtOffset(
        node.name.offset,
        node.name.length,
        arguments: [config.testFileSuffix],
      );
    }
  }
}

class _PatrolTestFinder extends RecursiveAstVisitor<void> {
  bool found = false;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final element = node.methodName.element;
    if (node.methodName.name == 'patrolTest' &&
        element?.library?.uri.pathSegments.firstOrNull == 'patrol') {
      found = true;
    }
    super.visitMethodInvocation(node);
  }
}
