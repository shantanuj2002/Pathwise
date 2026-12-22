import 'package:flutter/material.dart';
import 'package:journey_sdk/journey_sdk.dart';

import '../models/product.dart';
import '../screens/product_detail_screen.dart';
import '../state/cart.dart';

/// Bottom sheet shown on long press of a product in the list.
class QuickActionsSheet extends StatelessWidget {
  const QuickActionsSheet({super.key, required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    final cart = Cart.instance;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(product.name),
            subtitle: Text('\$${product.price.toStringAsFixed(2)}'),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.add_shopping_cart),
            title: const Text('Add to cart'),
            enabled: product.inStock,
            onTap: () {
              JourneySDK.trackAction(
                'quick_add_to_cart',
                properties: {
                  'product_id': product.id,
                  'product_name': product.name,
                  'price': product.price,
                },
              );
              cart.add(product, product.sizes.first);
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('${product.name} added to cart')),
              );
            },
          ),
          ListTile(
            leading: Icon(
              cart.isFavorite(product) ? Icons.favorite : Icons.favorite_border,
            ),
            title: Text(
              cart.isFavorite(product)
                  ? 'Remove from favorites'
                  : 'Add to favorites',
            ),
            onTap: () {
              final favoriteAction = cart.isFavorite(product)
                  ? 'removed'
                  : 'added';
              JourneySDK.trackAction(
                'quick_toggle_favorite',
                properties: {
                  'product_id': product.id,
                  'product_name': product.name,
                  'favorite_action': favoriteAction,
                },
              );
              cart.toggleFavorite(product);
              Navigator.pop(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.open_in_new),
            title: const Text('View details'),
            onTap: () {
              Navigator.pop(context);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ProductDetailScreen(product: product),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
