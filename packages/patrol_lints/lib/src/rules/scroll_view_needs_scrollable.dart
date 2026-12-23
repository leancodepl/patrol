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

const _scrollMethods = {'scrollTo', 'scrollUntilVisible', 'scrollUntilExists'};

/// Widgets that build a `Scrollable` but aren't one.
const _scrollViews = {
  'ListView',
  'GridView',
  'CustomScrollView',
  'SingleChildScrollView',
  'PageView',
  'ListWheelScrollView',
};

/// Flags `view: $(ListView)` in a Patrol scroll method. `ListView` and other
/// scroll views build a `Scrollable` but aren't one, and the scroll needs
/// the `Scrollable`: `view: $(ListView).$(Scrollable)`.
class ScrollViewNeedsScrollable extends AnalysisRule {
  ScrollViewNeedsScrollable()
    : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    'scroll_view_needs_scrollable',
    "`{0}` isn't a `Scrollable`, so it can't be scrolled.",
    correctionMessage:
        r'Find the `Scrollable` it builds: add `.$(Scrollable)`.',
    severity: DiagnosticSeverity.WARNING,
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

  /// Returns the scroll view type that [view], the `view` argument of a
  /// Patrol scroll method, finds, or null.
  static String? scrollViewOf(Expression view) {
    final InvocationExpression call;
    if (view case FunctionExpressionInvocation(
      :final function,
    ) when isPatrolTester(function.staticType)) {
      call = view;
    } else if (view case MethodInvocation(
      methodName: SimpleIdentifier(name: r'$'),
      :final realTarget?,
    ) when isPatrolFinder(realTarget.staticType)) {
      call = view;
    } else {
      return null;
    }
    final arguments = call.argumentList.arguments;
    if (arguments.length != 1) {
      return null;
    }
    final argument = arguments.single;
    if (argument is! TypeLiteral) {
      return null;
    }
    final type = argument.type.type;
    if (type is! InterfaceType ||
        !_scrollViews.contains(type.element.name) ||
        type.element.library.uri.pathSegments.firstOrNull != 'flutter') {
      return null;
    }
    return type.element.name;
  }

  static Expression? viewArgument(MethodInvocation node) {
    if (!_scrollMethods.contains(node.methodName.name)) {
      return null;
    }
    final target = node.realTarget?.staticType;
    if (!isPatrolFinder(target) &&
        !isPatrolTester(target) &&
        !(target is InterfaceType &&
            target.isDartAsyncFuture &&
            isPatrolFinder(target.typeArguments.firstOrNull))) {
      return null;
    }
    for (final argument in node.argumentList.arguments) {
      if (argument is NamedArgument && argument.name.lexeme == 'view') {
        return argument.argumentExpression;
      }
    }
    return null;
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final view = ScrollViewNeedsScrollable.viewArgument(node);
    if (view == null) {
      return;
    }
    if (ScrollViewNeedsScrollable.scrollViewOf(view) case final type?) {
      rule.reportAtNode(view, arguments: [type]);
    }
  }
}

class ScrollViewNeedsScrollableFix extends ReplacementFix {
  ScrollViewNeedsScrollableFix({required super.context});

  @override
  String get id => 'findScrollable';

  @override
  String get message => r"Add '.$(Scrollable)'";

  @override
  List<Replacement> computeReplacements(AstNode reported, String content) {
    if (reported is! Expression ||
        ScrollViewNeedsScrollable.scrollViewOf(reported) == null) {
      return const [];
    }
    final scrollable = importedName(reported, 'Scrollable', {'flutter'});
    if (scrollable == null) {
      return const [];
    }
    return [Replacement(SourceRange(reported.end, 0), '.\$($scrollable)')];
  }
}
