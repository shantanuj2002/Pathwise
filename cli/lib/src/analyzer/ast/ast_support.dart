import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../model/common.dart';
import '../parsing/dart_file_parser.dart';

/// Per-file helpers for turning AST nodes into locations and source text.
class FileContext {
  FileContext(this.file) : path = file.path;

  final ParsedFile file;
  final String path;

  SourceLocation location(int offset) {
    final loc = file.lineInfo.getLocation(offset);
    return SourceLocation(path, loc.lineNumber, loc.columnNumber);
  }

  SourceLocation locationOf(AstNode node) => location(node.offset);

  /// Source text of [node], whitespace collapsed and truncated.
  String text(AstNode node, {int max = 160}) {
    final raw = file.content.substring(node.offset, node.end);
    final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    return collapsed.length <= max
        ? collapsed
        : '${collapsed.substring(0, max - 1)}…';
  }
}

bool isCapitalized(String name) {
  if (name.isEmpty) return false;
  final c = name.codeUnitAt(0);
  return c >= 0x41 && c <= 0x5A;
}

/// A widget-style construction: `Foo(...)`, `Foo.named(...)`, `new Foo(...)`,
/// or `prefix.Foo(...)`. Without type resolution the parser cannot tell a
/// constructor call from a function call, so this is a syntactic match on
/// capitalization.
class ConstructorCall {
  const ConstructorCall(
      this.node, this.typeName, this.constructorName, this.arguments);

  final AstNode node;
  final String typeName;
  final String? constructorName;
  final ArgumentList arguments;

  String get displayName =>
      constructorName == null ? typeName : '$typeName.$constructorName';

  Expression? namedArgument(String name) => namedArgumentOf(arguments, name);
  List<Expression> get positional => positionalArgumentsOf(arguments);
}

ConstructorCall? constructorCallOf(AstNode node) {
  if (node is InstanceCreationExpression) {
    final type = node.constructorName.type;
    final explicitName = node.constructorName.name?.name;
    final prefix = type.importPrefix?.name.lexeme;
    // `new ListView.builder()` parses with `ListView` as an import prefix.
    if (prefix != null && explicitName == null && isCapitalized(prefix)) {
      return ConstructorCall(node, prefix, type.name.lexeme, node.argumentList);
    }
    return ConstructorCall(
        node, type.name.lexeme, explicitName, node.argumentList);
  }
  if (node is MethodInvocation) {
    final name = node.methodName.name;
    final target = node.target;
    if (target == null) {
      return isCapitalized(name)
          ? ConstructorCall(node, name, null, node.argumentList)
          : null;
    }
    if (target is SimpleIdentifier) {
      if (isCapitalized(target.name)) {
        return ConstructorCall(node, target.name, name, node.argumentList);
      }
      // `prefix.Foo(...)`
      if (isCapitalized(name)) {
        return ConstructorCall(node, name, null, node.argumentList);
      }
    }
    if (target is PrefixedIdentifier &&
        !isCapitalized(target.prefix.name) &&
        isCapitalized(target.identifier.name)) {
      // `prefix.Foo.named(...)`
      return ConstructorCall(
          node, target.identifier.name, name, node.argumentList);
    }
  }
  return null;
}

Expression? namedArgumentOf(ArgumentList args, String name) {
  for (final a in args.arguments) {
    if (a is NamedArgument && a.name.lexeme == name) {
      return a.argumentExpression;
    }
  }
  return null;
}

/// Argument expressions that are not named.
List<Expression> positionalArgumentsOf(ArgumentList args) => [
      for (final a in args.arguments)
        if (a is Expression) a
    ];

Expression unwrap(Expression e) {
  var current = e;
  while (true) {
    if (current is ParenthesizedExpression) {
      current = current.expression;
    } else if (current is AwaitExpression) {
      current = current.expression;
    } else {
      return current;
    }
  }
}

/// The expressions a function can return: its expression body, or every
/// `return` statement that belongs to the function itself (not to nested
/// closures).
List<Expression> returnedExpressions(FunctionExpression function) {
  final body = function.body;
  if (body is ExpressionFunctionBody) return [body.expression];
  final collector = _ReturnCollector();
  body.accept(collector);
  return collector.returns;
}

class _ReturnCollector extends RecursiveAstVisitor<void> {
  final returns = <Expression>[];

  @override
  void visitReturnStatement(ReturnStatement node) {
    final e = node.expression;
    if (e != null) returns.add(e);
    super.visitReturnStatement(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // Returns inside nested closures belong to those closures.
  }
}

/// Source text of the `if` / `?:` conditions enclosing [node], innermost
/// conditions last, stopping at the nearest function boundary. Else branches
/// are rendered as `!(cond)`. Null when unconditional.
String? enclosingCondition(AstNode node, FileContext ctx) {
  final parts = <String>[];
  AstNode child = node;
  AstNode? parent = node.parent;
  while (parent != null) {
    if (parent is FunctionExpression ||
        parent is MethodDeclaration ||
        parent is FunctionDeclaration) {
      break;
    }
    if (parent is IfStatement) {
      if (identical(child, parent.thenStatement)) {
        parts.add(ctx.text(parent.expression, max: 100));
      } else if (identical(child, parent.elseStatement)) {
        parts.add('!(${ctx.text(parent.expression, max: 100)})');
      }
    } else if (parent is IfElement) {
      if (identical(child, parent.thenElement)) {
        parts.add(ctx.text(parent.expression, max: 100));
      } else if (identical(child, parent.elseElement)) {
        parts.add('!(${ctx.text(parent.expression, max: 100)})');
      }
    } else if (parent is ConditionalExpression) {
      if (identical(child, parent.thenExpression)) {
        parts.add(ctx.text(parent.condition, max: 100));
      } else if (identical(child, parent.elseExpression)) {
        parts.add('!(${ctx.text(parent.condition, max: 100)})');
      }
    }
    child = parent;
    parent = parent.parent;
  }
  if (parts.isEmpty) return null;
  return parts.reversed.join(' && ');
}

/// Class context of a node: the class it is declared in, and the widget it
/// logically belongs to (for `State<W>` classes, `W`).
class ClassContext {
  const ClassContext({required this.declaring, required this.owner});

  final String declaring;
  final String owner;
}

const stateBaseNames = {'State', 'ConsumerState'};

/// Widget class a `State` subclass belongs to, or null when [declaration]
/// is not a State subclass.
String? stateWidgetOf(ClassDeclaration declaration) {
  final superclass = declaration.extendsClause?.superclass;
  if (superclass == null || !stateBaseNames.contains(superclass.name.lexeme)) {
    return null;
  }
  final args = superclass.typeArguments?.arguments;
  if (args == null || args.isEmpty) return null;
  final first = args.first;
  return first is NamedType ? first.name.lexeme : null;
}

ClassContext? classContextOf(AstNode node) {
  for (AstNode? n = node.parent; n != null; n = n.parent) {
    if (n is ClassDeclaration) {
      final name = n.namePart.typeName.lexeme;
      return ClassContext(declaring: name, owner: stateWidgetOf(n) ?? name);
    }
    if (n is MixinDeclaration) {
      final name = n.name.lexeme;
      return ClassContext(declaring: name, owner: name);
    }
    if (n is ExtensionDeclaration) {
      final name = n.name?.lexeme;
      if (name != null) return ClassContext(declaring: name, owner: name);
    }
  }
  return null;
}
