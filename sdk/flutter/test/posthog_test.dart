import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journey_sdk/journey_sdk.dart';
import 'package:journey_sdk/src/destinations/posthog_mapping.dart';
import 'package:journey_sdk/src/identity/identity_store.dart';
import 'package:journey_sdk/src/session/session.dart';
import 'package:path/path.dart' as p;

import 'support.dart';

/// Records uploads and answers with the next queued status (200 when empty).
class FakePostHog {
  final List<Map<String, Object?>> bodies = [];
  final List<Object> answers = [];
  Uri? lastUrl;

  Future<int> call(Uri url, String body) async {
    lastUrl = url;
    final answer = answers.isEmpty ? 200 : answers.removeAt(0);
    if (answer is Exception) throw answer;
    bodies.add(jsonDecode(body) as Map<String, Object?>);
    return answer as int;
  }

  List<Map<String, Object?>> get events => [
        for (final b in bodies)
          for (final e in (b['batch'] as List))
            (e as Map).cast<String, Object?>(),
      ];

  List<String> get names => [for (final e in events) e['event'] as String];
}

JourneyEvent event(JourneyEventType type, String name,
        {Map<String, Object?>? properties, NavigationInfo? navigation}) =>
    JourneyEvent(
      eventId: '3f2b8c1e-5a0d-4e7e-9d11-0c8f6a2b7d44',
      type: type,
      name: name,
      sessionId: '019a0ccb-408c-728a-9df9-1ef51b742b36',
      sequence: 4,
      timestamp: DateTime.utc(2025, 1, 15, 10, 0, 0, 120),
      applicationId: 'shop_sample',
      manifestVersion: null,
      screenId: 'cart',
      properties: properties,
      navigation: navigation,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mapping to PostHog events', () {
    Map<String, Object?>? map(JourneyEvent e, {String? screen}) =>
        toPostHogEvent(e,
            distinctId: 'anon-1', screenName: screen, os: 'macOS');

    test('a screen view is \$screen with \$screen_name', () {
      final m = map(event(JourneyEventType.screenView, 'cart',
          navigation: const NavigationInfo(
              action: NavigationAction.push, previousRouteName: '/')))!;
      expect(m['event'], r'$screen');
      final props = m['properties'] as Map;
      expect(props[r'$screen_name'], 'cart');
      expect(props['journey_navigation'], 'push');
      expect(props['journey_previous_screen'], '/');
    });

    test('an action keeps its properties and gets the current screen', () {
      final m = map(
          event(JourneyEventType.action, 'place_order',
              properties: {'cart_total': 150.0, 'item_count': 1}),
          screen: 'cart')!;
      expect(m['event'], 'place_order');
      expect(m['distinct_id'], 'anon-1');
      expect(m['uuid'], '3f2b8c1e-5a0d-4e7e-9d11-0c8f6a2b7d44',
          reason: 'retries are not counted twice');
      expect(m['timestamp'], '2025-01-15T10:00:00.120Z');
      final props = m['properties'] as Map;
      expect(props, containsPair('cart_total', 150.0));
      expect(props, containsPair(r'$screen_name', 'cart'));
      expect(props,
          containsPair(r'$session_id', '019a0ccb-408c-728a-9df9-1ef51b742b36'));
      expect(props, containsPair(r'$lib', 'journey_sdk'));
      expect(props, containsPair(r'$os', 'macOS'));
      expect(props, containsPair('journey_screen_id', 'cart'));
    });

    test('session events are not sent; lifecycle uses PostHog names', () {
      expect(
          map(event(JourneyEventType.sessionStart, 'session_start')), isNull);
      expect(map(event(JourneyEventType.sessionEnd, 'session_end')), isNull);
      expect(map(event(JourneyEventType.lifecycle, 'foreground'))!['event'],
          'Application Opened');
      expect(map(event(JourneyEventType.lifecycle, 'background'))!['event'],
          'Application Backgrounded');
    });

    test('session ids are UUID v7, time ordered', () {
      final a = generateUuidV7(now: DateTime.utc(2025, 1, 1));
      final b = generateUuidV7(now: DateTime.utc(2025, 1, 2));
      expect(
          a,
          matches(RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect(a.compareTo(b), lessThan(0));
    });

    test('user ids that are personal data are refused', () {
      expect(userIdProblem('user_12345'), isNull);
      expect(userIdProblem('client-AB1234'), isNull);
      expect(userIdProblem('ana@example.com'), contains('email'));
      expect(userIdProblem('+91 98765 43210'), isNotNull);
      expect(userIdProblem('Ana Silva'), contains('spaces'));
      expect(userIdProblem(''), isNotNull);
    });
  });

  group('PostHog destination', () {
    late Directory dir;
    late FakePostHog server;
    late DateTime now;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('journey_ph_');
      server = FakePostHog();
      now = DateTime.utc(2025, 1, 15, 10);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Future<PostHogDestination> open({int batchSize = 50, int max = 1000}) =>
        PostHogDestination.open(
          PostHogOptions(
            apiKey: 'phc_test',
            batchSize: batchSize,
            maxQueuedEvents: max,
            flushInterval: const Duration(hours: 1),
            transport: server.call,
          ),
          directory: dir,
          onError: (_) {},
          log: (_) {},
          clock: () => now,
        );

    Map<String, Object?> e(String name) => {
          'event': name,
          'distinct_id': 'anon-1',
          'uuid': name,
          'properties': <String, Object?>{},
        };

    File outbox() => File(p.join(dir.path, 'posthog_outbox.jsonl'));

    test(
        'uploads a batch to /batch/ with the project key, then clears the outbox',
        () async {
      final d = await open();
      d.enqueue(e('a'));
      d.enqueue(e('b'));
      expect(await d.flush(), UploadResult.sent);
      expect(server.lastUrl.toString(), 'https://us.i.posthog.com/batch/');
      expect(server.bodies.single['api_key'], 'phc_test');
      expect(server.names, ['a', 'b']);
      expect(d.pending, 0);
      expect(outbox().existsSync(), isFalse);
      await d.dispose();
    });

    test(
        'offline: events are kept, retried after a back-off, and survive a restart',
        () async {
      var d = await open();
      server.answers.add(const SocketException('offline'));
      d.enqueue(e('a'));
      expect(await d.flush(), UploadResult.offline);
      expect(d.pending, 1);
      expect(await d.flush(), UploadResult.offline,
          reason: 'still backing off');
      expect(server.bodies, isEmpty);
      await d.dispose();

      // App restart: the event is read back from the outbox file.
      d = await open();
      expect(d.pending, 1);
      now = now.add(const Duration(minutes: 1));
      expect(await d.flush(), UploadResult.sent);
      expect(server.names, ['a']);
      await d.dispose();
    });

    test('a 5xx or 429 is retried; a 400 is dropped', () async {
      final d = await open(batchSize: 1);
      server.answers.addAll([503, 400]);
      d.enqueue(e('busy')); // A full batch uploads at once: 503.
      await d.flush();
      expect(d.pending, 1, reason: 'kept for a retry');
      now = now.add(const Duration(minutes: 1));
      d.enqueue(e('bad'));
      await d.flush(); // busy gets 400 and is dropped; bad is sent.
      expect(d.droppedCount, 1);
      expect(d.pending, 0);
      expect(server.names, ['busy', 'busy', 'bad'],
          reason: '503, then the retry gets 400, then bad');
      await d.dispose();
    });

    test('a wrong key stops uploads but keeps events', () async {
      final errors = <Object>[];
      final d = await PostHogDestination.open(
        PostHogOptions(apiKey: 'phc_wrong', transport: server.call),
        directory: dir,
        onError: errors.add,
        log: (_) {},
      );
      server.answers.add(401);
      d.enqueue(e('a'));
      expect(await d.flush(), UploadResult.invalidKey);
      expect(await d.flush(), UploadResult.invalidKey);
      expect(d.pending, 1);
      expect(errors.single.toString(), contains('POSTHOG_API_KEY'));
      await d.dispose();
    });

    test('a full outbox drops the oldest events', () async {
      final d = await open(batchSize: 2, max: 3);
      server.answers.add(const SocketException('offline'));
      for (final n in ['a', 'b', 'c', 'd']) {
        d.enqueue(e(n));
      }
      await d.flush();
      expect(d.pending, 3);
      expect(d.droppedCount, 1);
      now = now.add(const Duration(minutes: 1));
      await d.flush();
      expect(server.names, ['b', 'c', 'd']);
      await d.dispose();
    });

    test('an event added during an upload is saved once', () async {
      final d = await open();
      d.enqueue(e('a'));
      final upload = d.flush();
      d.enqueue(e('b'));
      await upload;
      await d.flush();
      expect(server.names, ['a', 'b']);
      expect(outbox().existsSync(), isFalse);
      await d.dispose();
    });

    test('the EU host is used when chosen', () {
      expect(
          const PostHogOptions(apiKey: 'k', host: PostHogOptions.euHost)
              .batchUrl
              .toString(),
          'https://eu.i.posthog.com/batch/');
      expect(const PostHogOptions(apiKey: ' ').isConfigured, isFalse);
    });
  });

  group('JourneySDK with PostHog', () {
    late Directory dir;
    late FakePostHog server;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('journey_sdk_ph_');
      server = FakePostHog();
    });
    tearDown(() async {
      await JourneySDK.shutdown();
      dir.deleteSync(recursive: true);
    });

    Future<void> start(
            {ConsentMode consent = ConsentMode.optIn,
            String key = 'phc_test'}) =>
        JourneySDK.initialize(
          applicationId: 'shop_sample',
          config: JourneyConfig(debugLogging: false, consent: consent),
          posthog: PostHogOptions(
              apiKey: key,
              flushInterval: const Duration(hours: 1),
              transport: server.call),
          storage: MemoryStorage(),
          stateDirectory: dir,
          manifestLoader: noManifest,
        );

    test('opt-in: nothing is recorded or sent before consent', () async {
      await start();
      expect(JourneySDK.consentDecision, isNull);
      expect(JourneySDK.isTrackingAllowed, isFalse);
      JourneySDK.trackAction('place_order');
      await JourneySDK.flush();
      expect(server.bodies, isEmpty);
      expect(await JourneySDK.storage!.getEvents(), isEmpty);
    });

    test(
        'after consent, events are sent with an anonymous id; the decision is kept',
        () async {
      await start();
      await JourneySDK.setConsent(true);
      JourneySDK.trackAction('place_order', properties: {'item_count': 1});
      await JourneySDK.flush();
      expect(server.names, ['place_order']);
      final anon = server.events.single['distinct_id'] as String;
      expect(anon, isNotEmpty);

      await JourneySDK.shutdown();
      await start();
      expect(JourneySDK.consentDecision, isTrue);
      JourneySDK.trackAction('add_to_cart');
      await JourneySDK.flush();
      expect(server.events.last['distinct_id'], anon,
          reason: 'the anonymous id survives a restart');
    });

    test('withdrawing consent stops recording and deletes waiting events',
        () async {
      await start();
      await JourneySDK.setConsent(true);
      server.answers.add(const SocketException('offline'));
      JourneySDK.trackAction('a');
      await JourneySDK.flush();
      expect(JourneySDK.posthogDestination!.pending, 1);
      await JourneySDK.setConsent(false);
      expect(JourneySDK.posthogDestination!.pending, 0);
      JourneySDK.trackAction('b');
      expect(JourneySDK.posthogDestination!.pending, 0);
    });

    test('opt-out mode records until the user declines', () async {
      await start(consent: ConsentMode.optOut);
      JourneySDK.trackAction('a');
      await JourneySDK.flush();
      expect(server.names, ['a']);
    });

    test('identify links the anonymous id; reset starts a new one', () async {
      await start(consent: ConsentMode.optOut);
      JourneySDK.trackAction('before_login');
      await JourneySDK.flush();
      final anon = server.events.single['distinct_id'];

      await JourneySDK.identify('user_42');
      JourneySDK.trackAction('after_login');
      await JourneySDK.flush();
      final identify =
          server.events.firstWhere((e) => e['event'] == r'$identify');
      expect(identify['distinct_id'], 'user_42');
      expect((identify['properties'] as Map)[r'$anon_distinct_id'], anon);
      expect(server.events.last['distinct_id'], 'user_42');

      await JourneySDK.reset();
      JourneySDK.trackAction('after_logout');
      await JourneySDK.flush();
      final last = server.events.last['distinct_id'];
      expect(last, isNot('user_42'));
      expect(last, isNot(anon));
    });

    test('an email passed to identify is refused', () async {
      await start(consent: ConsentMode.optOut);
      await JourneySDK.identify('ana@example.com');
      JourneySDK.trackAction('a');
      await JourneySDK.flush();
      expect(server.names, ['a']);
      expect(server.events.single['distinct_id'], isNot('ana@example.com'));
    });

    test('an empty key sends nothing and keeps events local', () async {
      await start(consent: ConsentMode.optOut, key: '');
      expect(JourneySDK.posthogDestination, isNull);
      JourneySDK.trackAction('a');
      await JourneySDK.flush();
      expect(server.bodies, isEmpty);
      expect(describe(await JourneySDK.storage!.getEvents()),
          ['session_start:session_start', 'action:a']);
    });

    testWidgets('screen views reach PostHog as \$screen with the screen name',
        (tester) async {
      // No state folder: file work cannot finish inside a widget test's
      // fake time, so state stays in memory here.
      await JourneySDK.initialize(
        applicationId: 'shop_sample',
        config: const JourneyConfig(
            debugLogging: false, consent: ConsentMode.optOut),
        posthog: PostHogOptions(
            apiKey: 'phc_test',
            flushInterval: const Duration(hours: 1),
            transport: server.call),
        storage: MemoryStorage(),
        manifestLoader: noManifest,
      );
      await tester.pumpWidget(MaterialApp(
        navigatorObservers: [JourneySDK.navigatorObserver],
        home: const SizedBox(),
      ));
      await JourneySDK.flush();
      expect(server.names, [r'$screen']);
      await JourneySDK.shutdown();
    });
  });
}
