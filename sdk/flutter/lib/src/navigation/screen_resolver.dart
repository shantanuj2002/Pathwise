import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../storage/manifest.dart';

/// How a route is reported.
@immutable
class ResolvedScreen {
  const ResolvedScreen({required this.name, this.screenId, this.routeName});

  /// `name` of the `screen_view` event: the manifest screen id, else the
  /// route name, else an id derived from the screen widget's class.
  final String name;

  /// Manifest screen id. Null when the route is not in the manifest.
  final String? screenId;

  /// Raw `RouteSettings.name`.
  final String? routeName;
}

/// Name used when nothing is known about a route.
const String unknownScreenName = 'unknown_screen';

/// Maps routes to screens.
///
/// Order: manifest route table (by route name), manifest screen list (by
/// widget class name), raw route name, then the widget class name turned
/// into a screen id with the same rule as the CLI (`ProductDetailScreen`
/// becomes `product_detail`), so names stay stable once a manifest exists.
class ScreenResolver {
  const ScreenResolver({required this.inferFromBuilder});

  final bool inferFromBuilder;

  /// Pages count as screens. Dialogs and bottom sheets (`PopupRoute`) only
  /// count when the manifest maps their route name.
  bool isScreen(Route<dynamic> route, Manifest? manifest) {
    if (route is PageRoute) return true;
    final name = route.settings.name;
    return name != null && manifest?.screenIdForRoute(name) != null;
  }

  ResolvedScreen resolve(Route<dynamic> route, Manifest? manifest) {
    final routeName = route.settings.name;
    String? screenId;
    if (manifest != null && routeName != null) {
      screenId = manifest.screenIdForRoute(routeName);
    }
    String? className;
    if (screenId == null && inferFromBuilder) {
      className = widgetClassOf(route);
      if (manifest != null && className != null) {
        screenId = manifest.screenIdForClass(className);
      }
    }
    final String name;
    if (screenId != null) {
      name = screenId;
    } else if (manifest != null && routeName != null) {
      name = routeName; // A manifest exists but does not know this route.
    } else if (className != null) {
      name = deriveScreenId(className);
    } else {
      name = routeName ?? unknownScreenName;
    }
    return ResolvedScreen(name: name, screenId: screenId, routeName: routeName);
  }

  /// Class name of the widget a `MaterialPageRoute` or `CupertinoPageRoute`
  /// builds, without type arguments. Null when it cannot be determined.
  static String? widgetClassOf(Route<dynamic> route) {
    final WidgetBuilder builder;
    if (route is MaterialPageRoute) {
      builder = route.builder;
    } else if (route is CupertinoPageRoute) {
      builder = route.builder;
    } else {
      return null;
    }
    final context = route.navigator?.context;
    if (context == null) return null;
    try {
      final type = builder(context).runtimeType.toString();
      final generic = type.indexOf('<');
      return generic == -1 ? type : type.substring(0, generic);
    } on Object {
      return null; // The builder needs something only available during build.
    }
  }
}

/// Same rule as the CLI (`cli/lib/src/manifest/screen_id.dart`): drop a
/// trailing `Screen` or `Page`, then snake_case.
String deriveScreenId(String className) {
  var name = className.replaceFirst(RegExp(r'^_+'), '');
  final stripped = name.replaceFirst(RegExp(r'(Screen|Page)$'), '');
  if (stripped.isNotEmpty) name = stripped;
  var s = name
      .replaceAllMapped(
          RegExp(r'([A-Z]+)([A-Z][a-z])'), (m) => '${m[1]}_${m[2]}')
      .replaceAllMapped(RegExp(r'([a-z0-9])([A-Z])'), (m) => '${m[1]}_${m[2]}')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  if (s.isEmpty || !RegExp(r'^[a-z]').hasMatch(s)) s = 'x$s';
  return s;
}
