import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'posthog_options.dart';

/// Outcome of the last upload attempt, for logs and tests.
enum UploadResult { sent, nothingToSend, offline, rejected, invalidKey }

/// Sends PostHog events in batches, from an outbox that survives offline
/// periods and app restarts (`posthog_outbox.jsonl`).
///
/// [enqueue] is synchronous and never waits for the network. Uploads run
/// one at a time. On a network error or a 5xx/429 response the batch stays
/// and the next try waits longer (up to 5 minutes). A 400 means PostHog
/// will never accept the batch, so it is dropped. A 401/403 means the key
/// is wrong: uploads stop until the app restarts, events are kept.
class PostHogDestination {
  PostHogDestination._(this.options, this._file, this._transport, this._onError,
      this._log, this._clock);

  final PostHogOptions options;
  final File? _file;
  final PostHogTransport _transport;
  final void Function(Object error) _onError;
  final void Function(String message) _log;
  final DateTime Function() _clock;

  final List<Map<String, Object?>> _outbox = [];

  /// Events in [_outbox] whose line is not in the file yet. A rewrite skips
  /// them; their own append adds them, unless they were sent meanwhile.
  final Set<Map<String, Object?>> _unsaved = Set.identity();
  Future<void> _chain = Future.value();
  Timer? _timer;
  DateTime? _retryAfter;
  int _failures = 0;
  bool _keyRejected = false;

  /// Events dropped because the outbox was full or PostHog refused them.
  int droppedCount = 0;

  int get pending => _outbox.length;

  /// Loads events left from an earlier run in [directory] (null keeps the
  /// outbox in memory only) and starts the upload timer.
  static Future<PostHogDestination> open(
    PostHogOptions options, {
    required Directory? directory,
    required void Function(Object error) onError,
    required void Function(String message) log,
    DateTime Function()? clock,
  }) async {
    final file = directory == null
        ? null
        : File(p.join(directory.path, 'posthog_outbox.jsonl'));
    final destination = PostHogDestination._(options, file,
        options.transport ?? _httpPost, onError, log, clock ?? DateTime.now);
    await destination._load();
    destination._timer = Timer.periodic(
        options.flushInterval, (_) => unawaited(destination.flush()));
    return destination;
  }

  Future<void> _load() async {
    final file = _file;
    if (file == null || !await file.exists()) return;
    try {
      for (final line in await file.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          final json = jsonDecode(line);
          if (json is Map) _outbox.add(json.cast<String, Object?>());
        } on FormatException {
          // A crash can leave a partial last line. Skip it.
        }
      }
    } on Object catch (e) {
      _onError(e);
    }
    if (_outbox.isNotEmpty) {
      _log(
          'PostHog: ${_outbox.length} event(s) from an earlier session waiting to upload.');
    }
    _enforceCap();
  }

  /// Adds a PostHog event to the outbox and saves it.
  void enqueue(Map<String, Object?> event) {
    _outbox.add(event);
    _enforceCap();
    final file = _file;
    if (file != null) {
      _unsaved.add(event);
      _chain = _chain.then((_) async {
        if (!_unsaved.remove(event) ||
            !_outbox.any((e) => identical(e, event))) {
          return; // Already sent, dropped or cleared.
        }
        try {
          await file.parent.create(recursive: true);
          await file.writeAsString('${jsonEncode(event)}\n',
              mode: FileMode.append, flush: true);
        } on Object catch (e) {
          _onError(e);
        }
      });
    }
    if (_outbox.length >= options.batchSize) unawaited(flush());
  }

  /// Uploads waiting events now (unless backing off after a failure).
  /// Completes when this attempt is done.
  Future<UploadResult> flush() {
    final result = Completer<UploadResult>();
    _chain = _chain.then((_) async => result.complete(await _upload()));
    return result.future;
  }

  /// Forgets every waiting event (the app user withdrew consent).
  Future<void> clear() {
    _outbox.clear();
    _unsaved.clear();
    final file = _file;
    return _chain = _chain.then((_) async {
      try {
        if (file != null && await file.exists()) await file.delete();
      } on Object catch (e) {
        _onError(e);
      }
    });
  }

  Future<void> dispose() async {
    _timer?.cancel();
    await flush();
  }

  Future<UploadResult> _upload() async {
    var result = UploadResult.nothingToSend;
    while (_outbox.isNotEmpty) {
      if (_keyRejected) return UploadResult.invalidKey;
      final retryAfter = _retryAfter;
      if (retryAfter != null && _clock().isBefore(retryAfter)) {
        return UploadResult.offline;
      }
      final batch = _outbox.sublist(0, min(options.batchSize, _outbox.length));
      final body = jsonEncode({'api_key': options.apiKey, 'batch': batch});
      int status;
      try {
        status = await _transport(options.batchUrl, body);
      } on Object catch (e) {
        _backOff('PostHog upload failed (${e.runtimeType}); will retry.');
        return UploadResult.offline;
      }
      if (status >= 200 && status < 300) {
        _outbox.removeRange(0, batch.length);
        _failures = 0;
        _retryAfter = null;
        _log('PostHog: sent ${batch.length} event(s).');
        result = UploadResult.sent;
        await _rewrite();
      } else if (status == 401 || status == 403) {
        _keyRejected = true;
        _onError(StateError(
            'PostHog rejected the project API key (HTTP $status). '
            'Check POSTHOG_API_KEY (it starts with phc_) and the host. Events are kept.'));
        return UploadResult.invalidKey;
      } else if (status == 429 || status >= 500 || status == 408) {
        _backOff('PostHog is busy or unavailable (HTTP $status); will retry.');
        return UploadResult.offline;
      } else {
        _outbox.removeRange(0, batch.length);
        droppedCount += batch.length;
        _onError(StateError(
            'PostHog refused ${batch.length} event(s) (HTTP $status); '
            'they were dropped.'));
        await _rewrite();
        result = UploadResult.rejected;
      }
    }
    return result;
  }

  void _backOff(String message) {
    _failures++;
    final seconds = min(300, 5 * (1 << min(_failures - 1, 6)));
    _retryAfter = _clock().add(Duration(seconds: seconds));
    _log('$message Next try in ${seconds}s.');
  }

  /// Rewrites the outbox file with what is still waiting.
  Future<void> _rewrite() async {
    final file = _file;
    if (file == null) return;
    final saved = [
      for (final e in _outbox)
        if (!_unsaved.contains(e)) e
    ];
    try {
      if (saved.isEmpty) {
        if (await file.exists()) await file.delete();
        return;
      }
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(saved.map((e) => '${jsonEncode(e)}\n').join(),
          flush: true);
      await temp.rename(file.path);
    } on Object catch (e) {
      _onError(e);
    }
  }

  void _enforceCap() {
    final overflow = _outbox.length - options.maxQueuedEvents;
    if (overflow <= 0) return;
    _outbox.removeRange(0, overflow);
    droppedCount += overflow;
    // The file still lists them until the next rewrite; it is rewritten
    // after every successful upload.
    _onError(
        StateError('PostHog outbox full: dropped $overflow oldest event(s).'));
  }
}

Future<int> _httpPost(Uri url, String body) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.postUrl(url);
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(body));
    final response = await request.close().timeout(const Duration(seconds: 30));
    await response.drain<void>();
    return response.statusCode;
  } finally {
    client.close(force: true);
  }
}
