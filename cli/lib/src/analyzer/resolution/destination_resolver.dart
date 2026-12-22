import '../ast/destination.dart';
import '../model/common.dart';
import '../model/findings.dart';
import '../passes/raw_facts.dart';
import 'project_index.dart';

/// Routes and navigation operations after resolution, before screen
/// attribution. [unresolved] holds findings generated while resolving.
class ResolvedDestinations {
  const ResolvedDestinations({
    required this.routes,
    required this.navigation,
    required this.unresolved,
  });

  final List<RouteFinding> routes;
  final List<NavigationFinding> navigation;
  final List<UnresolvedFinding> unresolved;
}

/// Turns raw route registrations and navigation operations into findings by
/// looking destinations up in the project. Nothing is guessed: ambiguous or
/// missing targets become [UnresolvedFinding]s.
class DestinationResolver {
  DestinationResolver(this.index, {required this.hasDynamicRoutes});

  final ProjectIndex index;

  /// True when the project builds routes at runtime (`onGenerateRoute`), which
  /// explains why a named route may be missing from the static tables.
  final bool hasDynamicRoutes;

  final _unresolved = <UnresolvedFinding>[];

  ResolvedDestinations resolve(
      List<RawRoute> rawRoutes, List<RawNavigation> rawNavigation) {
    final routes = [for (final r in rawRoutes) _resolveRoute(r)];
    final navigation = [
      for (final n in rawNavigation) _resolveNavigation(n, routes)
    ];
    return ResolvedDestinations(
        routes: routes, navigation: navigation, unresolved: _unresolved);
  }

  // Routes

  RouteFinding _resolveRoute(RawRoute raw) {
    final path = _routePath(raw);
    final nameKey = raw.name == null ? null : index.resolveKey(raw.name!);
    final name = nameKey != null && nameKey.isLiteral ? nameKey.literal : null;

    String? screen;
    String? expression;
    String? unresolvedId;
    var status = DestinationStatus.resolved;
    var confidence = Confidence.high;

    final destination = raw.destination;
    switch (destination) {
      case ClassDestination():
        expression = destination.expression;
        final resolution = index.resolveClass(destination.className,
            raw.location.file, destination.innerClassNames);
        if (resolution.resolved) {
          screen = resolution.declaration!.name;
        } else {
          status = DestinationStatus.unresolved;
          unresolvedId = _addUnresolved('route_target', raw.id,
              resolution.reason!, resolution.candidates, raw.location);
        }
      case UnknownDestination():
        expression = destination.expression;
        if (!raw.destinationExpected) {
          status = DestinationStatus.notApplicable;
        } else {
          status = DestinationStatus.unresolved;
          unresolvedId = _addUnresolved('route_target', raw.id,
              destination.reason, destination.candidates, raw.location);
        }
      case RouteDestination() || NoDestination():
        status = DestinationStatus.notApplicable;
    }

    if (status == DestinationStatus.unresolved) {
      confidence = Confidence.low;
    } else if (status == DestinationStatus.notApplicable) {
      confidence = Confidence.medium;
    } else if (path.value == null && raw.kind != RouteKind.pageRoute) {
      // The screen is known but the route path could not be read.
      confidence = Confidence.medium;
      unresolvedId ??= _addUnresolved(
          'route_target', raw.id, path.problem!, const [], raw.location,
          suffix: 'path');
    }

    return RouteFinding(
      id: raw.id,
      kind: raw.kind,
      path: path.value,
      name: name,
      destinationScreen: screen,
      destinationExpression: expression,
      status: status,
      detectionMethod: raw.detectionMethod,
      location: raw.location,
      confidence: confidence,
      unresolvedId: unresolvedId,
    );
  }

  ({String? value, String? problem}) _routePath(RawRoute raw) {
    if (raw.pathChain.isEmpty) {
      return (
        value: null,
        problem: 'route path is not a string literal or resolvable constant'
      );
    }
    String? joined;
    for (final key in raw.pathChain) {
      final resolved = index.resolveKey(key);
      if (!resolved.ok) return (value: null, problem: resolved.problem);
      if (!resolved.isLiteral) {
        return (
          value: null,
          problem: 'route path contains interpolation (${key.raw})'
        );
      }
      final segment = resolved.literal;
      if (joined == null || segment.startsWith('/')) {
        joined = segment;
      } else {
        joined = '${joined.endsWith('/') ? joined : '$joined/'}$segment';
      }
    }
    return (value: _normalizePath(joined!), problem: null);
  }

  // Navigation

  NavigationFinding _resolveNavigation(
      RawNavigation raw, List<RouteFinding> routes) {
    String? screen;
    String? route;
    String? expression;
    String? resolutionMethod;
    String? unresolvedId;
    var status = DestinationStatus.resolved;
    var confidence = raw.baseConfidence;

    void fail(String reason, [List<String> candidates = const []]) {
      status = DestinationStatus.unresolved;
      confidence = Confidence.low;
      unresolvedId = _addUnresolved(
          'navigation_target', raw.id, reason, candidates, raw.location);
    }

    final destination = raw.destination;
    switch (destination) {
      case NoDestination():
        status = DestinationStatus.notApplicable;

      case ClassDestination():
        expression = destination.expression;
        final resolution = index.resolveClass(destination.className,
            raw.location.file, destination.innerClassNames);
        if (resolution.resolved) {
          screen = resolution.declaration!.name;
          resolutionMethod = 'page_route_builder';
          if (destination.wrapper != null) {
            // Found inside BlocProvider(child: ...) and the like: a known
            // pass-through, so a lookup rather than a direct construction.
            resolutionMethod = 'through_wrapper';
            if (confidence == Confidence.high) confidence = Confidence.medium;
          }
        } else {
          fail(resolution.reason!, resolution.candidates);
        }

      case UnknownDestination():
        expression = destination.expression;
        fail(destination.reason, destination.candidates);

      case RouteDestination():
        expression = destination.key.raw;
        final key = index.resolveKey(destination.key);
        if (!key.ok) {
          fail(key.problem!);
          break;
        }
        route = key.isLiteral ? key.literal : destination.key.raw;
        final lookup = _lookup(routes, key, byName: destination.byName);
        if (lookup.screens.length == 1 && lookup.unresolvedMatches == 0) {
          screen = lookup.screens.single;
          resolutionMethod =
              destination.byName ? 'route_table_name' : 'route_table_path';
          // Resolved through a lookup, not directly: never better than medium.
          if (confidence == Confidence.high) confidence = Confidence.medium;
        } else if (lookup.screens.isEmpty && lookup.unresolvedMatches == 0) {
          final what = destination.byName ? 'name' : 'path';
          // onGenerateRoute only feeds Navigator's named routes, not go_router.
          final viaNavigator = raw.detectionMethod.startsWith('navigator');
          fail('no route with $what "$route" found in static route tables'
              '${hasDynamicRoutes && viaNavigator ? '; the project also builds routes with onGenerateRoute, which is not analyzed' : ''}');
        } else if (lookup.screens.length > 1) {
          fail(
              'route "$route" matches several routes with different destinations',
              lookup.screens);
        } else {
          fail(
              'route "$route" matches a route whose destination is itself unresolved',
              lookup.screens);
        }
    }

    final location = raw.location;
    return NavigationFinding(
      id: raw.id,
      sourceClass: raw.ownerClass,
      sourceScreen: null, // Attributed after screen classification.
      navigationMethod: raw.method,
      action: raw.action,
      destinationScreen: screen,
      destinationRoute: route,
      destinationExpression: expression,
      destinationStatus: status,
      resolutionMethod: resolutionMethod,
      condition: raw.condition,
      interactionIds: raw.interactionIds,
      detectionMethod: raw.detectionMethod,
      location: location,
      confidence: confidence,
      unresolvedId: unresolvedId,
    );
  }

  ({List<String> screens, int unresolvedMatches}) _lookup(
    List<RouteFinding> routes,
    ResolvedKey key, {
    required bool byName,
  }) {
    final screens = <String>{};
    var unresolved = 0;
    for (final r in routes) {
      final matches = byName
          ? key.isLiteral && r.name == key.literal
          : r.path != null && _pathMatches(r.path!, key);
      if (!matches) continue;
      if (r.destinationScreen == null) {
        unresolved++;
      } else {
        screens.add(r.destinationScreen!);
      }
    }
    return (screens: screens.toList()..sort(), unresolvedMatches: unresolved);
  }

  bool _pathMatches(String routePath, ResolvedKey requested) {
    if (requested.isLiteral) {
      return _segmentsMatch(routePath, _normalizePath(requested.literal));
    }
    // Interpolation stands for one unknown segment piece.
    final pattern = requested.parts!.map(RegExp.escape).join('[^/]+');
    return RegExp('^$pattern\$').hasMatch(routePath);
  }

  /// Compares paths segment by segment; `:param` segments match anything.
  bool _segmentsMatch(String routePath, String requested) {
    final a = routePath.split('/');
    final b = requested.split('/');
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].startsWith(':') && b[i].isNotEmpty) continue;
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Drops query, fragment and trailing slash.
  String _normalizePath(String path) {
    var p = path;
    final cut = p.indexOf(RegExp(r'[?#]'));
    if (cut >= 0) p = p.substring(0, cut);
    if (p.length > 1 && p.endsWith('/')) p = p.substring(0, p.length - 1);
    return p;
  }

  String _addUnresolved(
    String kind,
    String relatedId,
    String reason,
    List<String> candidates,
    SourceLocation location, {
    String? suffix,
  }) {
    final prefix = relatedId.split(':').first;
    final id =
        'unresolved:$kind:${relatedId.substring(prefix.length + 1)}${suffix == null ? '' : '#$suffix'}';
    _unresolved.add(UnresolvedFinding(
      id: id,
      kind: kind,
      reason: reason,
      relatedIds: [relatedId],
      candidates: candidates,
      location: location,
    ));
    return id;
  }
}
