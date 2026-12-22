import 'package:flutter/material.dart';

import '../routes.dart';
import 'login_screen.dart';
import 'option_chain_screen.dart';
import 'order_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.loggedIn});

  final bool loggedIn;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Home')),
      body: Column(
        children: [
          InkWell(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (context) => const OptionChainScreen()),
              );
            },
            child: const Text('Option chain'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pushNamed(context, '/settings'),
            child: const Text('Settings'),
          ),
          TextButton(
            onPressed: () => Navigator.pushNamed(context, Routes.profile),
            child: const Text('Profile'),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () {
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(builder: (_) => const LoginScreen()),
              );
            },
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      loggedIn ? const OrderScreen() : const LoginScreen(),
                ),
              );
            },
            child: const Text('Trade'),
          ),
          TextButton(
            onPressed: () => Navigator.pushNamed(context, '/unknown'),
            child: const Text('Mystery'),
          ),
          const ElevatedButton(onPressed: null, child: Text('Disabled')),
        ],
      ),
    );
  }
}
