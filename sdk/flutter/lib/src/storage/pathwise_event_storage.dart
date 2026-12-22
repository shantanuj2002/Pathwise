import '../events/pathwise_event.dart';

/// Where events are written. `LocalJsonStorage` is the MVP implementation; a
/// remote implementation can be passed to `Pathwise.initialize` later
/// without changing tracking, session or navigation code.
///
/// `saveEvent` may throw. The SDK catches the error, keeps the event queued
/// and retries on the next flush.
abstract class PathwiseEventStorage {
  Future<void> saveEvent(PathwiseEvent event);

  /// Events in write order. Malformed entries are skipped.
  Future<List<PathwiseEvent>> getEvents();

  /// Removes only Pathwise's own event data.
  Future<void> clearEvents();
}
