class Product {
  const Product({
    required this.id,
    required this.name,
    required this.category,
    required this.price,
    required this.rating,
    required this.inStock,
    required this.sizes,
  });

  final String id;
  final String name;
  final String category;
  final double price;
  final double rating;
  final bool inStock;
  final List<String> sizes;
}

class CartItem {
  CartItem({required this.product, required this.size, this.quantity = 1});

  final Product product;
  final String size;
  int quantity;

  double get total => product.price * quantity;
}
