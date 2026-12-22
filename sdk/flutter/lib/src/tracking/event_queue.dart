import 'dart:async';

import '../events/pathwise_event.dart';
import '../storage/pathwise_event_storage.dart';
import '../storage/local_json_storage.dart';

/// Bounded in-memory queue in front of the storage.
///
/// [add] is synchronous so UI code never waits for disk. Flushes are
/// serialized. A failed write keeps the events queued for the next flush.
/// When the queue is over its cap, the oldest events are dropped.
class EventQueue {
  EventQueue({
    required this.storage,
    required this.batchSize,
    required this.maxSize,
    required this.onError,
  });

  final PathwiseEventStorage storage;
  final int batchSize;
  final int maxSize;
  final void Function(Object error, StackTrace stackTrace) onError;

  final List<PathwiseEvent> _pending = [];
  Future<void> _chain = Future.value();

  /// Events dropped because the queue was full.
  int droppedCount = 0;

  /// Failed write attempts.
  int failureCount = 0;

  int get length => _pending.length;

  void add(PathwiseEvent event) {
    _pending.add(event);
    _enforceCap();
    if (_pending.length >= batchSize) unawaited(flush());
  }

  /// Completes when every event queued before the call has been written or
  /// has failed to write.
  Future<void> flush() => _chain = _chain.then((_) => _drain());

  Future<void> _drain() async {
    while (_pending.isNotEmpty) {
      final batch = _pending.sublist(0, _pending.length.clamp(0, batchSize));
      _pending.removeRange(0, batch.length);
      var written = 0;
      try {
        final s = storage;
        if (s is LocalJsonStorage) {
          await s.saveEvents(batch);
          written = batch.length;
        } else {
          for (final event in batch) {
            await s.saveEvent(event);
            written++;
          }
        }
      } on Object catch (error, stackTrace) {
        failureCount++;
        _pending.insertAll(0, batch.sublist(written));
        _enforceCap();
        onError(error, stackTrace);
        return; // Retry on the next flush.
      }
    }
  }

  void _enforceCap() {
    final overflow = _pending.length - maxSize;
    if (overflow <= 0) return;
    _pending.removeRange(0, overflow);
    droppedCount += overflow;
    onError(
      StateError(
          'Pathwise event queue full: dropped $overflow oldest event(s)'),
      StackTrace.current,
    );
  }
}
