import 'package:flutter/foundation.dart';

/// Called for errors inside the SDK. Errors are never thrown into app code.
typedef PathwiseErrorHandler = void Function(
    Object error, StackTrace stackTrace);

/// When events may be recorded and sent.
enum ConsentMode {
  /// Nothing is recorded until the app user agrees
  /// (`Pathwise.setConsent(true)`). Expected in the EU (GDPR).
  optIn,

  /// Recorded until the app user declines (`Pathwise.setConsent(false)`).
  optOut,
}

/// Tuning for the event pipeline and sessions. The defaults suit most apps.
@immutable
class PathwiseConfig {
  const PathwiseConfig({
    this.flushInterval = const Duration(seconds: 5),
    this.batchSize = 20,
    this.maxQueueSize = 1000,
    this.sessionTimeout = const Duration(minutes: 30),
    this.debugLogging = kDebugMode,
    this.inferScreenFromBuilder = true,
    this.consent = ConsentMode.optIn,
    this.onError,
  })  : assert(batchSize >= 1),
        assert(maxQueueSize >= batchSize);

  /// How often queued events are written to storage.
  final Duration flushInterval;

  /// A flush starts as soon as this many events are queued.
  final int batchSize;

  /// When more events are queued (for example because storage keeps failing),
  /// the oldest are dropped. Drops show up as gaps in `sequence`.
  final int maxQueueSize;

  /// A background period longer than this starts a new session on resume.
  final Duration sessionTimeout;

  /// Prints every event to the console with `debugPrint`. On by default in
  /// debug builds only.
  final bool debugLogging;

  /// For a `MaterialPageRoute` or `CupertinoPageRoute`, call its `builder`
  /// once to read the screen widget's class name (`ProductDetailScreen`
  /// becomes the screen `product_detail`). Flutter itself calls builders
  /// repeatedly, so they are expected to be free of side effects. Turn this
  /// off if yours are not; screens are then named by route name only.
  final bool inferScreenFromBuilder;

  /// Whether the app user must agree before anything is recorded.
  final ConsentMode consent;

  final PathwiseErrorHandler? onError;
}
