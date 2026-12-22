import '../events/pathwise_event.dart';
import '../version.dart';

/// Turns a [PathwiseEvent] into a PostHog event, or returns null for events
/// PostHog does not need (`session_start`, `session_end`: PostHog builds
/// sessions from `$session_id`).
///
/// - `screen_view` becomes `$screen` with `$screen_name`, so PostHog's
///   mobile reports (paths, screen trends) work.
/// - `action` keeps its name and properties; the current screen is added as
///   `$screen_name`.
/// - `lifecycle` becomes `Application Opened` / `Application Backgrounded`,
///   the names PostHog's own mobile SDKs use.
/// - The event id becomes PostHog's `uuid`, so a retried upload is not
///   counted twice.
Map<String, Object?>? toPostHogEvent(
  PathwiseEvent event, {
  required String distinctId,
  required String? screenName,
  required String os,
}) {
  final String name;
  final properties = <String, Object?>{};
  switch (event.type) {
    case PathwiseEventType.sessionStart:
    case PathwiseEventType.sessionEnd:
      return null;
    case PathwiseEventType.screenView:
      name = r'$screen';
      properties[r'$screen_name'] = event.name;
      final nav = event.navigation;
      if (nav != null) {
        properties['pathwise_navigation'] = nav.action.name;
        final previous = nav.previousScreenId ?? nav.previousRouteName;
        if (previous != null) properties['pathwise_previous_screen'] = previous;
      }
    case PathwiseEventType.action:
      name = event.name;
      properties.addAll(event.properties ?? const {});
      if (screenName != null) properties[r'$screen_name'] = screenName;
    case PathwiseEventType.lifecycle:
      if (event.name == 'foreground') {
        name = 'Application Opened';
        properties['from_background'] = true;
      } else {
        name = 'Application Backgrounded';
      }
  }
  properties.addAll({
    r'$session_id': event.sessionId,
    r'$lib': 'pathwise',
    r'$lib_version': pathwiseSdkVersion,
    r'$os': os,
    'pathwise_application_id': event.applicationId,
    'pathwise_sequence': event.sequence,
    if (event.screenId != null) 'pathwise_screen_id': event.screenId,
    if (event.manifestVersion != null)
      'pathwise_manifest_version': event.manifestVersion,
  });
  return {
    'event': name,
    'distinct_id': distinctId,
    'uuid': event.eventId,
    'timestamp': PathwiseEvent.formatTimestamp(event.timestamp),
    'properties': properties,
  };
}

/// Links the anonymous ID to a logged-in user, so earlier anonymous events
/// count for that user.
Map<String, Object?> postHogIdentifyEvent({
  required String userId,
  required String anonymousId,
  required String uuid,
  required DateTime timestamp,
}) =>
    {
      'event': r'$identify',
      'distinct_id': userId,
      'uuid': uuid,
      'timestamp': PathwiseEvent.formatTimestamp(timestamp),
      'properties': {
        r'$anon_distinct_id': anonymousId,
        r'$lib': 'pathwise',
        r'$lib_version': pathwiseSdkVersion,
      },
    };

/// PostHog's `$os` values for Flutter platforms.
String postHogOsName(String operatingSystem) => switch (operatingSystem) {
      'android' => 'Android',
      'ios' => 'iOS',
      'macos' => 'macOS',
      'windows' => 'Windows',
      'linux' => 'Linux',
      'fuchsia' => 'Fuchsia',
      final other => other,
    };
