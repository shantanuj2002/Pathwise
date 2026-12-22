import 'package:flutter/foundation.dart';

/// The parts of an approved manifest the SDK needs. Unknown fields are
/// ignored (`docs/manifest-spec.md`).
@immutable
class Manifest {
  const Manifest({
    required this.manifestVersion,
    required this.applicationId,
    required this.screens,
    required this.routes,
  });

  final int manifestVersion;
  final String applicationId;
  final List<ManifestScreen> screens;
  final List<ManifestRoute> routes;

  /// Throws [FormatException] when a required field is missing or has the
  /// wrong type.
  static Manifest fromJson(Map<String, Object?> json) {
    final version = json['manifest_version'];
    final application = json['application'];
    if (version is! int ||
        application is! Map ||
        application['id'] is! String) {
      throw const FormatException(
          'Manifest needs integer manifest_version and application.id');
    }
    List<Map<String, Object?>> list(String key) {
      final value = json[key];
      if (value == null) return const [];
      if (value is! List) {
        throw FormatException('Manifest "$key" must be a list');
      }
      return [
        for (final item in value)
          if (item is Map) item.cast<String, Object?>()
      ];
    }

    return Manifest(
      manifestVersion: version,
      applicationId: application['id'] as String,
      screens: [
        for (final s in list('screens'))
          if (s['id'] is String)
            ManifestScreen(id: s['id']! as String, name: s['name'] as String?)
      ],
      routes: [
        for (final r in list('routes'))
          if (r['path'] is String)
            ManifestRoute(
                path: r['path']! as String, screenId: r['screen_id'] as String?)
      ],
    );
  }

  String? screenIdForRoute(String routeName) {
    for (final route in routes) {
      if (route.path == routeName) return route.screenId;
    }
    return null;
  }

  /// Screen whose Dart class name is [className].
  String? screenIdForClass(String className) {
    for (final screen in screens) {
      if (screen.name == className) return screen.id;
    }
    return null;
  }
}

@immutable
class ManifestScreen {
  const ManifestScreen({required this.id, this.name});

  final String id;

  /// Dart class name, for example `HomeScreen`.
  final String? name;
}

@immutable
class ManifestRoute {
  const ManifestRoute({required this.path, this.screenId});

  final String path;
  final String? screenId;
}
