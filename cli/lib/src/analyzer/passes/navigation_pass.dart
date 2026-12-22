import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../ast/ast_support.dart';
import '../ast/destination.dart';
import '../ast/navigation_call.dart';
import '../model/findings.dart';
import 'raw_facts.dart';

/// Finds navigation operations and records where they point, as written.
/// Resolution against project classes and route tables happens later.
class NavigationPass extends RecursiveAstVisitor<void> {
  NavigationPass(this.ctx, this.facts) : _extractor = DestinationExtractor(ctx);

  final FileContext ctx;
  final FileFacts facts;
  final DestinationExtractor _extractor;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final call = matchNavigationCall(node);
    if (call != null) _record(call);
    super.visitMethodInvocation(node);
  }

  void _record(NavigationCall call) {
    final node = call.node;
    final classCtx = classContextOf(node);
    final callCondition = enclosingCondition(node, ctx);
    final location = ctx.locationOf(node);
    final baseId = 'nav:${location.file}:${location.line}:${location.column}';

    final destinations = _destinations(call, classCtx);
    for (var i = 0; i < destinations.length; i++) {
      final d = destinations[i];
      final condition = switch ((callCondition, d.condition)) {
        (null, final c) => c,
        (final c, null) => c,
        (final a, final b) => '$a && $b',
      };
      facts.navigation.add(RawNavigation(
        // Several destinations can come from one call (ternary in a builder).
        id: destinations.length == 1 ? baseId : '$baseId#${i + 1}',
        ownerClass: classCtx?.owner,
        declaringClass: classCtx?.declaring,
        method: call.method,
        action: call.action,
        destination: d.destination,
        condition: condition,
        detectionMethod: call.detectionMethod,
        baseConfidence: call.confidence,
        location: location,
        range: OffsetRange(node.offset, node.end),
        hasResult: call.hasResult,
      ));
    }
  }

  List<ConditionalDestination> _destinations(
      NavigationCall call, ClassContext? classCtx) {
    if (call.action == NavigationAction.pop) {
      return const [ConditionalDestination(NoDestination(), null)];
    }

    final route = call.routeExpression;
    if (route != null) return _extractor.fromRouteExpression(route);

    final name = call.nameExpression;
    if (name != null) {
      final key =
          RouteKey.fromExpression(name, ctx, ownerClass: classCtx?.declaring);
      if (key == null) {
        return [
          ConditionalDestination(
            UnknownDestination(
              reason:
                  'route ${call.lookupByName ? 'name' : 'path'} is not a string literal or constant',
              expression: ctx.text(name),
            ),
            null,
          ),
        ];
      }
      return [
        ConditionalDestination(
            RouteDestination(key: key, byName: call.lookupByName), null)
      ];
    }

    return const [
      ConditionalDestination(
        UnknownDestination(
            reason: 'destination argument is missing', expression: null),
        null,
      ),
    ];
  }
}
