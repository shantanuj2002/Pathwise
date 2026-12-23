# Developer-Controlled Event Configuration

The analyzer finds interactions and dynamic components. It cannot know which business values a `ListView.builder` item holds (a symbol, a strike, a product id). Pathwise therefore **suggests** reusable events, and the **developer** decides which are tracked, what properties they carry, and where each value comes from.

Nothing here edits source code, evaluates expressions, or builds event names from runtime values.

## Four separate concepts

| Concept | Where it lives | Goes into the manifest? |
| --- | --- | --- |
| Event definition (name, type, screen) | `event-config.json` → `definition` | yes |
| Property schema (type, required, constraints) | `event-config.json` → `properties` | yes |
| Runtime binding (`option.symbol`) | `event-config.json` → `bindings` | **no**: integration metadata |
| Runtime value (`"NIFTY"`) | never stored by the CLI; produced by the app and recorded by the SDK as events | no |

## Where suggestions come from

`EventSuggestionBuilder` reads an `AnalysisResult`. It does not parse source.

| Source | Suggestion | Notes |
| --- | --- | --- |
| `Pathwise.trackAction('literal', properties: {...})` | One event per literal name, key `track:<name>` | Candidate properties come from the map keys. Types come from literal values only. The source text of each value (`option.symbol`) is offered as a binding hint. The call's enclosing interaction and dynamic component are attached. A non-literal name produces no suggestion (it is already an unresolved finding). |
| A user-action callback (`onTap`, `onPressed`, `onLongPress`, `onDoubleTap`, toggles, selections, swipes; see [analyzer.md](analyzer.md)) with no tracking call | Key `ui:<class>:<widget>.<callback>:<discriminator>:<n>` | When the interaction sits inside a dynamic component; otherwise when it does not open another screen and is more than a plain close. Opening a screen is covered by `screen_view` events. A bare `Navigator.pop(context)` (Cancel, Close) is skipped; popping with a value (a choice in a sheet) and doing work before closing (Place order) are suggested. A widget that forwards its own `onTap` field is skipped; the interaction is suggested where the widget is used. An instrumented interaction keeps its ordinal, so adding a call does not change other keys. |

Names for interactions are placeholders built from static facts. Rename them with `pathwise events rename`.

| Interaction | Name | Example |
| --- | --- | --- |
| Tap on an item in a list or grid | `select_<item>`: the item class, else the variable holding the item, else the collection | `select_option` |
| Long press, double tap, swipe or toggle on an item | `long_press_<item>`, `double_tap_<item>`, `remove_<item>`, `toggle_<item>` | `remove_cart_item` |
| Control with a literal label | `<screen>_<label>_<verb>` | `profile_save_press` |
| Control with a computed label | `<screen>_<static words>_<verb>`: a ternary's first branch, or the text before an interpolation | `cart_checkout_press` for `Text('Checkout · $total')` |
| Control with an icon | `<screen>_<icon>_<verb>` | `cart_add_press` for `Icon(Icons.add)` |
| Anything else | `<screen>_<widget>_<verb>` | `home_gesture_detector_long_press` |

`<verb>` follows the callback: `tap`, `press`, `long_press`, `double_tap`, `swipe`, `select`, or `toggle` for switches, checkboxes and filter chips. Labels, label hints and icons change names only; keys use the literal label, so decisions stay attached when naming improves.

Tracking-call names are never changed. When generated names clash, each clashing name gets its screen as a prefix (`option_chain_select_option`), then `_2`, `_3` if still needed, and the event is listed in `UNRESOLVED.md` for review.

### Parameters of a list or grid item

For a tap inside a `ListView.builder`, `GridView.builder`, `PageView.builder` or a generated `GridView.count`, the analyzer reads the fields the item shows:

1. The class of the items comes from the declared type of the collection (`final List<Option> options` gives `Option`).
2. Inside the item builder it collects reads of the item variable (`option.symbol`, `option.price.amount`, `row['symbol']`).
3. If the item is passed to a widget declared in the project (`OptionTile(option: option)`), the fields that widget reads are included (one level deep; `widget.option.symbol` in a `State` class counts).
4. A field is **displayed** when it is read inside `Text`, `SelectableText`, `TextSpan` or a string interpolation. Declared types map to property types (`String` string, `int` integer, `double`/`num` number, `bool` boolean).

Displayed fields become the event's properties, with the read expression as the binding (`option.symbol`). Fields used only in logic (`option.isTradable`) are offered but not added. Map keys become properties without a binding, because a binding cannot be an index. If the item class cannot be found, the event gets no properties and `UNRESOLVED.md` asks which to add. For an existing `trackAction` call, parameter types are filled from the item class when the call passes a plain field read.

**Keys, not line numbers, give an event its identity.** Moving code, adding blank lines or reformatting does not change a key, name or id, so decisions stay attached. Adding a new identical widget before an existing one can shift the trailing ordinal `n`.

**Confidence** is the analyzer's confidence in the interaction, one level lower when the callback body could not be inspected.

## Persistence: `.pathwise/event-config.json`

Developer-owned, meant to be committed. It is written only by commands that record a decision or an edit (`review`, `approve`, `reject`, `rename`, `set-property`, `remove-property`). `pathwise events`, `show` and `analyze` never write it.

```json
{
  "schema_version": "1.0",
  "events": [
    {
      "id": "evt_a6794d85f1c9f270",
      "key": "track:select_option_strike",
      "decision": "approved",
      "decided_at": "2025-01-15T10:00:00.000Z",
      "notes": null,
      "definition": { "name": "select_option_strike", "type": "interaction", "screen_id": "option_chain" },
      "properties": {
        "underlying":   { "type": "string", "required": true },
        "strike_price": { "type": "number", "required": true },
        "option_type":  { "type": "string", "required": true, "constraints": { "allowed_values": ["CE", "PE"] } },
        "expiry":       { "type": "string", "required": false }
      },
      "bindings": {
        "underlying": "option.symbol",
        "strike_price": "option.strikePrice",
        "option_type": "option.optionType",
        "expiry": "option.expiry"
      },
      "source_present": true,
      "detected": { "...": "snapshot of the suggestion this entry was seeded from" }
    }
  ]
}
```

On every command the file is merged with a fresh analysis:

- New suggestions are added as `suggested`, seeded with candidate properties and any binding hints that are valid bindings.
- Existing entries keep everything the developer owns (name, properties, bindings, decision, notes). Only the `detected` snapshot, `screen_id` and type are refreshed from the analysis.
- An event whose source is gone is kept with `source_present: false`. Nothing is deleted automatically.
- Output is deterministic: entries keep their order, new ones are appended in source order, and no timestamp is written except `decided_at`.

The file is validated strictly when loaded. Unknown fields, invalid names, bindings that are not plain references, bindings without a property, and duplicate names or keys are errors that name the file and entry. Hand-editing is supported; invalid edits are refused instead of silently dropped.

## Review workflow and states

| Status | Meaning | Persisted? |
| --- | --- | --- |
| `suggested` | Derived from the analysis; nobody has acted on it | decision |
| `pending_review` | Review started (`pathwise events review`) or the event was edited | decision |
| `approved` | The developer approved the definition (the decision) | decision |
| `rejected` | The developer rejected it | decision |
| `integration_required` | Approved, but no `trackAction('<name>')` call exists in source | derived |
| `integrated` | Approved, and a call with that name exists | derived |

Only the decision (`suggested`, `pending_review`, `approved`, `rejected`) is stored. For an approved event the displayed status is always refined to `integration_required` or `integrated` by checking the current analysis. `pathwise events --status approved` matches both.

Rules:
- **Approval is explicit.** Nothing is approved by analysis, merging or review.
- **Approving needs every property to have a type and a valid binding** and valid constraints. The error lists what is missing.
- **Any edit returns the event to `pending_review`** and clears `decided_at`, so an approved definition cannot change without being approved again.
- A rejected event can be approved later; rejecting an approved event is allowed.
- When an existing call differs from the configuration (missing required property, different expression, extra property), `show` lists the differences as notes.

## One-step setup and the generated files

`pathwise setup` initializes `.pathwise/`, analyzes, suggests events, merges them with your saved decisions and writes `EVENTS.md`, `UNRESOLVED.md`, `AGENT_GUIDE.md` and `TRACKING_PLAN.md` (approved events in plain language, grouped by screen, using each event's `definition.description`; changing a description does not affect approval). Nothing is approved. The Markdown files are generated and never read back; every command that records a decision rewrites them, so they always match `event-config.json`. They contain no timestamps or absolute paths and are identical for identical input. `UNRESOLVED.md` separates items that need a decision from items that only concern the navigation graph. Item ids (`u_xxxxxxxx`) depend on what the item is about, not on line numbers. See [mcp.md](mcp.md).

## Commands

```
pathwise setup                                initialize, analyze, suggest events, write the Markdown files
pathwise events [--status <s>]                 list (read-only); same as `events list`
pathwise events show <name>                    source, trigger, properties, bindings; code once approved
pathwise events review                         list events awaiting a decision; mark suggestions pending_review
pathwise events approve <name> [<name> ...]    several names: all or nothing
pathwise events describe <name> "When someone ..."   plain-language line for TRACKING_PLAN.md
pathwise events reject <name> [--reason text]
pathwise events rename <name> <new-name>
pathwise events set-property <name> <property> [--type t] [--binding b] [--required|--optional]
                            [--allowed a,b] [--min n] [--max n] [--max-length n] [--clear-constraints]
pathwise events remove-property <name> <property>
```

All accept `--project-path`. `<name>` can also be the event `id`.

**Why flags and not an interactive editor.** Commands that take flags are scriptable, testable and consistent with the rest of the CLI, which has no prompts. For bulk changes, edit `event-config.json` directly. A graphical workbench is out of scope.

## Bindings

A binding says which value the developer passes for a property: `option.symbol`. It is **metadata** pasted into suggested code. It is never evaluated.

To keep it safe and unambiguous, a binding must be a plain reference path: identifiers joined by `.` or `?.`, with an optional `!`. Calls, indexing, operators, literals, quotes, whitespace and reserved words are rejected, on the command line and when loading the file. If a value needs computing, add a variable or getter in your code and bind to it. Bindings must refer to variables that are in scope at the call site; for dynamic components `show` prints the current item expression (for example `options[index]`) to help.

## Generated tracking code

For approved events in a Flutter app, `show` prints:

```dart
Pathwise.trackAction(
  'select_option_strike',
  properties: {
    'underlying': option.symbol,
    'strike_price': option.strikePrice,
    'option_type': option.optionType,
  },
);
```

with the target file and line (the callback that should contain the call, or the existing call), the trigger, notes about binding scope, and why explicit tracking is needed: `NavigatorObserver` only sees route changes, not which widget was tapped or what values it shows. The CLI never inserts the code.

For React and Next.js apps it prints the `pathwise-web` call:

```ts
pathwise.track('quick_add_product', {
  name: product.name,
  price: product.price,
  in_stock: product.inStock,
});
```

with `import pathwise from 'pathwise-web';`, the handler (`onClick`, or a prop
of the app's own component such as `onQuickAdd`, where the call goes at the
place the prop is passed), and how to keep behavior identical: an expression
body becomes a block, and a function reference becomes an arrow that calls it.
When the handler waits for the server (`await placeOrder()`), the call goes
after the await. Page views are recorded by the SDK on every route change, so
links and clicks that only navigate are not suggested.

## Manifest integration (Phase 5)

The manifest generator reads `event-config.json` and, for every event whose decision is `approved`, emits one `events[]` entry:

| Manifest field | From |
| --- | --- |
| `name` | `definition.name` |
| `type` | `definition.type` (`interaction` or `custom`) |
| `origin` | `discovered` for events from tracking calls; interaction-origin events are developer-configured (the schema's `origin` enum gains a value when the generator is written) |
| `screen` | `definition.screen_id` |
| `properties` | name → `type` |
| `required` | names of properties with `required: true` |
| `constraints` | per-property constraints |
| `source`, `confidence` | `detected` |

`bindings` are not copied. Unapproved, rejected and orphaned events are not emitted. The manifest schema already accepts `required`, `constraints` and `description` on event definitions (`shared/manifest-schema/manifest.schema.json`).

Approving a manifest is a separate step (`pathwise approve`, Phase 6). Nothing in this workflow creates or modifies a manifest.

## Future SDK validation

For `Pathwise.trackAction(name, properties: ...)` the SDK can validate against the approved manifest:

1. `name` is an approved event.
2. Every name in `required` is present.
3. Each value matches its property `type` (`string`, `number`, `integer`, `boolean`).
4. Values satisfy `constraints`: `allowed_values`, `min`, `max` (number / integer), `max_length` (string).

Properties not in the schema are the SDK's decision (drop, or record and flag). Because a violation depends on runtime values, the SDK should record events with a flag instead of throwing into app code.

## Limitations

- Suggestions come from syntax. A tap that navigates and sits outside a dynamic component is not suggested, even if the developer wants a business event for it; add a `trackAction` call and it appears.
- Property types are only suggested from literal values; everything else starts unset.
- Bindings are not checked against the source. A typo is found by the compiler when the generated code is pasted.
- Two screens that map to the same screen id (`LoginScreen`, `LoginPage`) are not disambiguated until the manifest phase.
- `pathwise events` re-runs the analysis on every call. This is fast for typical projects.
