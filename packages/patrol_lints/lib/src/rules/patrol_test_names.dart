import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:patrol_lints/src/test_declarations.dart';
import 'package:patrol_lints/src/utils.dart';

/// Whether [unit] declares Patrol tests: it imports `package:patrol`, or calls
/// `patrolTest` or a helper that wraps it.
bool _declaresPatrolTests(
  CompilationUnit unit,
  RuleContext context,
  TestDeclarations declarations,
) {
  if (importsPatrol(context.libraryElement)) {
    return true;
  }
  final finder = _TestCallFinder(declarations);
  unit.accept(finder);
  return finder.found;
}

class _TestCallFinder extends RecursiveAstVisitor<void> {
  _TestCallFinder(this.declarations);

  final TestDeclarations declarations;
  bool found = false;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (found) {
      return;
    }
    if (declarations.declaresTest(node)) {
      found = true;
      return;
    }
    super.visitMethodInvocation(node);
  }
}

/// Runs [onUnit] for a file that declares Patrol tests.
class _UnitVisitor extends SimpleAstVisitor<void> {
  _UnitVisitor(this.context, this.onUnit);

  final RuleContext context;
  final void Function(CompilationUnit unit, TestDeclarations declarations)
  onUnit;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final declarations = TestDeclarations();
    if (_declaresPatrolTests(node, context, declarations)) {
      onUnit(node, declarations);
    }
  }
}

class _CallVisitor extends RecursiveAstVisitor<void> {
  _CallVisitor(this.onCall);

  final void Function(MethodInvocation node) onCall;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    onCall(node);
    super.visitMethodInvocation(node);
  }
}

class _BlockVisitor extends RecursiveAstVisitor<void> {
  _BlockVisitor(this.onBlock);

  final void Function(Block node) onBlock;

  @override
  void visitBlock(Block node) {
    onBlock(node);
    super.visitBlock(node);
  }
}

/// Flags a `/` in the name of a `patrolTest` or of a `group` in a Patrol test,
/// also when a helper that wraps them adds it. The name becomes a file name on
/// the device, so Patrol refuses to run it.
class AvoidSlashInPatrolTestNames extends AnalysisRule {
  AvoidSlashInPatrolTestNames()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'avoid_slash_in_patrol_test_names',
    "Names of Patrol tests and their groups can't contain '/'.",
    correctionMessage: "Remove '/' from the name.",
    severity: DiagnosticSeverity.WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addCompilationUnit(
      this,
      _UnitVisitor(context, (unit, declarations) {
        unit.accept(
          _CallVisitor((node) {
            for (final name in declarations.declaredBy(node)) {
              if (name.knownText.contains('/')) {
                reportAtNode(name.node);
              }
            }
          }),
        );
      }),
    );
  }
}

/// Flags a `patrolTest` or a `group` with the same name as an earlier test
/// or group in the same group. Patrol tells tests apart by their full names.
class UniquePatrolTestNames extends AnalysisRule {
  UniquePatrolTestNames()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'unique_patrol_test_names',
    'Another {0} in this group has the same name.',
    correctionMessage: 'Give each {0} in a group a different name.',
    severity: DiagnosticSeverity.WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addCompilationUnit(
      this,
      _UnitVisitor(context, (unit, declarations) {
        unit.accept(_BlockVisitor((block) => _check(block, declarations)));
      }),
    );
  }

  void _check(Block node, TestDeclarations declarations) {
    final seen = {for (final kind in DeclarationKind.values) kind: <String>{}};
    for (final statement in node.statements) {
      if (statement case ExpressionStatement(
        expression: final MethodInvocation invocation,
      )) {
        final hasVariant = invocation.argumentList.arguments.any(
          (a) => a is NamedArgument && a.name.lexeme == 'variant',
        );
        if (hasVariant) {
          continue;
        }
        for (final name in declarations.declaredBy(invocation)) {
          final value = name.value;
          if (value != null && !seen[name.kind]!.add(value)) {
            reportAtNode(name.node, arguments: [name.kind.name]);
          }
        }
      }
    }
  }
}

/// Patrol cuts full test names to this many characters.
const _maxTestNameLength = 190;

/// Flags a `patrolTest` whose full name, made of the name of its file, its
/// groups and its own name, is longer than Patrol keeps. Patrol cuts it, so
/// two tests can end up with the same name.
class PatrolTestNameTooLong extends AnalysisRule {
  PatrolTestNameTooLong()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'patrol_test_name_too_long',
    'The full name of this test has {0} characters, and Patrol cuts it to '
        '$_maxTestNameLength.',
    correctionMessage:
        'Shorten the name of the test or of its groups. The full name also '
        'has the path of the file in the test directory.',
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
    final config = PatrolConfig.read(root);
    registry.addCompilationUnit(
      this,
      _UnitVisitor(context, (unit, declarations) {
        final path = context.currentUnit?.file.path;
        final fileGroup = path == null
            ? null
            : bundleGroupName(path, root.path, config);
        if (fileGroup == null) {
          return;
        }
        unit.accept(
          _CallVisitor((node) => _check(node, fileGroup, declarations)),
        );
      }),
    );
  }

  void _check(
    MethodInvocation node,
    String fileGroup,
    TestDeclarations declarations,
  ) {
    for (final name in declarations.declaredBy(node)) {
      final value = name.value;
      if (name.kind != DeclarationKind.test || value == null) {
        continue;
      }
      final names = [value];
      for (
        var current = node.parent;
        current != null;
        current = current.parent
      ) {
        if (current is! MethodInvocation ||
            !declarations.declaresGroupOnly(current)) {
          continue;
        }
        final groupName = declarations.declaredBy(current).firstOrNull?.value;
        if (groupName == null) {
          // A name computed at runtime, so the length is unknown.
          return;
        }
        names.insert(0, groupName);
      }
      final length = [fileGroup, ...names].join(' ').length;
      if (length > _maxTestNameLength) {
        reportAtNode(name.node, arguments: [length]);
      }
    }
  }
}
