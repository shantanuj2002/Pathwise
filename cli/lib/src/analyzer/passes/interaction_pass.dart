import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../ast/ast_support.dart';
import '../model/common.dart';
import 'raw_facts.dart';

const _callbacks = {'onTap', 'onPressed'};

/// Widgets whose `onTap` / `onPressed` is an established interaction point.
/// Other widgets with these callbacks are still reported, at medium confidence.
const _knownInteractionWidgets = {
  'InkWell',
  'GestureDetector',
  'IconButton',
  'ElevatedButton',
  'TextButton',
  'OutlinedButton',
};

/// Finds `onTap` / `onPressed` callbacks. These are potential interaction
/// points, not business events.
class InteractionPass extends RecursiveAstVisitor<void> {
  InteractionPass(this.ctx, this.facts);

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
    if (call == null) return;

    for (final argument in call.arguments.arguments) {
      if (argument is! NamedArgument ||
          !_callbacks.contains(argument.name.lexeme)) {
        continue;
      }
      final callback = unwrap(argument.argumentExpression);
      if (callback is NullLiteral) {
        continue; // Disabled button; not an interaction.
      }
      _record(call, argument, callback);
    }
  }

  void _record(
      ConstructorCall call, NamedArgument argument, Expression callback) {
    final classCtx = classContextOf(call.node);
    final location = ctx.locationOf(call.node);

    String kind;
    String? reference;
    OffsetRange? range;

    if (callback is FunctionExpression) {
      kind = 'inline_closure';
      range = OffsetRange(callback.offset, callback.end);
    } else if (callback is SimpleIdentifier) {
      kind = 'reference';
      reference = callback.name;
    } else if (callback is PropertyAccess &&
        callback.target is ThisExpression) {
      kind = 'reference';
      reference = callback.propertyName.name;
    } else if (callback is PrefixedIdentifier) {
      kind = 'reference';
      reference = ctx.text(callback, max: 60);
    } else {
      kind = 'expression';
      range = OffsetRange(callback.offset, callback.end);
    }

    // A reference resolves only to a method declared in the same class.
    if (kind == 'reference' && reference != null && classCtx != null) {
      range = _methodRange(classCtx.declaring, reference);
    }

    facts.interactions.add(RawInteraction(
      id: 'interaction:${location.file}:${location.line}:${location.column}:${argument.name.lexeme}',
      ownerClass: classCtx?.owner,
      declaringClass: classCtx?.declaring,
      widgetType: call.typeName,
      constructor: call.constructorName,
      callback: argument.name.lexeme,
      callbackKind: kind,
      callbackReference: reference,
      callbackRange: range,
      label: _label(call),
      location: location,
      callbackLocation: ctx.locationOf(argument),
      confidence: _knownInteractionWidgets.contains(call.typeName)
          ? Confidence.high
          : Confidence.medium,
      range: OffsetRange(call.node.offset, call.node.end),
    ));
  }

  /// Method ranges are only known for classes of this file (the declaration
  /// pass runs first). Looked up lazily by the linker via [FileFacts.classes].
  OffsetRange? _methodRange(String declaringClass, String methodName) {
    for (final c in facts.classes) {
      if (c.name == declaringClass) return c.methods[methodName];
    }
    return null;
  }

  /// Literal text of a `Text('...')` passed as child / label / title.
  String? _label(ConstructorCall call) {
    for (final name in const ['child', 'label', 'title']) {
      final arg = call.namedArgument(name);
      if (arg == null) continue;
      final text = constructorCallOf(unwrap(arg));
      if (text == null ||
          text.typeName != 'Text' ||
          text.constructorName != null) {
        continue;
      }
      final first = text.positional.firstOrNull;
      if (first is SimpleStringLiteral) return first.value;
    }
    return null;
  }
}
