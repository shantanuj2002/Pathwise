import 'package:flutter/foundation.dart';

/// Sends one HTTP POST with a JSON [body] and returns the status code.
/// Replaceable for tests or a custom HTTP stack.
typedef PostHogTransport = Future<int> Function(Uri url, String body);

/// Where and how events are sent to PostHog.
///
/// The project API key (`phc_...`) is a write-only key that PostHog designs
/// to ship inside apps. Pass it at build time, for example
/// `--dart-define-from-file=analytics.env.json` and
/// `PostHogOptions(apiKey: const String.fromEnvironment('POSTHOG_API_KEY'))`,
/// rather than writing it into source. Never use a personal API key
/// (`phx_...`) here.
@immutable
class PostHogOptions {
  const PostHogOptions({
    required this.apiKey,
    this.host = usHost,
    this.flushInterval = const Duration(seconds: 10),
    this.batchSize = 50,
    this.maxQueuedEvents = 1000,
    this.transport,
  })  : assert(batchSize >= 1),
        assert(maxQueuedEvents >= batchSize);

  static const usHost = 'https://us.i.posthog.com';
  static const euHost = 'https://eu.i.posthog.com';

  /// Project API key. When empty, nothing is sent and events stay on the
  /// device, which suits local development without a key.
  final String apiKey;

  /// Ingestion host: [usHost], [euHost], or a self-hosted address.
  final String host;

  /// How often waiting events are uploaded.
  final Duration flushInterval;

  /// Events per upload; an upload also starts when this many are waiting.
  final int batchSize;

  /// Events kept while offline. Beyond this the oldest are dropped.
  final int maxQueuedEvents;

  /// Defaults to a `dart:io` HTTP client.
  final PostHogTransport? transport;

  bool get isConfigured => apiKey.trim().isNotEmpty;

  Uri get batchUrl {
    var base = host.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return Uri.parse('$base/batch/');
  }
}
