import 'package:flutter/material.dart';

import 'routes.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/settings_screen.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: const HomeScreen(loggedIn: true),
      routes: {
        '/settings': (context) => const SettingsScreen(),
        Routes.profile: (context) => ProfileScreen(),
      },
      onGenerateRoute: (settings) {
        if (settings.name == '/login') {
          return MaterialPageRoute(
              settings: settings, builder: (_) => const LoginScreen());
        }
        return null;
      },
    );
  }
}
