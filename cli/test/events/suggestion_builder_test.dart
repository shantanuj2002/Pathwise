import 'dart:io';

import 'package:pathwise_cli/pathwise_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../analyzer/support.dart';

const _imports = "import 'package:flutter/material.dart';\n";

List<EventSuggestion> suggest(Map<String, String> libFiles) =>
    EventSuggestionBuilder().build(analyzeSource(libFiles));

void main() {
  group('fixture project', () {
    late Directory work;
    late List<EventSuggestion> suggestions;

    setUpAll(() {
      work = copyDirectory(
          Directory(fixturePath),
          Directory(p.join(
              Directory.systemTemp.createTempSync('pathwise_sg_').path,
              'app')));
      suggestions = EventSuggestionBuilder().build(analyzeProject(work));
    });
    tearDownAll(() => cleanup(work));

    EventSuggestion named(String name) =>
        suggestions.singleWhere((s) => s.name == name);

    test(
        'suggests an existing trackAction call, a plain button and a dynamic item',
        () {
      expect(suggestions.map((s) => s.name),
          ['select_option_strike', 'profile_save_press', 'select_item']);
    });

    test('does not suggest taps that only navigate', () {
      final files = suggestions.map((s) => s.source.file);
      expect(files, isNot(contains('lib/screens/home_screen.dart')));
      expect(files, isNot(contains('lib/screens/orders_screen.dart')));
    });

    test(
        'an existing tracking call carries its trigger, component and candidates',
        () {
      final s = named('select_option_strike');
      expect(s.origin, EventOrigin.trackingCall);
      expect(s.kind, EventKind.interaction);
      expect(s.key, 'track:select_option_strike');
      expect(s.screenId, 'option_chain');
      expect(s.screenClass, 'OptionChainScreen');
      expect(s.trigger!.widget, 'GestureDetector');
      expect(s.trigger!.callback, 'onTap');
      expect(s.component!.widget, 'ListView.builder');
      expect(s.component!.itemExpression, 'options[index]');
      expect(s.component!.collection, 'options');
      expect(s.confidence, Confidence.high);
      expect(s.findingIds, hasLength(3));
      expect(
          s.callbackSource!.line,
          lineOf(readFixture('lib/screens/option_chain_screen.dart'),
              'onTap: () {'));
      expect(
        {for (final c in s.candidates) c.name: (c.type, c.bindingHint)},
        {
          'underlying': ('string', 'option.symbol'),
          'strike_price': ('number', 'option.strikePrice'),
          'option_type': ('string', 'option.optionType'),
          'lot_size': ('number', '50'),
          'is_weekly': ('boolean', 'true'),
          // Read in the item but not passed to the call: offered, not seeded.
          'is_tradable': ('boolean', 'option.isTradable'),
        },
      );
    });

    test('a plain interaction is named from static facts only', () {
      final s = named('profile_save_press');
      expect(s.origin, EventOrigin.interaction);
      expect(s.key, 'ui:ProfileScreen:TextButton.onPressed:label:save:1');
      expect(s.label, 'Save');
      expect(s.candidates, isEmpty);
      expect(s.component, isNull);
    });

    test('an item in a generated list is named after the collection', () {
      final s = named('select_item');
      expect(s.component!.widget, 'GridView.count');
      expect(s.confidence, Confidence.medium);
      expect(s.trigger!.widget, 'ListTile');
    });

    test('ids are stable, unique and derived from keys', () {
      expect(suggestions.map((s) => s.id).toSet(), hasLength(3));
      expect(
          suggestions
              .every((s) => RegExp(r'^evt_[0-9a-f]{16}$').hasMatch(s.id)),
          isTrue);
      final again = EventSuggestionBuilder().build(analyzeProject(work));
      expect(again.map((s) => s.id), suggestions.map((s) => s.id));
    });

    test('is deterministic', () {
      final again = EventSuggestionBuilder().build(analyzeProject(work));
      expect([for (final s in again) s.toJson()],
          [for (final s in suggestions) s.toJson()]);
    });

    test('suggestions survive a JSON round trip', () {
      for (final s in suggestions) {
        expect(EventSuggestion.tryParse(s.toJson())!.toJson(), s.toJson());
      }
    });
  });

  group('identity and naming', () {
    const button = '''
class ProfileScreen extends StatelessWidget {
  Widget build(BuildContext context) => Scaffold(
    body: TextButton(onPressed: () { debugPrint('x'); }, child: Text('Save')),
  );
}
''';

    test('keys, names and ids do not change when code only moves', () {
      final before = suggest({'a.dart': _imports + button});
      final after = suggest({'a.dart': '$_imports\n\n// moved\n\n$button'});

      expect(after.single.source.line, isNot(before.single.source.line));
      expect(after.single.key, before.single.key);
      expect(after.single.name, before.single.name);
      expect(after.single.id, before.single.id);
    });

    test('identical widgets get distinct ordinals and names', () {
      final result = suggest({
        'a.dart': '''
class A extends StatelessWidget {
  Widget build(BuildContext context) => Column(children: [
    TextButton(onPressed: () { a(); }, child: Text('Go')),
    TextButton(onPressed: () { b(); }, child: Text('Go')),
  ]);
}
''',
      });

      expect(result.map((s) => s.name), ['a_go_press', 'a_go_press_2']);
      expect(result.map((s) => s.key), [
        'ui:A:TextButton.onPressed:label:go:1',
        'ui:A:TextButton.onPressed:label:go:2',
      ]);
    });

    test('a button without a label is named after its icon', () {
      final result = suggest({
        'a.dart': '''
class Cart extends StatelessWidget {
  Widget build(BuildContext context) => IconButton(onPressed: () { x(); }, icon: Icon(Icons.add));
}
''',
      });

      expect(result.single.name, 'cart_add_press');
      expect(result.single.key, 'ui:Cart:IconButton.onPressed::1',
          reason: 'the icon is used for the name, not the key');
      expect(result.single.screenId, isNull, reason: 'Cart is not a screen');
    });

    test('an item in a builder with a complex collection uses the widget name',
        () {
      final result = suggest({
        'a.dart': '''
class A extends StatelessWidget {
  Widget build(BuildContext context) => ListView.builder(
    itemCount: items.where((i) => i.ok).length,
    itemBuilder: (c, i) => InkWell(onTap: () { pick(); }, child: Text('x')),
  );
}
''',
      });

      expect(result.single.name, 'select_list_view_builder_item');
    });

    test('a collection path gives its last identifier', () {
      final result = suggest({
        'a.dart': '''
class A extends StatelessWidget {
  Widget build(BuildContext context) => ListView.builder(
    itemCount: widget.watchlist.length,
    itemBuilder: (c, i) => InkWell(onTap: () { pick(); }, child: Text('x')),
  );
}
''',
      });

      expect(result.single.name, 'select_watchlist');
    });

    test('names stay valid and within the length limit', () {
      final result = suggest({
        'a.dart': '''
class AVeryLongClassNameThatKeepsGoingAndGoingScreen extends StatelessWidget {
  Widget build(BuildContext context) => Scaffold(body: TextButton(
    onPressed: () { x(); },
    child: Text('A very long label that also keeps going and going and going'),
  ));
}
''',
      });

      final name = result.single.name;
      expect(name.length, lessThanOrEqualTo(maxEventNameLength));
      expect(eventNamePattern.hasMatch(name), isTrue);
    });

    test('no name contains runtime values', () {
      final result = suggest({
        'a.dart': '''
class A extends StatelessWidget {
  Widget build(BuildContext context) => ListView.builder(
    itemCount: strikes.length,
    itemBuilder: (c, i) {
      final strike = strikes[i];
      return InkWell(onTap: () { pick(strike); }, child: Text('\${strike.price}'));
    },
  );
}
''',
      });

      expect(result.single.name, 'select_strike');
      expect(result.single.label, isNull,
          reason: 'interpolated text is not a literal label');
    });
  });

  group('tracking calls', () {
    test('two calls with one name are one event with merged candidates', () {
      final result = suggest({
        'a.dart': '''
class A {
  void one() { Pathwise.trackAction('opened', properties: {'a': x.a}); }
  void two() { Pathwise.trackAction('opened', properties: {'a': y.a, 'b': y.b}); }
}
''',
      });

      final s = result.single;
      expect(s.name, 'opened');
      expect(s.kind, EventKind.custom);
      expect(s.trigger, isNull);
      expect(s.findingIds, hasLength(2));
      expect([for (final c in s.candidates) c.name], ['a', 'b']);
      expect(s.candidates.first.bindingHint, 'x.a', reason: 'first call wins');
    });

    test('a call with a non-literal name produces no suggestion', () {
      final result = suggest({
        'a.dart': '''
class A { void f(String n) { Pathwise.trackAction(n); } }
''',
      });

      expect(result, isEmpty);
    });

    test('an instrumented interaction is not suggested a second time', () {
      final result = suggest({
        'a.dart': '''
class A extends StatelessWidget {
  Widget build(BuildContext context) => TextButton(
    onPressed: () { Pathwise.trackAction('saved'); },
    child: Text('Save'),
  );
}
''',
      });

      expect(result.map((s) => s.name), ['saved']);
      expect(result.single.trigger!.widget, 'TextButton');
    });

    test('a literal that is not a valid event name is sanitized', () {
      final result = suggest({
        'a.dart':
            "class A { void f() { Pathwise.trackAction('Select-Strike'); } }\n",
      });

      expect(result.single.name, 'select_strike');
      expect(result.single.key, 'track:Select-Strike');
    });

    test('a generated name never collides with a tracking call name', () {
      final result = suggest({
        'a.dart': '''
class A extends StatelessWidget {
  void f() { Pathwise.trackAction('a_go_press'); }
  Widget build(BuildContext context) => TextButton(onPressed: () { x(); }, child: Text('Go'));
}
''',
      });

      expect(result.map((s) => s.name).toSet(), {'a_go_press', 'a_go_press_2'});
      expect(
          result.singleWhere((s) => s.origin == EventOrigin.trackingCall).name,
          'a_go_press');
    });
  });

  group('confidence', () {
    test(
        'an interaction whose callback body was not inspected is one level lower',
        () {
      final result = suggest({
        'a.dart': '''
class A extends StatelessWidget {
  A({this.onSave});
  final VoidCallback? onSave;
  Widget build(BuildContext context) => InkWell(onTap: onSave, child: Text('x'));
}
''',
      });

      expect(result.single.confidence, Confidence.medium);
    });
  });

  group('deriveScreenId', () {
    test('drops the Screen or Page suffix and snake_cases', () {
      expect(deriveScreenId('HomeScreen'), 'home');
      expect(deriveScreenId('OptionChainScreen'), 'option_chain');
      expect(deriveScreenId('PromoPage'), 'promo');
      expect(deriveScreenId('OrderDetailScreen'), 'order_detail');
      expect(deriveScreenId('HTTPErrorPage'), 'http_error');
      expect(deriveScreenId('_PrivateScreen'), 'private');
      expect(deriveScreenId('Screen'), 'screen');
      expect(deriveScreenId('Checkout2Screen'), 'checkout2');
      expect(deriveScreenId('Dashboard'), 'dashboard');
    });

    test('always yields a manifest-valid id', () {
      for (final name in ['A', 'X1Screen', '_Screen', 'Ünicode', '123']) {
        expect(
            RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(deriveScreenId(name)), isTrue,
            reason: name);
      }
    });
  });
}
