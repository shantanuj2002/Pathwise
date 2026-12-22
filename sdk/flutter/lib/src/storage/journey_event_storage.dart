import '../events/journey_event.dart';

/// Where events are written. `LocalJsonStorage` is the MVP implementation; a
/// remote implementation can be passed to `JourneySDK.initialize` later
/// without changing tracking, session or navigation code.
///
/// `saveEvent` may throw. The SDK catches the error, keeps the event queued
/// and retries on the next flush.
abstract class JourneyEventStorage {
  Future<void> saveEvent(JourneyEvent event);

  /// Events in write order. Malformed entries are skipped.
  Future<List<JourneyEvent>> getEvents();

  /// Removes only Journey Intelligence's own event data.
  Future<void> clearEvents();
}
