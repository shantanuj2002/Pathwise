import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journey_sdk/journey_sdk.dart';
import 'package:path/path.dart' as p;

JourneyEvent event(int sequence, DateTime timestamp) => JourneyEvent(
      eventId:
          '00000000-0000-4000-8000-${sequence.toString().padLeft(12, '0')}',
      type: JourneyEventType.action,
      name: 'tap_$sequence',
      sessionId: 'b1c7e0a2-9f3d-4a5b-8c6e-2d1f0a9b7c33',
      sequence: sequence,
      timestamp: timestamp,
      applicationId: 'shop_sample',
      manifestVersion: null,
    );

void main() {
  late Directory dir;
  late LocalJsonStorage storage;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('journey_storage_');
    storage =
        LocalJsonStorage(directory: Directory(p.join(dir.path, 'events')));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('writes one JSONL file per UTC day and reads events back in order',
      () async {
    await storage.saveEvents([
      event(1, DateTime.utc(2025, 1, 15, 23, 59)),
      event(2, DateTime.utc(2025, 1, 16, 0, 1)),
    ]);
    await storage.saveEvent(event(3, DateTime.utc(2025, 1, 16, 8)));

    final files = Directory(p.join(dir.path, 'events'))
        .listSync()
        .map((f) => p.basename(f.path))
        .toList()
      ..sort();
    expect(files, ['events_2025-01-15.jsonl', 'events_2025-01-16.jsonl']);
    expect((await storage.getEvents()).map((e) => e.sequence), [1, 2, 3]);
  });

  test('a partial or malformed line is skipped', () async {
    await storage.saveEvent(event(1, DateTime.utc(2025, 1, 15)));
    final file = File(p.join(dir.path, 'events', 'events_2025-01-15.jsonl'));
    file.writeAsStringSync('{"schema_version":"1.0","event_id":\n',
        mode: FileMode.append);
    await storage.saveEvent(event(2, DateTime.utc(2025, 1, 15, 1)));

    expect((await storage.getEvents()).map((e) => e.sequence), [1, 2]);
  });

  test('clearEvents removes only event files', () async {
    await storage.saveEvent(event(1, DateTime.utc(2025, 1, 15)));
    final other = File(p.join(dir.path, 'events', 'notes.txt'))
      ..writeAsStringSync('keep');
    await storage.clearEvents();

    expect(await storage.getEvents(), isEmpty);
    expect(other.existsSync(), isTrue);
  });

  test('reading a directory that does not exist returns no events', () async {
    expect(
        await LocalJsonStorage(
                directory: Directory(p.join(dir.path, 'missing')))
            .getEvents(),
        isEmpty);
  });
}
