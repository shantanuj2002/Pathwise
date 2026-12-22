import 'dart:convert';
import 'dart:io';

import 'package:pathwise_cli/pathwise_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../analyzer/support.dart';

final _now = DateTime.utc(2025, 1, 15, 10);

void main() {
  late Directory work;
  late AnalysisResult analysis;

  setUpAll(() {
    work = copyDirectory(
        Directory(fixturePath),
        Directory(p.join(
            Directory.systemTemp.createTempSync('pathwise_wf_').path, 'app')));
    analysis = analyzeProject(work);
  });
  tearDownAll(() => cleanup(work));

  EventCatalog merge([EventConfig? stored]) =>
      EventCatalog.merge(stored ?? EventConfig(), analysis);

  /// A catalog where select_option_strike is fully configured.
  EventWorkflow configured(EventCatalog catalog) {
    final w = EventWorkflow(catalog);
    for (final t in ['underlying', 'strike_price', 'option_type']) {
      w.setProperty('select_option_strike', t,
          PropertyEdit(type: t == 'strike_price' ? 'number' : 'string'));
    }
    w.removeProperty('select_option_strike', 'lot_size');
    w.removeProperty('select_option_strike', 'is_weekly');
    return w;
  }

  group('merge', () {
    test('seeds new suggestions as suggested, with candidate properties', () {
      final catalog = merge();

      expect(catalog.config.events.map((e) => e.name),
          ['select_option_strike', 'profile_save_press', 'select_item']);
      expect(
          catalog.config.events
              .every((e) => e.decision == EventDecision.suggested),
          isTrue);

      final e = catalog.config.byName('select_option_strike')!;
      expect(e.properties.keys, [
        'underlying',
        'strike_price',
        'option_type',
        'lot_size',
        'is_weekly'
      ]);
      expect(e.properties['underlying']!.type, 'string',
          reason: 'taken from the declared type of Option.symbol');
      expect(e.properties['strike_price']!.type, 'number');
      expect(e.properties['lot_size']!.type, 'number');
      expect(
          e.bindings,
          {
            'underlying': 'option.symbol',
            'strike_price': 'option.strikePrice',
            'option_type': 'option.optionType',
          },
          reason:
              'literal values such as 50 or true are not valid bindings and are not seeded');
    });

    test('is idempotent and deterministic', () {
      final first = merge();
      final second =
          merge(EventConfig.fromJson(first.config.toJson(), origin: 'x'));

      expect(jsonEncode(second.config.toJson()),
          jsonEncode(first.config.toJson()));
    });

    test('preserves developer edits when merged again', () {
      final first = merge();
      final w = EventWorkflow(first);
      w.rename('profile_save_press', 'profile_saved');
      w.setProperty('profile_saved', 'user_id',
          const PropertyEdit(type: 'string', binding: 'user.id'));

      final again =
          merge(EventConfig.fromJson(first.config.toJson(), origin: 'x'));

      final e = again.config
          .byKey('ui:ProfileScreen:TextButton.onPressed:label:save:1')!;
      expect(e.name, 'profile_saved');
      expect(e.properties.keys, ['user_id']);
      expect(e.bindings['user_id'], 'user.id');
      expect(again.config.events, hasLength(3),
          reason: 'no duplicate for the renamed event');
    });

    test('keeps an event whose source disappeared and flags it', () {
      final stored = merge().config;
      final fewer = EventCatalog.merge(
        EventConfig.fromJson(stored.toJson(), origin: 'x'),
        analyzeSource({'a.dart': 'class A {}'}),
      );

      expect(fewer.config.events, hasLength(3));
      expect(fewer.config.events.every((e) => !e.sourcePresent), isTrue);

      final back = EventCatalog.merge(fewer.config, analysis);
      expect(back.config.events.every((e) => e.sourcePresent), isTrue);
    });

    test('a new suggestion never takes a name already used by another event',
        () {
      final stored = EventConfig(events: [
        ConfiguredEvent(
          id: 'evt_manual',
          key: 'manual:1',
          name: 'profile_save_press',
          kind: EventKind.custom,
          screenId: null,
          detected: EventSuggestionBuilder().build(analysis).first,
        ),
      ]);

      final catalog = merge(stored);

      expect(
          catalog.config
              .byKey('ui:ProfileScreen:TextButton.onPressed:label:save:1')!
              .name,
          'profile_save_press_2');
    });
  });

  group('approval', () {
    test('lists everything missing before an event can be approved', () {
      final w = EventWorkflow(merge());

      expect(
        () => w.approve('select_option_strike', now: _now),
        throwsA(isA<PathwiseException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('"lot_size" has no binding'),
            contains('"is_weekly" has no binding'),
          ),
        )),
      );
      expect(w.catalog.config.byName('select_option_strike')!.decision,
          EventDecision.suggested);
    });

    test('an event without properties can be approved straight away', () {
      final w = EventWorkflow(merge());

      w.approve('profile_save_press', now: _now);

      final e = w.catalog.config.byName('profile_save_press')!;
      expect(e.decision, EventDecision.approved);
      expect(e.decidedAt, '2025-01-15T10:00:00.000Z');
    });

    test(
        'approval is explicit: suggestions are never approved by merging or review',
        () {
      final w = EventWorkflow(merge());

      w.startReview();

      expect(
          w.catalog.config.events
              .any((e) => e.decision == EventDecision.approved),
          isFalse);
    });

    test(
        'startReview moves suggested events to pending_review and leaves decisions alone',
        () {
      final w = EventWorkflow(merge());
      w.reject('select_item', now: _now);
      w.approve('profile_save_press', now: _now);

      final queue = w.startReview();

      expect(queue.map((v) => v.event.name), ['select_option_strike']);
      expect(w.catalog.config.byName('profile_save_press')!.decision,
          EventDecision.approved);
      expect(w.catalog.config.byName('select_item')!.decision,
          EventDecision.rejected);
    });

    test('a fully configured event is approved', () {
      final w = configured(merge());

      w.approve('select_option_strike', now: _now);

      expect(w.catalog.config.byName('select_option_strike')!.decision,
          EventDecision.approved);
    });

    test('approving twice is an error', () {
      final w = EventWorkflow(merge());
      w.approve('profile_save_press', now: _now);

      expect(() => w.approve('profile_save_press', now: _now),
          throwsA(isA<PathwiseException>()));
    });

    test('a rejected event can be approved again', () {
      final w = EventWorkflow(merge());
      w.reject('profile_save_press', now: _now, reason: 'not needed');
      expect(
          w.catalog.config.byName('profile_save_press')!.notes, 'not needed');

      w.approve('profile_save_press', now: _now);

      expect(w.catalog.config.byName('profile_save_press')!.decision,
          EventDecision.approved);
    });

    test('invalid constraints block approval', () {
      final w = configured(merge());
      w.setProperty(
          'select_option_strike', 'strike_price', const PropertyEdit(min: 0));
      final event = w.catalog.config.byName('select_option_strike')!;
      event.properties['strike_price']!.constraints.max = -5; // hand edit

      expect(() => w.approve('select_option_strike', now: _now),
          throwsA(isA<PathwiseException>()));
    });

    test('unknown events produce a helpful error', () {
      final w = EventWorkflow(merge());
      expect(
        () => w.approve('nope', now: _now),
        throwsA(isA<PathwiseException>()
            .having((e) => e.message, 'm', contains('pathwise events'))),
      );
    });

    test('events can be found by id as well as by name', () {
      final catalog = merge();
      final e = catalog.config.byName('profile_save_press')!;

      expect(catalog.find(e.id)!.event, same(e));
    });
  });

  group('integration status', () {
    test('an approved event with an existing trackAction call is integrated',
        () {
      final w = configured(merge());
      w.approve('select_option_strike', now: _now);

      final view = w.catalog.find('select_option_strike')!;

      expect(view.status, EventStatus.integrated);
      expect(view.calls, hasLength(1));
    });

    test('an approved event without a call is integration_required', () {
      final w = EventWorkflow(merge());
      w.approve('profile_save_press', now: _now);

      expect(w.catalog.find('profile_save_press')!.status,
          EventStatus.integrationRequired);
    });

    test(
        'status follows the name: a rename of an integrated event needs integration again',
        () {
      final w = configured(merge());
      w.approve('select_option_strike', now: _now);

      w.rename('select_option_strike', 'pick_strike');
      w.approve('pick_strike', now: _now);

      expect(w.catalog.find('pick_strike')!.status,
          EventStatus.integrationRequired);
    });

    test('unapproved events keep their decision as status', () {
      final w = EventWorkflow(merge());
      w.startReview();
      w.reject('select_item', now: _now);

      expect(w.catalog.find('select_option_strike')!.status,
          EventStatus.pendingReview);
      expect(w.catalog.find('select_item')!.status, EventStatus.rejected);
    });

    test('differences between the call and the configuration are reported', () {
      final w = configured(merge());
      w.setProperty('select_option_strike', 'expiry',
          const PropertyEdit(type: 'string', binding: 'option.expiry'));
      w.setProperty('select_option_strike', 'underlying',
          const PropertyEdit(binding: 'other.symbol'));
      w.approve('select_option_strike', now: _now);

      final notes = w.catalog.find('select_option_strike')!.integrationNotes;

      expect(
          notes.any(
              (n) => n.contains('does not pass required property "expiry"')),
          isTrue);
      expect(
          notes.any(
              (n) => n.contains('passes `option.symbol` for "underlying"')),
          isTrue);
      expect(notes.any((n) => n.contains('passes "lot_size"')), isTrue);
      expect(notes.any((n) => n.contains('passes "is_weekly"')), isTrue);
    });

    test('an optional property that the call omits is not a difference', () {
      final w = configured(merge());
      w.setProperty(
          'select_option_strike',
          'expiry',
          const PropertyEdit(
              type: 'string', binding: 'option.expiry', required: false));
      w.approve('select_option_strike', now: _now);

      final notes = w.catalog.find('select_option_strike')!.integrationNotes;

      expect(notes.any((n) => n.contains('expiry')), isFalse);
    });
  });

  group('editing', () {
    test(
        'any edit returns an approved event to pending_review and clears the decision time',
        () {
      final w = EventWorkflow(merge());
      w.approve('profile_save_press', now: _now);

      w.setProperty(
          'profile_save_press', 'user_id', const PropertyEdit(type: 'string'));

      final e = w.catalog.config.byName('profile_save_press')!;
      expect(e.decision, EventDecision.pendingReview);
      expect(e.decidedAt, isNull);
    });

    test('rename validates and keeps names unique', () {
      final w = EventWorkflow(merge());

      expect(() => w.rename('profile_save_press', 'Bad Name'),
          throwsA(isA<PathwiseException>()));
      expect(() => w.rename('profile_save_press', 'select_option_strike'),
          throwsA(isA<PathwiseException>()));
      expect(() => w.rename('profile_save_press', 'profile_save_press'),
          throwsA(isA<PathwiseException>()));

      w.rename('profile_save_press', 'save_profile');
      expect(w.catalog.config.byName('save_profile'), isNotNull);
      expect(w.catalog.config.byName('profile_save_press'), isNull);
    });

    test('a new property needs a type', () {
      final w = EventWorkflow(merge());

      expect(
          () => w.setProperty('profile_save_press', 'user_id',
              const PropertyEdit(binding: 'user.id')),
          throwsA(isA<PathwiseException>()
              .having((e) => e.message, 'm', contains('--type'))));
    });

    test('rejects invalid names, types and bindings and changes nothing', () {
      final w = EventWorkflow(merge());
      final before = jsonEncode(w.catalog.config.toJson());

      expect(
          () => w.setProperty(
              'profile_save_press', 'Bad', const PropertyEdit(type: 'string')),
          throwsA(isA<PathwiseException>()));
      expect(
          () => w.setProperty(
              'profile_save_press', 'x', const PropertyEdit(type: 'text')),
          throwsA(isA<PathwiseException>()));
      expect(
          () => w.setProperty('profile_save_press', 'x',
              const PropertyEdit(type: 'string', binding: 'a.b()')),
          throwsA(isA<PathwiseException>()));
      expect(
          () => w.setProperty('profile_save_press', 'x',
              const PropertyEdit(type: 'string', min: 1)),
          throwsA(isA<PathwiseException>()));

      expect(jsonEncode(w.catalog.config.toJson()), before);
    });

    test('parses allowed values against the type', () {
      final w = EventWorkflow(merge());
      w.setProperty('profile_save_press', 'tier',
          const PropertyEdit(type: 'string', allowedValues: ['gold', 'basic']));
      w.setProperty('profile_save_press', 'level',
          const PropertyEdit(type: 'integer', allowedValues: ['1', '2']));

      final props = w.catalog.config.byName('profile_save_press')!.properties;
      expect(props['tier']!.constraints.allowedValues, ['gold', 'basic']);
      expect(props['level']!.constraints.allowedValues, [1, 2]);
      expect(
          () => w.setProperty('profile_save_press', 'level',
              const PropertyEdit(allowedValues: ['x'])),
          throwsA(isA<PathwiseException>()));
    });

    test('constraints can be cleared and updated separately', () {
      final w = EventWorkflow(merge());
      w.setProperty('profile_save_press', 'n',
          const PropertyEdit(type: 'number', min: 0, max: 10));
      w.setProperty('profile_save_press', 'n', const PropertyEdit(max: 20));
      var c = w.catalog.config
          .byName('profile_save_press')!
          .properties['n']!
          .constraints;
      expect((c.min, c.max), (0, 20));

      w.setProperty('profile_save_press', 'n',
          const PropertyEdit(clearConstraints: true));
      c = w.catalog.config
          .byName('profile_save_press')!
          .properties['n']!
          .constraints;
      expect(c.isEmpty, isTrue);
    });

    test('removing a property removes its binding', () {
      final w = EventWorkflow(merge());

      w.removeProperty('select_option_strike', 'underlying');

      final e = w.catalog.config.byName('select_option_strike')!;
      expect(e.properties.containsKey('underlying'), isFalse);
      expect(e.bindings.containsKey('underlying'), isFalse);
      expect(() => w.removeProperty('select_option_strike', 'underlying'),
          throwsA(isA<PathwiseException>()));
    });
  });

  group('tracking code', () {
    test('generates the call from the approved configuration', () {
      final w = configured(merge());
      w.setProperty(
          'select_option_strike',
          'expiry',
          const PropertyEdit(
              type: 'string', binding: 'option.expiry', required: false));
      w.approve('select_option_strike', now: _now);

      final r = TrackingCodeGenerator()
          .generate(w.catalog.find('select_option_strike')!);

      expect(r.code, '''
Pathwise.trackAction(
  'select_option_strike',
  properties: {
    'underlying': option.symbol,
    'strike_price': option.strikePrice,
    'option_type': option.optionType,
    'expiry': option.expiry, // optional
  },
);''');
    });

    test('an event without properties is a one-line call', () {
      final w = EventWorkflow(merge());
      w.approve('profile_save_press', now: _now);

      final r = TrackingCodeGenerator()
          .generate(w.catalog.find('profile_save_press')!);

      expect(r.code, "Pathwise.trackAction('profile_save_press');");
    });

    test('targets the callback when no call exists yet', () {
      final w = EventWorkflow(merge());
      w.approve('profile_save_press', now: _now);

      final r = TrackingCodeGenerator()
          .generate(w.catalog.find('profile_save_press')!);

      expect(r.targetFile, 'lib/screens/profile_screen.dart');
      expect(
          r.targetLine,
          lineOf(readFixture('lib/screens/profile_screen.dart'),
              'onPressed: () {'));
      expect(r.callback, 'onPressed');
      expect(r.widget, 'TextButton');
      expect(r.alreadyPresent, isFalse);
      expect(r.explanation, contains('onPressed callback'));
      expect(r.explanation, contains('NavigatorObserver'));
      expect(r.explanation, contains('does not edit your source'));
      expect(r.notes.join(' '), contains('before any navigation'));
      expect(r.notes.join(' '),
          contains("import 'package:pathwise/pathwise.dart';"));
    });

    test('targets the existing call when there is one', () {
      final w = configured(merge());
      w.approve('select_option_strike', now: _now);

      final r = TrackingCodeGenerator()
          .generate(w.catalog.find('select_option_strike')!);

      expect(r.alreadyPresent, isTrue);
      expect(
          r.targetLine,
          lineOf(readFixture('lib/screens/option_chain_screen.dart'),
              'Pathwise.trackAction('));
    });

    test('explains binding scope inside a dynamic component', () {
      final w = configured(merge());
      w.approve('select_option_strike', now: _now);

      final r = TrackingCodeGenerator()
          .generate(w.catalog.find('select_option_strike')!);

      expect(
          r.notes.any(
              (n) => n.contains('`options[index]`') && n.contains('in scope')),
          isTrue);
    });

    test('does not modify the analyzed source', () {
      final before = snapshot(Directory(p.join(work.path, 'lib')));
      final w = configured(merge());
      w.approve('select_option_strike', now: _now);
      TrackingCodeGenerator().generate(w.catalog.find('select_option_strike')!);

      expect(snapshot(Directory(p.join(work.path, 'lib'))), before);
    });
  });

  group('separation of concerns', () {
    test(
        'definition, schema and bindings are separate sections and no values are stored',
        () {
      final w = configured(merge());
      w.approve('select_option_strike', now: _now);

      final json = w.catalog.config.byName('select_option_strike')!.toJson();

      expect((json['definition'] as Map).keys, ['name', 'type', 'screen_id']);
      expect((json['properties'] as Map)['underlying'],
          {'type': 'string', 'required': true});
      expect((json['bindings'] as Map)['underlying'], 'option.symbol');
      expect(jsonEncode(json), isNot(contains('NIFTY')));
    });
  });
}
