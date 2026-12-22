import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../ast/ast_support.dart';
import '../ast/navigation_call.dart';
import '../model/common.dart';
import 'raw_facts.dart';

/// Callback arguments reported as interactions. The value limits a callback
/// to the widgets where it is a deliberate user action; null means any widget.
///
/// `onChanged` is limited to toggles and pickers: on text fields it fires on
/// every keystroke (and carries typed text), on sliders on every drag frame.
const _callbacks = <String, Set<String>?>{
  'onTap': null,
  'onPressed': null,
  'onLongPress': null,
  'onDoubleTap': null,
  'onSelected': null,
  'onDestinationSelected': null,
  'onDismissed': {'Dismissible'},
  'onChanged': {
    'Switch',
    'SwitchListTile',
    'CupertinoSwitch',
    'Checkbox',
    'CheckboxListTile',
    'Radio',
    'RadioListTile',
    'DropdownButton',
    'DropdownButtonFormField',
  },
  'onSelectionChanged': {'SegmentedButton'},
};

/// Callback names a widget can forward from its own field. When a widget
/// passes its `onTap` field on unchanged, the interaction is reported where
/// the widget is used, because these names are detected there too.
final _forwardable = _callbacks.keys.toSet();

/// Widgets whose callbacks are an established interaction point. Other
/// widgets with these callbacks are still reported, at medium confidence.
const _knownInteractionWidgets = {
  'InkWell',
  'GestureDetector',
  'IconButton',
  'ElevatedButton',
  'TextButton',
  'OutlinedButton',
  'FilledButton',
  'Switch',
  'SwitchListTile',
  'Checkbox',
  'CheckboxListTile',
  'ChoiceChip',
  'FilterChip',
  'NavigationBar',
  'BottomNavigationBar',
  'Dismissible',
  'PopupMenuButton',
  'SegmentedButton',
};

/// Finds user-action callbacks (taps, presses, long presses, toggles,
/// selections, swipes). These are potential interaction points, not business
/// events.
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
      if (argument is! NamedArgument) continue;
      final name = argument.name.lexeme;
      if (!_callbacks.containsKey(name)) continue;
      final widgets = _callbacks[name];
      if (widgets != null && !widgets.contains(call.typeName)) continue;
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
    final callbackName = argument.name.lexeme;

    // `cond ? () {...} : null`: the enabled branch is the handler.
    var handler = callback;
    if (handler is ConditionalExpression) {
      final then = unwrap(handler.thenExpression);
      final otherwise = unwrap(handler.elseExpression);
      if (otherwise is NullLiteral) handler = then;
      if (then is NullLiteral) handler = otherwise;
    }

    String kind;
    String? reference;
    OffsetRange? range;
    FunctionBody? body;
    if (handler is FunctionExpression) {
      kind = 'inline_closure';
      range = OffsetRange(callback.offset, callback.end);
      body = handler.body;
    } else if (handler is SimpleIdentifier) {
      kind = 'reference';
      reference = handler.name;
    } else if (handler is PropertyAccess && handler.target is ThisExpression) {
      kind = 'reference';
      reference = handler.propertyName.name;
    } else if (handler is PrefixedIdentifier) {
      kind = 'reference';
      reference = ctx.text(handler, max: 60);
    } else {
      kind = 'expression';
      range = OffsetRange(callback.offset, callback.end);
    }

    // A reference resolves only to a method declared in the same class.
    if (kind == 'reference' && reference != null && classCtx != null) {
      range = _methodRange(classCtx.declaring, reference);
      body = _methodBody(call.node, reference);
    }

    facts.interactions.add(RawInteraction(
      id: 'interaction:${location.file}:${location.line}:${location.column}:$callbackName',
      ownerClass: classCtx?.owner,
      declaringClass: classCtx?.declaring,
      widgetType: call.typeName,
      constructor: call.constructorName,
      callback: callbackName,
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
      onlyNavigates: body != null && _onlyNavigates(body),
      forwardsCallback:
          _forwardsOwnField(handler, classCtx?.declaring, call.node),
      icon: _icon(call),
      labelHint: _labelHint(call),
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

  /// Body of the method [name] in the class enclosing [node].
  FunctionBody? _methodBody(AstNode node, String name) {
    for (AstNode? n = node.parent; n != null; n = n.parent) {
      if (n is ClassDeclaration) {
        for (final member in n.body.members) {
          if (member is MethodDeclaration &&
              member.name.lexeme == name &&
              !member.isGetter &&
              !member.isSetter) {
            return member.body;
          }
        }
        return null;
      }
    }
    return null;
  }

  /// True when every statement of [body] is a navigation call.
  bool _onlyNavigates(FunctionBody body) {
    bool isNavigation(Expression e) {
      final inner = unwrap(e);
      final call = inner is AwaitExpression ? unwrap(inner.expression) : inner;
      return call is MethodInvocation && matchNavigationCall(call) != null;
    }

    if (body is ExpressionFunctionBody) return isNavigation(body.expression);
    if (body is BlockFunctionBody) {
      final statements = body.block.statements;
      return statements.isNotEmpty &&
          statements.every(
              (s) => s is ExpressionStatement && isNavigation(s.expression));
    }
    return false;
  }

  /// `onTap: onTap`, `onTap: widget.onTap`, `onTap: this.onTap` where the
  /// field is one of the detected callback names.
  bool _forwardsOwnField(
      Expression handler, String? declaringClass, AstNode node) {
    String? field;
    if (handler is SimpleIdentifier) {
      field = handler.name;
    } else if (handler is PropertyAccess && handler.target is ThisExpression) {
      field = handler.propertyName.name;
    } else if (handler is PrefixedIdentifier &&
        handler.prefix.name == 'widget') {
      field = handler.identifier.name;
    }
    if (field == null || !_forwardable.contains(field)) return false;
    if (handler is PrefixedIdentifier) return true; // State: widget.onTap
    // Must be a field of this class, not a local closure or method.
    if (declaringClass == null) return false;
    for (final c in facts.classes) {
      if (c.name == declaringClass) {
        return c.fields.containsKey(field) && !c.methods.containsKey(field);
      }
    }
    return false;
  }

  /// Literal text of a `Text('...')` passed as child / label / title.
  String? _label(ConstructorCall call) {
    for (final name in const ['child', 'label', 'title']) {
      final text = _textCall(call, name);
      final first = text?.positional.firstOrNull;
      if (first is SimpleStringLiteral) return first.value;
    }
    return null;
  }

  /// Static text in a non-literal label, for naming only (never part of an
  /// event key): the first branch of `Text(c ? 'Add to cart' : 'Sold out')`,
  /// or the leading words of `Text('Checkout · $total')`.
  String? _labelHint(ConstructorCall call) {
    for (final name in const ['child', 'label', 'title']) {
      final first = _textCall(call, name)?.positional.firstOrNull;
      if (first == null) continue;
      final value = unwrap(first);
      if (value is ConditionalExpression) {
        final then = unwrap(value.thenExpression);
        if (then is SimpleStringLiteral) return then.value;
      }
      if (value is StringInterpolation) {
        final head = value.elements.firstOrNull;
        if (head is InterpolationString) {
          final words = head.value
              .replaceAll(RegExp(r'[^A-Za-z0-9 ]+'), ' ')
              .trim()
              .replaceAll(RegExp(r'\s+'), ' ');
          if (words.isNotEmpty) return words;
        }
      }
    }
    return null;
  }

  ConstructorCall? _textCall(ConstructorCall call, String argument) {
    final arg = call.namedArgument(argument);
    if (arg == null) return null;
    final text = constructorCallOf(unwrap(arg));
    if (text == null ||
        text.typeName != 'Text' ||
        text.constructorName != null) {
      return null;
    }
    return text;
  }

  /// `Icons.add` in `icon: Icon(Icons.add)`, or in `child:` when the child
  /// is itself an `Icon`, without style suffixes (`favorite_border` gives
  /// `favorite`). Icons deeper inside a child are content, not the control.
  String? _icon(ConstructorCall call) {
    for (final name in const ['icon', 'child']) {
      final arg = call.namedArgument(name);
      if (arg == null) continue;
      if (name == 'child' &&
          constructorCallOf(unwrap(arg))?.typeName != 'Icon') {
        continue;
      }
      final finder = _IconFinder();
      arg.accept(finder);
      final icon = finder.name;
      if (icon != null) {
        return icon.replaceFirst(
            RegExp(r'_(outlined|outline|border|rounded|sharp|solid)$'), '');
      }
    }
    return null;
  }
}

class _IconFinder extends RecursiveAstVisitor<void> {
  String? name;

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    final prefix = node.prefix.name;
    if (name == null && (prefix == 'Icons' || prefix == 'CupertinoIcons')) {
      name = node.identifier.name;
    }
    super.visitPrefixedIdentifier(node);
  }
}
