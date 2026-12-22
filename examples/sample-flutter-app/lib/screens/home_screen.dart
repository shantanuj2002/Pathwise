import 'package:flutter/material.dart';
import 'package:journey_sdk/journey_sdk.dart';

import '../data/catalog.dart';
import '../models/product.dart';
import '../state/cart.dart';
import '../widgets/product_tile.dart';
import '../widgets/quick_actions_sheet.dart';
import 'product_detail_screen.dart';

enum SortOrder { featured, priceLowHigh, priceHighLow, rating }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final Cart cart = Cart.instance;
  String selectedCategory = 'All';
  SortOrder sortOrder = SortOrder.featured;
  bool onlyInStock = false;

  List<Product> get visibleProducts {
    final list = products
        .where(
          (p) => selectedCategory == 'All' || p.category == selectedCategory,
        )
        .where((p) => !onlyInStock || p.inStock)
        .toList();
    switch (sortOrder) {
      case SortOrder.priceLowHigh:
        list.sort((a, b) => a.price.compareTo(b.price));
      case SortOrder.priceHighLow:
        list.sort((a, b) => b.price.compareTo(a.price));
      case SortOrder.rating:
        list.sort((a, b) => b.rating.compareTo(a.rating));
      case SortOrder.featured:
        break;
    }
    return list;
  }

  void _openProduct(Product product) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProductDetailScreen(product: product)),
    );
  }

  Future<void> _openSortSheet() async {
    final choice = await showModalBottomSheet<SortOrder>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('Featured'),
              onTap: () => Navigator.pop(context, SortOrder.featured),
            ),
            ListTile(
              title: const Text('Price: low to high'),
              onTap: () => Navigator.pop(context, SortOrder.priceLowHigh),
            ),
            ListTile(
              title: const Text('Price: high to low'),
              onTap: () => Navigator.pop(context, SortOrder.priceHighLow),
            ),
            ListTile(
              title: const Text('Top rated'),
              onTap: () => Navigator.pop(context, SortOrder.rating),
            ),
          ],
        ),
      ),
    );
    if (choice != null) {
      JourneySDK.trackAction(
        'change_sort',
        properties: {'sort_option': choice.name},
      );
      setState(() => sortOrder = choice);
    }
  }

  void _openFilterSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  title: const Text('Only in stock'),
                  value: onlyInStock,
                  onChanged: (value) {
                    JourneySDK.trackAction(
                      'toggle_in_stock_filter',
                      properties: {'only_in_stock': value},
                    );
                    setSheetState(() {});
                    setState(() => onlyInStock = value);
                  },
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () {
                        JourneySDK.trackAction('reset_filters');
                        setState(() {
                          onlyInStock = false;
                          selectedCategory = 'All';
                        });
                        Navigator.pop(context);
                      },
                      child: const Text('Reset'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Apply'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final featured = products.last;
    return ListenableBuilder(
      listenable: cart,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: const Text('Shop'),
          actions: [
            IconButton(icon: const Icon(Icons.sort), onPressed: _openSortSheet),
            IconButton(
              icon: Badge(
                isLabelVisible: cart.count > 0,
                label: Text('${cart.count}'),
                child: const Icon(Icons.shopping_cart_outlined),
              ),
              onPressed: () => Navigator.pushNamed(context, '/cart'),
            ),
          ],
        ),
        body: Column(
          children: [
            // Promo banner: tap opens the featured product, double tap saves it,
            // long press shows a hint.
            GestureDetector(
              onTap: () {
                JourneySDK.trackAction(
                  'select_featured_product',
                  properties: {
                    'product_id': featured.id,
                    'product_name': featured.name,
                  },
                );
                _openProduct(featured);
              },
              onDoubleTap: () {
                final favoriteAction = cart.isFavorite(featured)
                    ? 'removed'
                    : 'added';
                JourneySDK.trackAction(
                  'double_tap_favorite_featured',
                  properties: {
                    'product_id': featured.id,
                    'product_name': featured.name,
                    'favorite_action': favoriteAction,
                  },
                );
                cart.toggleFavorite(featured);
              },
              onLongPress: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Double tap the banner to save it'),
                  ),
                );
              },
              child: Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.all(20),
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  'Featured: ${featured.name}  \$${featured.price.toStringAsFixed(0)}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            SizedBox(
              height: 48,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: categories.length,
                itemBuilder: (context, index) {
                  final category = categories[index];
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(category),
                      selected: category == selectedCategory,
                      onSelected: (_) {
                        JourneySDK.trackAction(
                          'select_category',
                          properties: {'category': category},
                        );
                        setState(() => selectedCategory = category);
                      },
                    ),
                  );
                },
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: visibleProducts.length,
                itemBuilder: (context, index) {
                  final product = visibleProducts[index];
                  return ProductTile(
                    product: product,
                    isFavorite: cart.isFavorite(product),
                    onTap: () {
                      JourneySDK.trackAction(
                        'select_product',
                        properties: {
                          'category': product.category,
                          'price': product.price,
                          'rating': product.rating,
                          'product_id': product.id,
                          'product_name': product.name,
                        },
                      );
                      _openProduct(product);
                    },
                    onLongPress: () {
                      JourneySDK.trackAction(
                        'open_quick_actions',
                        properties: {
                          'category': product.category,
                          'price': product.price,
                          'rating': product.rating,
                          'product_id': product.id,
                          'product_name': product.name,
                        },
                      );
                      showModalBottomSheet<void>(
                        context: context,
                        builder: (_) => QuickActionsSheet(product: product),
                      );
                    },
                    onFavoritePressed: () => cart.toggleFavorite(product),
                  );
                },
              ),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _openFilterSheet,
          icon: const Icon(Icons.filter_list),
          label: const Text('Filter'),
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: 0,
          onDestinationSelected: (index) {
            if (index == 1) Navigator.pushNamed(context, '/cart');
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.shopping_cart_outlined),
              label: 'Cart',
            ),
          ],
        ),
      ),
    );
  }
}
