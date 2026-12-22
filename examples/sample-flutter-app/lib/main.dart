import 'package:flutter/material.dart';
import 'package:journey_sdk/journey_sdk.dart';

import 'screens/cart_screen.dart';
import 'screens/home_screen.dart';

/// Run with `flutter run --dart-define-from-file=analytics.env.json` to send
/// events to PostHog. Without it the key is empty and events stay local.
const _posthogKey = String.fromEnvironment('POSTHOG_API_KEY');
const _posthogHost = String.fromEnvironment(
  'POSTHOG_HOST',
  defaultValue: PostHogOptions.usHost,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await JourneySDK.initialize(
    applicationId: 'shop_sample',
    posthog: const PostHogOptions(apiKey: _posthogKey, host: _posthogHost),
  );
  runApp(const ShopApp());
}

final _navigatorKey = GlobalKey<NavigatorState>();

class ShopApp extends StatefulWidget {
  const ShopApp({super.key});

  @override
  State<ShopApp> createState() => _ShopAppState();
}

class _ShopAppState extends State<ShopApp> {
  @override
  void initState() {
    super.initState();
    // Ask once. The answer is stored by the SDK.
    if (JourneySDK.isInitialized && JourneySDK.consentDecision == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _askForConsent());
    }
  }

  Future<void> _askForConsent() async {
    final context = _navigatorKey.currentContext;
    if (context == null) return;
    final allowed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Help improve Shop Sample'),
        content: const Text(
          'Share anonymous usage data, such as which screens you open and '
          'what you add to the cart. No name, email or payment details are sent.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('No thanks'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Allow'),
          ),
        ],
      ),
    );
    await JourneySDK.setConsent(allowed ?? false);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Shop Sample',
      navigatorKey: _navigatorKey,
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      navigatorObservers: [JourneySDK.navigatorObserver],
      initialRoute: '/',
      routes: {
        '/': (context) => const HomeScreen(),
        '/cart': (context) => const CartScreen(),
      },
    );
  }
}
