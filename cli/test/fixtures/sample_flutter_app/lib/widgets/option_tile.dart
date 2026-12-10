import 'package:flutter/material.dart';

import '../models/option.dart';

class OptionTile extends StatelessWidget {
  const OptionTile({super.key, required this.option});

  final Option option;

  @override
  Widget build(BuildContext context) => Text(option.symbol);
}
