import 'dart:convert';
import 'dart:io';

import 'package:pathwise_cli/pathwise_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../analyzer/support.dart';

void main() {
  late Directory project;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() {
    project = copyDirectory(
      Directory(fixturePath),
      Directory(p.join(
          Directory.systemTemp.createTempSync('pathwise_ev_').path, 'app')),
    );
    out = StringBuffer();
    err = StringBuffer();
  });

  tearDown(() => cleanup(project));

  final fixedNow = DateTime.utc(2025, 1, 15, 10);

  Future<int> run(List<String> args, {bool withProject = true}) {
    out.clear();
    err.clear();
    return PathwiseRunner(out: out, err: err, clock: () => fixedNow).run([
      ...args,
      if (withProject) ...['-p', project.path]
    ]);
  }

  File configFile() =>
      File(p.join(project.path, '.pathwise', 'event-config.json'));
  Map<String, dynamic> readConfig() =>
      jsonDecode(configFile().readAsStringSync()) as Map<String, dynamic>;
  Map<String, dynamic> eventJson(String name) =>
      (readConfig()['events'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((e) => (e['definition'] as Map)['name'] == name);

  Future<void> init() async => run(['init']);

  /// Configures select_option_strike so that it can be approved.
  Future<void> configureStrike() async {
    await run([
      'events',
      'set-property',
      'select_option_strike',
      'underlying',
      '--type',
      'string'
    ]);
    await run([
      'events',
      'set-property',
      'select_option_strike',
      'strike_price',
      '--type',
      'number'
    ]);
    await run([
      'events',
      'set-property',
      'select_option_strike',
      'option_type',
      '--type',
      'string'
    ]);
    await run(
        ['events', 'remove-property', 'select_option_strike', 'lot_size']);
    await run(
        ['events', 'remove-property', 'select_option_strike', 'is_weekly']);
  }

  group('pathwise events (list)', () {
    test('requires init', () async {
      final code = await run(['events']);

      expect(code, 1);
      expect(err.toString(), contains('pathwise init'));
    });

    test('lists suggestions without writing anything', () async {
      await init();
      final before = snapshot(project);

      final code = await run(['events']);

      expect(code, 0, reason: err.toString());
      final text = out.toString();
      expect(text, contains('Events (3)'));
      expect(text, contains('select_option_strike'));
      expect(text, contains('profile_save_press'));
      expect(text, contains('select_item'));
      expect(text, contains('suggested'));
      expect(text, contains('lib/screens/profile_screen.dart:'));
      expect(snapshot(project), before, reason: 'listing is read-only');
      expect(configFile().existsSync(), isFalse);
    });

    test('`events list` and `events` are the same', () async {
      await init();
      await run(['events']);
      final plain = out.toString();

      await run(['events', 'list']);

      expect(out.toString(), plain);
    });

    test('accepts the project path before the subcommand', () async {
      await init();

      final code = await run(
          ['events', '-p', project.path, 'show', 'select_option_strike'],
          withProject: false);

      expect(code, 0, reason: err.toString());
      expect(out.toString(), contains('Event: select_option_strike'));
    });

    test('filters by status', () async {
      await init();
      await run(['events', 'review']);
      await run(['events', 'approve', 'profile_save_press']);

      await run(['events', '--status', 'integration_required']);
      expect(out.toString(), contains('profile_save_press'));
      expect(out.toString(), isNot(contains('select_option_strike')));

      await run(['events', 'list', '--status', 'approved']);
      expect(out.toString(), contains('profile_save_press'));

      await run(['events', '--status', 'rejected']);
      expect(out.toString(), contains('No events with status "rejected"'));
    });

    test('rejects an unknown status', () async {
      await init();

      expect(await run(['events', '--status', 'bogus']), 64);
    });

    test('a project with nothing to suggest says how suggestions arise',
        () async {
      final bare = makeProject({'lib/a.dart': 'class A {}'});
      addTearDown(() => cleanup(bare));
      await PathwiseRunner(out: out, err: err).run(['init', '-p', bare.path]);
      out.clear();

      await PathwiseRunner(out: out, err: err).run(['events', '-p', bare.path]);

      expect(out.toString(), contains('No event suggestions found'));
    });

    test('mentions files that could not be fully analyzed', () async {
      File(p.join(project.path, 'lib', 'broken.dart'))
          .writeAsStringSync('class B { void f( { }');
      await init();

      await run(['events']);

      expect(out.toString(), contains('could not be fully analyzed'));
    });
  });

  group('pathwise events review', () {
    test('creates the config and marks suggestions as pending_review',
        () async {
      await init();

      final code = await run(['events', 'review']);

      expect(code, 0, reason: err.toString());
      final events = (readConfig()['events'] as List).cast<Map>();
      expect(events, hasLength(3));
      expect(events.every((e) => e['decision'] == 'pending_review'), isTrue);
      final text = out.toString();
      expect(text, contains('Events awaiting review (3)'));
      expect(text, contains('needs: property "lot_size" has no binding'));
      expect(
          text, contains('ready: pathwise events approve profile_save_press'));
    });

    test('is repeatable and leaves the file byte-identical', () async {
      await init();
      await run(['events', 'review']);
      final first = configFile().readAsStringSync();

      await run(['events', 'review']);

      expect(configFile().readAsStringSync(), first);
    });

    test('does not queue approved or rejected events', () async {
      await init();
      await run(['events', 'review']);
      await run(['events', 'approve', 'profile_save_press']);
      await run(['events', 'reject', 'select_item']);

      await run(['events', 'review']);

      expect(out.toString(), contains('Events awaiting review (1)'));
      expect(out.toString(), isNot(contains('select_item')));
    });

    test('reports an empty queue', () async {
      final bare = makeProject({'lib/a.dart': 'class A {}'});
      addTearDown(() => cleanup(bare));
      final runner = PathwiseRunner(out: out, err: err);
      await runner.run(['init', '-p', bare.path]);
      out.clear();

      await runner.run(['events', 'review', '-p', bare.path]);

      expect(out.toString(), contains('No events are waiting for review'));
    });
  });

  group('pathwise events show', () {
    test('prints source, trigger, component and properties', () async {
      await init();

      final code = await run(['events', 'show', 'select_option_strike']);

      expect(code, 0, reason: err.toString());
      final text = out.toString();
      expect(text, contains('Status:     suggested'));
      expect(text, contains('Screen:     option_chain (OptionChainScreen)'));
      expect(text, contains('Trigger:    GestureDetector.onTap'));
      expect(text, contains('ListView.builder, current item `options[index]`'));
      expect(text,
          contains('underlying: string, required, binding option.symbol'));
      expect(text, contains('lot_size: number, required, binding (not set)'));
      expect(text, contains('Code is generated after approval'));
      expect(text, contains('Before approval:'));
    });

    test('does not write the config', () async {
      await init();

      await run(['events', 'show', 'select_option_strike']);

      expect(configFile().existsSync(), isFalse);
    });

    test('fails clearly for an unknown event', () async {
      await init();

      expect(await run(['events', 'show', 'nope']), 64);
      expect(err.toString(), contains('No event named "nope"'));
    });

    test('needs exactly one name', () async {
      await init();

      expect(await run(['events', 'show']), 64);
      expect(await run(['events', 'show', 'a', 'b']), 64);
    });
  });

  group('pathwise events approve', () {
    test('several events: all approved together, already approved skipped',
        () async {
      await init();
      await configureStrike();
      await run(['events', 'approve', 'select_item']);
      final code = await run([
        'events',
        'approve',
        'profile_save_press',
        'select_option_strike',
        'select_item'
      ]);
      expect(code, 0, reason: err.toString());
      expect(out.toString(), contains('Already approved: select_item'));
      expect(out.toString(), contains('Approved "profile_save_press"'));
      expect(out.toString(), contains('Approved "select_option_strike"'));
      expect(out.toString(), isNot(contains('Approved "select_item"')));
      for (final n in ['profile_save_press', 'select_option_strike']) {
        expect(eventJson(n)['decision'], 'approved', reason: n);
      }
    });
    test('several events: one not ready means none is approved', () async {
      await init();
      final before = await () async {
        await run(['events', 'review']);
        return configFile().readAsStringSync();
      }();
      final code = await run(
          ['events', 'approve', 'profile_save_press', 'select_option_strike']);
      expect(code, 1);
      expect(err.toString(), contains('Nothing was approved'));
      expect(err.toString(), contains('"lot_size" has no binding'));
      expect(configFile().readAsStringSync(), before);
    });
    test('describe sets a plain-language line and keeps the decision',
        () async {
      await init();
      await run(['events', 'approve', 'profile_save_press']);
      expect(
          await run([
            'events',
            'describe',
            'profile_save_press',
            'When someone saves their profile'
          ]),
          0,
          reason: err.toString());
      final e = eventJson('profile_save_press');
      expect(e['decision'], 'approved');
      expect((e['definition'] as Map)['description'],
          'When someone saves their profile');
      final plan = File(p.join(project.path, '.pathwise', 'TRACKING_PLAN.md'))
          .readAsStringSync();
      expect(plan, contains('**When someone saves their profile**'));

      expect(await run(['events', 'describe', 'profile_save_press', 'x' * 201]),
          1);
      expect(err.toString(), contains('longer than 200'));
    });
    test('a hand-edited description that is not one line is refused', () async {
      await init();
      await run(['events', 'review']);
      final json = readConfig();
      ((json['events'] as List).first as Map)['definition']['description'] =
          'two\nlines';
      configFile().writeAsStringSync(jsonEncode(json));
      expect(await run(['events']), 1);
      expect(err.toString(), contains('single line'));
    });
    test('fails with the list of missing items and keeps the config unchanged',
        () async {
      await init();
      await run(['events', 'review']);
      final before = configFile().readAsStringSync();

      final code = await run(['events', 'approve', 'select_option_strike']);

      expect(code, 1);
      expect(err.toString(), contains('Cannot approve "select_option_strike"'));
      expect(err.toString(), contains('"lot_size" has no binding'));
      expect(err.toString(), contains('pathwise events set-property'));
      expect(configFile().readAsStringSync(), before);
    });

    test('approves a configured event and records when', () async {
      await init();
      await configureStrike();

      final code = await run(['events', 'approve', 'select_option_strike']);

      expect(code, 0, reason: err.toString());
      expect(out.toString(),
          contains('Approved "select_option_strike" (integrated)'));
      final e = eventJson('select_option_strike');
      expect(e['decision'], 'approved');
      expect(e['decided_at'], '2025-01-15T10:00:00.000Z');
    });

    test('a new event without a call needs integration', () async {
      await init();

      await run(['events', 'approve', 'profile_save_press']);

      expect(out.toString(), contains('(integration_required)'));
      expect(
          out.toString(), contains('pathwise events show profile_save_press'));
    });

    test('adding the call keeps one entry, now integrated, with no duplicate',
        () async {
      await init();
      await run(['events', 'rename', 'profile_save_press', 'save_profile']);
      await run(['events', 'approve', 'save_profile']);
      final before = eventJson('save_profile');

      final screen =
          File(p.join(project.path, 'lib', 'screens', 'profile_screen.dart'));
      screen.writeAsStringSync(screen.readAsStringSync().replaceFirst(
          "debugPrint('saved');",
          "Pathwise.trackAction('save_profile');\n          debugPrint('saved');"));

      expect(await run(['events', 'show', 'save_profile']), 0);
      expect(out.toString(), contains('Status:     integrated'));
      expect(out.toString(), isNot(contains('was not found')));
      await run(['events']);
      expect(out.toString(), isNot(contains('save_profile_2')));

      await run(['events', 'review']); // A writing command, to persist.
      final events = (readConfig()['events'] as List)
          .cast<Map<String, dynamic>>()
          .where((e) => ((e['definition'] as Map)['name'] as String)
              .startsWith('save_profile'))
          .toList();
      expect(events, hasLength(1));
      expect(events.single['id'], before['id']);
      expect(events.single['decision'], 'approved');
      expect(events.single['source_present'], isTrue);
    });

    test('a call with an approved name in another place is the same event',
        () async {
      await init();
      await run(['events', 'rename', 'profile_save_press', 'save_profile']);
      await run(['events', 'approve', 'save_profile']);

      // The call goes into a helper method, not into the button's callback,
      // so the button's own suggestion stays and a tracking-call suggestion
      // with the same name appears. It must not become save_profile_2.
      final screen =
          File(p.join(project.path, 'lib', 'screens', 'profile_screen.dart'));
      screen.writeAsStringSync(screen.readAsStringSync().replaceFirst(
          'class ProfileScreen',
          "void saved() { Pathwise.trackAction('save_profile'); }\nclass ProfileScreen"));

      await run(['events']);
      expect(out.toString(), isNot(contains('save_profile_2')));
      await run(['events', 'show', 'save_profile']);
      expect(out.toString(), contains('Status:     integrated'));
    });
  });

  group('pathwise events show (approved)', () {
    test('prints the suggested code, target and explanation', () async {
      await init();
      await configureStrike();
      await run(['events', 'approve', 'select_option_strike']);

      await run(['events', 'show', 'select_option_strike']);

      final text = out.toString();
      expect(
          text,
          contains(
              'Status:     integrated  (decision: approved at 2025-01-15T10:00:00.000Z)'));
      expect(text, contains('''
  Pathwise.trackAction(
    'select_option_strike',
    properties: {
      'underlying': option.symbol,
      'strike_price': option.strikePrice,
      'option_type': option.optionType,
    },
  );'''));
      expect(text, contains('(existing call)'));
      expect(text, contains('NavigatorObserver only sees route changes'));
      expect(text, contains('does not edit your source'));
      expect(text, contains('Detected in source but not configured'));
    });

    test('points a new event at its callback', () async {
      await init();
      await run(['events', 'approve', 'profile_save_press']);

      await run(['events', 'show', 'profile_save_press']);

      final text = out.toString();
      final line = lineOf(
          readFixture('lib/screens/profile_screen.dart'), 'onPressed: () {');
      expect(text, contains("Pathwise.trackAction('profile_save_press');"));
      expect(
          text, contains('Target:     lib/screens/profile_screen.dart:$line'));
      expect(text, contains('inside the onPressed callback of the TextButton'));
    });

    test('shows no code for a rejected event', () async {
      await init();
      await run([
        'events',
        'reject',
        'profile_save_press',
        '--reason',
        'covered by analytics'
      ]);

      await run(['events', 'show', 'profile_save_press']);

      expect(
          out.toString(), contains('Code: not generated for a rejected event'));
      expect(out.toString(), contains('Notes:      covered by analytics'));
    });
  });

  group('pathwise events reject / rename', () {
    test('reject stores the decision, time and reason', () async {
      await init();

      final code =
          await run(['events', 'reject', 'select_item', '--reason', 'noise']);

      expect(code, 0, reason: err.toString());
      final e = eventJson('select_item');
      expect(e['decision'], 'rejected');
      expect(e['decided_at'], '2025-01-15T10:00:00.000Z');
      expect(e['notes'], 'noise');
    });

    test('a rejected event stays rejected after more analysis runs', () async {
      await init();
      await run(['events', 'reject', 'select_item']);

      await run(['events', 'review']);
      await run(['events']);

      expect(out.toString(), contains('rejected'));
      expect(eventJson('select_item')['decision'], 'rejected');
    });

    test('rename updates the name and returns the event to pending_review',
        () async {
      await init();
      await run(['events', 'approve', 'profile_save_press']);

      final code =
          await run(['events', 'rename', 'profile_save_press', 'save_profile']);

      expect(code, 0, reason: err.toString());
      final e = eventJson('save_profile');
      expect(e['decision'], 'pending_review');
      expect(e['decided_at'], isNull);
    });

    test('rename rejects invalid and duplicate names', () async {
      await init();

      expect(
          await run(['events', 'rename', 'profile_save_press', 'Bad Name']), 1);
      expect(
          await run([
            'events',
            'rename',
            'profile_save_press',
            'select_option_strike'
          ]),
          1);
      expect(err.toString(), contains('already exists'));
    });

    test('a renamed event keeps its configuration after the next analysis',
        () async {
      await init();
      await run(['events', 'rename', 'profile_save_press', 'save_profile']);

      await run(['events']);

      expect(out.toString(), contains('save_profile'));
      expect(out.toString(), isNot(contains('profile_save_press')));
      expect(out.toString(), contains('Events (3)'));
    });
  });

  group('pathwise events set-property / remove-property', () {
    test('creates a property with type, binding and constraints', () async {
      await init();

      final code = await run([
        'events',
        'set-property',
        'profile_save_press',
        'tier',
        '--type',
        'string',
        '--binding',
        'user.tier',
        '--allowed',
        'gold, basic',
        '--optional',
      ]);

      expect(code, 0, reason: err.toString());
      final e = eventJson('profile_save_press');
      expect((e['properties'] as Map)['tier'], {
        'type': 'string',
        'required': false,
        'constraints': {
          'allowed_values': ['gold', 'basic']
        },
      });
      expect((e['bindings'] as Map)['tier'], 'user.tier');
      expect(out.toString(), contains('Ready to approve'));
    });

    test('numeric constraints', () async {
      await init();

      await run([
        'events',
        'set-property',
        'profile_save_press',
        'n',
        '--type',
        'number',
        '--min',
        '0',
        '--max',
        '99.5',
        '--binding',
        'x.n'
      ]);

      final c = ((eventJson('profile_save_press')['properties'] as Map)['n']
          as Map)['constraints'];
      expect(c, {'min': 0, 'max': 99.5});
    });

    test('an edit of an existing property keeps unchanged fields', () async {
      await init();
      await run([
        'events',
        'set-property',
        'select_option_strike',
        'underlying',
        '--type',
        'string'
      ]);

      await run([
        'events',
        'set-property',
        'select_option_strike',
        'underlying',
        '--optional'
      ]);

      final p = (eventJson('select_option_strike')['properties']
          as Map)['underlying'] as Map;
      expect(p['type'], 'string');
      expect(p['required'], false);
      expect(
          (eventJson('select_option_strike')['bindings'] as Map)['underlying'],
          'option.symbol');
    });

    test('rejects an executable-looking binding without changing the file',
        () async {
      await init();
      await run(['events', 'review']);
      final before = configFile().readAsStringSync();

      final code = await run([
        'events',
        'set-property',
        'select_option_strike',
        'underlying',
        '--binding',
        'option.symbol.toString()',
      ]);

      expect(code, 1);
      expect(err.toString(), contains('plain reference'));
      expect(configFile().readAsStringSync(), before);
    });

    test('usage errors', () async {
      await init();
      expect(
          await run([
            'events',
            'set-property',
            'profile_save_press',
            'x',
            '--type',
            'text'
          ]),
          64);
      expect(
          await run([
            'events',
            'set-property',
            'profile_save_press',
            'x',
            '--type',
            'number',
            '--min',
            'abc'
          ]),
          64);
      expect(
          await run([
            'events',
            'set-property',
            'profile_save_press',
            'x',
            '--type',
            'string',
            '--max-length',
            '1.5'
          ]),
          64);
      expect(
          await run([
            'events',
            'set-property',
            'profile_save_press',
            'x',
            '--type',
            'string',
            '--required',
            '--optional'
          ]),
          64);
      expect(await run(['events', 'set-property', 'profile_save_press']), 64);
    });

    test('remove-property removes the property and its binding', () async {
      await init();

      final code = await run(
          ['events', 'remove-property', 'select_option_strike', 'underlying']);

      expect(code, 0, reason: err.toString());
      final e = eventJson('select_option_strike');
      expect((e['properties'] as Map).containsKey('underlying'), isFalse);
      expect((e['bindings'] as Map).containsKey('underlying'), isFalse);
    });
  });

  group('persistence and safety', () {
    test('edits survive and writes stay inside .pathwise/', () async {
      await init();
      Map<String, String> outside() => {
            for (final e in snapshot(project).entries)
              if (!e.key.startsWith('.pathwise')) e.key: e.value,
          };
      final before = outside();

      await configureStrike();
      await run(['events', 'approve', 'select_option_strike']);
      await run(['events', 'show', 'select_option_strike']);
      await run(['events']);

      expect(outside(), before,
          reason: 'source and pubspec are never modified');
      expect(
          File(p.join(project.path, '.pathwise', 'manifest.json')).existsSync(),
          isFalse);
      expect(
          File(p.join(project.path, '.pathwise', 'manifest.pending.json'))
              .existsSync(),
          isFalse);
      expect(File('${configFile().path}.tmp').existsSync(), isFalse);
    });

    test(
        'read-only commands leave the config byte-identical, and it holds no absolute paths',
        () async {
      await init();
      await configureStrike();
      await run(['events', 'review']);
      final first = configFile().readAsStringSync();

      await run(['events']);
      await run(['events', 'show', 'select_option_strike']);
      await run(['analyze']);

      expect(configFile().readAsStringSync(), first);
      expect(first, isNot(contains(project.path)));
    });

    test('an invalid hand-edited config is reported with its location',
        () async {
      await init();
      await run(['events', 'review']);
      final config = readConfig();
      ((config['events'] as List).first as Map)['bindings'] = {
        'underlying': 'option.symbol()'
      };
      configFile().writeAsStringSync(jsonEncode(config));

      final code = await run(['events']);

      expect(code, 1);
      expect(err.toString(), contains('event-config.json'));
      expect(err.toString(), contains('events[0]'));
    });

    test('events whose source was removed are kept and flagged', () async {
      await init();
      await run(['events', 'review']);
      File(p.join(project.path, 'lib', 'screens', 'profile_screen.dart'))
          .deleteSync();

      await run(['events']);

      expect(out.toString(), contains('profile_save_press'));
      expect(out.toString(), contains('(source not found)'));
      expect(eventJson('profile_save_press')['decision'], 'pending_review');
    });

    test('status summarizes the event configuration', () async {
      await init();
      await run(['status']);
      expect(out.toString(), contains('Event config:      none'));

      await run(['events', 'review']);
      await run(['events', 'approve', 'profile_save_press']);
      await run(['status']);

      expect(
          out.toString(),
          contains(
              'Event config:      3 events (2 pending_review, 1 approved)'));
    });

    test('analysis is unaffected: analyze still writes only the report',
        () async {
      await init();
      await run(['events', 'review']);
      final before = configFile().readAsStringSync();

      final code = await run(['analyze']);

      expect(code, 0);
      expect(configFile().readAsStringSync(), before);
    });
  });
}
