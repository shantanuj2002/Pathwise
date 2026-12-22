import 'package:flutter/material.dart';

import '../models/option.dart';
import '../widgets/option_tile.dart';

/// A list whose items can be tapped, with no tracking call yet.
class WatchlistScreen extends StatelessWidget {
  const WatchlistScreen(
      {super.key, required this.options, required this.onSelect});

  final List<Option> options;
  final void Function(Option option) onSelect;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView.builder(
        itemCount: options.length,
        itemBuilder: (context, index) {
          final option = options[index];
          return InkWell(
            onTap: () => onSelect(option),
            child: OptionTile(option: option),
          );
        },
      ),
    );
  }
}
