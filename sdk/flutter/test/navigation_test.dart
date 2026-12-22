import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journey_sdk/journey_sdk.dart';

import 'support.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          TextButton(
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const ProductDetailScreen())),
            child: const Text('open'),
          ),
          TextButton(
            onPressed: () => Navigator.pushNamed(context, '/cart'),
            child: const Text('cart'),
          ),
          TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (sheet) => TextButton(
                onPressed: () => Navigator.pop(sheet),
                child: const Text('close sheet'),
              ),
            ),
            child: const Text('sheet'),
          ),
        ]),
      );
}

class ProductDetailScreen extends StatelessWidget {
  const ProductDetailScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          TextButton(
            onPressed: () => Navigator.pushReplacement(
                context, MaterialPageRoute(builder: (_) => const CartScreen())),
            child: const Text('replace'),
          ),
          TextButton(
            onPressed: () =>
                JourneySDK.trackAction('add_to_cart', properties: {'id': 'p1'}),
            child: const Text('add'),
          ),
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('back')),
          TextButton(
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => const CartScreen())),
            child: const Text('to cart'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              JourneySDK.trackAction('left_product');
            },
            child: const Text('back and track'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const CartScreen()));
            },
            child: const Text('swap'),
          ),
        ]),
      );
}

class CartScreen extends StatelessWidget {
  const CartScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.popUntil(context, (r) => r.isFirst),
          child: const Text('home'),
        ),
      );
}

Widget app() => MaterialApp(
      navigatorObservers: [JourneySDK.navigatorObserver],
      routes: {
        '/': (_) => const HomeScreen(),
        '/cart': (_) => const CartScreen(),
      },
    );

void main() {
  late MemoryStorage storage;

  Future<void> start(WidgetTester tester, {Manifest? manifest}) async {
    storage = MemoryStorage();
    await JourneySDK.initialize(
      applicationId: 'shop_sample',
      config: quietConfig,
      storage: storage,
      manifestLoader: FixedManifestLoader(manifest),
    );
    await tester.pumpWidget(app());
  }

  Future<List<JourneyEvent>> screenViews() async {
    await JourneySDK.flush();
    return storage.saved
        .where((e) => e.type == JourneyEventType.screenView)
        .toList();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'push and pop report the visible screen, named from the widget class',
      (tester) async {
    await start(tester);
    await tap(tester, 'open');
    await tap(tester, 'back');

    final views = await screenViews();
    expect(views.map((e) => '${e.name}:${e.navigation!.action.name}'),
        ['home:push', 'product_detail:push', 'home:pop']);
    expect(views.first.routeName, '/');
    expect(views[1].routeName, isNull);
    expect(views.every((e) => e.screenId == null), isTrue,
        reason: 'no manifest loaded');
    await JourneySDK.shutdown();
  });

  testWidgets('bottom sheets and dialogs are not screens', (tester) async {
    await start(tester);
    await tap(tester, 'sheet');
    await tap(tester, 'close sheet');

    expect((await screenViews()).map((e) => e.name), ['home']);
    await JourneySDK.shutdown();
  });

  testWidgets(
      'pushReplacement reports replace, popUntil reports the screen returned to',
      (tester) async {
    await start(tester);
    await tap(tester, 'open');
    await tap(tester, 'replace');
    await tap(tester, 'home');

    final views = await screenViews();
    expect(views.map((e) => '${e.name}:${e.navigation!.action.name}'),
        ['home:push', 'product_detail:push', 'cart:replace', 'home:pop']);
    await JourneySDK.shutdown();
  });

  testWidgets(
      'actions carry the current route and follow the screen view in sequence',
      (tester) async {
    await start(tester);
    await tap(tester, 'open');
    await tap(tester, 'add');
    await JourneySDK.flush();

    expect(describe(storage.saved), [
      'session_start:session_start',
      'screen_view:home',
      'screen_view:product_detail',
      'action:add_to_cart'
    ]);
    expect([for (final e in storage.saved) e.sequence], [1, 2, 3, 4]);
    expect(storage.saved.last.properties, {'id': 'p1'});
    await JourneySDK.shutdown();
  });

  testWidgets('with a manifest, screens get manifest ids by route and by class',
      (tester) async {
    await start(
      tester,
      manifest: const Manifest(
        manifestVersion: 4,
        applicationId: 'shop_sample',
        screens: [
          ManifestScreen(id: 'home', name: 'HomeScreen'),
          ManifestScreen(id: 'product', name: 'ProductDetailScreen'),
          ManifestScreen(id: 'basket', name: 'CartScreen'),
        ],
        routes: [
          ManifestRoute(path: '/', screenId: 'home'),
          ManifestRoute(path: '/cart', screenId: 'basket')
        ],
      ),
    );
    await tap(tester, 'open');
    await tap(tester, 'back');
    await tap(tester, 'cart');

    final views = await screenViews();
    expect(views.map((e) => '${e.name}/${e.screenId}'),
        ['home/home', 'product/product', 'home/home', 'basket/basket']);
    expect(views[2].navigation!.previousScreenId, 'product');
    expect(views.every((e) => e.manifestVersion == 4), isTrue);
    await JourneySDK.shutdown();
  });

  testWidgets(
      'popUntil across two screens is one screen view of where it lands',
      (tester) async {
    await start(tester);
    await tap(tester, 'open');
    await tap(tester, 'to cart');
    await tap(tester, 'home');

    final views = await screenViews();
    expect(views.map((e) => '${e.name}:${e.navigation!.action.name}'),
        ['home:push', 'product_detail:push', 'cart:push', 'home:pop']);
    expect(views.last.navigation!.previousRouteName, isNull);
    await JourneySDK.shutdown();
  });

  testWidgets(
      'a tap tracked right after closing a screen follows its screen view',
      (tester) async {
    await start(tester);
    await tap(tester, 'open');
    await tap(tester, 'back and track');
    await JourneySDK.flush();

    expect(describe(storage.saved).skip(1), [
      'screen_view:home',
      'screen_view:product_detail',
      'screen_view:home',
      'action:left_product',
    ]);
    await JourneySDK.shutdown();
  });

  testWidgets(
      'pop then push in one handler reports only the push, from the closed screen',
      (tester) async {
    await start(tester);
    await tap(tester, 'open');
    await tap(tester, 'swap');

    final views = await screenViews();
    expect(views.map((e) => '${e.name}:${e.navigation!.action.name}'),
        ['home:push', 'product_detail:push', 'cart:push']);
    await JourneySDK.shutdown();
  });
}
