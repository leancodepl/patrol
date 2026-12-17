import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/precedence.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/file_system/file_system.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// A replacement of [range] with [replacement], shared by a rule, which reports
/// only when a replacement exists, and by its fix, which applies it.
class Replacement {
  const Replacement(this.range, this.replacement);

  final SourceRange range;
  final String replacement;
}

bool _isFromPackage(Element? element, String package) {
  final uri = element?.library?.uri;
  return uri != null &&
      uri.scheme == 'package' &&
      uri.pathSegments.firstOrNull == package;
}

/// Source of [expression] as the receiver of a method call or a property
/// access: in parentheses when it binds less tightly, like `a ? b : c`.
String receiverSource(Expression expression) =>
    expression.precedence < Precedence.postfix
    ? '(${expression.toSource()})'
    : expression.toSource();

/// How code in the file of [node] refers to the top-level declaration [name]
/// from one of [packages]: `name`, or `prefix.name` when it is imported with a
/// prefix. Returns null when the file doesn't import it.
String? importedName(AstNode node, String name, Set<String> packages) {
  final unit = node.root;
  final fragment = unit is CompilationUnit ? unit.declaredFragment : null;
  if (fragment == null) {
    return null;
  }
  bool matches(Element? element) =>
      element != null && packages.any((p) => _isFromPackage(element, p));
  if (matches(fragment.scope.lookup(name).getter)) {
    return name;
  }
  for (final prefix in fragment.prefixes) {
    final prefixName = prefix.name;
    if (prefixName != null && matches(prefix.scope.lookup(name).getter)) {
      return '$prefixName.$name';
    }
  }
  return null;
}

/// Whether [type] is the class [name] from one of [packages], or a subtype of
/// it.
bool isTypeOrSubtype(DartType? type, String name, Set<String> packages) {
  if (type is! InterfaceType) {
    return false;
  }
  bool matches(InterfaceType t) =>
      t.element.name == name &&
      packages.any((p) => _isFromPackage(t.element, p));
  return matches(type) || type.allSupertypes.any(matches);
}

const _patrolPackages = {'patrol', 'patrol_finders'};

bool isPatrolTester(DartType? type) =>
    isTypeOrSubtype(type, 'PatrolTester', _patrolPackages);

bool isPatrolIntegrationTester(DartType? type) =>
    isTypeOrSubtype(type, 'PatrolIntegrationTester', {'patrol'});

bool isPatrolFinder(DartType? type) =>
    isTypeOrSubtype(type, 'PatrolFinder', _patrolPackages);

bool isWidgetTester(DartType? type) =>
    isTypeOrSubtype(type, 'WidgetTester', {'flutter_test'});

/// Whether [element] is a top-level function [name] declared in [package].
bool isTopLevelFunction(Element? element, String name, String package) =>
    element is TopLevelFunctionElement &&
    element.name == name &&
    _isFromPackage(element, package);

/// Whether [library] imports `package:patrol`, directly or through a library
/// that exports it, like a `common.dart` shared by the tests.
bool importsPatrol(LibraryElement? library) {
  if (library == null) {
    return false;
  }
  final visited = <LibraryElement>{};
  bool exportsPatrol(LibraryElement imported) {
    if (!visited.add(imported)) {
      return false;
    }
    final uri = imported.uri;
    if (uri.scheme == 'package' && uri.pathSegments.firstOrNull == 'patrol') {
      return true;
    }
    return imported.exportedLibraries.any(exportsPatrol);
  }

  return library.firstFragment.libraryImports.any((import) {
    final imported = import.importedLibrary;
    return imported != null && exportsPatrol(imported);
  });
}

/// Returns the type of a `$` that is in scope at [node]: a parameter of an
/// enclosing function, a local variable declared before [node], like
/// `final $ = PatrolTester(tester: tester);` in a `testWidgets` or a golden
/// test, a getter of the enclosing class (like a `$` field of a test module),
/// or a top-level variable of the file. Returns null when there is no `$` or
/// it isn't a `PatrolTester`.
DartType? patrolTesterInScope(AstNode node) {
  DartType? patrolTesterOrNull(DartType? type) =>
      isPatrolTester(type) ? type : null;

  // Inside a static member or a factory, instance getters of the class
  // aren't accessible.
  var inStaticMember = false;
  AstNode? child;
  for (AstNode? current = node; current != null; current = current.parent) {
    final parameters = switch (current) {
      FunctionExpression(:final parameters) => parameters,
      MethodDeclaration(:final parameters) => parameters,
      ConstructorDeclaration(:final parameters) => parameters,
      _ => null,
    };
    for (final parameter in parameters?.parameters ?? <FormalParameter>[]) {
      if (parameter.name?.lexeme == r'$') {
        return patrolTesterOrNull(parameter.declaredFragment?.element.type);
      }
    }

    // Other local declarations of a `$` that hides an outer one.
    final localDollar = switch (current) {
      ForStatement(
        forLoopParts: ForEachPartsWithDeclaration(:final loopVariable),
      )
          when loopVariable.name.lexeme == r'$' =>
        loopVariable.declaredFragment?.element,
      ForStatement(forLoopParts: ForPartsWithDeclarations(:final variables)) =>
        variables.variables
            .where((v) => v.name.lexeme == r'$')
            .firstOrNull
            ?.declaredFragment
            ?.element,
      CatchClause(:final exceptionParameter, :final stackTraceParameter)
          when child == current.body =>
        [exceptionParameter, stackTraceParameter]
            .where((p) => p?.name.lexeme == r'$')
            .firstOrNull
            ?.declaredFragment
            ?.element,
      _ => null,
    };
    if (localDollar is VariableElement) {
      return patrolTesterOrNull(localDollar.type);
    }

    if (current is Block && child is Statement) {
      final index = current.statements.indexOf(child);
      for (final statement
          in current.statements.take(index).toList().reversed) {
        switch (statement) {
          case VariableDeclarationStatement(:final variables):
            for (final variable in variables.variables) {
              if (variable.name.lexeme == r'$') {
                return patrolTesterOrNull(
                  variable.declaredFragment?.element.type,
                );
              }
            }
          case FunctionDeclarationStatement(:final functionDeclaration)
              when functionDeclaration.name.lexeme == r'$':
            // A local function named `$` isn't a tester.
            return null;
          default:
        }
      }
    }

    if (current
        case MethodDeclaration(isStatic: true) ||
            ConstructorDeclaration(factoryKeyword: _?) ||
            FieldDeclaration(isStatic: true)) {
      inStaticMember = true;
    }

    final InterfaceElement? enclosingClass = switch (current) {
      ClassDeclaration() => current.declaredFragment?.element,
      MixinDeclaration() => current.declaredFragment?.element,
      _ => null,
    };
    if (enclosingClass != null) {
      final library = enclosingClass.library;
      final getter = enclosingClass.lookUpGetter(name: r'$', library: library);
      if (getter != null && (getter.isStatic || !inStaticMember)) {
        return patrolTesterOrNull(getter.returnType);
      }
    }

    if (current is CompilationUnit) {
      for (final declaration
          in current.declarations.whereType<TopLevelVariableDeclaration>()) {
        for (final variable in declaration.variables.variables) {
          if (variable.name.lexeme == r'$') {
            return patrolTesterOrNull(variable.declaredFragment?.element.type);
          }
        }
      }
    }
    child = current;
  }
  return null;
}

/// Whether [node] is a call of a method of `CommonFinders` from
/// `flutter_test`, the class of the global `find`.
bool isFlutterTestFinderCall(MethodInvocation node) => isTypeOrSubtype(
  node.realTarget?.staticType,
  'CommonFinders',
  {'flutter_test'},
);

final _identifier = RegExp(r'^[a-zA-Z_$][a-zA-Z0-9_$]*$');

const _reservedWords = {
  'assert', 'break', 'case', 'catch', 'class', 'const', 'continue', //
  'default', 'do', 'else', 'enum', 'extends', 'false', 'final', 'finally',
  'for', 'if', 'in', 'is', 'new', 'null', 'rethrow', 'return', 'super',
  'switch', 'this', 'throw', 'true', 'try', 'var', 'void', 'while', 'with',
};

/// Returns `#name` for `Key('name')`, `ValueKey('name')` or
/// `ValueKey<String>('name')` whose name is a valid symbol, which `$()` turns
/// into the same key. Returns null for any other expression.
String? keySymbol(Expression expression) {
  if (expression is! InstanceCreationExpression) {
    return null;
  }
  final type = expression.constructorName.type;
  final element = type.element;
  if (!_isFromPackage(element, 'flutter') ||
      expression.constructorName.name != null) {
    return null;
  }
  if (element?.name == 'ValueKey') {
    final typeArguments = type.typeArguments?.arguments;
    if (typeArguments != null &&
        (typeArguments.length != 1 ||
            !(typeArguments.single.type?.isDartCoreString ?? false))) {
      return null;
    }
  } else if (element?.name != 'Key') {
    return null;
  }
  final arguments = expression.argumentList.arguments;
  if (arguments.length != 1) {
    return null;
  }
  final argument = arguments.single;
  if (argument is! SimpleStringLiteral) {
    return null;
  }
  final name = argument.value;
  if (!_identifier.hasMatch(name) || _reservedWords.contains(name)) {
    return null;
  }
  return '#$name';
}

/// Returns the shortest source to pass to `$()` that finds what
/// [expression], already passed to `$()`, finds. Returns null when
/// [expression] is already as short as it gets.
///
/// `$()` turns a `Type` into `find.byType`, a `Key` or `Symbol` into
/// `find.byKey`, a `String` into `find.text`, a `RegExp` into
/// `find.textContaining`, an `IconData` into `find.byIcon` and a `Widget` into
/// `find.byWidget`.
String? shorterMatching(Expression expression) {
  if (keySymbol(expression) case final symbol?) {
    return symbol;
  }
  if (expression is MethodInvocation) {
    return finderMatching(expression);
  }
  return null;
}

/// Returns the source to pass to `$()` that finds what the `find.*` call
/// [node] finds, or null when `$()` can't express it.
String? finderMatching(MethodInvocation node) {
  if (!isFlutterTestFinderCall(node)) {
    return null;
  }
  final arguments = node.argumentList.arguments;
  final positional = arguments.where((a) => a is! NamedArgument).toList();
  final named = arguments.whereType<NamedArgument>().toList();
  if (positional.length != 1) {
    return null;
  }
  final argument = positional.single.argumentExpression;
  final argumentType = argument.staticType;
  if (argumentType == null || argumentType is DynamicType) {
    return null;
  }

  String keepShortest(Expression e) => shorterMatching(e) ?? e.toSource();

  switch (node.methodName.name) {
    case 'byKey' when named.isEmpty:
      return keepShortest(argument);
    case 'text'
        when argumentType.isDartCoreString &&
            named.every(
              (n) =>
                  n.name.lexeme == 'findRichText' &&
                  n.argumentExpression is BooleanLiteral &&
                  (n.argumentExpression as BooleanLiteral).value,
            ):
      // `$()` finds text in `RichText` too, as with `findRichText: true`.
      return argument.toSource();
    case 'textContaining'
        when named.isEmpty &&
            argumentType is InterfaceType &&
            argumentType.element.name == 'RegExp' &&
            argumentType.element.library.isDartCore:
      return argument.toSource();
    case 'byType' || 'byIcon' || 'byWidget' when named.isEmpty:
      return argument.toSource();
  }
  return null;
}

/// For `find.descendant(of: a, matching: b)`, returns `a` and `b`, which
/// `$(a).$(b)` finds the same way. Returns null for any other call, or when
/// other arguments change what it finds.
(Expression of, Expression matching)? descendantParts(MethodInvocation node) {
  if (!isFlutterTestFinderCall(node) || node.methodName.name != 'descendant') {
    return null;
  }
  Expression? of;
  Expression? matching;
  for (final argument in node.argumentList.arguments) {
    switch (argument) {
      case NamedArgument(name: Token(lexeme: 'of'), :final argumentExpression):
        of = argumentExpression;
      case NamedArgument(
        name: Token(lexeme: 'matching'),
        :final argumentExpression,
      ):
        matching = argumentExpression;
      default:
        return null;
    }
  }
  if (of == null || matching == null) {
    return null;
  }
  return (of, matching);
}

/// Source of [finder], a `Finder` or a `PatrolFinder`, as an argument of
/// `$()`, shortened when possible.
String matchingSource(Expression finder) =>
    shorterMatching(finder) ?? finder.toSource();

/// Returns the Patrol expression that finds what the `find.*` call [node]
/// finds, using [tester] (usually `$`), or null when there is none.
String? patrolFinderFor(MethodInvocation node, {String tester = r'$'}) {
  if (finderMatching(node) case final matching?) {
    return '$tester($matching)';
  }
  if (descendantParts(node) case (final of, final matching)) {
    final ofSource = switch (of) {
      MethodInvocation() when patrolFinderFor(of, tester: tester) != null =>
        patrolFinderFor(of, tester: tester)!,
      _ when isPatrolFinder(of.staticType) => receiverSource(of),
      _ => '$tester(${matchingSource(of)})',
    };
    return '$ofSource.\$(${matchingSource(matching)})';
  }
  return null;
}

/// Whether the value of [node] is unused, as in `await f();` or `f();`.
bool isResultUnused(Expression node) {
  final parent = node.parent;
  if (parent is AwaitExpression) {
    return parent.parent is ExpressionStatement;
  }
  return parent is ExpressionStatement;
}

/// Removes [statement]: deletes it with its line in a block, and replaces it
/// with `{}` where a statement is required, like the body of an unbraced
/// `if`.
Replacement statementRemoval(Statement statement, String content) =>
    statement.parent is Block
    ? Replacement(statementDeletionRange(statement, content), '')
    : Replacement(SourceRange(statement.offset, statement.length), '{}');

/// Replaces the function called by [node], with its import prefix if any,
/// like `ft.testWidgets` in `ft.testWidgets(...)`, with [name] from one of
/// [packages] as the file can refer to it. Returns null when the file doesn't
/// import it.
Replacement? calleeReplacement(
  MethodInvocation node,
  String name,
  Set<String> packages,
) {
  final callee = importedName(node, name, packages);
  if (callee == null) {
    return null;
  }
  final start = node.target?.offset ?? node.methodName.offset;
  return Replacement(SourceRange(start, node.methodName.end - start), callee);
}

/// Range that removes [statement] together with its line, when it is the only
/// thing on its line.
SourceRange statementDeletionRange(Statement statement, String content) {
  var start = statement.offset;
  var end = statement.end;
  while (start > 0 &&
      (content[start - 1] == ' ' || content[start - 1] == '\t')) {
    start--;
  }
  final startsLine = start == 0 || content[start - 1] == '\n';
  var lineEnd = end;
  while (lineEnd < content.length &&
      (content[lineEnd] == ' ' || content[lineEnd] == '\t')) {
    lineEnd++;
  }
  final endsLine = lineEnd == content.length || content[lineEnd] == '\n';
  if (startsLine && endsLine) {
    end = lineEnd < content.length ? lineEnd + 1 : lineEnd;
    return SourceRange(start, end - start);
  }
  return SourceRange(statement.offset, statement.length);
}

/// The `patrol` section of `pubspec.yaml` that the rules need.
class PatrolConfig {
  const PatrolConfig(this.testDirectory, this.testFileSuffix);

  /// Reads the `patrol` section of `pubspec.yaml` in [root], like
  /// `patrol_cli` does.
  factory PatrolConfig.read(Folder root) {
    var testDirectory = 'patrol_test';
    var testFileSuffix = '_test.dart';
    try {
      final pubspec = loadYaml(
        root.provider
            .getFile(p.join(root.path, 'pubspec.yaml'))
            .readAsStringSync(),
      );
      if (pubspec case {'patrol': final Map<Object?, Object?> patrol}) {
        if (patrol['test_directory'] case final String directory) {
          testDirectory = directory;
        }
        if (patrol['test_file_suffix'] case final String suffix) {
          testFileSuffix = suffix;
        }
      }
    } on Exception {
      // Use the defaults when pubspec.yaml can't be read.
    }
    return PatrolConfig(testDirectory, testFileSuffix);
  }

  final String testDirectory;
  final String testFileSuffix;
}

/// Name of the group that the test bundle of `patrol_cli` puts the tests of
/// [path] in, like `permissions.location_test`, or null when [path] isn't in
/// the test directory.
String? bundleGroupName(String path, String root, PatrolConfig config) {
  final testDirectory = p.join(root, config.testDirectory);
  if (!p.isWithin(testDirectory, path)) {
    return null;
  }
  final relative = p.withoutExtension(p.relative(path, from: testDirectory));
  return p.split(relative).join('.');
}

/// Identifiers in [node] that refer to [element], and whether [node] has an
/// identifier named `$`.
(List<SimpleIdentifier>, bool usesDollar) referencesTo(
  AstNode node,
  Element element,
) {
  final collector = _ReferenceCollector(element);
  node.accept(collector);
  return (collector.found, collector.usesDollar);
}

class _ReferenceCollector extends RecursiveAstVisitor<void> {
  _ReferenceCollector(this.element);

  final Element element;
  final found = <SimpleIdentifier>[];
  bool usesDollar = false;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == r'$') {
      usesDollar = true;
    } else if (node.element == element) {
      found.add(node);
    }
  }
}
