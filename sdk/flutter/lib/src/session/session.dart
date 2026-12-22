import 'dart:math';

/// Random UUID v4. Not derived from any user or device identifier.
String generateUuidV4([Random? random]) {
  final r = random ?? Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant 10xx
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Time-ordered UUID v7 (RFC 9562): 48 bits of Unix milliseconds, then
/// random bits. PostHog derives session start times from it.
String generateUuidV7({DateTime? now, Random? random}) {
  final r = random ?? Random.secure();
  final ms = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  for (var i = 0; i < 6; i++) {
    bytes[i] = (ms ~/ (1 << (8 * (5 - i)))) & 0xff;
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x70; // version 7
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant 10xx
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// The current anonymous session and its event counter. The id is a UUID
/// v7, so sessions sort by start time.
class PathwiseSession {
  PathwiseSession({String? id, DateTime? now})
      : id = id ?? generateUuidV7(now: now);

  final String id;
  int _sequence = 0;

  /// Next value for `sequence`: 1, 2, 3, ...
  int nextSequence() => ++_sequence;

  int get lastSequence => _sequence;
}

/// Decides when a new session starts.
///
/// One session per app run. After the app has been in the background for
/// longer than [timeout], the next resume ends the old session and starts a
/// new one.
class SessionManager {
  SessionManager({required this.timeout, DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final Duration timeout;
  final DateTime Function() _clock;

  PathwiseSession? _current;
  DateTime? _backgroundedAt;

  PathwiseSession? get current => _current;

  DateTime now() => _clock().toUtc();

  PathwiseSession start() => _current = PathwiseSession(now: now());

  void markBackground() => _backgroundedAt ??= now();

  /// Returns the time the app went to the background when the session
  /// expired during that period, otherwise null. Clears the marker.
  DateTime? markForeground() {
    final since = _backgroundedAt;
    _backgroundedAt = null;
    if (since == null) return null;
    return now().difference(since) > timeout ? since : null;
  }

  void end() => _current = null;
}
