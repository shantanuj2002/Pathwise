import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../ast/ast_support.dart';
import '../model/common.dart';
import '../model/findings.dart';
import 'raw_facts.dart';

/// Finds explicit `JourneySDK.trackAction('name', properties: {...})` calls
/// already present in source. The event name must be a string literal; names
/// built from runtime values are reported as unresolved, never expanded.
class TrackingCallPass extends RecursiveAstVisitor<void> {
  TrackingCallPass(this.ctx, this.facts);

  final FileContext ctx;
  final FileFacts facts;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final target = node.target;
    if (target is SimpleIdentifier &&
        target.name == 'JourneySDK' &&
        node.methodName.name == 'trackAction') {
      _record(node);
    }
    super.visitMethodInvocation(node);
  }

  void _record(MethodInvocation node) {
    final location = ctx.locationOf(node);
    final id = 'tracking:${location.file}:${location.line}:${location.column}';
    final first = positionalArgumentsOf(node.argumentList).firstOrNull;
    final name = first is SimpleStringLiteral ? first.value : null;

    String? unresolvedId;
    if (name == null) {
      unresolvedId =
          'unresolved:event_name:${location.file}:${location.line}:${location.column}';
      facts.unresolved.add(UnresolvedFinding(
        id: unresolvedId,
        kind: 'event_name',
        reason: first == null
            ? 'trackAction call has no event name argument'
            : 'event name is not a string literal (${ctx.text(first, max: 60)}); names are not built from runtime values',
        relatedIds: [id],
        candidates: const [],
        location: location,
      ));
    }

    final properties = <String, String>{};
    final expressions = <String, String>{};
    var analyzed = true;
    final propertiesArg = namedArgumentOf(node.argumentList, 'properties');
    if (propertiesArg != null) {
      final map = unwrap(propertiesArg);
      if (map is SetOrMapLiteral) {
        for (final element in map.elements) {
          if (element is MapLiteralEntry &&
              element.key is SimpleStringLiteral) {
            final key = (element.key as SimpleStringLiteral).value;
            properties[key] = _typeHint(element.value);
            expressions[key] = ctx.text(element.value, max: 120);
          } else {
            analyzed = false; // Spread, collection-if, or non-literal key.
          }
        }
      } else {
        analyzed = false;
      }
    }

    facts.trackingCalls.add(RawTrackingCall(
      id: id,
      ownerClass: classContextOf(node)?.owner,
      eventName: name,
      propertyTypes: properties,
      propertyExpressions: expressions,
      propertiesAnalyzed: analyzed,
      location: location,
      offset: node.offset,
      confidence: name == null ? Confidence.low : Confidence.high,
      unresolvedId: unresolvedId,
    ));
  }

  /// Type from a literal value. Anything else is `unknown`: without type
  /// resolution the type of `option.strikePrice` cannot be known.
  String _typeHint(Expression value) {
    final e = unwrap(value);
    if (e is IntegerLiteral || e is DoubleLiteral) return 'number';
    if (e is SimpleStringLiteral ||
        e is StringInterpolation ||
        e is AdjacentStrings) {
      return 'string';
    }
    if (e is BooleanLiteral) return 'boolean';
    if (e is PrefixExpression &&
        e.operator.lexeme == '-' &&
        (e.operand is IntegerLiteral || e.operand is DoubleLiteral)) {
      return 'number';
    }
    return 'unknown';
  }
}
