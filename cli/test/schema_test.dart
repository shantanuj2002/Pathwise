import 'dart:convert';
import 'dart:io';

import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Contract tests for the JSON Schemas in `shared/`. The SDK has to pass the
/// same examples, so these files are the shared contract.
void main() {
  final shared = p.normalize(p.join(Directory.current.path, '..', 'shared'));

  Map<String, dynamic> readJson(String relative) =>
      jsonDecode(File(p.join(shared, relative)).readAsStringSync())
          as Map<String, dynamic>;

  JsonSchema loadSchema(String relative) => JsonSchema.create(
        readJson(relative),
        schemaVersion: SchemaVersion.draft2020_12,
      );

  late JsonSchema manifestSchema;
  late JsonSchema eventSchema;

  setUpAll(() {
    manifestSchema = loadSchema('manifest-schema/manifest.schema.json');
    eventSchema = loadSchema('event-schema/event.schema.json');
  });

  group('manifest schema', () {
    Map<String, dynamic> validManifest() =>
        readJson('manifest-schema/examples/valid-manifest.json');

    test('accepts the example manifest', () {
      final result = manifestSchema.validate(validManifest());
      expect(result.errors, isEmpty);
    });

    test('rejects a manifest missing a required section', () {
      final manifest = validManifest()..remove('unresolved');
      expect(manifestSchema.validate(manifest).isValid, isFalse);
    });

    test('rejects an unsupported schema major version', () {
      final manifest = validManifest()..['schema_version'] = '2.0';
      expect(manifestSchema.validate(manifest).isValid, isFalse);
    });

    test('rejects a navigation action outside the allowed set', () {
      final manifest = validManifest();
      (manifest['navigation'] as List).first['action'] = 'teleport';
      expect(manifestSchema.validate(manifest).isValid, isFalse);
    });

    test('rejects a confidence value outside high/medium/low', () {
      final manifest = validManifest();
      (manifest['screens'] as List).first['confidence'] = 'certain';
      expect(manifestSchema.validate(manifest).isValid, isFalse);
    });

    test('rejects ids that are not snake_case', () {
      final manifest = validManifest();
      (manifest['screens'] as List).first['id'] = 'HomeScreen';
      expect(manifestSchema.validate(manifest).isValid, isFalse);
    });

    test('rejects a malformed content hash', () {
      final manifest = validManifest()..['content_hash'] = 'abc';
      expect(manifestSchema.validate(manifest).isValid, isFalse);
    });

    test('rejects unknown top-level fields except under extensions', () {
      final withUnknown = validManifest()..['surprise'] = 1;
      expect(manifestSchema.validate(withUnknown).isValid, isFalse);

      final withExtension = validManifest()..['extensions'] = {'surprise': 1};
      expect(manifestSchema.validate(withExtension).isValid, isTrue);
    });

    test('accepts a null to_screen for an unresolved edge', () {
      final manifest = validManifest();
      final edge = (manifest['navigation'] as List).last as Map;
      expect(edge['to_screen'], isNull);
      expect(manifestSchema.validate(manifest).isValid, isTrue);
    });
  });

  group('manifest event definitions (developer-configured events)', () {
    Map<String, dynamic> manifestWithEvent(
        void Function(Map<String, dynamic>) edit) {
      final manifest = readJson('manifest-schema/examples/valid-manifest.json');
      final event = (manifest['events'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((e) => e['name'] == 'select_option_strike');
      edit(event);
      return manifest;
    }

    test('the example carries required properties and constraints', () {
      final manifest = manifestWithEvent((_) {});
      expect(manifestSchema.validate(manifest).errors, isEmpty);
      final event = (manifest['events'] as List)
          .cast<Map>()
          .singleWhere((e) => e['name'] == 'select_option_strike');
      expect(event['required'], ['underlying', 'strike_price', 'option_type']);
      expect(
          event['constraints'],
          containsPair('option_type', {
            'allowed_values': ['CE', 'PE']
          }));
    });

    test('runtime bindings are not part of the manifest', () {
      final manifest = manifestWithEvent(
          (e) => e['bindings'] = {'underlying': 'option.symbol'});
      expect(manifestSchema.validate(manifest).isValid, isFalse);
    });

    test('constraints reject unknown keys and invalid values', () {
      expect(
          manifestSchema
              .validate(manifestWithEvent((e) => e['constraints'] = {
                    'x': {'regex': '.*'}
                  }))
              .isValid,
          isFalse);
      expect(
          manifestSchema
              .validate(manifestWithEvent((e) => e['constraints'] = {
                    'x': {'max_length': -1}
                  }))
              .isValid,
          isFalse);
      expect(
          manifestSchema
              .validate(manifestWithEvent((e) => e['constraints'] = {
                    'x': {'allowed_values': []}
                  }))
              .isValid,
          isFalse);
    });

    test('required names must be snake_case and unique', () {
      expect(
          manifestSchema
              .validate(manifestWithEvent((e) => e['required'] = ['Bad']))
              .isValid,
          isFalse);
      expect(
          manifestSchema
              .validate(manifestWithEvent((e) => e['required'] = ['a', 'a']))
              .isValid,
          isFalse);
    });

    test('property types stay limited to the known set', () {
      expect(
          manifestSchema
              .validate(manifestWithEvent(
                  (e) => (e['properties'] as Map)['x'] = 'text'))
              .isValid,
          isFalse);
    });
  });

  group('event schema', () {
    List<Map<String, dynamic>> validEvents() => [
          for (final line in File(
                  p.join(shared, 'event-schema/examples/valid-events.jsonl'))
              .readAsLinesSync()
              .where((l) => l.trim().isNotEmpty))
            jsonDecode(line) as Map<String, dynamic>,
        ];

    test('accepts every example event line', () {
      final events = validEvents();
      expect(events, isNotEmpty);
      for (final event in events) {
        final result = eventSchema.validate(event);
        expect(result.errors, isEmpty, reason: jsonEncode(event));
      }
    });

    test('example events have unique ids and consecutive sequence numbers', () {
      final events = validEvents();
      expect({for (final e in events) e['event_id']}.length, events.length);
      expect([for (final e in events) e['sequence']],
          [for (var i = 1; i <= events.length; i++) i]);
    });

    test('rejects a timestamp without UTC designator', () {
      final event = validEvents().first
        ..['timestamp'] = '2025-01-15T10:00:00.120';
      expect(eventSchema.validate(event).isValid, isFalse);
    });

    test('rejects a non-UUID event id', () {
      final event = validEvents().first..['event_id'] = 'abc';
      expect(eventSchema.validate(event).isValid, isFalse);
    });

    test('rejects sequence numbers below 1', () {
      final event = validEvents().first..['sequence'] = 0;
      expect(eventSchema.validate(event).isValid, isFalse);
    });

    test('rejects nested property values', () {
      final event = validEvents()[2];
      (event['properties'] as Map)['nested'] = {'a': 1};
      expect(eventSchema.validate(event).isValid, isFalse);
    });

    test('rejects an unknown event type', () {
      final event = validEvents().first..['type'] = 'click';
      expect(eventSchema.validate(event).isValid, isFalse);
    });

    test('requires manifest_version, allowing null when no manifest was loaded',
        () {
      final withNull = validEvents().last;
      expect(withNull['manifest_version'], isNull);
      expect(eventSchema.validate(withNull).isValid, isTrue);

      final missing = validEvents().first..remove('manifest_version');
      expect(eventSchema.validate(missing).isValid, isFalse);
    });
  });
}
