import 'package:flutter/material.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static const items = ['Account', 'Privacy'];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          GridView.count(
            crossAxisCount: 2,
            children: items
                .map((item) => ListTile(
                    title: Text(item), onTap: () => Navigator.pop(context)))
                .toList(),
          ),
          GridView.count(
            crossAxisCount: 2,
            children: const [Text('static a'), Text('static b')],
          ),
        ],
      ),
    );
  }
}
