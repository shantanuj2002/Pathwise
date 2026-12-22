import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathwise/pathwise.dart';
import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;

/// The SDK and the CLI share only the files in `shared/`. These tests load
/// the same schema and examples as `cli/test/schema_test.dart`.
void main() {
  final shared =
      p.normalize(p.join(Directory.current.path, '..', '..', 'shared'));
  String read(String relative) =>
      File(p.join(shared, relative)).readAsStringSync();

  final eventSchema = JsonSchema.create(
    jsonDecode(read('event-schema/event.schema.json')),
    schemaVersion: SchemaVersion.draft2020_12,
  );

  void expectValid(PathwiseEvent event) {
    // Round trip through JSON text, as the storage does.
    final json = jsonDecode(jsonEncode(event.toJson()));
    final result = eventSchema.validate(json);
    expect(result.errors, isEmpty, reason: jsonEncode(json));
  }

  test('every example event parses and serializes back to the same JSON', () {
    final lines = read('event-schema/examples/valid-events.jsonl')
        .split('\n')
        .where((l) => l.trim().isNotEmpty);
    expect(lines, isNotEmpty);
    for (final line in lines) {
      final original = jsonDecode(line) as Map<String, Object?>;
      final event = PathwiseEvent.fromJson(original);
      expectValid(event);
      final back = event.toJson();
      for (final entry in original.entries) {
        expect(back[entry.key], entry.value, reason: '${entry.key} in $line');
      }
    }
  });

  test('events built by the SDK match the schema', () {
    final ts = DateTime.utc(2025, 1, 15, 10, 0, 0, 120, 456);
    const session = 'b1c7e0a2-9f3d-4a5b-8c6e-2d1f0a9b7c33';
    expectValid(PathwiseEvent(
      eventId: '3f2b8c1e-5a0d-4e7e-9d11-0c8f6a2b7d44',
      type: PathwiseEventType.screenView,
      name: 'product_detail',
      sessionId: session,
      sequence: 2,
      timestamp: ts,
      applicationId: 'shop_sample',
      manifestVersion: null,
      navigation: const NavigationInfo(action: NavigationAction.push),
    ));
    expectValid(PathwiseEvent(
      eventId: '7a9d2e44-1b6c-4f08-a3d5-6e0b4c8f1a92',
      type: PathwiseEventType.action,
      name: 'add_to_cart',
      sessionId: session,
      sequence: 3,
      timestamp: ts,
      applicationId: 'shop_sample',
      manifestVersion: 2,
      screenId: 'product_detail',
      routeName: '/product',
      properties: const {
        'product_id': 'p1',
        'price': 45.0,
        'quantity': 2,
        'in_stock': true,
        'size': null
      },
    ));
  });

  test('timestamps are UTC with millisecond precision', () {
    expect(
        PathwiseEvent.formatTimestamp(
            DateTime.utc(2025, 1, 15, 10, 0, 0, 120, 456)),
        '2025-01-15T10:00:00.120Z');
    expect(PathwiseEvent.formatTimestamp(DateTime.utc(2025, 1, 15)),
        '2025-01-15T00:00:00.000Z');
  });

  test('the example manifest loads', () {
    final manifest = Manifest.fromJson(
        jsonDecode(read('manifest-schema/examples/valid-manifest.json'))
            as Map<String, Object?>);
    expect(manifest.applicationId, 'sample_app');
    expect(manifest.screenIdForRoute('/'), 'home');
    expect(manifest.screenIdForClass('OptionChainScreen'), 'option_chain');
  });

  test('a different major schema version is rejected', () {
    final json = jsonDecode(
            read('event-schema/examples/valid-events.jsonl').split('\n').first)
        as Map<String, Object?>;
    json['schema_version'] = '2.0';
    expect(() => PathwiseEvent.fromJson(json), throwsFormatException);
  });

  test('screen ids follow the CLI rule', () {
    expect(deriveScreenId('ProductDetailScreen'), 'product_detail');
    expect(deriveScreenId('LoginPage'), 'login');
    expect(deriveScreenId('HTTPSettingsPage'), 'http_settings');
    expect(deriveScreenId('Screen'), 'screen');
    expect(deriveScreenId('_PrivateScreen'), 'private');
  });
}
