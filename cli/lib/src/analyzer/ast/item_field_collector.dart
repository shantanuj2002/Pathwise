import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../model/findings.dart';
import 'ast_support.dart';

/// Decides whether a name chain such as `[option, symbol]` reads a field of
/// interest. Returns the group the read belongs to and how many leading
/// segments to drop to get the field path, or null to ignore the chain.
typedef ReadMatcher = ({String key, int skip})? Function(List<String> segments);

/// Collects reads of the form `a.b.c` and `a['key']` below [body] that
/// [match] accepts, grouped by the key [match] returns.
///
/// Each distinct access is reported once per group. `displayed` is true when
/// any occurrence is inside `Text(...)`, `SelectableText(...)`, `TextSpan(...)`
/// or a string interpolation. Only syntax is inspected; nothing is evaluated.
class FieldReadCollector extends RecursiveAstVisitor<void> {
  FieldReadCollector(this.ctx, this.body, this.match);

  static const _textWidgets = {'Text', 'SelectableText', 'TextSpan'};

  final FileContext ctx;
  final AstNode body;
  final ReadMatcher match;

  /// Group key to reads, keyed by the access's source text.
  final groups = <String, Map<String, ItemField>>{};

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    _plainChain(node);
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    _plainChain(node);
    super.visitPropertyAccess(node);
  }

  @override
  void visitIndexExpression(IndexExpression node) {
    final index = node.index;
    final target = node.target;
    if (target != null && index is SimpleStringLiteral) {
      final segments = _segments(target);
      final hit = segments == null ? null : match([...segments, '']);
      // The matcher sees a chain one segment longer than the target so that
      // `item['k']` is treated like `item.k`.
      if (segments != null && hit != null && hit.skip == segments.length) {
        _add(hit.key, ctx.text(node, max: 100), index.value, node,
            bindable: false);
      }
    }
    super.visitIndexExpression(node);
  }

  void _plainChain(Expression node) {
    // Only the longest chain counts: `option.price` inside `option.price.amount`
    // is skipped.
    final parent = node.parent;
    if (parent is PropertyAccess && identical(parent.target, node)) return;

    final segments = _segments(node);
    if (segments == null) return;
    final hit = match(segments);
    if (hit == null || segments.length <= hit.skip) return;
    _add(hit.key, ctx.text(node, max: 100), segments.skip(hit.skip).join('.'),
        node,
        bindable: true);
  }

  /// `a.b.c` as [a, b, c]; null when the chain contains anything but names.
  List<String>? _segments(Expression node) {
    if (node is SimpleIdentifier) return [node.name];
    if (node is PrefixedIdentifier) {
      return [node.prefix.name, node.identifier.name];
    }
    if (node is PropertyAccess) {
      final target = node.target;
      if (target == null) return null;
      final inner = _segments(target);
      return inner == null ? null : [...inner, node.propertyName.name];
    }
    return null;
  }

  void _add(String key, String expression, String path, AstNode node,
      {required bool bindable}) {
    final group = groups.putIfAbsent(key, () => {});
    final displayed = _isDisplayed(node);
    final existing = group[expression];
    group[expression] = ItemField(
      expression: expression,
      path: path,
      displayed: displayed || (existing?.displayed ?? false),
      bindable: bindable,
    );
  }

  bool _isDisplayed(AstNode node) {
    for (AstNode? n = node.parent;
        n != null && !identical(n, body);
        n = n.parent) {
      if (n is InterpolationExpression) return true;
      final call = constructorCallOf(n);
      if (call != null && _textWidgets.contains(call.typeName)) return true;
    }
    return false;
  }
}

/// Fields read from the variable named [root] anywhere below [body].
List<ItemField> collectItemFields(FileContext ctx, String root, AstNode body) {
  final collector = FieldReadCollector(
    ctx,
    body,
    (segments) => segments.first == root ? (key: root, skip: 1) : null,
  );
  body.accept(collector);
  return collector.groups[root]?.values.toList() ?? const [];
}
