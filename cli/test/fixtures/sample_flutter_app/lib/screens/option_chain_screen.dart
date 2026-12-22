import 'package:flutter/material.dart';
import 'package:journey_sdk/journey_sdk.dart';

import '../widgets/option_tile.dart';
import 'order_screen.dart';

class OptionChainScreen extends StatefulWidget {
  const OptionChainScreen({super.key});

  @override
  State<OptionChainScreen> createState() => _OptionChainScreenState();
}

class _OptionChainScreenState extends State<OptionChainScreen> {
  final List<Option> options = [];

  void _goBack() {
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              itemCount: options.length,
              itemBuilder: (context, index) {
                final option = options[index];
                return GestureDetector(
                  onTap: () {
                    JourneySDK.trackAction(
                      'select_option_strike',
                      properties: {
                        'underlying': option.symbol,
                        'strike_price': option.strikePrice,
                        'option_type': option.optionType,
                        'lot_size': 50,
                        'is_weekly': true,
                      },
                    );
                    if (option.isTradable) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => OrderScreen(option: option)),
                      );
                    }
                  },
                  child: OptionTile(option: option),
                );
              },
            ),
          ),
          OutlinedButton(onPressed: _goBack, child: const Text('Back')),
        ],
      ),
    );
  }
}
