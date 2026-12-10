import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../ast/ast_support.dart';
import '../model/common.dart';
import 'raw_facts.dart';

/// `Type.constructor` pairs treated as dynamic components.
const _dynamicConstructors = {
  'ListView.builder',
  'ListView.separated',
  'GridView.builder',
  'GridView.count',
  'PageView.builder',
};

/// Finds builder-style widgets whose items are produced at runtime.
///
/// `GridView.count` takes a `children` list; it is only reported when that
/// list is generated (`.map(...)` or a collection `for`). A literal list of
/// widgets is static.
class DynamicComponentPass extends RecursiveAstVisitor<void> {
  DynamicComponentPass(this.ctx, this.facts);

  final FileContext ctx;
  final FileFacts facts;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _visit(node);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _visit(node);
    super.visitInstanceCreationExpression(node);
  }

  void _visit(AstNode node) {
    final call = constructorCallOf(node);
    if (call == null || call.constructorName == null) return;
    if (!_dynamicConstructors.contains(call.displayName)) return;

    final itemBuilder = call.namedArgument('itemBuilder');
    if (itemBuilder != null) {
      _recordBuilder(call, itemBuilder);
      return;
    }
    final children = call.namedArgument('children');
    if (children != null) _recordGenerated(call, children);
  }

  void _recordBuilder(ConstructorCall call, Expression itemBuilder) {
    final builder = unwrap(itemBuilder);
    String? indexParameter;
    String? itemExpression;
    String? itemWidget;
    SourceLocation? builderLocation;
    OffsetRange? builderRange;

    if (builder is FunctionExpression) {
      final params = builder.parameters?.parameters ?? const [];
      if (params.length >= 2) indexParameter = params[1].name?.lexeme;
      if (indexParameter != null) {
        itemExpression = _firstIndexedExpression(builder, indexParameter);
      }
      itemWidget = _returnedType(builder);
      builderLocation = ctx.locationOf(builder);
      builderRange = OffsetRange(builder.offset, builder.end);
    } else {
      builderLocation = ctx.locationOf(builder);
    }

    final itemCount = call.namedArgument('itemCount');
    _add(
      call,
      itemSource: 'builder',
      builderLocation: builderLocation,
      builderRange: builderRange,
      itemCountExpression:
          itemCount == null ? null : ctx.text(itemCount, max: 100),
      collectionExpression:
          itemCount == null ? null : _collectionOfLength(itemCount),
      itemParameter: indexParameter,
      itemExpression: itemExpression,
      itemWidget: itemWidget,
      // A non-closure builder cannot be inspected further.
      confidence:
          builder is FunctionExpression ? Confidence.high : Confidence.medium,
    );
  }

  void _recordGenerated(ConstructorCall call, Expression children) {
    final generated = _generatedChildren(unwrap(children));
    if (generated == null) return;
    _add(
      call,
      itemSource: 'generated_children',
      builderLocation: ctx.locationOf(generated.closure ?? children),
      builderRange: generated.closure == null
          ? null
          : OffsetRange(generated.closure!.offset, generated.closure!.end),
      itemCountExpression: null,
      collectionExpression: generated.collection,
      itemParameter: generated.itemParameter,
      itemExpression: null,
      itemWidget:
          generated.closure == null ? null : _returnedType(generated.closure!),
      confidence: Confidence.medium,
    );
  }

  void _add(
    ConstructorCall call, {
    required String itemSource,
    required SourceLocation? builderLocation,
    required OffsetRange? builderRange,
    required String? itemCountExpression,
    required String? collectionExpression,
    required String? itemParameter,
    required String? itemExpression,
    required String? itemWidget,
    required Confidence confidence,
  }) {
    final location = ctx.locationOf(call.node);
    facts.dynamicComponents.add(RawDynamicComponent(
      id: 'dynamic:${location.file}:${location.line}:${location.column}',
      ownerClass: classContextOf(call.node)?.owner,
      widgetType: call.typeName,
      constructor: call.constructorName,
      itemSource: itemSource,
      location: location,
      itemBuilderLocation: builderLocation,
      itemBuilderRange: builderRange,
      itemCountExpression: itemCountExpression,
      collectionExpression: collectionExpression,
      itemParameter: itemParameter,
      itemExpression: itemExpression,
      itemWidget: itemWidget,
      confidence: confidence,
    ));
  }

  /// `options.length` gives `options`.
  String? _collectionOfLength(Expression itemCount) {
    final e = unwrap(itemCount);
    if (e is PrefixedIdentifier && e.identifier.name == 'length') {
      return e.prefix.name;
    }
    if (e is PropertyAccess &&
        e.propertyName.name == 'length' &&
        e.target != null) {
      return ctx.text(e.target!, max: 100);
    }
    return null;
  }

  /// First `x[index]` expression in the builder body.
  String? _firstIndexedExpression(
      FunctionExpression builder, String indexParameter) {
    final finder = _IndexFinder(indexParameter);
    builder.body.accept(finder);
    final found = finder.found;
    return found == null ? null : ctx.text(found, max: 100);
  }

  /// Widget type returned first by [function], if it is a constructor call.
  String? _returnedType(FunctionExpression function) {
    for (final returned in returnedExpressions(function)) {
      final call = constructorCallOf(unwrap(returned));
      if (call != null) return call.typeName;
    }
    return null;
  }

  _Generated? _generatedChildren(Expression e) {
    // items.map((item) => Widget()).toList()
    if (e is MethodInvocation && e.methodName.name == 'toList') {
      final target = e.target;
      if (target is MethodInvocation && target.methodName.name == 'map') {
        return _fromMap(target);
      }
    }
    // [for (final item in items) Widget(item)] or [...items.map(...)]
    if (e is ListLiteral) {
      for (final element in e.elements) {
        if (element is ForElement) {
          final parts = element.forLoopParts;
          if (parts is ForEachParts) {
            return _Generated(
              closure: null,
              collection: ctx.text(parts.iterable, max: 100),
              itemParameter: parts is ForEachPartsWithDeclaration
                  ? parts.loopVariable.name.lexeme
                  : null,
            );
          }
          return _Generated(
              closure: null, collection: null, itemParameter: null);
        }
        if (element is SpreadElement) {
          final inner = unwrap(element.expression);
          if (inner is MethodInvocation && inner.methodName.name == 'map') {
            return _fromMap(inner);
          }
        }
      }
    }
    return null;
  }

  _Generated _fromMap(MethodInvocation map) {
    final args = positionalArgumentsOf(map.argumentList);
    final closure = args.isNotEmpty ? unwrap(args.first) : null;
    final fn = closure is FunctionExpression ? closure : null;
    return _Generated(
      closure: fn,
      collection: map.target == null ? null : ctx.text(map.target!, max: 100),
      itemParameter: fn?.parameters?.parameters.firstOrNull?.name?.lexeme,
    );
  }
}

class _Generated {
  const _Generated({
    required this.closure,
    required this.collection,
    required this.itemParameter,
  });

  final FunctionExpression? closure;
  final String? collection;
  final String? itemParameter;
}

class _IndexFinder extends RecursiveAstVisitor<void> {
  _IndexFinder(this.indexParameter);

  final String indexParameter;
  IndexExpression? found;

  @override
  void visitIndexExpression(IndexExpression node) {
    final index = node.index;
    if (found == null &&
        index is SimpleIdentifier &&
        index.name == indexParameter) {
      found = node;
    }
    super.visitIndexExpression(node);
  }
}
