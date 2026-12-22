# shop_sample

A small shop app for testing Pathwise. It has three screens and many
kinds of interaction, so it shows what the analyzer finds and what it misses.

| Screen | File | Interactions |
| --- | --- | --- |
| Home | `lib/screens/home_screen.dart` | Product list (`ListView.builder` of a custom `ProductTile`): tap opens the product, long press opens a quick-actions bottom sheet, heart button toggles favorite. Promo banner (`GestureDetector`): tap, double tap, long press. Category `ChoiceChip`s in a horizontal list. Sort bottom sheet that returns a value (`Navigator.pop(context, value)`). Filter bottom sheet with a `SwitchListTile` and Reset / Apply. Cart icon (named route). `NavigationBar`. |
| Product detail | `lib/screens/product_detail_screen.dart` | Image `GestureDetector`: double tap favorites, long press opens a zoom dialog. Size picker bottom sheet (`ListView.builder`). Quantity − / +. Add to cart with a `SnackBarAction`. Related products `GridView.builder` with `pushReplacement`. |
| Cart | `lib/screens/cart_screen.dart` | Cart list with swipe to remove (`Dismissible`), tap opens the product, long press opens a remove dialog, quantity − / +. Checkout opens a confirmation bottom sheet; Place order clears the cart and calls `popUntil`. |

Navigation uses `MaterialPageRoute`, named routes (`/`, `/cart`),
`pushReplacement`, `pop` with a result, and `popUntil`.

## Run the app

```
flutter pub get
flutter run
flutter test        # widget tests for the main flows
```

## Run Pathwise on it

From this folder:

```
dart run ../../../cli/bin/pathwise.dart setup
dart run ../../../cli/bin/pathwise.dart events
```

Then read `.pathwise/EVENTS.md` and `.pathwise/UNRESOLVED.md`, or ask your AI
assistant to follow `.pathwise/AGENT_GUIDE.md`. To start over, delete `.pathwise/`.

## Runtime tracking

The app already uses the SDK (`pathwise` from the parent folder, `sdk/flutter`):
`Pathwise.initialize` and `navigatorObservers` in `lib/main.dart`. Screen views
are tracked automatically. Taps are tracked once a `Pathwise.trackAction(...)`
call is in the callback:

1. Approve an event: `pathwise events approve add_to_cart`.
2. Add the call shown by `pathwise events show add_to_cart`, or ask the assistant to
   (in Kiro: `#pathwise`, then "add tracking code for the approved events").
3. `flutter run -d macos` and tap through. The run console shows each event:

```
[pathwise] #3 screen_view product_detail (push from home)
[pathwise] #4 action add_to_cart {product_id: p2, price: 45.0, quantity: 2} on product_detail
```

Events are also written as JSONL; the folder is printed at startup.
