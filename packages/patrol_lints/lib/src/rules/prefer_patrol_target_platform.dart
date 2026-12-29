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
import 'package:patrol_lints/src/test_declarations.dart';
import 'package:patrol_lints/src/utils.dart';

/// `PatrolTargetPlatform` values for the `dart:io` `Platform` getters.
const _ioPlatforms = {
  'isAndroid': 'android',
  'isIOS': 'iOS',
  'isMacOS': 'macOS',
};

/// `PatrolTargetPlatform` values for the `TargetPlatform` values of Flutter.
const _targetPlatforms = {'android': 'android', 'iOS': 'iOS', 'macOS': 'macOS'};

bool _isIoPlatformGetter(Element? element) =>
    element is GetterElement &&
    element.enclosingElement.name == 'Platform' &&
    element.library.uri.toString() == 'dart:io' &&
    element.name != null &&
    element.name!.startsWith('is');

bool _isFlutterTopLevel(Element? element, String name) =>
    element is GetterElement &&
    element.name == name &&
    element.enclosingElement is LibraryElement &&
    element.library.uri.pathSegments.firstOrNull == 'flutter';

bool _isFlutterConstant(Element? element, String name) =>
    (element is TopLevelVariableElement || element is GetterElement) &&
    element?.name == name &&
    element?.library?.uri.pathSegments.firstOrNull == 'flutter';

/// A platform check, the source that replaces it, if any, and its name for
/// the message.
class _Check {
  const _Check(this.node, this.name, this.replacement);

  final Expression node;
  final String name;
  final String? replacement;
}

/// Flags `Platform.isIOS`, `defaultTargetPlatform` or `kIsWeb` that decide
/// whether a Patrol test is registered: in `skip:` of a test, or in an `if`
/// around one. During build-time test discovery they describe the computer,
/// not the device, so the tests that the manifest lists don't match the
/// device. `patrolTargetPlatform` describes the device in both runs.
class PreferPatrolTargetPlatform extends AnalysisRule {
  PreferPatrolTargetPlatform()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'prefer_patrol_target_platform',
    '`{0}` describes the computer during build-time test discovery, not the '
        'device.',
    correctionMessage:
        'Use `patrolTargetPlatform`, which describes the device in both runs.',
    severity: DiagnosticSeverity.WARNING,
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
      ..addSimpleIdentifier(this, visitor)
      ..addCompilationUnit(this, visitor);
  }

  /// The platform check that [identifier] is part of, or null.
  static _Check? _checkAt(SimpleIdentifier identifier) {
    final element = identifier.element;
    final parent = identifier.parent;
    if (_isIoPlatformGetter(element)) {
      final Expression node = switch (parent) {
        PrefixedIdentifier(identifier: final id) when id == identifier =>
          parent,
        PropertyAccess(propertyName: final id) when id == identifier => parent,
        _ => identifier,
      };
      final value = _ioPlatforms[element!.name];
      return _Check(
        node,
        node.toSource(),
        value == null ? null : _comparison('==', value, node),
      );
    }
    if (_isFlutterTopLevel(element, 'defaultTargetPlatform')) {
      if (parent
          case BinaryExpression(
            :final operator,
            :final leftOperand,
            :final rightOperand,
          )
          when operator.type == TokenType.EQ_EQ ||
              operator.type == TokenType.BANG_EQ) {
        final other = leftOperand == identifier ? rightOperand : leftOperand;
        final value = switch (other) {
          PrefixedIdentifier(
            prefix: SimpleIdentifier(name: 'TargetPlatform'),
            :final identifier,
          ) =>
            _targetPlatforms[identifier.name],
          _ => null,
        };
        return _Check(
          parent,
          'defaultTargetPlatform',
          value == null ? null : _comparison(operator.lexeme, value, parent),
        );
      }
      return _Check(identifier, 'defaultTargetPlatform', null);
    }
    if (_isFlutterConstant(element, 'kIsWeb')) {
      return _Check(identifier, 'kIsWeb', _comparison('==', 'web', identifier));
    }
    return null;
  }

  static String _comparison(String operator, String value, Expression node) {
    final comparison =
        'patrolTargetPlatform $operator PatrolTargetPlatform.$value';
    final parent = node.parent;
    final needsParentheses =
        parent is PrefixExpression ||
        parent is PostfixExpression ||
        (parent is MethodInvocation && parent.target == node) ||
        (parent is PropertyAccess && parent.target == node) ||
        (parent is BinaryExpression &&
            parent.operator.type != TokenType.AMPERSAND_AMPERSAND &&
            parent.operator.type != TokenType.BAR_BAR &&
            parent.operator.type != TokenType.QUESTION_QUESTION);
    return needsParentheses ? '($comparison)' : comparison;
  }

  /// Whether [node] decides whether a Patrol test is registered.
  static bool _decidesRegistration(
    AstNode node,
    TestDeclarations declarations,
  ) {
    AstNode? child = node;
    for (var current = node.parent; current != null; current = current.parent) {
      if (current is NamedArgument && current.name.lexeme == 'skip') {
        final call = current.parent?.parent;
        return call is MethodInvocation && declarations.declaresTest(call);
      }
      if (current is IfStatement && current.expression == child) {
        final finder = _TestFinder(declarations);
        current.thenStatement.accept(finder);
        current.elseStatement?.accept(finder);
        return finder.found;
      }
      if (current is Statement || current is FunctionBody) {
        return false;
      }
      child = current;
    }
    return false;
  }

  static Replacement? replacementFor(AstNode reported) {
    final identifier = _identifierIn(reported);
    if (identifier == null) {
      return null;
    }
    final check = _checkAt(identifier);
    final replacement = check?.replacement;
    if (check == null || replacement == null || check.node != reported) {
      return null;
    }
    final getter = importedName(reported, 'patrolTargetPlatform', {'patrol'});
    final enumName = importedName(reported, 'PatrolTargetPlatform', {'patrol'});
    if (getter == null || enumName == null) {
      return null;
    }
    return Replacement(
      SourceRange(reported.offset, reported.length),
      replacement
          .replaceFirst('patrolTargetPlatform ', '$getter ')
          .replaceFirst('PatrolTargetPlatform.', '$enumName.'),
    );
  }

  static SimpleIdentifier? _identifierIn(AstNode node) => switch (node) {
    final SimpleIdentifier identifier => identifier,
    PrefixedIdentifier(:final identifier) => identifier,
    PropertyAccess(:final propertyName) => propertyName,
    BinaryExpression(:final leftOperand, :final rightOperand) =>
      _isFlutterTopLevel(_elementOf(leftOperand), 'defaultTargetPlatform')
          ? leftOperand as SimpleIdentifier
          : _isFlutterTopLevel(
              _elementOf(rightOperand),
              'defaultTargetPlatform',
            )
          ? rightOperand as SimpleIdentifier
          : null,
    _ => null,
  };

  static Element? _elementOf(Expression expression) =>
      expression is SimpleIdentifier ? expression.element : null;
}

class _TestFinder extends RecursiveAstVisitor<void> {
  _TestFinder(this.declarations);

  final TestDeclarations declarations;
  bool found = false;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (declarations.declaresTest(node)) {
      found = true;
      return;
    }
    super.visitMethodInvocation(node);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;
  var _declarations = TestDeclarations();

  @override
  void visitCompilationUnit(CompilationUnit node) {
    _declarations = TestDeclarations();
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final check = PreferPatrolTargetPlatform._checkAt(node);
    if (check != null &&
        PreferPatrolTargetPlatform._decidesRegistration(
          check.node,
          _declarations,
        )) {
      rule.reportAtNode(check.node, arguments: [check.name]);
    }
  }
}

class PreferPatrolTargetPlatformFix extends ReplacementFix {
  PreferPatrolTargetPlatformFix({required super.context});

  @override
  String get id => 'usePatrolTargetPlatform';

  @override
  String get message => 'Use patrolTargetPlatform';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) => [
    ?PreferPatrolTargetPlatform.replacementFor(reported),
  ];
}
