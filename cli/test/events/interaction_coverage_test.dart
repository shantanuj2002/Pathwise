import 'package:journey_cli/journey_cli.dart';
import 'package:test/test.dart';

import '../analyzer/support.dart';

/// Which user actions become event suggestions, and how they are named.
void main() {
  List<EventSuggestion> suggest(String source) =>
      EventSuggestionBuilder().build(analyzeSource({'a.dart': source}));
  List<String> names(String source) =>
      [for (final s in suggest(source)) s.name];

  /// Wraps [body] (a widget expression) in a screen class `ShopScreen`.
  String screen(String body, {String members = ''}) => '''
import 'package:flutter/material.dart';
class ShopScreen extends StatelessWidget {
$members
  Widget build(BuildContext context) => Scaffold(body: $body);
}
''';

  group('callbacks beyond tap and press', () {
    test('long press and double tap on one GestureDetector are two events', () {
      final result = names(screen('''
GestureDetector(
  onTap: () { save(); },
  onDoubleTap: () { like(); },
  onLongPress: () { zoom(); },
  child: Text('Banner'),
)'''));
      // Same widget, so ordered by key (callback name).
      expect(result, [
        'shop_banner_double_tap',
        'shop_banner_long_press',
        'shop_banner_tap',
      ]);
    });

    test('toggles: Switch and SwitchListTile onChanged', () {
      final result = names(screen('''
Column(children: [
  SwitchListTile(title: Text('Only in stock'), value: v, onChanged: (x) { set(x); }),
  Switch(value: v, onChanged: (x) { set(x); }),
])'''));
      expect(result, ['shop_only_in_stock_toggle', 'shop_switch_toggle']);
    });

    test('onChanged on text fields and sliders is not an interaction', () {
      final result = suggest(screen('''
Column(children: [
  TextField(onChanged: (text) { search(text); }),
  Slider(value: v, onChanged: (x) { set(x); }),
])'''));
      expect(result, isEmpty);
    });

    test('chips, navigation bars and popup menus are selections', () {
      final result = names(screen('''
Column(children: [
  ChoiceChip(label: Text('Shoes'), selected: s, onSelected: (_) { pick(); }),
  NavigationBar(destinations: d, onDestinationSelected: (i) { go(i); }),
])'''));
      expect(result, ['shop_shoes_select', 'shop_navigation_bar_select']);
    });

    test('swiping an item away in a list is remove_<item>', () {
      final result = suggest('''
import 'package:flutter/material.dart';
class CartItem { final String name; }
class CartScreen extends StatelessWidget {
  final List<CartItem> items;
  Widget build(BuildContext context) => Scaffold(body: ListView.builder(
    itemCount: items.length,
    itemBuilder: (context, index) {
      final item = items[index];
      return Dismissible(
        key: ValueKey(item.name),
        onDismissed: (_) { remove(item); },
        child: ListTile(title: Text(item.name), onTap: () { open(item); }),
      );
    },
  ));
}
''');
      expect(result.map((s) => s.name),
          unorderedEquals(['remove_cart_item', 'select_cart_item']));
      expect(
          result
              .firstWhere((s) => s.name == 'remove_cart_item')
              .trigger!
              .callback,
          'onDismissed');
    });
  });

  group('navigation rules', () {
    test('a plain close is not an event; a choice returned from a sheet is',
        () {
      final result = names(screen('''
Column(children: [
  TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel')),
  ListTile(title: Text('Price: low to high'), onTap: () => Navigator.pop(context, Sort.price)),
])'''));
      expect(result, ['shop_price_low_to_high_tap']);
    });

    test('work before closing is an event (Place order)', () {
      final result = names(screen('''
FilledButton(
  onPressed: () {
    cart.clear();
    Navigator.pop(sheetContext);
    Navigator.popUntil(context, (route) => route.isFirst);
  },
  child: Text('Place order'),
)'''));
      expect(result, ['shop_place_order_press']);
    });

    test('popUntil and maybePop are recognized as navigation', () {
      final result = analyzeSource({
        'a.dart': screen('''
Column(children: [
  TextButton(onPressed: () => Navigator.popUntil(context, (r) => r.isFirst), child: Text('Home')),
  TextButton(onPressed: () => Navigator.maybePop(context), child: Text('Back')),
])'''),
      });
      expect(result.navigation.map((n) => n.navigationMethod),
          ['Navigator.popUntil', 'Navigator.maybePop']);
      expect(EventSuggestionBuilder().build(result), isEmpty,
          reason: 'both only close');
    });

    test('opening another screen is still covered by screen_view', () {
      final result = suggest(screen('''
TextButton(
  onPressed: () {
    log();
    Navigator.push(context, MaterialPageRoute(builder: (_) => const OtherScreen()));
  },
  child: Text('Details'),
)'''));
      expect(result, isEmpty);
    });

    test('a sheet opened from a method is an event, with the choices inside it',
        () {
      final result = names(screen(
          'IconButton(icon: Icon(Icons.sort), onPressed: _openSort)',
          members: '''
  Future<void> _openSort(BuildContext context) async {
    await showModalBottomSheet(builder: (c) => ListTile(
      title: Text('Top rated'),
      onTap: () => Navigator.pop(c, Sort.rating),
    ));
  }'''));
      expect(result, ['shop_top_rated_tap', 'shop_sort_press']);
    });
  });

  group('callbacks passed through widgets', () {
    test('a widget forwarding its onTap field is reported where it is used',
        () {
      final result = suggest('''
import 'package:flutter/material.dart';
class Product { final String name; }
class ProductTile extends StatelessWidget {
  const ProductTile({required this.product, required this.onTap, required this.onFavorite});
  final Product product;
  final VoidCallback onTap;
  final VoidCallback onFavorite;
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: IconButton(icon: Icon(Icons.favorite_border), onPressed: onFavorite),
  );
}
class HomeScreen extends StatelessWidget {
  final List<Product> products;
  Widget build(BuildContext context) => Scaffold(body: ListView.builder(
    itemCount: products.length,
    itemBuilder: (context, index) {
      final product = products[index];
      return ProductTile(product: product, onTap: () { open(product); }, onFavorite: () { fav(product); });
    },
  ));
}
''');
      final byName = {for (final s in result) s.name: s};
      expect(byName.keys,
          unorderedEquals(['select_product', 'product_tile_favorite_press']),
          reason: 'InkWell(onTap: onTap) is not a second event; the custom '
              'onFavorite name is not detected at the call site, so the inner '
              'button keeps it');
      expect(byName['select_product']!.trigger!.widget, 'ProductTile');
    });

    test('widget.onTap in a State class is forwarding too', () {
      final result = suggest('''
import 'package:flutter/material.dart';
class Tile extends StatefulWidget {
  const Tile({required this.onTap});
  final VoidCallback onTap;
  State<Tile> createState() => _TileState();
}
class _TileState extends State<Tile> {
  Widget build(BuildContext context) => InkWell(onTap: widget.onTap, child: Text('x'));
}
''');
      expect(result, isEmpty);
    });
  });

  group('naming', () {
    test(
        'static words of a computed label name the event; the key is unchanged',
        () {
      final result = suggest(screen('''
Column(children: [
  ElevatedButton(onPressed: () { add(); }, child: Text(inStock ? 'Add to cart' : 'Sold out')),
  ElevatedButton(onPressed: () { pay(); }, child: Text('Checkout · \$total')),
])'''));
      expect(result.map((s) => s.name),
          ['shop_add_to_cart_press', 'shop_checkout_press']);
      expect(result.map((s) => s.key), [
        'ui:ShopScreen:ElevatedButton.onPressed::1',
        'ui:ShopScreen:ElevatedButton.onPressed::2',
      ]);
    });

    test(
        'navigation in a control nested inside a method does not belong to the '
        'button that calls the method (Add to cart with a "View cart" snackbar)',
        () {
      final source = screen(
          'ElevatedButton(onPressed: ok ? _addToCart : null, child: Text("Add to cart"))',
          members: '''
  void _addToCart() {
    cart.add(product);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Added'),
      action: SnackBarAction(
        label: 'View cart',
        onPressed: () => Navigator.pushNamed(context, '/cart'),
      ),
    ));
  }''');
      final result = analyzeSource({'a.dart': source});
      final button = result.interactions
          .singleWhere((i) => i.widgetType == 'ElevatedButton');
      final action = result.interactions
          .singleWhere((i) => i.widgetType == 'SnackBarAction');
      expect(button.navigatesForward, isFalse);
      expect(button.navigationIds, isEmpty);
      expect(action.navigatesForward, isTrue);
      expect(EventSuggestionBuilder().build(result).map((s) => s.name),
          ['shop_add_to_cart_press']);
    });

    test('a tracking call in a nested control is not the outer button\'s call',
        () {
      final result = analyzeSource({
        'a.dart': screen('ElevatedButton(onPressed: _buy, child: Text("Buy"))',
            members: '''
  void _buy() {
    pay();
    showSnackBar(SnackBarAction(label: 'Undo', onPressed: () {
      JourneySDK.trackAction('undo_purchase');
    }));
  }'''),
      });
      final button = result.interactions
          .singleWhere((i) => i.widgetType == 'ElevatedButton');
      expect(button.trackingCallIds, isEmpty);
      expect(EventSuggestionBuilder().build(result).map((s) => s.name),
          containsAll(['shop_buy_press', 'undo_purchase']));
    });

    test('a disabled-when-null method reference is followed', () {
      final result = analyzeSource({
        'a.dart': screen(
            'ElevatedButton(onPressed: ok ? _buy : null, child: Text("Buy"))',
            members: '''
  void _buy() { Navigator.push(context, MaterialPageRoute(builder: (_) => const PaidScreen())); }'''),
      });
      final i = result.interactions.single;
      expect(i.callbackKind, 'reference');
      expect(i.navigatesForward, isTrue);
    });

    test('adding a tracking call to one button keeps the keys of the next ones',
        () {
      const buttons = '''
Row(children: [
  IconButton(icon: Icon(Icons.remove), onPressed: () { less(); }),
  IconButton(icon: Icon(Icons.add), onPressed: () { more(); }),
])''';
      final before = suggest(screen(buttons));
      final after = suggest(screen(buttons.replaceFirst(
          'less();', "JourneySDK.trackAction('decrease_quantity'); less();")));
      final addBefore = before.singleWhere((s) => s.name == 'shop_add_press');
      final addAfter = after.singleWhere((s) => s.name == 'shop_add_press');
      expect(addAfter.key, addBefore.key);
      expect(addAfter.key, endsWith(':2'));
      expect(after.map((s) => s.name), contains('decrease_quantity'));
    });

    test('icons drop style suffixes', () {
      final result = names(screen('''
Row(children: [
  IconButton(icon: Icon(fav ? Icons.favorite : Icons.favorite_border), onPressed: () { toggle(); }),
  IconButton(icon: const Icon(Icons.remove), onPressed: () { less(); }),
])'''));
      expect(result, ['shop_favorite_press', 'shop_remove_press']);
    });

    test(
        'an unchanged name after a clash gets a note that asks for a better one',
        () {
      final result = suggest(screen('''
Row(children: [
  IconButton(icon: Icon(Icons.add), onPressed: () { a(); }),
  IconButton(icon: Icon(Icons.add), onPressed: () { b(); }),
])'''));
      expect(result.map((s) => s.name), ['shop_add_press', 'shop_add_press_2']);
      expect(result.first.nameNote, contains('give this one a specific name'));
      expect(result.last.nameNote, contains('changed to "shop_add_press_2"'));
    });
  });

  test('a screen wrapped in a provider is the navigation target', () {
    final result = analyzeSource({
      'a.dart': '''
import 'package:flutter/material.dart';
class OrderScreen extends StatelessWidget {
  Widget build(BuildContext context) => Scaffold();
}
class HomeScreen extends StatelessWidget {
  Widget build(BuildContext context) => Scaffold(body: TextButton(
    onPressed: () => Navigator.push(context, MaterialPageRoute(
      builder: (_) => MultiBlocProvider(
        providers: [BlocProvider(create: (_) => OrderBloc())],
        child: BlocProvider.value(value: bloc, child: const SafeArea(child: OrderScreen())),
      ),
    )),
    child: Text('Trade'),
  ));
}
''',
    });
    final nav = result.navigation.single;
    expect(nav.destinationScreen, 'OrderScreen');
    expect(nav.destinationStatus, DestinationStatus.resolved);
  });

  test(
      'a file using syntax the newest Dart rejects parses with the project version',
      () {
    final project = makeProject({
      'lib/a.dart': '''
import 'package:flutter/material.dart';
class PayScreen extends StatelessWidget {
  Widget amount({required final String money}) => Text(money);
  Widget build(BuildContext context) => Scaffold();
}
''',
    });
    addTearDown(() => cleanup(project));
    // The test pubspec declares sdk: ^3.5.0.
    final result = analyzeProject(project);
    expect(result.filesWithProblems, 0);
  });
}
