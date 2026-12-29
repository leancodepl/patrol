import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/utils.dart';

const _patrolWidgetTestParameters = {
  'skip',
  'timeout',
  'semanticsEnabled',
  'variant',
  'tags',
};

/// The parts of a `testWidgets` that creates its own `PatrolTester`.
class _ManualTester {
  _ManualTester(this.callback, this.parameter, this.declaration, this.tester);

  final FunctionExpression callback;
  final FormalParameter parameter;
  final VariableDeclarationStatement declaration;
  final InstanceCreationExpression tester;
}

/// Flags a `testWidgets` that creates its own `PatrolTester`, like
/// `final $ = PatrolTester(tester: tester, config: config);`.
/// `patrolWidgetTest` does that for it.
class PreferPatrolWidgetTest extends AnalysisRule {
  PreferPatrolWidgetTest()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'prefer_patrol_widget_test',
    'Use `patrolWidgetTest`, which creates the `PatrolTester` for you.',
    correctionMessage:
        r'Replace `testWidgets` with `patrolWidgetTest` and use its `$`.',
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addMethodInvocation(this, _Visitor(this));
  }

  static _ManualTester? _find(MethodInvocation node) {
    if (!isTopLevelFunction(
      node.methodName.element,
      'testWidgets',
      'flutter_test',
    )) {
      return null;
    }
    final callback = node.argumentList.arguments
        .whereType<FunctionExpression>()
        .firstOrNull;
    final parameters = callback?.parameters?.parameters;
    final body = callback?.body;
    if (callback == null ||
        parameters == null ||
        parameters.length != 1 ||
        body is! BlockFunctionBody) {
      return null;
    }
    final parameterElement = parameters.single.declaredFragment?.element;
    for (final statement in body.block.statements) {
      if (statement case VariableDeclarationStatement(
        variables: VariableDeclarationList(
          variables: [
            VariableDeclaration(
              initializer: final InstanceCreationExpression creation,
            ),
          ],
        ),
      ) when isPatrolTester(creation.staticType)) {
        final testerArgument = creation.argumentList.arguments
            .whereType<NamedArgument>()
            .where((a) => a.name.lexeme == 'tester')
            .firstOrNull
            ?.argumentExpression;
        if (testerArgument is SimpleIdentifier &&
            testerArgument.element == parameterElement) {
          return _ManualTester(
            callback,
            parameters.single,
            statement,
            creation,
          );
        }
      }
    }
    return null;
  }

  static List<Replacement> replacementsFor(
    MethodInvocation node,
    String content,
  ) {
    final found = _find(node);
    if (found == null ||
        found.tester.constructorName.type.element?.name != 'PatrolTester' ||
        node.argumentList.arguments.any(
          (a) =>
              a is NamedArgument &&
              !_patrolWidgetTestParameters.contains(a.name.lexeme),
        )) {
      return const [];
    }
    String? config;
    for (final argument in found.tester.argumentList.arguments) {
      switch (argument) {
        case NamedArgument(name: Token(lexeme: 'tester')):
          break;
        case NamedArgument(
          name: Token(lexeme: 'config'),
          :final argumentExpression,
        ):
          // The config moves out of the callback, so it can't use what the
          // callback declares.
          if (_usesLocalsOf(argumentExpression, found.callback)) {
            return const [];
          }
          config = argumentExpression.toSource();
        case _:
          return const [];
      }
    }
    final parameterElement = found.parameter.declaredFragment?.element;
    final variableElement =
        found.declaration.variables.variables.single.declaredFragment?.element;
    if (parameterElement == null || variableElement == null) {
      return const [];
    }
    final body = found.callback.body;
    final (parameterReferences, _) = referencesTo(body, parameterElement);
    final (variableReferences, usesDollar) = referencesTo(
      body,
      variableElement,
    );
    final variableName = variableElement.name;
    if (usesDollar && variableName != r'$') {
      return const [];
    }
    final declarationRange = statementDeletionRange(found.declaration, content);
    final callee = calleeReplacement(node, 'patrolWidgetTest', {
      'patrol_finders',
    });
    if (callee == null) {
      return const [];
    }
    return [
      callee,
      Replacement(
        SourceRange(found.parameter.offset, found.parameter.length),
        r'$',
      ),
      Replacement(declarationRange, ''),
      for (final reference in parameterReferences)
        if (!declarationRange.contains(reference.offset))
          Replacement(
            SourceRange(reference.offset, reference.length),
            r'$.tester',
          ),
      if (variableName != r'$')
        for (final reference in variableReferences)
          Replacement(SourceRange(reference.offset, reference.length), r'$'),
      if (config != null)
        Replacement(
          SourceRange(node.argumentList.arguments.last.end, 0),
          ', config: $config',
        ),
    ];
  }
}

/// Whether [expression] refers to a local variable, parameter or function
/// declared in [scope].
bool _usesLocalsOf(Expression expression, AstNode scope) {
  final finder = _LocalReferenceFinder(scope);
  expression.accept(finder);
  return finder.found;
}

class _LocalReferenceFinder extends RecursiveAstVisitor<void> {
  _LocalReferenceFinder(this.scope);

  final AstNode scope;
  bool found = false;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final element = node.element;
    final offset = element?.firstFragment.nameOffset;
    if (element is LocalElement &&
        offset != null &&
        offset >= scope.offset &&
        offset < scope.end) {
      found = true;
    }
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (PreferPatrolWidgetTest._find(node) != null) {
      rule.reportAtNode(node.methodName);
    }
  }
}

class PreferPatrolWidgetTestFix extends ReplacementFix {
  PreferPatrolWidgetTestFix({required super.context});

  @override
  String get id => 'usePatrolWidgetTest';

  @override
  String get message => 'Replace with patrolWidgetTest';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) {
    final invocation = reported.parent;
    return invocation is MethodInvocation
        ? PreferPatrolWidgetTest.replacementsFor(invocation, content)
        : const [];
  }
}
