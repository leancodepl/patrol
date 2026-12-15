import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:patrol_lints/src/utils.dart';

bool _isPatrolTest(MethodInvocation node) =>
    isTopLevelFunction(node.methodName.element, 'patrolTest', 'patrol');

bool _isGroup(MethodInvocation node) =>
    isTopLevelFunction(node.methodName.element, 'group', 'flutter_test') ||
    isTopLevelFunction(node.methodName.element, 'group', 'test_api') ||
    isTopLevelFunction(node.methodName.element, 'group', 'test_core');

StringLiteral? _nameLiteral(MethodInvocation node) =>
    switch (node.argumentList.arguments.firstOrNull) {
      final StringLiteral literal => literal,
      _ => null,
    };

/// Flags a `/` in the name of a `patrolTest` or of a `group` in a Patrol test.
/// The name becomes a file name on the device, so Patrol refuses to run it.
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
    if (!importsPatrol(context.libraryElement)) {
      return;
    }
    registry.addMethodInvocation(this, _SlashVisitor(this));
  }
}

class _SlashVisitor extends SimpleAstVisitor<void> {
  _SlashVisitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (!_isPatrolTest(node) && !_isGroup(node)) {
      return;
    }
    final literal = _nameLiteral(node);
    final text = switch (literal) {
      StringInterpolation(:final elements) =>
        elements.whereType<InterpolationString>().map((e) => e.value).join(),
      _ => literal?.stringValue,
    };
    if (literal != null && text != null && text.contains('/')) {
      rule.reportAtNode(literal);
    }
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
    if (!importsPatrol(context.libraryElement)) {
      return;
    }
    registry.addBlock(this, _UniqueVisitor(this));
  }
}

class _UniqueVisitor extends SimpleAstVisitor<void> {
  _UniqueVisitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitBlock(Block node) {
    final seenTests = <String>{};
    final seenGroups = <String>{};
    for (final statement in node.statements) {
      if (statement case ExpressionStatement(
        expression: final MethodInvocation invocation,
      )) {
        final (seen, kind) = _isPatrolTest(invocation)
            ? (seenTests, 'test')
            : _isGroup(invocation)
            ? (seenGroups, 'group')
            : (null, '');
        if (seen == null) {
          continue;
        }
        final hasVariant = invocation.argumentList.arguments.any(
          (a) => a is NamedArgument && a.name.lexeme == 'variant',
        );
        final literal = _nameLiteral(invocation);
        final name = literal?.stringValue;
        if (hasVariant || literal == null || name == null) {
          continue;
        }
        if (!seen.add(name)) {
          rule.reportAtNode(literal, arguments: [kind]);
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
    registry.addMethodInvocation(
      this,
      _LengthVisitor(this, context, PatrolConfig.read(root), root.path),
    );
  }
}

class _LengthVisitor extends SimpleAstVisitor<void> {
  _LengthVisitor(this.rule, this.context, this.config, this.root);

  final AnalysisRule rule;
  final RuleContext context;
  final PatrolConfig config;
  final String root;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final path = context.currentUnit?.file.path;
    final literal = _nameLiteral(node);
    if (path == null || literal == null || !_isPatrolTest(node)) {
      return;
    }
    final fileGroup = bundleGroupName(path, root, config);
    if (fileGroup == null) {
      return;
    }
    final names = <String>[];
    for (AstNode? current = node; current != null; current = current.parent) {
      if (current is! MethodInvocation ||
          (current != node && !_isGroup(current))) {
        continue;
      }
      final name = _nameLiteral(current)?.stringValue;
      if (name == null) {
        // A name computed at runtime, so the length is unknown.
        return;
      }
      names.insert(0, name);
    }
    final length = [fileGroup, ...names].join(' ').length;
    if (length > _maxTestNameLength) {
      rule.reportAtNode(literal, arguments: [length]);
    }
  }
}
