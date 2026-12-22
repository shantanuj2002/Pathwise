# pathwise

Product analytics for Flutter apps. Records screen views, user actions and app
lifecycle, asks for consent, and sends events to [PostHog](https://posthog.com).
Without a PostHog key, events stay on the device as JSONL. No device
identifiers: a random anonymous id per install.

Pathwise is built to be set up by your AI assistant: the
[Pathwise MCP server](https://github.com/shantanuj2002/Pathwise/blob/main/docs/mcp.md)
reads your app, proposes a tracking plan, and adds the calls after you approve
it. You can also use the SDK on its own, as below. Event format:
[event-spec.md](https://github.com/shantanuj2002/Pathwise/blob/main/docs/event-spec.md).

Supported: Android, iOS, macOS, Windows and Linux. Not web yet.

## Setup

```
flutter pub add pathwise
```

`main.dart`:

```dart
import 'package:pathwise/pathwise.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Pathwise.initialize(applicationId: 'my_app'); // application.id in .pathwise/config.json
  runApp(MaterialApp(
    navigatorObservers: [Pathwise.navigatorObserver],
    // ...
  ));
}
```

## Sending to PostHog

1. Create a free PostHog project (US or EU). Copy the **Project API key**
   (`phc_...`, never a personal `phx_...` key).
2. Put it in `analytics.env.json` in the app folder, and add that file to
   `.gitignore`:
   ```json
   { "POSTHOG_API_KEY": "phc_...", "POSTHOG_HOST": "https://us.i.posthog.com" }
   ```
   EU projects use `https://eu.i.posthog.com`.
3. Pass it to `initialize`:
   ```dart
   const _posthogKey = String.fromEnvironment('POSTHOG_API_KEY');
   const _posthogHost = String.fromEnvironment('POSTHOG_HOST', defaultValue: PostHogOptions.usHost);

   await Pathwise.initialize(
     applicationId: 'my_app',
     posthog: const PostHogOptions(apiKey: _posthogKey, host: _posthogHost),
   );
   ```
4. Run with `flutter run --dart-define-from-file=analytics.env.json`.
5. Network access: macOS needs `com.apple.security.network.client` in both
   entitlements files; Android needs `android.permission.INTERNET` in the
   main manifest.

Events go to PostHog's `/batch/` endpoint in batches of 50, every 10 seconds
and when the app goes to the background. Waiting events are kept in an outbox
file, so they survive being offline and app restarts (up to 1,000). Failed
uploads back off up to 5 minutes. A wrong key stops uploads and keeps events.

| Pathwise event | PostHog event |
| --- | --- |
| `screen_view` | `$screen` with `$screen_name` |
| `action` | the event name, with its properties and `$screen_name` |
| `lifecycle` | `Application Opened` / `Application Backgrounded` |
| `session_start` / `session_end` | not sent; `$session_id` (UUID v7) is on every event |

## Consent

`PathwiseConfig.consent` is `ConsentMode.optIn` by default: nothing is recorded
or sent until `Pathwise.setConsent(true)`. Show a prompt once, when
`Pathwise.consentDecision == null`. `setConsent(false)` stops recording and
deletes waiting events. The decision is stored on the device. Use
`ConsentMode.optOut` only where tracking without prior permission is allowed,
and then offer a switch that calls `setConsent(false)`.

## Logged-in users

`Pathwise.identify('user_42')` after login links this install's anonymous
id to your own user id (PostHog `$identify`), so one person counts once across
devices. `Pathwise.reset()` after logout starts a new anonymous id. Only
internal ids: emails, phone numbers and values with spaces are refused.

## Tracking actions

Approved events from `pathwise events show <name>` come with the call to add:

```dart
onPressed: () {
  Pathwise.trackAction('add_to_cart', properties: {
    'product_id': product.id,
    'price': product.price,
  });
  _addToCart();
},
```

- Put the call before any navigation, so it is recorded on the screen where the tap happened.
- Property values: `String`, `num`, `bool`, `null`. An `Enum` is recorded as its name. Other values are dropped with a debug message.
- Calls before `initialize` are dropped. Nothing in the SDK throws into app code; errors go to `PathwiseConfig.onError`.

## Seeing what happens

In debug builds every event is printed to the run console:

```
[pathwise] #2 screen_view home (push)
[pathwise] #3 screen_view product_detail (push from home)
[pathwise] #4 action add_to_cart {product_id: p2, price: 45.0, quantity: 2} on product_detail
[pathwise] #5 screen_view cart (push from product_detail)
```

Events are written to `<app documents>/pathwise/events/events_YYYY-MM-DD.jsonl`; the
path is printed at startup. Pass `LocalJsonStorage(directory: ...)` to `initialize`
to change it. Set `PathwiseConfig(debugLogging: false)` to silence the console.

## Screens

The observer reports a `screen_view` when the visible page changes. Dialogs and
bottom sheets are not screens. Without an approved manifest, a screen is named
after its route name, or after the widget class a `MaterialPageRoute` /
`CupertinoPageRoute` builds (`ProductDetailScreen` becomes `product_detail`, the
same rule as the CLI). To read the class, the observer calls the route's builder
once more. Flutter calls builders repeatedly, so they should be free of side
effects; if yours are not, set `PathwiseConfig(inferScreenFromBuilder: false)`.
In release builds compiled with `--obfuscate`, class names are not readable, and
unnamed routes are reported as `unknown_screen` unless a manifest maps them.

When a manifest is bundled as the asset `.pathwise/manifest.json`, screen views
and actions also carry the manifest `screen_id` and `manifest_version`. Manifest
generation and approval are not built yet, so today `manifest_version` is null.

## Configuration

| `PathwiseConfig` | Default | |
| --- | --- | --- |
| `flushInterval` | 5 s | How often queued events are written |
| `batchSize` | 20 | Flush early when this many are queued |
| `maxQueueSize` | 1000 | Oldest events are dropped beyond this (shows as a `sequence` gap) |
| `sessionTimeout` | 30 min | Background time after which a new session starts |
| `debugLogging` | debug builds | Print events to the console |
| `inferScreenFromBuilder` | true | See Screens |
| `consent` | `ConsentMode.optIn` | See Consent |
| `onError` | none | Receives storage, manifest and upload errors |

## Tests

```
flutter test
```

`test/contract_test.dart` validates SDK output against
`shared/event-schema/event.schema.json` and the shared examples, the same files the CLI tests use.
