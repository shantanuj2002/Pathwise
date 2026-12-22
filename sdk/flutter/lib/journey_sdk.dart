/// Runtime tracking for Journey Intelligence.
///
/// ```dart
/// Future<void> main() async {
///   WidgetsFlutterBinding.ensureInitialized();
///   await JourneySDK.initialize(applicationId: 'my_app');
///   runApp(MaterialApp(navigatorObservers: [JourneySDK.navigatorObserver], ...));
/// }
///
/// JourneySDK.trackAction('add_to_cart', properties: {'product_id': product.id});
/// ```
library;

export 'src/configuration/journey_config.dart';
export 'src/destinations/posthog_destination.dart'
    show PostHogDestination, UploadResult;
export 'src/destinations/posthog_options.dart';
export 'src/events/journey_event.dart';
export 'src/navigation/journey_navigator_observer.dart';
export 'src/navigation/screen_resolver.dart'
    show ResolvedScreen, deriveScreenId;
export 'src/storage/journey_event_storage.dart';
export 'src/storage/local_json_storage.dart';
export 'src/storage/manifest.dart';
export 'src/storage/manifest_loader.dart';
export 'src/tracking/journey_sdk.dart';
export 'src/version.dart';
