import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../ast/ast_support.dart';
import '../ast/destination.dart';
import '../ast/navigation_call.dart';
import '../model/findings.dart';
import 'raw_facts.dart';

const _appTypes = {'MaterialApp', 'CupertinoApp', 'WidgetsApp'};

/// Finds route registrations: `MaterialApp(routes:, home:)`, `GoRoute(...)`
/// and standalone page routes.
class RoutePass extends RecursiveAstVisitor<void> {
  RoutePass(this.ctx, this.facts) : _extractor = DestinationExtractor(ctx);

  final FileContext ctx;
  final FileFacts facts;
  final DestinationExtractor _extractor;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _visitCall(node);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _visitCall(node);
    super.visitInstanceCreationExpression(node);
  }

  void _visitCall(AstNode node) {
    final call = constructorCallOf(node);
    if (call == null) return;

    if (_appTypes.contains(call.typeName)) {
      _visitApp(call);
    } else if (call.typeName == 'GoRoute' && call.constructorName == null) {
      _visitGoRoute(call);
    } else if (call.constructorName == null &&
        DestinationExtractor.isPageRoute(node as Expression) &&
        !_isNavigatorArgument(node)) {
      _visitStandalonePageRoute(call);
    }
  }

  void _visitApp(ConstructorCall call) {
    final home = call.namedArgument('home');
    if (home != null) {
      final location = ctx.locationOf(home);
      facts.routes.add(RawRoute(
        id: 'route:${location.file}:${location.line}:${location.column}',
        kind: RouteKind.home,
        pathChain: [
          const RouteKey(parts: ['/'], constRefs: [], raw: "'/'")
        ],
        name: null,
        destination: _single(_extractor.fromWidget(home), ctx.text(home)),
        detectionMethod: 'app_home',
        location: location,
        destinationExpected: true,
      ));
    }

    final routes = call.namedArgument('routes');
    if (routes != null) _visitRoutesMap(routes);

    for (final dynamicArg in const [
      'onGenerateRoute',
      'onGenerateInitialRoutes'
    ]) {
      final arg = call.namedArgument(dynamicArg);
      if (arg == null) continue;
      final location = ctx.locationOf(arg);
      facts.unresolved.add(UnresolvedFinding(
        id: 'unresolved:dynamic_route:${location.file}:${location.line}:${location.column}',
        kind: 'dynamic_route',
        reason:
            '$dynamicArg builds routes at runtime; routes created there are not matched by name.',
        relatedIds: const [],
        candidates: const [],
        location: location,
      ));
    }
  }

  void _visitRoutesMap(Expression routes) {
    final map = unwrap(routes);
    if (map is! SetOrMapLiteral) {
      final location = ctx.locationOf(map);
      facts.unresolved.add(UnresolvedFinding(
        id: 'unresolved:route_target:${location.file}:${location.line}:${location.column}',
        kind: 'route_target',
        reason:
            'routes: is not a map literal (${ctx.text(map, max: 60)}); its entries are not analyzed.',
        relatedIds: const [],
        candidates: const [],
        location: location,
      ));
      return;
    }
    final owner = classContextOf(map)?.declaring;
    for (final element in map.elements) {
      if (element is! MapLiteralEntry) continue;
      final location = ctx.locationOf(element.key);
      final key = RouteKey.fromExpression(element.key, ctx, ownerClass: owner);
      facts.routes.add(RawRoute(
        id: 'route:${location.file}:${location.line}:${location.column}',
        kind: RouteKind.namedRoutesMap,
        pathChain: key == null ? const [] : [key],
        name: null,
        destination: key == null
            ? UnknownDestination(
                reason: 'route key is not a string literal or constant',
                expression: ctx.text(element.key))
            : _single(
                _extractor.fromBuilder(element.value), ctx.text(element.value)),
        detectionMethod: 'app_routes_map',
        location: location,
        destinationExpected: true,
      ));
    }
  }

  void _visitGoRoute(ConstructorCall call) {
    final owner = classContextOf(call.node)?.declaring;
    final chain = <RouteKey>[];
    var pathKnown = true;

    // Ancestor GoRoutes, outermost first.
    final ancestors = <ConstructorCall>[];
    for (AstNode? n = call.node.parent; n != null; n = n.parent) {
      final parentCall = constructorCallOf(n);
      if (parentCall != null && parentCall.typeName == 'GoRoute') {
        ancestors.add(parentCall);
      }
    }
    for (final ancestor in ancestors.reversed) {
      final path = ancestor.namedArgument('path');
      final key = path == null
          ? null
          : RouteKey.fromExpression(path, ctx, ownerClass: owner);
      if (key == null) {
        pathKnown = false;
      } else {
        chain.add(key);
      }
    }
    final pathExpr = call.namedArgument('path');
    final ownKey = pathExpr == null
        ? null
        : RouteKey.fromExpression(pathExpr, ctx, ownerClass: owner);
    if (ownKey == null) {
      pathKnown = false;
    } else {
      chain.add(ownKey);
    }

    final nameExpr = call.namedArgument('name');
    final nameKey = nameExpr == null
        ? null
        : RouteKey.fromExpression(nameExpr, ctx, ownerClass: owner);

    final builder =
        call.namedArgument('builder') ?? call.namedArgument('pageBuilder');
    final DestinationRef destination;
    if (builder == null) {
      destination = const UnknownDestination(
          reason: 'GoRoute has no builder or pageBuilder', expression: null);
    } else {
      destination = _single(_extractor.fromBuilder(builder), ctx.text(builder));
    }

    final location = ctx.locationOf(call.node);
    facts.routes.add(RawRoute(
      id: 'route:${location.file}:${location.line}:${location.column}',
      kind: RouteKind.goRoute,
      // An unreadable path anywhere in the chain makes the full path unknown.
      pathChain: pathKnown ? chain : const [],
      name: nameKey,
      destination: destination,
      detectionMethod: 'go_route',
      location: location,
      destinationExpected: builder != null,
    ));
  }

  void _visitStandalonePageRoute(ConstructorCall call) {
    final location = ctx.locationOf(call.node);
    final destinations =
        _extractor.fromRouteExpression(call.node as Expression);

    // `settings: RouteSettings(name: '/x')` gives the route a path.
    RouteKey? key;
    final settings = call.namedArgument('settings');
    if (settings != null) {
      final settingsCall = constructorCallOf(unwrap(settings));
      final name = settingsCall?.namedArgument('name');
      if (name != null) {
        key = RouteKey.fromExpression(name, ctx,
            ownerClass: classContextOf(call.node)?.declaring);
      }
    }

    facts.routes.add(RawRoute(
      id: 'route:${location.file}:${location.line}:${location.column}',
      kind: RouteKind.pageRoute,
      pathChain: key == null ? const [] : [key],
      name: null,
      destination: _single(destinations, ctx.text(call.node)),
      detectionMethod: 'page_route_literal',
      location: location,
      destinationExpected: true,
    ));
  }

  /// True when [node] is a direct argument of a recognized navigation call;
  /// the navigation pass already covers that case.
  bool _isNavigatorArgument(AstNode node) {
    final list = node.parent;
    final invocation = list?.parent;
    return list is ArgumentList &&
        invocation is MethodInvocation &&
        matchNavigationCall(invocation) != null;
  }

  /// Collapses builder results into one destination. Several different
  /// destinations are not guessed between; they are reported as candidates.
  DestinationRef _single(
      List<ConditionalDestination> destinations, String expression) {
    if (destinations.length == 1) return destinations.first.destination;
    final names = <String>{};
    for (final d in destinations) {
      final destination = d.destination;
      if (destination is ClassDestination) names.add(destination.className);
    }
    return UnknownDestination(
      reason: 'builder can return different widgets depending on a condition',
      expression: expression,
      candidates: names.toList(),
    );
  }
}
