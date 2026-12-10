import 'package:flutter/material.dart';

/// Looks like a screen by name only: no Scaffold, never navigated to.
class PromoPage extends StatelessWidget {
  const PromoPage({super.key});

  @override
  Widget build(BuildContext context) => const Text('Promo');
}

/// Not a widget, so not a screen despite the name.
class LegacyScreen {
  const LegacyScreen();
}
