import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

/// Flags a `Key` field of a class with the same value as an earlier `Key`
/// field of that class, like a second `Key('login')` in a class of test
/// keys. A finder for either key finds both widgets.
class UniqueTestKeys extends AnalysisRule {
  UniqueTestKeys()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'unique_test_keys',
    '`{0}` has the same value as `{1}`: a finder for one of them finds the '
        'widgets of both.',
    correctionMessage: 'Give each key a different value.',
    severity: DiagnosticSeverity.WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addClassDeclaration(this, _Visitor(this));
  }

  /// Returns the value of a `Key('value')` or `ValueKey('value')` from
  /// Flutter, or null.
  static String? keyValue(Expression? expression) {
    if (expression is! InstanceCreationExpression ||
        expression.constructorName.name != null) {
      return null;
    }
    final element = expression.constructorName.type.element;
    if (!{'Key', 'ValueKey'}.contains(element?.name) ||
        element?.library?.uri.pathSegments.firstOrNull != 'flutter') {
      return null;
    }
    final arguments = expression.argumentList.arguments;
    if (arguments case [SimpleStringLiteral(:final value)]) {
      return value;
    }
    return null;
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final names = <String, String>{};
    final body = node.body;
    if (body is! BlockClassBody) {
      return;
    }
    for (final member in body.members) {
      if (member is! FieldDeclaration) {
        continue;
      }
      for (final variable in member.fields.variables) {
        final value = UniqueTestKeys.keyValue(variable.initializer);
        if (value == null) {
          continue;
        }
        final name = variable.name.lexeme;
        if (names[value] case final earlier?) {
          rule.reportAtOffset(
            variable.name.offset,
            variable.name.length,
            arguments: [name, earlier],
          );
        } else {
          names[value] = name;
        }
      }
    }
  }
}
