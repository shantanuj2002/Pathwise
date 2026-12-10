import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class OrdersScreen extends StatelessWidget {
  const OrdersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    const orderId = 42;
    return Scaffold(
      body: Column(
        children: [
          TextButton(
            onPressed: () => context.go('/orders/42'),
            child: const Text('Open 42'),
          ),
          TextButton(
            onPressed: () => context.push('/orders/${orderId}'),
            child: const Text('Open dynamic'),
          ),
          TextButton(
            onPressed: () => context.go('/missing'),
            child: const Text('Missing'),
          ),
          TextButton(
            onPressed: () => context.pushNamed('orders'),
            child: const Text('By name'),
          ),
        ],
      ),
    );
  }
}

class OrderDetailScreen extends StatelessWidget {
  const OrderDetailScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IconButton(
        icon: const Icon(Icons.close),
        onPressed: () => context.pop(),
      ),
    );
  }
}
