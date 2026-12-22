import 'dart:convert';

import 'package:pathwise_cli/pathwise_cli.dart';
import 'package:test/test.dart';

Map<String, dynamic> _suggestionJson() => {
      'id': 'evt_0000000000000001',
      'key': 'track:picked',
      'name': 'picked',
      'kind': 'interaction',
      'origin': 'tracking_call',
      'screen_id': 'home',
      'screen_class': 'HomeScreen',
      'owner_class': 'HomeScreen',
      'trigger': {'widget': 'InkWell', 'callback': 'onTap'},
      'component': null,
      'label': null,
      'source': {'file': 'lib/a.dart', 'line': 3, 'column': 5},
      'callback_source': null,
      'candidate_properties': [],
      'confidence': 'high',
      'finding_ids': ['x'],
      'name_note': null,
    };

Map<String, dynamic> _eventJson([void Function(Map<String, dynamic>)? edit]) {
  final json = <String, dynamic>{
    'id': 'evt_0000000000000001',
    'key': 'track:picked',
    'decision': 'pending_review',
    'decided_at': null,
    'notes': null,
    'definition': {
      'name': 'picked',
      'type': 'interaction',
      'screen_id': 'home'
    },
    'properties': {
      'symbol': {'type': 'string', 'required': true},
    },
    'bindings': {'symbol': 'item.symbol'},
    'source_present': true,
    'detected': _suggestionJson(),
  };
  edit?.call(json);
  return json;
}

EventConfig _parse(Map<String, dynamic> event) => EventConfig.fromJson({
      'schema_version': '1.0',
      'events': [event],
    }, origin: 'event-config.json');

void main() {
  group('validateBinding', () {
    test('accepts plain reference paths', () {
      for (final ok in [
        'option',
        'option.symbol',
        'widget.option.strikePrice',
        'this.value',
        '_private.field',
        'item?.name',
        'item!.name',
        'a.b?.c!',
      ]) {
        expect(validateBinding(ok), isNull, reason: ok);
      }
    });

    test('rejects anything that could be executable or ambiguous', () {
      for (final bad in [
        '',
        'option.symbol()',
        "option['symbol']",
        'options[0]',
        'a + b',
        'a ? b : c',
        '"text"',
        "'text'",
        '42',
        'true',
        'null',
        'new Foo()',
        'a;b',
        'a b',
        'a.b.c();',
        r'$x',
        'a..b',
        '.a',
        'a.',
        'await foo',
        '{}',
        'a\nb',
        'a\n',
        'a\r',
        ' a',
        'a ',
        'x' * 121,
      ]) {
        expect(validateBinding(bad), isNotNull, reason: bad);
      }
    });

    test('explains how to fix a rejected binding', () {
      expect(validateBinding('a()'), contains('plain reference'));
    });
  });

  group('PropertyConstraints.problems', () {
    test('min and max need a numeric type and must be ordered', () {
      expect(PropertyConstraints(min: 1, max: 5).problems('number'), isEmpty);
      expect(PropertyConstraints(min: 1).problems('string'), isNotEmpty);
      expect(PropertyConstraints(min: 5, max: 1).problems('integer'),
          ['min is greater than max']);
    });

    test('max_length needs a string', () {
      expect(PropertyConstraints(maxLength: 5).problems('string'), isEmpty);
      expect(PropertyConstraints(maxLength: 5).problems('number'), isNotEmpty);
    });

    test('allowed values must match the type', () {
      expect(
          PropertyConstraints(allowedValues: ['CE', 'PE']).problems('string'),
          isEmpty);
      expect(PropertyConstraints(allowedValues: [1, 2]).problems('integer'),
          isEmpty);
      expect(PropertyConstraints(allowedValues: ['x']).problems('number'),
          isNotEmpty);
      expect(PropertyConstraints(allowedValues: []).problems('string'),
          isNotEmpty);
    });
  });

  group('EventConfig JSON', () {
    test('round-trips exactly', () {
      final json = {
        'schema_version': '1.0',
        'events': [
          _eventJson((e) {
            (e['properties'] as Map)['strike'] = {
              'type': 'number',
              'required': false,
              'constraints': {'min': 0, 'max': 100},
            };
            e['decision'] = 'approved';
            e['decided_at'] = '2025-01-15T10:00:00.000Z';
            e['notes'] = 'checked';
          }),
        ],
      };

      final config = EventConfig.fromJson(json, origin: 'x');

      expect(jsonEncode(config.toJson()), jsonEncode(json));
    });

    test('keeps the order of properties', () {
      final config = _parse(_eventJson((e) {
        e['properties'] = {
          'zeta': {'type': 'string', 'required': true},
          'alpha': {'type': 'string', 'required': true},
        };
        e['bindings'] = {};
      }));

      expect(config.events.single.properties.keys, ['zeta', 'alpha']);
    });

    test('an empty file content is a valid empty config', () {
      final config = EventConfig.fromJson(
          {'schema_version': '1.0', 'events': []},
          origin: 'x');
      expect(config.events, isEmpty);
    });

    void rejects(String why, Map<String, dynamic> event, String message) {
      test('rejects $why', () {
        expect(
          () => _parse(event),
          throwsA(isA<PathwiseException>()
              .having((e) => e.message, 'message', contains(message))),
        );
      });
    }

    rejects('an unknown field', _eventJson((e) => e['extra'] = 1),
        'unknown field "extra"');
    rejects('an unknown decision', _eventJson((e) => e['decision'] = 'maybe'),
        '"decision"');
    rejects(
        'an invalid event name',
        _eventJson((e) => (e['definition'] as Map)['name'] = 'Bad-Name'),
        'snake_case');
    rejects(
        'an invalid property type',
        _eventJson((e) =>
            ((e['properties'] as Map)['symbol'] as Map)['type'] = 'text'),
        'properties.symbol.type');
    rejects(
        'an invalid property name',
        _eventJson((e) => (e['properties'] as Map)['Bad'] = {
              'type': 'string',
              'required': true
            }),
        'property name');
    rejects(
        'a missing required flag',
        _eventJson((e) =>
            ((e['properties'] as Map)['symbol'] as Map).remove('required')),
        'required');
    rejects(
        'a binding without a property',
        _eventJson((e) => (e['bindings'] as Map)['ghost'] = 'a.b'),
        'no matching property');
    rejects(
        'a binding that is a call',
        _eventJson((e) => (e['bindings'] as Map)['symbol'] = 'item.symbol()'),
        'plain reference');
    rejects('a malformed detected snapshot',
        _eventJson((e) => e['detected'] = {'id': 1}), '"detected"');
    rejects(
        'malformed constraints',
        _eventJson((e) => ((e['properties'] as Map)['symbol']
            as Map)['constraints'] = {'bogus': 1}),
        'constraints');

    test('rejects duplicate names and duplicate keys', () {
      final a = _eventJson();
      final b = _eventJson((e) => e['key'] = 'track:other');
      expect(
        () => EventConfig.fromJson({
          'schema_version': '1.0',
          'events': [a, b]
        }, origin: 'x'),
        throwsA(isA<PathwiseException>()
            .having((e) => e.message, 'm', contains('duplicate event name'))),
      );
      final c = _eventJson((e) => (e['definition'] as Map)['name'] = 'other');
      expect(
        () => EventConfig.fromJson({
          'schema_version': '1.0',
          'events': [a, c]
        }, origin: 'x'),
        throwsA(isA<PathwiseException>()
            .having((e) => e.message, 'm', contains('duplicate key'))),
      );
    });

    test('rejects an unsupported schema version and unknown top-level fields',
        () {
      expect(
          () => EventConfig.fromJson({'schema_version': '2.0', 'events': []},
              origin: 'x'),
          throwsA(isA<PathwiseException>()));
      expect(
          () => EventConfig.fromJson(
              {'schema_version': '1.0', 'events': [], 'x': 1},
              origin: 'x'),
          throwsA(isA<PathwiseException>()));
    });

    test('error messages name the file and the event index', () {
      expect(
        () => _parse(_eventJson((e) => e['decision'] = 'maybe')),
        throwsA(isA<PathwiseException>()
            .having((e) => e.message, 'm', contains('events[0]'))),
      );
    });
  });
}
