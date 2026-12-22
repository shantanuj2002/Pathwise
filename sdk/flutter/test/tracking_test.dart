import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journey_sdk/journey_sdk.dart';

import 'support.dart';

enum Side { buy, sell }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MemoryStorage storage;
  late DateTime now;

  Future<void> start({JourneyConfig config = quietConfig}) async {
    storage = MemoryStorage();
    now = DateTime.utc(2025, 1, 15, 10);
    await JourneySDK.initialize(
      applicationId: 'shop_sample',
      config: config,
      storage: storage,
      manifestLoader: noManifest,
      clock: () => now,
    );
  }

  tearDown(JourneySDK.shutdown);

  void lifecycle(List<AppLifecycleState> states) {
    for (final s in states) {
      WidgetsBinding.instance.handleAppLifecycleStateChanged(s);
    }
  }

  const toBackground = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused
  ];
  const toForeground = [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed
  ];

  test('trackAction before initialize does nothing and does not throw', () {
    expect(() => JourneySDK.trackAction('tap'), returnsNormally);
    expect(JourneySDK.isInitialized, isFalse);
  });

  test('initialize starts a session; sequence counts every event', () async {
    await start();
    JourneySDK.trackAction('a');
    JourneySDK.trackAction('b');
    await JourneySDK.flush();

    expect(describe(storage.saved),
        ['session_start:session_start', 'action:a', 'action:b']);
    expect([for (final e in storage.saved) e.sequence], [1, 2, 3]);
    expect(storage.saved.map((e) => e.sessionId).toSet(), hasLength(1));
    expect(storage.saved.first.sdkVersion, journeySdkVersion);
    expect(
        storage.saved.every((e) =>
            e.applicationId == 'shop_sample' && e.manifestVersion == null),
        isTrue);
  });

  test('properties keep primitives, record enums by name and drop the rest',
      () async {
    await start();
    JourneySDK.trackAction('place_order', properties: {
      'total': 89.5,
      'items': 2,
      'gift': false,
      'coupon': null,
      'currency': 'USD',
      'side': Side.buy,
      'nested': {'a': 1},
      'list': [1, 2],
      'bad_number': double.nan,
    });
    await JourneySDK.flush();

    expect(storage.saved.last.properties, {
      'total': 89.5,
      'items': 2,
      'gift': false,
      'coupon': null,
      'currency': 'USD',
      'side': 'buy',
    });
  });

  test(
      'background and foreground are recorded; a short break keeps the session',
      () async {
    await start();
    lifecycle(toBackground);
    now = now.add(const Duration(minutes: 5));
    lifecycle(toForeground);
    await JourneySDK.flush();

    expect(describe(storage.saved), [
      'session_start:session_start',
      'lifecycle:background',
      'lifecycle:foreground'
    ]);
    expect(storage.saved.map((e) => e.sessionId).toSet(), hasLength(1));
  });

  test('a break longer than the timeout ends the session and starts a new one',
      () async {
    await start();
    final backgroundAt = now;
    lifecycle(toBackground);
    now = now.add(const Duration(minutes: 31));
    lifecycle(toForeground);
    JourneySDK.trackAction('after');
    await JourneySDK.flush();

    expect(describe(storage.saved), [
      'session_start:session_start',
      'lifecycle:background',
      'session_end:session_end',
      'session_start:session_start',
      'lifecycle:foreground',
      'action:after',
    ]);
    final end = storage.saved[2];
    expect(end.timestamp, backgroundAt,
        reason: 'session_end is timestamped when the app left');
    expect(end.sessionId, storage.saved.first.sessionId);
    final second = storage.saved.sublist(3);
    expect(second.map((e) => e.sessionId).toSet(), hasLength(1));
    expect(second.first.sessionId, isNot(end.sessionId));
    expect([for (final e in second) e.sequence], [1, 2, 3]);
  });

  test('endSession closes the session and opens a new one', () async {
    await start();
    await JourneySDK.endSession();
    await JourneySDK.flush();

    expect(describe(storage.saved), [
      'session_start:session_start',
      'session_end:session_end',
      'session_start:session_start'
    ]);
    expect(storage.saved[1].sessionId, storage.saved[0].sessionId);
    expect(storage.saved[2].sessionId, isNot(storage.saved[0].sessionId));
  });

  test('a failing write keeps events queued and the next flush retries',
      () async {
    final errors = <Object>[];
    await start(
        config: JourneyConfig(
            consent: ConsentMode.optOut,
            debugLogging: false,
            onError: (e, _) => errors.add(e)));
    storage.failing = true;
    JourneySDK.trackAction('kept');
    await JourneySDK.flush();
    expect(storage.saved, isEmpty);
    expect(errors, isNotEmpty);

    storage.failing = false;
    await JourneySDK.flush();
    expect(describe(storage.saved),
        ['session_start:session_start', 'action:kept']);
  });

  test(
      'when the queue is full the oldest events are dropped, leaving a sequence gap',
      () async {
    final errors = <Object>[];
    await start(
      config: JourneyConfig(
        consent: ConsentMode.optOut,
        debugLogging: false,
        batchSize: 2,
        maxQueueSize: 3,
        onError: (e, _) => errors.add(e),
      ),
    );
    storage.failing = true;
    for (var i = 0; i < 6; i++) {
      JourneySDK.trackAction('a$i');
    }
    await JourneySDK.flush();
    storage.failing = false;
    await JourneySDK.flush();

    expect(storage.saved.map((e) => e.name), ['a3', 'a4', 'a5']);
    expect(errors.whereType<StateError>(), isNotEmpty);
  });

  test('an error handler that throws does not reach the app', () async {
    await start(
        config: JourneyConfig(
            consent: ConsentMode.optOut,
            debugLogging: false,
            onError: (_, __) => throw StateError('x')));
    storage.failing = true;
    JourneySDK.trackAction('a');
    await expectLater(JourneySDK.flush(), completes);
  });

  test('a manifest that fails to load is reported and tracking continues',
      () async {
    final errors = <Object>[];
    await JourneySDK.initialize(
      applicationId: 'shop_sample',
      config: JourneyConfig(
          consent: ConsentMode.optOut,
          debugLogging: false,
          onError: (e, _) => errors.add(e)),
      storage: storage = MemoryStorage(),
      manifestLoader: _ThrowingLoader(),
    );
    JourneySDK.trackAction('still_tracked');
    await JourneySDK.flush();

    expect(errors, hasLength(1));
    expect(describe(storage.saved),
        ['session_start:session_start', 'action:still_tracked']);
  });
}

class _ThrowingLoader implements ManifestLoader {
  @override
  Future<Manifest?> load() => throw const FormatException('broken manifest');
}
