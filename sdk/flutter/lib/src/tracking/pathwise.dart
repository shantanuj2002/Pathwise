import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../configuration/pathwise_config.dart';
import '../destinations/posthog_destination.dart';
import '../destinations/posthog_mapping.dart';
import '../destinations/posthog_options.dart';
import '../events/pathwise_event.dart';
import '../identity/identity_store.dart';
import '../navigation/pathwise_navigator_observer.dart';
import '../navigation/screen_resolver.dart';
import '../session/session.dart';
import '../storage/pathwise_event_storage.dart';
import '../storage/local_json_storage.dart';
import '../storage/manifest.dart';
import '../storage/manifest_loader.dart';
import '../version.dart';
import 'event_queue.dart';

/// Entry point of the SDK.
///
/// Nothing here throws into app code. Calls made before [initialize] are
/// dropped with a debug message.
abstract final class Pathwise {
  static _Tracker? _tracker;
  static PathwiseNavigatorObserver? _observer;
  static bool _warnedNotInitialized = false;

  static bool get isInitialized => _tracker != null;

  /// Starts a session and loads the approved manifest.
  ///
  /// - [applicationId] is written on every event and should match
  ///   `application.id` in `.pathwise/config.json`.
  /// - [posthog] sends events to PostHog. Without it, or with an empty key,
  ///   events stay on the device.
  /// - [storage] keeps a local copy as JSONL. Defaults to [LocalJsonStorage]
  ///   in the app documents directory; with PostHog configured, only in
  ///   debug builds.
  /// - [stateDirectory] holds the anonymous id, the consent decision and
  ///   events waiting to upload. Defaults to `<application support>/pathwise`.
  /// - [manifestLoader] defaults to the `.pathwise/manifest.json` asset. A
  ///   missing manifest is fine.
  ///
  /// With [PathwiseConfig.consent] set to [ConsentMode.optIn] (the default),
  /// nothing is recorded or sent until [setConsent] is called with `true`.
  static Future<void> initialize({
    required String applicationId,
    PathwiseConfig config = const PathwiseConfig(),
    PostHogOptions? posthog,
    PathwiseEventStorage? storage,
    Directory? stateDirectory,
    ManifestLoader? manifestLoader,
    DateTime Function()? clock,
  }) async {
    if (_tracker != null) {
      _log(config, 'initialize called again; ignored.');
      return;
    }
    WidgetsFlutterBinding.ensureInitialized();
    final sendsToPostHog = posthog != null && posthog.isConfigured;
    final directory = stateDirectory ?? await _defaultStateDirectory(config);
    final identity = directory == null
        ? IdentityStore.inMemory()
        : await IdentityStore.open(directory);

    final tracker = _Tracker(
      applicationId: applicationId,
      config: config,
      storage: storage ??
          (sendsToPostHog && !kDebugMode
              ? const _NoLocalCopy()
              : LocalJsonStorage()),
      identity: identity,
      clock: clock,
      flushNavigation: _flushNavigation,
    );
    if (sendsToPostHog) {
      tracker.posthog = await PostHogDestination.open(
        posthog,
        directory: directory,
        onError: (e) => tracker.reportError(e, StackTrace.current),
        log: tracker.log,
        clock: clock,
      );
    }
    await tracker.loadManifest(manifestLoader ?? const AssetManifestLoader());
    _tracker = tracker;
    _warnedNotInitialized = false;
    tracker.start(_observer?.currentScreen);
    await tracker.describe(posthog);
  }

  static Future<Directory?> _defaultStateDirectory(
      PathwiseConfig config) async {
    // Under `flutter test` the platform folder lookup can block a widget
    // test; keep state in memory there.
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    try {
      final support = await getApplicationSupportDirectory();
      return Directory(p.join(support.path, 'pathwise'));
    } on Object {
      _log(config,
          'No application support folder; the anonymous id and consent last for this run only.');
      return null;
    }
  }

  /// Add to `MaterialApp.navigatorObservers`. For a nested Navigator use
  /// [createNavigatorObserver] instead: one observer per Navigator.
  static NavigatorObserver get navigatorObserver =>
      _observer ??= createNavigatorObserver();

  static PathwiseNavigatorObserver createNavigatorObserver() {
    final observer = PathwiseNavigatorObserver(
      manifest: () => _tracker?.manifest,
      resolver: ScreenResolver(
          inferFromBuilder: _tracker?.config.inferScreenFromBuilder ?? true),
      onScreenView: (screen, action, previous) =>
          _tracker?.screenView(screen, action, previous),
    );
    _observers.add(observer);
    return observer;
  }

  /// Every observer created (one per Navigator), so a pending screen view
  /// is reported before the next event.
  static final List<PathwiseNavigatorObserver> _observers = [];

  static void _flushNavigation() {
    for (final o in _observers) {
      o.flushPending();
    }
  }

  /// Records an explicit user action. Event names are snake_case literals;
  /// never build them from runtime values. Property values must be
  /// `String`, `num`, `bool` or `null` (an `Enum` is recorded as its name).
  /// Other values are dropped with a debug message.
  static void trackAction(String name, {Map<String, Object?>? properties}) {
    final tracker = _tracker;
    if (tracker == null) {
      if (!_warnedNotInitialized && kDebugMode) {
        _warnedNotInitialized = true;
        debugPrint(
            "[pathwise] trackAction('$name') before Pathwise.initialize; "
            'events are dropped until it is called.');
      }
      return;
    }
    tracker.action(name, properties);
  }

  /// Records the app user's decision about analytics, and keeps it across
  /// launches. `false` also deletes events waiting to upload.
  static Future<void> setConsent(bool granted) async =>
      _tracker?.setConsent(granted);

  /// The stored decision: true, false, or null when the user was not asked.
  /// Use it to decide whether to show a consent prompt.
  static bool? get consentDecision => _tracker?.identity.consent;

  /// Whether events are recorded and sent right now.
  static bool get isTrackingAllowed => _tracker?.allowed ?? false;

  /// Links this device's events to your app's own id for a logged-in user,
  /// so one person is counted once across devices and reinstalls.
  ///
  /// Pass an internal id (`user_12345`), never an email, phone number or
  /// name; those are refused. Call it after login, and [reset] after logout.
  static Future<void> identify(String userId) async =>
      _tracker?.identify(userId);

  /// Call after logout: forgets the user, starts a new anonymous id and a
  /// new session, so the next person on this device is counted separately.
  /// The consent decision is kept.
  static Future<void> reset() async => _tracker?.resetIdentity();

  /// Writes queued events and uploads waiting ones now.
  static Future<void> flush() async {
    final tracker = _tracker;
    if (tracker == null) return;
    await tracker.queue.flush();
    await tracker.posthog?.flush();
  }

  /// Ends the current session and starts a new one.
  static Future<void> endSession() async => _tracker?.restartSession(null);

  /// The storage in use, for reading events back (for example in a debug
  /// screen or a test).
  static PathwiseEventStorage? get storage => _tracker?.storage;

  /// The PostHog destination, when configured. For tests and debug screens.
  @visibleForTesting
  static PostHogDestination? get posthogDestination => _tracker?.posthog;

  /// Stops tracking and forgets all in-memory state. Queued events are
  /// written first. For tests.
  @visibleForTesting
  static Future<void> shutdown() async {
    final tracker = _tracker;
    _tracker = null;
    _observer = null;
    _observers.clear();
    _warnedNotInitialized = false;
    await tracker?.dispose();
  }

  static void _log(PathwiseConfig config, String message) {
    if (config.debugLogging) debugPrint('[pathwise] $message');
  }
}

/// Keeps no local copy (PostHog configured, release build).
class _NoLocalCopy implements PathwiseEventStorage {
  const _NoLocalCopy();

  @override
  Future<void> saveEvent(PathwiseEvent event) async {}

  @override
  Future<List<PathwiseEvent>> getEvents() async => const [];

  @override
  Future<void> clearEvents() async {}
}

class _Tracker with WidgetsBindingObserver {
  _Tracker({
    required this.applicationId,
    required this.config,
    required this.storage,
    required this.identity,
    required this.flushNavigation,
    DateTime Function()? clock,
  }) : sessions = SessionManager(timeout: config.sessionTimeout, clock: clock) {
    queue = EventQueue(
      storage: storage,
      batchSize: config.batchSize,
      maxSize: config.maxQueueSize,
      onError: reportError,
    );
  }

  final String applicationId;
  final PathwiseConfig config;
  final PathwiseEventStorage storage;
  final IdentityStore identity;
  final SessionManager sessions;
  PostHogDestination? posthog;

  /// Reports screen views still pending from a navigation burst.
  final void Function() flushNavigation;
  late final EventQueue queue;

  Manifest? manifest;
  ResolvedScreen? currentScreen;
  Timer? _timer;
  bool _inBackground = false;
  final String _os = postHogOsName(Platform.operatingSystem);

  bool get allowed =>
      identity.consent ?? (config.consent == ConsentMode.optOut);

  Future<void> loadManifest(ManifestLoader loader) async {
    try {
      manifest = await loader.load();
    } on Object catch (error, stackTrace) {
      reportError(error, stackTrace);
      manifest = null;
    }
    final m = manifest;
    if (m == null) {
      log('No approved manifest loaded; screens are named from route names '
          'and screen classes.');
    } else if (m.applicationId != applicationId) {
      log('Manifest is for "${m.applicationId}", not "$applicationId".');
    }
  }

  void start(ResolvedScreen? screen) {
    currentScreen = screen;
    WidgetsBinding.instance.addObserver(this);
    _timer =
        Timer.periodic(config.flushInterval, (_) => unawaited(queue.flush()));
    _beginSession();
  }

  Future<void> describe(PostHogOptions? options) async {
    if (!config.debugLogging) return;
    final s = storage;
    final local = s is LocalJsonStorage
        ? 'a local copy goes to ${(await s.directory()).path}'
        : s is _NoLocalCopy
            ? 'no local copy'
            : 'events go to ${s.runtimeType}';
    final remote = posthog != null
        ? 'sending to PostHog (${options!.batchUrl.host})'
        : options != null
            ? 'POSTHOG_API_KEY is empty, so nothing is sent to PostHog'
            : 'PostHog not configured';
    log('Session ${sessions.current!.id.substring(0, 8)} started; $remote; $local.');
    if (!allowed) {
      log(identity.consent == false
          ? 'The user declined analytics: nothing is recorded or sent.'
          : 'Waiting for consent: nothing is recorded or sent until '
              'Pathwise.setConsent(true).');
    }
  }

  Future<void> dispose() async {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    await queue.flush();
    await posthog?.dispose();
  }

  void _beginSession() {
    sessions.start();
    _emit(PathwiseEventType.sessionStart, 'session_start');
  }

  /// Ends the session with a `session_end` at [endedAt] (now when null)
  /// and starts a new one.
  void restartSession(DateTime? endedAt) {
    _emit(PathwiseEventType.sessionEnd, 'session_end', timestamp: endedAt);
    _beginSession();
  }

  Future<void> setConsent(bool granted) async {
    final wasAllowed = allowed;
    identity.consent = granted;
    await identity.save();
    if (granted && !wasAllowed) {
      log('Consent given: recording starts.');
      // The session began without being recorded; start it properly, from
      // the screen the user is on.
      sessions.start();
      _emit(PathwiseEventType.sessionStart, 'session_start');
      final screen = currentScreen;
      if (screen != null) {
        _emit(PathwiseEventType.screenView, screen.name,
            navigation: const NavigationInfo(action: NavigationAction.push),
            logSuffix: '(after consent)');
      }
      final userId = identity.userId;
      if (userId != null) _sendIdentify(userId);
    } else if (!granted) {
      log('Consent withdrawn: recording stops and waiting events are deleted.');
      await posthog?.clear();
    }
  }

  Future<void> identify(String userId) async {
    final problem = userIdProblem(userId);
    if (problem != null) {
      log('identify ignored: $problem.');
      return;
    }
    final id = userId.trim();
    if (identity.userId == id) return;
    identity.userId = id;
    await identity.save();
    log('Identified user $id.');
    if (allowed) _sendIdentify(id);
  }

  void _sendIdentify(String userId) {
    posthog?.enqueue(postHogIdentifyEvent(
      userId: userId,
      anonymousId: identity.anonymousId,
      uuid: generateUuidV4(),
      timestamp: sessions.now(),
    ));
  }

  Future<void> resetIdentity() async {
    identity.resetIdentity();
    await identity.save();
    log('Identity reset: new anonymous id.');
    restartSession(null);
  }

  void screenView(ResolvedScreen screen, NavigationAction action,
      ResolvedScreen? previous) {
    currentScreen = screen;
    _emit(
      PathwiseEventType.screenView,
      screen.name,
      navigation: NavigationInfo(
        action: action,
        previousScreenId: previous?.screenId,
        previousRouteName: previous?.routeName,
      ),
      logSuffix: previous == null
          ? '(${action.name})'
          : '(${action.name} from ${previous.name})',
    );
  }

  void action(String name, Map<String, Object?>? properties) {
    if (name.trim().isEmpty) {
      log('trackAction with an empty name ignored.');
      return;
    }
    flushNavigation(); // A screen change just before this tap comes first.
    _emit(PathwiseEventType.action, name,
        properties: _sanitize(name, properties));
  }

  Map<String, Object?>? _sanitize(String event, Map<String, Object?>? input) {
    if (input == null || input.isEmpty) return null;
    final out = <String, Object?>{};
    input.forEach((key, value) {
      if (value == null || value is String || value is bool) {
        out[key] = value;
      } else if (value is num) {
        if (value.isFinite) {
          out[key] = value;
        } else {
          log('$event.$key dropped: $value is not a finite number.');
        }
      } else if (value is Enum) {
        out[key] = value.name;
      } else {
        log('$event.$key dropped: ${value.runtimeType} is not a string, number '
            'or boolean. Pass a field of it instead.');
      }
    });
    return out;
  }

  void _emit(
    PathwiseEventType type,
    String name, {
    DateTime? timestamp,
    NavigationInfo? navigation,
    Map<String, Object?>? properties,
    String? logSuffix,
  }) {
    final screen = currentScreen;
    if (!allowed) {
      if (config.debugLogging && type == PathwiseEventType.action) {
        log('(not recorded, no consent) action $name');
      }
      return;
    }
    final session = sessions.current!;
    final screenScoped = type == PathwiseEventType.screenView ||
        type == PathwiseEventType.action;
    final event = PathwiseEvent(
      eventId: generateUuidV4(),
      type: type,
      name: name,
      sessionId: session.id,
      sequence: session.nextSequence(),
      timestamp: (timestamp ?? sessions.now()).toUtc(),
      applicationId: applicationId,
      manifestVersion: manifest?.manifestVersion,
      screenId: screenScoped ? screen?.screenId : null,
      routeName: screenScoped ? screen?.routeName : null,
      navigation: navigation,
      properties: properties,
      sdkVersion:
          type == PathwiseEventType.sessionStart ? pathwiseSdkVersion : null,
    );
    queue.add(event);
    final remote = posthog;
    if (remote != null) {
      final mapped = toPostHogEvent(
        event,
        distinctId: identity.distinctId,
        screenName: type == PathwiseEventType.action ? screen?.name : null,
        os: _os,
      );
      if (mapped != null) remote.enqueue(mapped);
    }
    if (config.debugLogging) {
      final buffer = StringBuffer('#${event.sequence} ${type.wire} $name');
      if (properties != null && properties.isNotEmpty) {
        buffer.write(' $properties');
      }
      if (logSuffix != null) buffer.write(' $logSuffix');
      if (type == PathwiseEventType.action && screen != null) {
        buffer.write(' on ${screen.name}');
      }
      log(buffer.toString());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    flushNavigation();
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        if (_inBackground) {
          unawaited(queue.flush());
          return;
        }
        _inBackground = true;
        sessions.markBackground();
        _emit(PathwiseEventType.lifecycle, 'background');
        unawaited(queue.flush());
        unawaited(posthog?.flush());
      case AppLifecycleState.resumed:
        if (!_inBackground) return;
        _inBackground = false;
        final expiredAt = sessions.markForeground();
        if (expiredAt != null) restartSession(expiredAt);
        _emit(PathwiseEventType.lifecycle, 'foreground');
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        break;
    }
  }

  void reportError(Object error, StackTrace stackTrace) {
    log('$error');
    final handler = config.onError;
    if (handler == null) return;
    try {
      handler(error, stackTrace);
    } on Object {
      // The app's handler failed; never let that reach app code.
    }
  }

  void log(String message) {
    if (config.debugLogging) debugPrint('[pathwise] $message');
  }
}
