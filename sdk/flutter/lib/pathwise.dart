/// Runtime tracking for Pathwise.
///
/// ```dart
/// Future<void> main() async {
///   WidgetsFlutterBinding.ensureInitialized();
///   await Pathwise.initialize(applicationId: 'my_app');
///   runApp(MaterialApp(navigatorObservers: [Pathwise.navigatorObserver], ...));
/// }
///
/// Pathwise.trackAction('add_to_cart', properties: {'product_id': product.id});
/// ```
library;

export 'src/configuration/pathwise_config.dart';
export 'src/destinations/posthog_destination.dart'
    show PostHogDestination, UploadResult;
export 'src/destinations/posthog_options.dart';
export 'src/events/pathwise_event.dart';
export 'src/navigation/pathwise_navigator_observer.dart';
export 'src/navigation/screen_resolver.dart'
    show ResolvedScreen, deriveScreenId;
export 'src/storage/pathwise_event_storage.dart';
export 'src/storage/local_json_storage.dart';
export 'src/storage/manifest.dart';
export 'src/storage/manifest_loader.dart';
export 'src/tracking/pathwise.dart';
export 'src/version.dart';
