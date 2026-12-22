import 'package:flutter/material.dart';
import 'package:journey_sdk/journey_sdk.dart';

import '../models/product.dart';
import '../state/cart.dart';
import 'product_detail_screen.dart';

class CartScreen extends StatelessWidget {
  const CartScreen({super.key});

  void _confirmCheckout(BuildContext context, Cart cart) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Place order?',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text('${cart.count} items · \$${cart.total.toStringAsFixed(2)}'),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  JourneySDK.trackAction(
                    'place_order',
                    properties: {
                      'cart_total': cart.total,
                      'item_count': cart.count,
                    },
                  );
                  final messenger = ScaffoldMessenger.of(context);
                  cart.clear();
                  Navigator.pop(sheetContext);
                  Navigator.popUntil(context, (route) => route.isFirst);
                  messenger
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      const SnackBar(content: Text('Order placed')),
                    );
                },
                child: const Text('Place order'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(sheetContext),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmRemove(
    BuildContext context,
    Cart cart,
    CartItem item,
  ) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${item.product.name}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () {
              JourneySDK.trackAction(
                'confirm_remove_cart_item',
                properties: {
                  'product_id': item.product.id,
                  'product_name': item.product.name,
                  'size': item.size,
                },
              );
              Navigator.pop(context, true);
            },
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (remove == true) cart.remove(item);
  }

  @override
  Widget build(BuildContext context) {
    final cart = Cart.instance;
    return ListenableBuilder(
      listenable: cart,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Cart')),
        body: cart.items.isEmpty
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Your cart is empty'),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Continue shopping'),
                    ),
                  ],
                ),
              )
            : ListView.builder(
                itemCount: cart.items.length,
                itemBuilder: (context, index) {
                  final item = cart.items[index];
                  return Dismissible(
                    key: ValueKey('${item.product.id}-${item.size}'),
                    direction: DismissDirection.endToStart,
                    onDismissed: (_) {
                      JourneySDK.trackAction(
                        'swipe_remove_cart_item',
                        properties: {
                          'product_id': item.product.id,
                          'size': item.size,
                          'product_name': item.product.name,
                          'total': item.total,
                          'quantity': item.quantity,
                        },
                      );
                      cart.remove(item);
                    },
                    background: Container(color: Colors.red),
                    child: ListTile(
                      title: Text(item.product.name),
                      subtitle: Text(
                        'Size ${item.size} · \$${item.total.toStringAsFixed(2)}',
                      ),
                      onTap: () {
                        JourneySDK.trackAction(
                          'open_cart_item',
                          properties: {
                            'product_id': item.product.id,
                            'size': item.size,
                            'product_name': item.product.name,
                            'total': item.total,
                            'quantity': item.quantity,
                          },
                        );
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                ProductDetailScreen(product: item.product),
                          ),
                        );
                      },
                      onLongPress: () => _confirmRemove(context, cart, item),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.remove),
                            onPressed: () {
                              JourneySDK.trackAction(
                                'decrease_cart_item_quantity',
                                properties: {
                                  'product_id': item.product.id,
                                  'size': item.size,
                                  'product_name': item.product.name,
                                  'total': item.total,
                                  'quantity_before': item.quantity,
                                },
                              );
                              cart.changeQuantity(item, -1);
                            },
                          ),
                          Text('${item.quantity}'),
                          IconButton(
                            icon: const Icon(Icons.add),
                            onPressed: () {
                              JourneySDK.trackAction(
                                'increase_cart_item_quantity',
                                properties: {
                                  'product_id': item.product.id,
                                  'size': item.size,
                                  'product_name': item.product.name,
                                  'total': item.total,
                                  'quantity_before': item.quantity,
                                },
                              );
                              cart.changeQuantity(item, 1);
                            },
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
        bottomNavigationBar: cart.items.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: ElevatedButton(
                    onPressed: () {
                      JourneySDK.trackAction(
                        'start_checkout',
                        properties: {
                          'cart_total': cart.total,
                          'item_count': cart.count,
                        },
                      );
                      _confirmCheckout(context, cart);
                    },
                    child: Text(
                      'Checkout · \$${cart.total.toStringAsFixed(2)}',
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
