import 'package:flutter/material.dart';

import '../blocs/order_bloc.dart';
import '../models/option.dart';
import 'home_screen.dart';
import 'receipt_screen.dart';

class OrderScreen extends StatelessWidget {
  const OrderScreen({super.key, this.option, this.next});

  final Option? option;
  final Widget? next;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          ElevatedButton(
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (_) => next!));
            },
            child: const Text('Confirm'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => BlocProvider(
                    create: (_) => OrderBloc(),
                    child: const ReceiptScreen(),
                  ),
                ),
              );
            },
            child: const Text('Receipt'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(
                    builder: (_) => const HomeScreen(loggedIn: true)),
                (route) => false,
              );
            },
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}
