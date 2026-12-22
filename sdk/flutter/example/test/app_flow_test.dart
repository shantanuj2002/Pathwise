import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shop_sample/main.dart';

void main() {
  testWidgets('browse, pick a size, add to cart, check out', (tester) async {
    await tester.pumpWidget(const ShopApp());

    // Open a product from the list.
    await tester.tap(find.text('Oxford Shirt'));
    await tester.pumpAndSettle();
    expect(find.text('Select size'), findsOneWidget);

    // Pick a size from the bottom sheet, then add to cart.
    await tester.tap(find.text('Select size'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Size M'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to cart'));
    await tester.pumpAndSettle();

    // Go to the cart and check out through the confirmation sheet.
    await tester.tap(find.byIcon(Icons.shopping_cart_outlined).first);
    await tester.pumpAndSettle();
    expect(find.text('Size M · \$45.00'), findsOneWidget);
    await tester.tap(find.textContaining('Checkout'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Place order'));
    await tester.pumpAndSettle();
    expect(find.text('Order placed'), findsOneWidget);
  });

  testWidgets('long press opens quick actions', (tester) async {
    await tester.pumpWidget(const ShopApp());
    await tester.longPress(find.text('Trail Runner'));
    await tester.pumpAndSettle();
    expect(find.text('Add to favorites'), findsOneWidget);
  });
}
