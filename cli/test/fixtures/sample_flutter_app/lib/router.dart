import 'package:go_router/go_router.dart';

import 'screens/orders_screen.dart';

final router = GoRouter(
  routes: [
    GoRoute(
      path: '/orders',
      name: 'orders',
      builder: (context, state) => const OrdersScreen(),
      routes: [
        GoRoute(
          path: ':id',
          builder: (context, state) =>
              OrderDetailScreen(id: state.pathParameters['id']!),
        ),
      ],
    ),
  ],
);
