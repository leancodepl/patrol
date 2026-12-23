import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/utils.dart';

bool _isPatrolClass(InstanceCreationExpression node, String name) {
  final element = node.constructorName.type.element;
  return element?.name == name &&
      node.constructorName.name == null &&
      element?.library?.uri.pathSegments.firstOrNull == 'patrol';
}

/// The only named argument of [node], or null.
NamedArgument? _singleNamedArgument(InstanceCreationExpression node) {
  return switch (node.argumentList.arguments) {
    [final NamedArgument argument] => argument,
    _ => null,
  };
}

/// Whether a `Selector` can take the place of [node], a `MobileSelector`.
///
/// Neither class is a subtype of the other, so the place must take any
/// `CompoundSelector`. Where its type is unknown or inferred from [node], like
/// in `final a = MobileSelector(...)`, other code can depend on that type.
bool _acceptsSelector(Expression node) {
  AstNode child = node;
  var parent = node.parent;
  while (parent is ParenthesizedExpression ||
      parent is ConditionalExpression ||
      parent is NamedArgument) {
    child = parent!;
    parent = child.parent;
  }
  final type = switch (parent) {
    ArgumentList() => (child as Argument).correspondingParameter?.type,
    VariableDeclaration(
      parent: VariableDeclarationList(type: final declared?),
    ) =>
      declared.type,
    AssignmentExpression(:final writeType) => writeType,
    ReturnStatement() || ExpressionFunctionBody() => _returnType(parent!),
    _ => null,
  };
  return type is DynamicType ||
      type is InterfaceType &&
          (type.isDartCoreObject ||
              isTypeOrSubtype(type, 'CompoundSelector', {'patrol'}) &&
                  type.element.name == 'CompoundSelector');
}

/// The declared type of the values returned from the function around [node].
DartType? _returnType(AstNode node) {
  final body = node.thisOrAncestorOfType<FunctionBody>();
  final declared = switch (body?.parent) {
    MethodDeclaration(:final returnType) => returnType?.type,
    FunctionExpression(parent: FunctionDeclaration(:final returnType)) =>
      returnType?.type,
    _ => null,
  };
  return switch (declared) {
    InterfaceType(isDartAsyncFuture: true, :final typeArguments) =>
      typeArguments.single,
    _ => declared,
  };
}

/// Flags `MobileSelector(android: AndroidSelector(text: x), ios:
/// IOSSelector(label: x))` with the same `x`, or with `IOSSelector(text: x)`.
/// `Selector(text: x)` finds it on both platforms. On iOS, `text` matches the
/// label, title, value or placeholder value, so it can find a bit more than
/// `label`.
class PreferCrossPlatformSelector extends AnalysisRule {
  PreferCrossPlatformSelector()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'prefer_cross_platform_selector',
    'Use `{0}`, which finds the same text on Android and iOS.',
    correctionMessage:
        'Replace it with `{0}`. On iOS, `text` matches the label, title, '
        'value or placeholder value.',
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

  static Replacement? replacementFor(InstanceCreationExpression node) {
    if (!_isPatrolClass(node, 'MobileSelector')) {
      return null;
    }
    Expression? android;
    Expression? ios;
    for (final argument in node.argumentList.arguments) {
      switch (argument) {
        case NamedArgument(:final name, :final argumentExpression)
            when name.lexeme == 'android':
          android = argumentExpression;
        case NamedArgument(:final name, :final argumentExpression)
            when name.lexeme == 'ios':
          ios = argumentExpression;
        default:
          return null;
      }
    }
    if (android is! InstanceCreationExpression ||
        ios is! InstanceCreationExpression ||
        !_isPatrolClass(android, 'AndroidSelector') ||
        !_isPatrolClass(ios, 'IOSSelector')) {
      return null;
    }
    final androidText = _singleNamedArgument(android);
    final iosText = _singleNamedArgument(ios);
    if (androidText == null ||
        iosText == null ||
        androidText.name.lexeme != 'text' ||
        (iosText.name.lexeme != 'text' && iosText.name.lexeme != 'label') ||
        androidText.argumentExpression.toSource() !=
            iosText.argumentExpression.toSource()) {
      return null;
    }
    final selector = importedName(node, 'Selector', {'patrol'});
    if (selector == null) {
      return null;
    }
    return Replacement(
      SourceRange(node.offset, node.length),
      '$selector(text: ${androidText.argumentExpression.toSource()})',
    );
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final replacement = PreferCrossPlatformSelector.replacementFor(node);
    if (replacement != null) {
      rule.reportAtNode(node, arguments: [replacement.replacement]);
    }
  }
}

class PreferCrossPlatformSelectorFix extends ReplacementFix {
  PreferCrossPlatformSelectorFix({required super.context});

  @override
  String get id => 'useSelector';

  @override
  String get message => 'Replace with Selector';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) => [
    if (reported is InstanceCreationExpression && _acceptsSelector(reported))
      ?PreferCrossPlatformSelector.replacementFor(reported),
  ];
}
