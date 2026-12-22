import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../events/pathwise_event.dart';
import 'pathwise_event_storage.dart';

/// Appends events as JSONL to `events_YYYY-MM-DD.jsonl` (UTC date of the
/// event) inside one directory. Assumes a single writing process.
///
/// Does not deduplicate on write; readers deduplicate on `event_id`.
class LocalJsonStorage implements PathwiseEventStorage {
  /// [directory] defaults to `<application documents>/pathwise/events`.
  /// On desktop during development you can pass the project's
  /// `.pathwise/data/events` directory instead.
  LocalJsonStorage({Directory? directory}) : _directory = directory;

  Directory? _directory;

  static final RegExp _fileName = RegExp(r'^events_\d{4}-\d{2}-\d{2}\.jsonl$');

  /// The directory events are written to. Resolves the default on first use.
  Future<Directory> directory() async {
    final existing = _directory;
    if (existing != null) return existing;
    final docs = await getApplicationDocumentsDirectory();
    return _directory = Directory(p.join(docs.path, 'pathwise', 'events'));
  }

  static String fileNameFor(DateTime timestamp) {
    final t = timestamp.toUtc();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'events_${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)}.jsonl';
  }

  @override
  Future<void> saveEvent(PathwiseEvent event) => saveEvents([event]);

  /// Writes several events, opening each day file once.
  Future<void> saveEvents(List<PathwiseEvent> events) async {
    if (events.isEmpty) return;
    final dir = await directory();
    await dir.create(recursive: true);
    final byFile = <String, StringBuffer>{};
    for (final event in events) {
      byFile
          .putIfAbsent(fileNameFor(event.timestamp), StringBuffer.new)
          .writeln(jsonEncode(event.toJson()));
    }
    for (final entry in byFile.entries) {
      await File(p.join(dir.path, entry.key)).writeAsString(
          entry.value.toString(),
          mode: FileMode.append,
          flush: true);
    }
  }

  @override
  Future<List<PathwiseEvent>> getEvents() async {
    final dir = await directory();
    if (!await dir.exists()) return [];
    final files = await dir
        .list()
        .where((e) => e is File && _fileName.hasMatch(p.basename(e.path)))
        .cast<File>()
        .toList();
    files.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
    final events = <PathwiseEvent>[];
    for (final file in files) {
      for (final line in await file.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          final json = jsonDecode(line);
          if (json is Map) {
            events.add(PathwiseEvent.fromJson(json.cast<String, Object?>()));
          }
        } on Object {
          // A crash can leave a partial last line. Skip it.
        }
      }
    }
    return events;
  }

  @override
  Future<void> clearEvents() async {
    final dir = await directory();
    if (!await dir.exists()) return;
    await for (final entry in dir.list()) {
      if (entry is File && _fileName.hasMatch(p.basename(entry.path))) {
        await entry.delete();
      }
    }
  }
}
