import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/session.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:patrol_lints/src/utils.dart';

/// What a call declares.
enum DeclarationKind { test, group }

/// A parameter of a function: the [index]-th positional one, or the named one
/// called [name].
class ParameterRef {
  const ParameterRef.positional(int this.index) : name = null;
  const ParameterRef.named(String this.name) : index = null;

  final int? index;
  final String? name;

  /// The argument of [arguments] passed to this parameter, or null.
  Expression? argumentIn(ArgumentList arguments) {
    if (name case final name?) {
      for (final argument in arguments.arguments) {
        if (argument is NamedArgument && argument.name.lexeme == name) {
          return argument.argumentExpression;
        }
      }
      return null;
    }
    final positional = arguments.arguments
        .where((a) => a is! NamedArgument)
        .toList();
    return index! < positional.length
        ? positional[index!].argumentExpression
        : null;
  }
}

/// How a function builds the name of what it declares: [prefix], then the
/// value of [parameter], then [suffix]. Without a [parameter] the name is
/// [prefix] alone.
class NameTemplate {
  const NameTemplate(this.prefix, this.parameter, this.suffix);

  final String prefix;
  final ParameterRef? parameter;
  final String suffix;
}

/// A test or a group that a function declares, and how it builds its name.
/// A null [name] means the name is computed in a way the rules can't follow.
class Declaration {
  const Declaration(this.kind, this.name);

  final DeclarationKind kind;
  final NameTemplate? name;
}

/// A test or a group that a call declares, with its name as far as it is
/// known statically.
class DeclaredName {
  const DeclaredName.constant(this.kind, this.node, this.prefix)
    : argument = null,
      suffix = '';

  const DeclaredName.fromArgument(
    this.kind,
    Expression this.argument,
    this.prefix,
    this.suffix,
  ) : node = argument;

  final DeclarationKind kind;

  /// Where to report: the argument with the name, or the name of the called
  /// function when the name doesn't come from an argument.
  final AstNode node;

  /// The argument the name is built from, if any.
  final Expression? argument;

  /// Text that the called function adds before and after the argument. When
  /// the name doesn't come from an argument, [prefix] is the whole name.
  final String prefix;
  final String suffix;

  /// The full name, or null when it isn't known statically.
  String? get value {
    final argument = this.argument;
    if (argument == null) {
      return prefix;
    }
    final text = argument is StringLiteral ? argument.stringValue : null;
    return text == null ? null : '$prefix$text$suffix';
  }

  /// The parts of the name known statically, joined: for `'a $b c'`, `'a  c'`.
  String get knownText {
    final argumentText = switch (argument) {
      StringInterpolation(:final elements) =>
        elements.whereType<InterpolationString>().map((e) => e.value).join(),
      final StringLiteral literal => literal.stringValue ?? '',
      _ => '',
    };
    return '$prefix$argumentText$suffix';
  }
}

const _testPackages = {'flutter_test', 'test_api', 'test_core'};
const _maxDepth = 4;

/// Finds out which calls declare Patrol tests or groups, also through helpers
/// that wrap `patrolTest` or `group`, like
/// `void appTest(String name, ...) => patrolTest('app: $name', ...)`.
///
/// A helper is followed by reading its declaration, also from another file:
/// the rules see how it passes its parameters to `patrolTest` or `group`.
/// Results are cached, so create one for each analyzed file.
class TestDeclarations {
  final _cache = <Element, List<Declaration>?>{};
  final _inProgress = <Element>{};

  /// The tests and groups that [node] declares, or an empty list.
  List<DeclaredName> declaredBy(MethodInvocation node) {
    final declarations = _declarationsOf(node.methodName.element, 0);
    if (declarations == null) {
      return const [];
    }
    return [
      for (final declaration in declarations) ?_declaredName(node, declaration),
    ];
  }

  /// Whether [node] declares at least one Patrol test.
  bool declaresTest(MethodInvocation node) =>
      (_declarationsOf(node.methodName.element, 0) ?? const []).any(
        (d) => d.kind == DeclarationKind.test,
      );

  /// Whether [node] declares a group, and nothing else.
  bool declaresGroupOnly(MethodInvocation node) {
    final declarations = _declarationsOf(node.methodName.element, 0);
    return declarations != null &&
        declarations.isNotEmpty &&
        declarations.every((d) => d.kind == DeclarationKind.group);
  }

  DeclaredName? _declaredName(MethodInvocation node, Declaration declaration) {
    final template = declaration.name;
    if (template == null) {
      return null;
    }
    final parameter = template.parameter;
    if (parameter == null) {
      return DeclaredName.constant(
        declaration.kind,
        node.methodName,
        template.prefix,
      );
    }
    final argument = parameter.argumentIn(node.argumentList);
    if (argument == null) {
      return null;
    }
    return DeclaredName.fromArgument(
      declaration.kind,
      argument,
      template.prefix,
      template.suffix,
    );
  }

  List<Declaration>? _declarationsOf(Element? element, int depth) {
    if (element is! ExecutableElement) {
      return null;
    }
    if (isTopLevelFunction(element, 'patrolTest', 'patrol')) {
      return const [
        Declaration(
          DeclarationKind.test,
          NameTemplate('', ParameterRef.positional(0), ''),
        ),
      ];
    }
    if (element is TopLevelFunctionElement &&
        element.name == 'group' &&
        _testPackages.contains(element.library.uri.pathSegments.firstOrNull)) {
      return const [
        Declaration(
          DeclarationKind.group,
          NameTemplate('', ParameterRef.positional(0), ''),
        ),
      ];
    }
    if (element is! TopLevelFunctionElement || depth >= _maxDepth) {
      return null;
    }
    final package = element.library.uri.pathSegments.firstOrNull;
    if (element.library.isInSdk ||
        _testPackages.contains(package) ||
        package == 'patrol' ||
        package == 'patrol_finders' ||
        package == 'flutter') {
      return null;
    }
    if (_cache.containsKey(element)) {
      return _cache[element];
    }
    if (!_inProgress.add(element)) {
      return null;
    }
    try {
      return _cache[element] = _summarize(element, depth);
    } finally {
      _inProgress.remove(element);
    }
  }

  /// Reads the declaration of [function] and works out what it declares.
  List<Declaration>? _summarize(TopLevelFunctionElement function, int depth) {
    final FunctionDeclaration? declaration;
    try {
      declaration = _parsedDeclaration(function);
    } on InconsistentAnalysisException {
      return null;
    }
    final parameters = declaration?.functionExpression.parameters;
    if (declaration == null || parameters == null) {
      return null;
    }
    final parameterRefs = <String, ParameterRef>{};
    var positionalIndex = 0;
    for (final parameter in parameters.parameters) {
      final name = parameter.name?.lexeme;
      if (name == null) {
        continue;
      }
      parameterRefs[name] = parameter.isNamed
          ? ParameterRef.named(name)
          : ParameterRef.positional(positionalIndex++);
    }

    final scope = function.firstFragment.libraryFragment.scope;
    final calls = <MethodInvocation>[];
    declaration.functionExpression.body.accept(_CallCollector(calls));
    final result = <Declaration>[];
    for (final call in calls) {
      if (call.target != null) {
        continue;
      }
      final callee = scope.lookup(call.methodName.name).getter;
      final calleeDeclarations = _declarationsOf(callee, depth + 1);
      if (calleeDeclarations == null) {
        continue;
      }
      for (final calleeDeclaration in calleeDeclarations) {
        result.add(
          Declaration(
            calleeDeclaration.kind,
            _translate(calleeDeclaration.name, call, parameterRefs),
          ),
        );
      }
    }
    return result;
  }

  /// The template of a declaration made by [call], inside a helper with
  /// [parameters], in terms of the helper's own parameters.
  NameTemplate? _translate(
    NameTemplate? inner,
    MethodInvocation call,
    Map<String, ParameterRef> parameters,
  ) {
    if (inner == null) {
      return null;
    }
    final innerParameter = inner.parameter;
    if (innerParameter == null) {
      return inner;
    }
    final argument = innerParameter.argumentIn(call.argumentList);
    switch (argument) {
      case SimpleIdentifier(:final name) when parameters.containsKey(name):
        return NameTemplate(inner.prefix, parameters[name], inner.suffix);
      case StringLiteral(:final stringValue?):
        return NameTemplate(
          '${inner.prefix}$stringValue${inner.suffix}',
          null,
          '',
        );
      case StringInterpolation(:final elements):
        final before = StringBuffer();
        final after = StringBuffer();
        ParameterRef? parameter;
        for (final element in elements) {
          switch (element) {
            case InterpolationString(:final value):
              (parameter == null ? before : after).write(value);
            case InterpolationExpression(
                  expression: SimpleIdentifier(:final name),
                )
                when parameter == null && parameters.containsKey(name):
              parameter = parameters[name];
            default:
              return null;
          }
        }
        if (parameter == null) {
          return null;
        }
        return NameTemplate(
          '${inner.prefix}$before',
          parameter,
          '$after${inner.suffix}',
        );
      default:
        return null;
    }
  }

  FunctionDeclaration? _parsedDeclaration(TopLevelFunctionElement function) {
    final library = function.library;
    final result = library.session.getParsedLibraryByElement(library);
    if (result is! ParsedLibraryResult) {
      return null;
    }
    final offset = function.firstFragment.nameOffset;
    for (final unit in result.units) {
      if (unit.path != function.firstFragment.libraryFragment.source.fullName) {
        continue;
      }
      for (final declaration
          in unit.unit.declarations.whereType<FunctionDeclaration>()) {
        if (declaration.name.offset == offset &&
            declaration.name.lexeme == function.name) {
          return declaration;
        }
      }
    }
    return null;
  }
}

/// Collects the calls in a helper's body, except those inside closures passed
/// to them: `group('a', () { patrolTest('b', ...); })` declares a group, and
/// the test inside it belongs to that group.
class _CallCollector extends RecursiveAstVisitor<void> {
  _CallCollector(this.calls);

  final List<MethodInvocation> calls;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    calls.add(node);
    node.target?.accept(this);
    for (final argument in node.argumentList.arguments) {
      if (argument.argumentExpression is! FunctionExpression) {
        argument.accept(this);
      }
    }
  }
}
