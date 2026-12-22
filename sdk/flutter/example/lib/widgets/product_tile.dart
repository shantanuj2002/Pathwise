import 'package:flutter/material.dart';
import 'package:journey_sdk/journey_sdk.dart';

import '../models/product.dart';

/// One row in the product list. Tap opens the product, long press opens
/// quick actions. The callbacks are supplied by the screen.
class ProductTile extends StatelessWidget {
  const ProductTile({
    super.key,
    required this.product,
    required this.isFavorite,
    required this.onTap,
    required this.onLongPress,
    required this.onFavoritePressed,
  });

  final Product product;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onFavoritePressed;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              const Icon(Icons.shopping_bag_outlined, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(product.category),
                    Text(
                      '\$${product.price.toStringAsFixed(2)}  ·  ★ ${product.rating}',
                    ),
                    if (!product.inStock)
                      const Text(
                        'Out of stock',
                        style: TextStyle(color: Colors.red),
                      ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(isFavorite ? Icons.favorite : Icons.favorite_border),
                onPressed: () {
                  final favoriteAction = isFavorite ? 'removed' : 'added';
                  JourneySDK.trackAction(
                    'toggle_favorite_in_list',
                    properties: {
                      'product_id': product.id,
                      'product_name': product.name,
                      'favorite_action': favoriteAction,
                    },
                  );
                  onFavoritePressed();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
