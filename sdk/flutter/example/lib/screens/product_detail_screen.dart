import 'package:flutter/material.dart';
import 'package:journey_sdk/journey_sdk.dart';

import '../data/catalog.dart';
import '../models/product.dart';
import '../state/cart.dart';

class ProductDetailScreen extends StatefulWidget {
  const ProductDetailScreen({super.key, required this.product});

  final Product product;

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  final Cart cart = Cart.instance;
  String? selectedSize;
  int quantity = 1;

  Product get product => widget.product;

  List<Product> get related => products
      .where((p) => p.category == product.category && p.id != product.id)
      .toList();

  Future<void> _pickSize() async {
    final size = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: product.sizes.length,
          itemBuilder: (context, index) {
            final size = product.sizes[index];
            return ListTile(
              title: Text('Size $size'),
              trailing: size == selectedSize ? const Icon(Icons.check) : null,
              onTap: () {
                JourneySDK.trackAction(
                  'select_size',
                  properties: {'size': size},
                );
                Navigator.pop(context, size);
              },
            );
          },
        ),
      ),
    );
    if (size != null) setState(() => selectedSize = size);
  }

  void _addToCart() {
    final size = selectedSize;
    if (size == null) {
      _pickSize();
      return;
    }
    JourneySDK.trackAction(
      'add_to_cart',
      properties: {
        'product_id': product.id,
        'product_name': product.name,
        'price': product.price,
        'quantity': quantity,
        'size': size,
      },
    );
    cart.add(product, size, quantity: quantity);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Added $quantity × ${product.name} ($size)'),
          action: SnackBarAction(
            label: 'View cart',
            onPressed: () => Navigator.pushNamed(context, '/cart'),
          ),
        ),
      );
  }

  void _showZoom() {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: GestureDetector(
          onTap: () => Navigator.pop(context),
          child: const Padding(
            padding: EdgeInsets.all(48),
            child: Icon(Icons.shopping_bag_outlined, size: 200),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: cart,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(product.name),
          actions: [
            IconButton(
              icon: Icon(
                cart.isFavorite(product)
                    ? Icons.favorite
                    : Icons.favorite_border,
              ),
              onPressed: () {
                final favoriteAction = cart.isFavorite(product)
                    ? 'removed'
                    : 'added';
                JourneySDK.trackAction(
                  'toggle_favorite',
                  properties: {
                    'product_id': product.id,
                    'product_name': product.name,
                    'favorite_action': favoriteAction,
                  },
                );
                cart.toggleFavorite(product);
              },
            ),
            IconButton(
              icon: const Icon(Icons.shopping_cart_outlined),
              onPressed: () => Navigator.pushNamed(context, '/cart'),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Product image: double tap to favorite, long press to zoom.
            GestureDetector(
              onDoubleTap: () {
                final favoriteAction = cart.isFavorite(product)
                    ? 'removed'
                    : 'added';
                JourneySDK.trackAction(
                  'double_tap_favorite_product',
                  properties: {
                    'product_id': product.id,
                    'product_name': product.name,
                    'favorite_action': favoriteAction,
                  },
                );
                cart.toggleFavorite(product);
              },
              onLongPress: () {
                JourneySDK.trackAction(
                  'zoom_product_image',
                  properties: {
                    'product_id': product.id,
                    'product_name': product.name,
                  },
                );
                _showZoom();
              },
              child: Container(
                height: 220,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(Icons.shopping_bag_outlined, size: 120),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              product.name,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(
              '\$${product.price.toStringAsFixed(2)}  ·  ★ ${product.rating}',
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _pickSize,
              icon: const Icon(Icons.straighten),
              label: Text(
                selectedSize == null ? 'Select size' : 'Size $selectedSize',
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.remove),
                  onPressed: quantity > 1
                      ? () => setState(() => quantity--)
                      : null,
                ),
                Text(
                  '$quantity',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                IconButton(
                  icon: const Icon(Icons.add),
                  onPressed: () => setState(() => quantity++),
                ),
                const Spacer(),
                ElevatedButton(
                  onPressed: product.inStock ? _addToCart : null,
                  child: Text(product.inStock ? 'Add to cart' : 'Out of stock'),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (related.isNotEmpty) ...[
              Text(
                'You may also like',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 120,
                child: GridView.builder(
                  scrollDirection: Axis.horizontal,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 1,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: related.length,
                  itemBuilder: (context, index) {
                    final item = related[index];
                    return InkWell(
                      onTap: () {
                        JourneySDK.trackAction(
                          'select_related_product',
                          properties: {
                            'price': item.price,
                            'product_id': item.id,
                            'product_name': item.name,
                          },
                        );
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ProductDetailScreen(product: item),
                          ),
                        );
                      },
                      child: Card(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(item.name, textAlign: TextAlign.center),
                            Text('\$${item.price.toStringAsFixed(0)}'),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
