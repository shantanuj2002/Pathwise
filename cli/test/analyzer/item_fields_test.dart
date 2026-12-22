import 'dart:io';

import 'package:pathwise_cli/pathwise_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

const _model = '''
class Price { final double amount; final String currency; Price(this.amount, this.currency); }
class Option {
  final String symbol;
  final double strikePrice;
  final int lots;
  final bool isTradable;
  final Price price;
  Option(this.symbol, this.strikePrice, this.lots, this.isTradable, this.price);
}
''';

DynamicComponentFinding onlyComponent(Map<String, String> files) =>
    analyzeSource(files).dynamicComponents.single;

Map<String, ItemField> byExpression(DynamicComponentFinding d) =>
    {for (final f in d.itemFields) f.expression: f};

void main() {
  group('fields read in the builder', () {
    test('records fields with declared types and whether they are displayed',
        () {
      final d = onlyComponent({
        'model.dart': _model,
        'a.dart': '''
class A extends StatelessWidget {
  final List<Option> options;
  A(this.options);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: options.length,
    itemBuilder: (c, i) {
      final option = options[i];
      return ListTile(
        title: Text(option.symbol),
        subtitle: Text('\${option.strikePrice} x \${option.lots}'),
        enabled: option.isTradable,
      );
    },
  );
}
''',
      });

      expect(d.itemType, 'Option');
      expect(d.itemVariable, 'option');
      final f = byExpression(d);
      expect(f.keys, [
        'option.symbol',
        'option.strikePrice',
        'option.lots',
        'option.isTradable'
      ]);
      expect(f['option.symbol']!.displayed, isTrue);
      expect(f['option.symbol']!.declaredType, 'String');
      expect(f['option.strikePrice']!.displayed, isTrue,
          reason: 'inside an interpolation in Text');
      expect(f['option.strikePrice']!.declaredType, 'double');
      expect(f['option.lots']!.declaredType, 'int');
      expect(f['option.isTradable']!.displayed, isFalse,
          reason: 'used as a flag, not shown');
      expect(f['option.isTradable']!.declaredType, 'bool');
      expect(d.itemFields.every((x) => x.via == null), isTrue);
    });

    test('follows nested fields to the leaf and resolves their types', () {
      final d = onlyComponent({
        'model.dart': _model,
        'a.dart': '''
class A extends StatelessWidget {
  final List<Option> options;
  A(this.options);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: options.length,
    itemBuilder: (c, i) {
      final option = options[i];
      return Text(option.price.amount.toString());
    },
  );
}
''',
      });

      final f = byExpression(d);
      expect(f.containsKey('option.price.amount'), isTrue,
          reason: 'a method call ends the plain reference');
      expect(f['option.price.amount']!.path, 'price.amount');
      expect(f['option.price.amount']!.declaredType, 'double');
      expect(f.containsKey('option.price'), isFalse,
          reason: 'only the longest chain is kept');
    });

    test('null-aware reads are recorded as written', () {
      final d = onlyComponent({
        'model.dart': _model,
        'a.dart': '''
class A extends StatelessWidget {
  final List<Option> options;
  A(this.options);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: options.length,
    itemBuilder: (c, i) { final option = options[i]; return Text(option?.symbol ?? ''); },
  );
}
''',
      });

      expect(byExpression(d).keys, ['option?.symbol']);
    });

    test('map access is recorded but cannot be a binding', () {
      final d = onlyComponent({
        'a.dart': '''
class A extends StatelessWidget {
  final List<Map<String, dynamic>> rows;
  A(this.rows);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: rows.length,
    itemBuilder: (c, i) { final row = rows[i]; return Text(row['symbol']); },
  );
}
''',
      });

      final f = d.itemFields.single;
      expect(f.expression, "row['symbol']");
      expect(f.path, 'symbol');
      expect(f.bindable, isFalse);
      expect(f.displayed, isTrue);
      expect(d.itemType, 'Map',
          reason: 'the collection is a list of maps, not of a model class');
    });

    test('reads of other variables and bare uses of the item are ignored', () {
      final d = onlyComponent({
        'a.dart': '''
class A extends StatelessWidget {
  final List<Option> options;
  A(this.options);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: options.length,
    itemBuilder: (c, i) {
      final option = options[i];
      return InkWell(onTap: () => pick(option), child: Text(theme.title));
    },
  );
}
''',
      });

      expect(d.itemFields, isEmpty);
    });

    test('an unknown item type leaves types unset but keeps the fields', () {
      final d = onlyComponent({
        'a.dart': '''
class A extends StatelessWidget {
  Widget build(BuildContext context) => ListView.builder(
    itemCount: items.length,
    itemBuilder: (c, i) { final item = items[i]; return Text(item.name); },
  );
}
''',
      });

      expect(d.itemType, isNull);
      expect(d.itemFields.single.expression, 'item.name');
      expect(d.itemFields.single.declaredType, isNull);
    });

    test('the collection can be a field of the widget or of its State class',
        () {
      final viaWidget = onlyComponent({
        'model.dart': _model,
        'a.dart': '''
class A extends StatelessWidget {
  final List<Option> options;
  A(this.options);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: widget.options.length,
    itemBuilder: (c, i) { final o = options[i]; return Text(o.symbol); },
  );
}
''',
      });
      expect(viaWidget.itemType, 'Option');

      final viaState = onlyComponent({
        'model.dart': _model,
        'a.dart': '''
class A extends StatefulWidget { State<A> createState() => _AState(); }
class _AState extends State<A> {
  final Iterable<Option>? options = null;
  Widget build(BuildContext context) => ListView.builder(
    itemCount: options.length,
    itemBuilder: (c, i) { final o = options[i]; return Text(o.symbol); },
  );
}
''',
      });
      expect(viaState.itemType, 'Option');
    });

    test('a collection that is not a typed field has no item type', () {
      final d = onlyComponent({
        'model.dart': _model,
        'a.dart': '''
class A extends StatelessWidget {
  Widget build(BuildContext context) {
    final local = loadOptions();
    return ListView.builder(
      itemCount: local.length,
      itemBuilder: (c, i) { final o = local[i]; return Text(o.symbol); },
    );
  }
}
''',
      });

      expect(d.itemType, isNull);
    });

    test('grid children built with map use the closure parameter as the item',
        () {
      final d = onlyComponent({
        'model.dart': _model,
        'a.dart': '''
class A extends StatelessWidget {
  final List<Option> options;
  A(this.options);
  Widget build(BuildContext context) => GridView.count(
    crossAxisCount: 2,
    children: options.map((o) => Card(child: Text(o.symbol))).toList(),
  );
}
''',
      });

      expect(d.itemVariable, 'o');
      expect(d.itemType, 'Option');
      expect(byExpression(d)['o.symbol']!.displayed, isTrue);
      expect(byExpression(d)['o.symbol']!.declaredType, 'String');
    });
  });

  group('fields shown by a child widget', () {
    test('follows the item into a widget that receives it (named argument)',
        () {
      final d = analyzeProject(Directory(p.join(
              Directory.current.path, 'test', 'fixtures', 'watchlist_app')))
          .dynamicComponents
          .single;

      final f = byExpression(d);
      expect(
          f.keys, ['option.symbol', 'option.strikePrice', 'option.optionType']);
      for (final field in f.values) {
        expect(field.displayed, isTrue);
        expect(field.via, 'OptionTile');
      }
      expect(f['option.strikePrice']!.declaredType, 'double');
    });

    test(
        'a field read both in the builder and in the child keeps the builder as its origin',
        () {
      final d = analyzeProject(Directory(fixturePath))
          .dynamicComponents
          .firstWhere((d) => d.widgetType == 'ListView');

      final f = byExpression(d);
      expect(f['option.symbol']!.via, isNull);
      expect(f['option.symbol']!.displayed, isTrue,
          reason: 'the tile shows it');
      expect(f['option.isTradable']!.displayed, isFalse);
    });

    test('reads through widget. in a State class count', () {
      final d = onlyComponent({
        'model.dart': _model,
        'tile.dart': '''
class Tile extends StatefulWidget {
  final Option option;
  Tile({required this.option});
  State<Tile> createState() => _TileState();
}
class _TileState extends State<Tile> {
  Widget build(BuildContext context) => Text(widget.option.symbol);
}
''',
        'a.dart': '''
class A extends StatelessWidget {
  final List<Option> options;
  A(this.options);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: options.length,
    itemBuilder: (c, i) { final option = options[i]; return Tile(option: option); },
  );
}
''',
      });

      final f = byExpression(d)['option.symbol']!;
      expect(f.displayed, isTrue);
      expect(f.via, 'Tile');
      expect(f.declaredType, 'String');
    });

    test('a positional argument maps to the only field of the child', () {
      final d = onlyComponent({
        'model.dart': _model,
        'tile.dart': '''
class Tile extends StatelessWidget {
  final Option option;
  Tile(this.option);
  Widget build(BuildContext context) => Text(option.symbol);
}
''',
        'a.dart': '''
class A extends StatelessWidget {
  final List<Option> options;
  A(this.options);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: options.length,
    itemBuilder: (c, i) { final option = options[i]; return Tile(option); },
  );
}
''',
      });

      expect(byExpression(d).keys, ['option.symbol']);
    });

    test('a child from another package is not followed and invents nothing',
        () {
      final d = onlyComponent({
        'model.dart': _model,
        'a.dart': '''
class A extends StatelessWidget {
  final List<Option> options;
  A(this.options);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: options.length,
    itemBuilder: (c, i) { final option = options[i]; return ExternalTile(option: option); },
  );
}
''',
      });

      expect(d.itemFields, isEmpty);
    });

    test('only one level is followed', () {
      final d = onlyComponent({
        'model.dart': _model,
        'inner.dart': '''
class Inner extends StatelessWidget {
  final Option option;
  Inner({required this.option});
  Widget build(BuildContext context) => Text(option.symbol);
}
''',
        'tile.dart': '''
class Tile extends StatelessWidget {
  final Option option;
  Tile({required this.option});
  Widget build(BuildContext context) => Inner(option: option);
}
''',
        'a.dart': '''
class A extends StatelessWidget {
  final List<Option> options;
  A(this.options);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: options.length,
    itemBuilder: (c, i) { final option = options[i]; return Tile(option: option); },
  );
}
''',
      });

      expect(d.itemFields, isEmpty, reason: 'Tile only passes the item on');
    });
  });

  group('declared types', () {
    test('getters count, untyped fields and statics do not', () {
      final d = onlyComponent({
        'a.dart': '''
class Item {
  final String name;
  int? count;
  var untyped = 1;
  static const limit = 3;
  double get ratio => 1.0;
}
class A extends StatelessWidget {
  final List<Item> items;
  A(this.items);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: items.length,
    itemBuilder: (c, i) {
      final it = items[i];
      return Text('\${it.name} \${it.count} \${it.untyped} \${it.ratio} \${it.limit}');
    },
  );
}
''',
      });

      final f = byExpression(d);
      expect(f['it.name']!.declaredType, 'String');
      expect(f['it.count']!.declaredType, 'int?');
      expect(f['it.ratio']!.declaredType, 'double');
      expect(f['it.untyped']!.declaredType, isNull);
      expect(f['it.limit']!.declaredType, isNull);
    });

    test('the same class name in two files is not guessed', () {
      final d = onlyComponent({
        'a/item.dart': 'class Item { final String name; Item(this.name); }',
        'b/item.dart': 'class Item { final int name; Item(this.name); }',
        'c.dart': '''
class A extends StatelessWidget {
  final List<Item> items;
  A(this.items);
  Widget build(BuildContext context) => ListView.builder(
    itemCount: items.length,
    itemBuilder: (c, i) { final it = items[i]; return Text(it.name); },
  );
}
''',
      });

      expect(d.itemType, 'Item');
      expect(d.itemFields.single.declaredType, isNull);
    });
  });
}
