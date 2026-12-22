import 'package:flutter/foundation.dart';

/// Event types of schema 1.0 (`shared/event-schema/event.schema.json`).
enum PathwiseEventType {
  sessionStart('session_start'),
  sessionEnd('session_end'),
  screenView('screen_view'),
  action('action'),
  lifecycle('lifecycle');

  const PathwiseEventType(this.wire);

  /// Value written to the `type` field.
  final String wire;

  static PathwiseEventType? fromWire(String value) {
    for (final t in values) {
      if (t.wire == value) return t;
    }
    return null;
  }
}

/// `navigation.action` on a `screen_view` event.
enum NavigationAction { push, pop, replace, remove }

@immutable
class NavigationInfo {
  const NavigationInfo({
    required this.action,
    this.previousScreenId,
    this.previousRouteName,
  });

  final NavigationAction action;
  final String? previousScreenId;
  final String? previousRouteName;

  Map<String, Object?> toJson() => {
        'action': action.name,
        'previous_screen_id': previousScreenId,
        'previous_route_name': previousRouteName,
      };

  static NavigationInfo fromJson(Map<String, Object?> json) => NavigationInfo(
        action: NavigationAction.values.byName(json['action']! as String),
        previousScreenId: json['previous_screen_id'] as String?,
        previousRouteName: json['previous_route_name'] as String?,
      );
}

/// One runtime event. Serialization only; knows nothing about storage.
@immutable
class PathwiseEvent {
  const PathwiseEvent({
    required this.eventId,
    required this.type,
    required this.name,
    required this.sessionId,
    required this.sequence,
    required this.timestamp,
    required this.applicationId,
    required this.manifestVersion,
    this.screenId,
    this.routeName,
    this.navigation,
    this.properties,
    this.sdkVersion,
    this.schemaVersion = currentSchemaVersion,
  });

  static const String currentSchemaVersion = '1.0';

  final String schemaVersion;
  final String eventId;
  final PathwiseEventType type;
  final String name;
  final String sessionId;
  final int sequence;

  /// Always UTC.
  final DateTime timestamp;
  final String applicationId;
  final int? manifestVersion;
  final String? screenId;
  final String? routeName;
  final NavigationInfo? navigation;

  /// Flat map of `String`, `num`, `bool` or `null` values.
  final Map<String, Object?>? properties;
  final String? sdkVersion;

  /// Field order follows the schema. Optional fields are omitted when null,
  /// except `screen_id` and `route_name` on screen views and actions, where
  /// an explicit null says "not known".
  Map<String, Object?> toJson() {
    final json = <String, Object?>{
      'schema_version': schemaVersion,
      'event_id': eventId,
      'type': type.wire,
      'name': name,
      'session_id': sessionId,
      'sequence': sequence,
      'timestamp': formatTimestamp(timestamp),
      'application_id': applicationId,
      'manifest_version': manifestVersion,
    };
    final screenScoped =
        type == PathwiseEventType.screenView || type == PathwiseEventType.action;
    if (screenScoped || screenId != null) json['screen_id'] = screenId;
    if (screenScoped || routeName != null) json['route_name'] = routeName;
    if (navigation != null) json['navigation'] = navigation!.toJson();
    if (properties != null && properties!.isNotEmpty) {
      json['properties'] = properties;
    }
    if (sdkVersion != null) json['sdk_version'] = sdkVersion;
    return json;
  }

  /// Throws [FormatException] for a document that is not a 1.x event.
  static PathwiseEvent fromJson(Map<String, Object?> json) {
    final version = json['schema_version'];
    if (version is! String || !version.startsWith('1.')) {
      throw FormatException('Unsupported event schema_version: $version');
    }
    final type = PathwiseEventType.fromWire(json['type'] as String? ?? '');
    if (type == null) {
      throw FormatException('Unknown event type: ${json['type']}');
    }
    final navigation = json['navigation'];
    final properties = json['properties'];
    return PathwiseEvent(
      schemaVersion: version,
      eventId: json['event_id']! as String,
      type: type,
      name: json['name']! as String,
      sessionId: json['session_id']! as String,
      sequence: json['sequence']! as int,
      timestamp: DateTime.parse(json['timestamp']! as String).toUtc(),
      applicationId: json['application_id']! as String,
      manifestVersion: json['manifest_version'] as int?,
      screenId: json['screen_id'] as String?,
      routeName: json['route_name'] as String?,
      navigation: navigation is Map
          ? NavigationInfo.fromJson(navigation.cast<String, Object?>())
          : null,
      properties: properties is Map ? properties.cast<String, Object?>() : null,
      sdkVersion: json['sdk_version'] as String?,
    );
  }

  /// `2025-01-15T10:00:00.120Z`: UTC with milliseconds.
  static String formatTimestamp(DateTime time) {
    final iso = time.toUtc().toIso8601String(); // ...THH:MM:SS.mmm[uuu]Z
    final dot = iso.indexOf('.');
    return dot == -1 ? iso : '${iso.substring(0, dot + 4)}Z';
  }

  @override
  String toString() => 'PathwiseEvent(${type.wire} $name #$sequence)';
}
