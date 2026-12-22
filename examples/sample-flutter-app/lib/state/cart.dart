import 'package:flutter/foundation.dart';

import '../models/product.dart';

/// App-wide cart and favorites. Kept dependency-free on purpose.
class Cart extends ChangeNotifier {
  Cart._();

  static final Cart instance = Cart._();

  final List<CartItem> items = [];
  final Set<String> favorites = {};

  double get total => items.fold(0, (sum, item) => sum + item.total);
  int get count => items.fold(0, (sum, item) => sum + item.quantity);

  void add(Product product, String size, {int quantity = 1}) {
    for (final item in items) {
      if (item.product.id == product.id && item.size == size) {
        item.quantity += quantity;
        notifyListeners();
        return;
      }
    }
    items.add(CartItem(product: product, size: size, quantity: quantity));
    notifyListeners();
  }

  void remove(CartItem item) {
    items.remove(item);
    notifyListeners();
  }

  void changeQuantity(CartItem item, int delta) {
    item.quantity += delta;
    if (item.quantity <= 0) items.remove(item);
    notifyListeners();
  }

  void toggleFavorite(Product product) {
    if (!favorites.remove(product.id)) favorites.add(product.id);
    notifyListeners();
  }

  bool isFavorite(Product product) => favorites.contains(product.id);

  void clear() {
    items.clear();
    notifyListeners();
  }
}
