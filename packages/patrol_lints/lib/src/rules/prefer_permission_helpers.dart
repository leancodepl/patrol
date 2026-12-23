import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:patrol_lints/src/replacement_fix.dart';
import 'package:patrol_lints/src/utils.dart';

const _automators = {
  'PlatformAutomator',
  'MobileAutomator',
  'IOSAutomator',
  'AndroidAutomator',
};

const _selectors = {'Selector', 'IOSSelector', 'AndroidSelector'};

/// Permission dialog buttons on Android and iOS, lowercase, and the method of
/// `$.platform.mobile` that taps them.
///
/// 'Allow only while using the app' is left out: it is also an option on the
/// permission screen of Android Settings, where the methods don't find it.
const _buttons = {
  'allow': 'grantPermissionWhenInUse',
  'while using the app': 'grantPermissionWhenInUse',
  'allow while using app': 'grantPermissionWhenInUse',
  'only this time': 'grantPermissionOnlyThisTime',
  'allow once': 'grantPermissionOnlyThisTime',
  "don't allow": 'denyPermission',
  'deny': 'denyPermission',
};

/// Flags a tap on a permission dialog button by its text, like
/// `$.platform.mobile.tap(Selector(text: 'Allow'))`. The permission methods
/// of `$.platform.mobile` find the button on both platforms and in every
/// Android version.
class PreferPermissionHelpers extends AnalysisRule {
  PreferPermissionHelpers()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'prefer_permission_helpers',
    'Use `{0}()` to answer a permission dialog.',
    correctionMessage:
        r'Replace the tap with `$.platform.mobile.{0}()`, which finds the '
        'button on Android and iOS.',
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

  /// Returns the permission method that replaces the tap [node], or null.
  static String? permissionMethod(MethodInvocation node) {
    final target = node.realTarget;
    if (node.methodName.name != 'tap' ||
        target == null ||
        !_automators.any(
          (name) => isTypeOrSubtype(target.staticType, name, {'patrol'}),
        )) {
      return null;
    }
    String? text;
    for (final argument in node.argumentList.arguments) {
      switch (argument) {
        case NamedArgument(
          name: Token(lexeme: 'appId'),
          :final argumentExpression,
        ):
          if (argumentExpression case SimpleStringLiteral(
            value: 'com.apple.springboard',
          )) {
            continue;
          }
          return null;
        case NamedArgument():
          return null;
        case InstanceCreationExpression(
              :final constructorName,
              :final argumentList,
            )
            when _selectors.contains(constructorName.type.element?.name):
          final selectorArguments = argumentList.arguments;
          if (selectorArguments case [
            NamedArgument(
              name: Token(lexeme: 'text' || 'label'),
              argumentExpression: SimpleStringLiteral(:final value),
            ),
          ]) {
            text = value;
          } else {
            return null;
          }
        case _:
          return null;
      }
    }
    final normalized = text?.toLowerCase().replaceAll('’', "'").trim();
    return _buttons[normalized];
  }

  static Replacement? replacementFor(MethodInvocation node) {
    final method = permissionMethod(node);
    final target = node.realTarget;
    if (method == null || target == null) {
      return null;
    }
    final type = target.staticType;
    final String mobile;
    if (isTypeOrSubtype(type, 'MobileAutomator', {'patrol'})) {
      mobile = target.toSource();
    } else if (isTypeOrSubtype(type, 'PlatformAutomator', {'patrol'})) {
      mobile = '${target.toSource()}.mobile';
    } else if (target
        case PropertyAccess(
          :final realTarget,
          propertyName: SimpleIdentifier(name: 'ios' || 'android'),
        )
        when isTypeOrSubtype(realTarget.staticType, 'PlatformAutomator', {
          'patrol',
        })) {
      mobile = '${realTarget.toSource()}.mobile';
    } else if (target
        case PrefixedIdentifier(
          :final prefix,
          identifier: SimpleIdentifier(name: 'ios' || 'android'),
        )
        when isTypeOrSubtype(prefix.staticType, 'PlatformAutomator', {
          'patrol',
        })) {
      mobile = '${prefix.toSource()}.mobile';
    } else {
      return null;
    }
    return Replacement(
      SourceRange(node.offset, node.length),
      '$mobile.$method()',
    );
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (PreferPermissionHelpers.permissionMethod(node) case final method?) {
      rule.reportAtNode(node, arguments: [method]);
    }
  }
}

class PreferPermissionHelpersFix extends ReplacementFix {
  PreferPermissionHelpersFix({required super.context});

  @override
  String get id => 'usePermissionHelper';

  @override
  String get message => 'Replace with the permission method';

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) => [
    if (reported is MethodInvocation)
      ?PreferPermissionHelpers.replacementFor(reported),
  ];
}
