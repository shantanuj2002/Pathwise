import 'dart:io';

import 'package:pathwise_cli/pathwise_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../analyzer/support.dart';

String get watchlistFixture =>
    p.join(Directory.current.path, 'test', 'fixtures', 'watchlist_app');

void main() {
  late Directory project;
  late StringBuffer out;
  late StringBuffer err;

  Directory copyOf(String fixture) => copyDirectory(
        Directory(fixture),
        Directory(p.join(
            Directory.systemTemp.createTempSync('pathwise_setup_').path,
            'app')),
      );

  setUp(() {
    out = StringBuffer();
    err = StringBuffer();
  });

  tearDown(() {
    if (project.existsSync()) cleanup(project);
  });

  Future<int> run(List<String> args) {
    out.clear();
    err.clear();
    return PathwiseRunner(
            out: out, err: err, clock: () => DateTime.utc(2025, 1, 15, 10))
        .run([...args, '-p', project.path]);
  }

  String read(String relative) =>
      File(p.join(project.path, '.pathwise', relative)).readAsStringSync();

  group('pathwise setup on a list with a tappable item', () {
    setUp(() => project = copyOf(watchlistFixture));

    test('creates everything in one step and approves nothing', () async {
      final code = await run(['setup']);

      expect(code, 0, reason: err.toString());
      final text = out.toString();
      expect(text, contains('Events: 1 (1 suggested)'));
      expect(text, contains('Open items: 0 need your decision'));
      expect(text,
          contains('Nothing was approved, and no source file was changed.'));
      for (final f in [
        'EVENTS.md',
        'UNRESOLVED.md',
        'AGENT_GUIDE.md',
        'TRACKING_PLAN.md',
        'event-config.json',
        'analysis-report.json',
        'config.json'
      ]) {
        expect(File(p.join(project.path, '.pathwise', f)).existsSync(), isTrue,
            reason: f);
      }
      expect(
          File(p.join(project.path, '.pathwise', 'manifest.json')).existsSync(),
          isFalse);
    });

    test(
        'names the event after the item and takes its parameters from what the item shows',
        () async {
      await run(['setup']);

      final events = read('EVENTS.md');
      expect(events, contains('## select_option'));
      expect(
          events,
          contains(
              '| `symbol` | string | yes | `option.symbol` | shown in the item |'));
      expect(
          events,
          contains(
              '| `strike_price` | number | yes | `option.strikePrice` | shown in the item |'));
      expect(
          events,
          contains(
              '| `option_type` | string | yes | `option.optionType` | shown in the item |'));
      expect(
          events,
          contains(
              '`ListView.builder` over `options`, current item `options[index]` (type `Option`), variable `option`'));
    });

    test(
        'the event is ready to approve straight away and shows the code to add',
        () async {
      await run(['setup']);

      final events = read('EVENTS.md');
      expect(events, contains('**Code (proposal: not approved yet)**'));
      expect(events, contains('''
Pathwise.trackAction(
  'select_option',
  properties: {
    'symbol': option.symbol,
    'strike_price': option.strikePrice,
    'option_type': option.optionType,
  },
);'''));
      final line = lineOf(
          File(p.join(project.path, 'lib', 'screens', 'watchlist_screen.dart'))
              .readAsStringSync(),
          'onTap:');
      expect(
          events,
          contains(
              'Add it at `lib/screens/watchlist_screen.dart:$line`, inside the `onTap` callback.'));
      expect(read('UNRESOLVED.md'), contains('Nothing is unresolved.'));
    });

    test('the generated files follow each decision', () async {
      await run(['setup']);

      await run(['events', 'approve', 'select_option']);
      expect(read('EVENTS.md'), contains('`integration_required`'));
      expect(read('EVENTS.md'), contains('**Code**'));

      await run(['events', 'rename', 'select_option', 'pick_option']);
      expect(read('EVENTS.md'), contains('## pick_option'));
      expect(read('EVENTS.md'), isNot(contains('## select_option')));
      expect(read('EVENTS.md'), contains('`pending_review`'));

      await run(['events', 'reject', 'pick_option', '--reason', 'not needed']);
      expect(read('EVENTS.md'), contains('## Rejected'));
      expect(read('EVENTS.md'), contains('`pick_option`'));
      expect(read('EVENTS.md'), contains('not needed'));
    });

    test('is repeatable: decisions are kept and the files are identical',
        () async {
      await run(['setup']);
      await run(['events', 'rename', 'select_option', 'pick_option']);
      await run(
          ['events', 'set-property', 'pick_option', 'symbol', '--optional']);
      final config = read('event-config.json');
      final events = read('EVENTS.md');

      await run(['setup']);

      expect(read('event-config.json'), config);
      expect(read('EVENTS.md'), events);
      expect(read('EVENTS.md'), contains('## pick_option'));
    });

    test('writes only inside .pathwise/ and never changes source', () async {
      final before = {
        for (final e in snapshot(project).entries)
          if (!e.key.startsWith('.pathwise')) e.key: e.value,
      };

      await run(['setup']);
      await run(['events', 'approve', 'select_option']);

      final after = {
        for (final e in snapshot(project).entries)
          if (!e.key.startsWith('.pathwise')) e.key: e.value,
      };
      expect(after, before);
    });

    test('the generated files contain no absolute paths', () async {
      await run(['setup']);

      for (final f in [
        'EVENTS.md',
        'UNRESOLVED.md',
        'AGENT_GUIDE.md',
        'TRACKING_PLAN.md'
      ]) {
        expect(read(f), isNot(contains(project.path)), reason: f);
      }
    });

    test('the assistant guide forbids approving and says how to work',
        () async {
      await run(['setup']);

      final guide = read('AGENT_GUIDE.md');
      expect(guide, contains('pathwise events approve'));
      expect(guide, contains('only the developer approves'));
      expect(guide, contains('UNRESOLVED.md'));
      expect(guide, contains('Never put a runtime value in a name'));
      expect(guide, contains('Do not invent variables'));
      expect(guide, contains('## What makes a good tracking plan'));
      expect(guide, contains('Start with the outcomes'));
      expect(guide, contains('**first statement**'));
      expect(guide, contains("import 'package:pathwise/pathwise.dart';"));
      expect(guide, contains('Pathwise.navigatorObserver'));
      expect(
          guide, contains('Never add calls for events that are not approved'));
    });
  });

  group('pathwise setup on the sample app', () {
    setUp(() => project = copyOf(fixturePath));

    test('lists what needs a decision, and keeps navigation items apart',
        () async {
      final code = await run(['setup']);

      expect(code, 0, reason: err.toString());
      expect(out.toString(), contains('Events: 3 (3 suggested)'));
      final unresolved = read('UNRESOLVED.md');
      expect(unresolved, contains('## Needs your decision (2)'));
      expect(unresolved, contains('## Navigation only (4)'));
      // Missing details for the existing trackAction call.
      expect(unresolved, contains('Parameters need a type or a value'));
      expect(unresolved, contains('lot_size: no binding'));
      expect(unresolved, contains('is_weekly: no binding'));
      expect(
          unresolved,
          contains(
              '`pathwise events set-property select_option_strike lot_size --binding <variable.field>`'));
      // A list item whose fields cannot be read.
      expect(unresolved, contains('Which parameters should this event carry?'));
      expect(unresolved, contains('could not be read from source'));
      // Navigation problems say they do not affect events.
      expect(unresolved, contains('Nothing is needed for events.'));
      expect(unresolved, contains('Navigation target could not be resolved'));
    });

    test('item ids are stable when code moves', () async {
      await run(['setup']);
      final ids = RegExp(r'### (u_[0-9a-f]{8}):')
          .allMatches(read('UNRESOLVED.md'))
          .map((m) => m[1])
          .toList();
      expect(ids.toSet(), hasLength(ids.length));

      final file =
          File(p.join(project.path, 'lib', 'screens', 'order_screen.dart'));
      file.writeAsStringSync('\n\n// moved\n${file.readAsStringSync()}');
      File(p.join(project.path, 'lib', 'screens', 'settings_screen.dart'))
          .writeAsStringSync(
              '\n\n${File(p.join(project.path, 'lib', 'screens', 'settings_screen.dart')).readAsStringSync()}');
      await run(['setup']);

      final moved = RegExp(r'### (u_[0-9a-f]{8}):')
          .allMatches(read('UNRESOLVED.md'))
          .map((m) => m[1])
          .toList();
      // Event items keep their ids (they are keyed by the event, not the line).
      final eventIds = ids.take(2).toList();
      expect(moved.take(2).toList(), eventIds);
    });

    test('settling an item removes it from the list', () async {
      await run(['setup']);
      expect(
          read('UNRESOLVED.md'), contains('Parameters need a type or a value'));

      await run([
        'events',
        'set-property',
        'select_option_strike',
        'lot_size',
        '--binding',
        'option.lots'
      ]);
      await run([
        'events',
        'set-property',
        'select_option_strike',
        'is_weekly',
        '--binding',
        'option.isWeekly'
      ]);

      final unresolved = read('UNRESOLVED.md');
      expect(unresolved, isNot(contains('Parameters need a type or a value')));
      expect(unresolved, contains('## Needs your decision (1)'));
    });

    test('settling every item makes the event approvable', () async {
      await run(['setup']);
      await run([
        'events',
        'set-property',
        'select_option_strike',
        'lot_size',
        '--binding',
        'option.lots'
      ]);
      await run([
        'events',
        'set-property',
        'select_option_strike',
        'is_weekly',
        '--binding',
        'option.isWeekly'
      ]);

      final code = await run(['events', 'approve', 'select_option_strike']);

      expect(code, 0, reason: err.toString());
      expect(read('EVENTS.md'), contains('`integrated`'));
    });

    test('rejected events leave the list', () async {
      await run(['setup']);

      await run(['events', 'reject', 'select_item']);

      expect(read('UNRESOLVED.md'),
          isNot(contains('Which parameters should this event carry?')));
      expect(read('UNRESOLVED.md'), contains('## Needs your decision (1)'));
    });

    test('setup is deterministic', () async {
      await run(['setup']);
      final first = {
        for (final f in [
          'EVENTS.md',
          'UNRESOLVED.md',
          'AGENT_GUIDE.md',
          'TRACKING_PLAN.md',
          'event-config.json'
        ])
          f: read(f)
      };

      await run(['setup']);

      for (final f in first.keys) {
        expect(read(f), first[f], reason: f);
      }
    });
  });

  group('pathwise setup preconditions', () {
    test('works on a project that was never initialized', () async {
      project = copyOf(watchlistFixture);
      expect(
          Directory(p.join(project.path, '.pathwise')).existsSync(), isFalse);

      expect(await run(['setup']), 0);

      expect(
          File(p.join(project.path, '.pathwise', 'config.json')).existsSync(),
          isTrue);
    });

    test('rejects a project that is not a Flutter project', () async {
      project = makeProject({'lib/a.dart': ''}, withPubspec: false);

      expect(await run(['setup']), 1);
      expect(err.toString(), contains('No pubspec.yaml'));
    });

    test('reports an empty project helpfully', () async {
      project = makeProject({'lib/a.dart': 'class A {}'});

      await run(['setup']);

      expect(out.toString(), contains('Events: none found.'));
      expect(read('EVENTS.md'), contains('No events were found.'));
    });
  });

  group('unresolved items', () {
    EventCatalog catalogFor(Map<String, String> libFiles,
            [EventConfig? stored]) =>
        EventCatalog.merge(stored ?? EventConfig(), analyzeSource(libFiles));

    test('identical buttons are flagged as a name clash with a rename command',
        () {
      final items = buildUnresolvedItems(catalogFor({
        'a.dart': '''
class A extends StatelessWidget {
  Widget build(BuildContext context) => Column(children: [
    TextButton(onPressed: () { a(); }, child: Text('Go')),
    TextButton(onPressed: () { b(); }, child: Text('Go')),
  ]);
}
''',
      }));

      final clashes = items.where((i) => i.kind == 'name_clash').toList();
      expect(clashes, hasLength(2));
      expect(clashes.map((i) => i.eventName), ['a_go_press', 'a_go_press_2']);
      expect(clashes.first.fixes.single,
          startsWith('pathwise events rename a_go_press'));
    });

    test('a developer rename settles the clash', () {
      final stored = EventConfig();
      final catalog = catalogFor({
        'a.dart': '''
class A extends StatelessWidget {
  Widget build(BuildContext context) => Column(children: [
    TextButton(onPressed: () { a(); }, child: Text('Go')),
    TextButton(onPressed: () { b(); }, child: Text('Go')),
  ]);
}
''',
      }, stored);

      EventWorkflow(catalog).rename('a_go_press', 'open_menu');
      EventWorkflow(catalog).rename('a_go_press_2', 'open_cart');

      expect(buildUnresolvedItems(catalog).where((i) => i.kind == 'name_clash'),
          isEmpty);
    });

    test('a tracking name that is not valid is reported with the source fix',
        () {
      final items = buildUnresolvedItems(catalogFor({
        'a.dart':
            "class A { void f() { Pathwise.trackAction('Select-Strike'); } }",
      }));

      final item = items.singleWhere((i) => i.kind == 'name_in_source');
      expect(item.fixes.single, contains('"select_strike"'));
    });

    test('a non-literal event name is reported', () {
      final items = buildUnresolvedItems(catalogFor({
        'a.dart': 'class A { void f(String n) { Pathwise.trackAction(n); } }',
      }));

      final item = items.singleWhere((i) => i.kind == 'event_name_dynamic');
      expect(item.scope, UnresolvedScope.events);
      expect(item.fixes.single, contains('string literal'));
    });

    test('a list of maps is reported: map keys cannot be bindings', () {
      final catalog = catalogFor({
        'a.dart': '''
class A extends StatelessWidget {
  final List<Map<String, dynamic>> rows;
  A(this.rows);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: rows.length,
    itemBuilder: (c, i) {
      final row = rows[i];
      return InkWell(onTap: () { pick(row); }, child: Text(row['symbol']));
    },
  );
}
''',
      });

      final event = catalog.config.events.single;
      expect(event.name, 'select_row');
      // The displayed key becomes a property that still lacks a binding.
      expect(event.properties.keys, ['symbol']);
      expect(event.bindings, isEmpty);
      final item = buildUnresolvedItems(catalog)
          .singleWhere((i) => i.kind == 'property_details');
      expect(item.why, contains('symbol: no type and binding'));
    });

    test('an item type that cannot be read asks which parameters to carry', () {
      final items = buildUnresolvedItems(catalogFor({
        'a.dart': '''
class A extends StatelessWidget {
  Widget build(BuildContext context) => ListView.builder(
    itemCount: stocks.length,
    itemBuilder: (c, i) => InkWell(onTap: () { pick(); }, child: Text('x')),
  );
}
''',
      }));

      final item = items.singleWhere((i) => i.kind == 'no_item_fields');
      expect(item.why, contains('could not be read from source'));
      expect(item.fixes.first,
          contains('pathwise events set-property select_stocks'));
    });

    test('fields used only in logic are listed as options, not seeded', () {
      final catalog = catalogFor({
        'model.dart':
            'class Row { final bool active; final String id; Row(this.active, this.id); }',
        'a.dart': '''
class A extends StatelessWidget {
  final List<Row> rows;
  A(this.rows);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: rows.length,
    itemBuilder: (c, i) {
      final row = rows[i];
      return InkWell(onTap: () { if (row.active) pick(row.id); }, child: Text('x'));
    },
  );
}
''',
      });

      expect(catalog.config.events.single.properties, isEmpty);
      final item = buildUnresolvedItems(catalog)
          .singleWhere((i) => i.kind == 'no_item_fields');
      expect(item.why, contains('read only in logic'));
      expect(item.options, containsAll(['row.active', 'row.id']));
    });

    test('an event whose source disappeared is flagged', () {
      final stored = catalogFor({
        'a.dart': "class A { void f() { Pathwise.trackAction('opened'); } }",
      }).config;

      final gone =
          EventCatalog.merge(stored, analyzeSource({'a.dart': 'class A {}'}));

      final item = buildUnresolvedItems(gone)
          .singleWhere((i) => i.kind == 'source_missing');
      expect(item.eventName, 'opened');
    });

    test('ids depend on the subject, not on the position', () {
      String idOf(String prefix) => buildUnresolvedItems(catalogFor({
            'a.dart':
                "$prefix class A { void f(String n) { Pathwise.trackAction('Bad-Name'); } }",
          })).singleWhere((i) => i.kind == 'name_in_source').id;

      expect(idOf(''), idOf('\n\n\n'));
      expect(idOf(''), matches(RegExp(r'^u_[0-9a-f]{8}$')));
    });
  });
}
