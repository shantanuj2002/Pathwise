# Developer-Controlled Event Configuration

The analyzer finds interactions and dynamic components. It cannot know which business values a `ListView.builder` item holds (a symbol, a strike, a product id). Journey Intelligence therefore **suggests** reusable events, and the **developer** decides which are tracked, what properties they carry, and where each value comes from.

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
| `JourneySDK.trackAction('literal', properties: {...})` | One event per literal name, key `track:<name>` | Candidate properties come from the map keys. Types come from literal values only. The source text of each value (`option.symbol`) is offered as a binding hint. The call's enclosing interaction and dynamic component are attached. A non-literal name produces no suggestion (it is already an unresolved finding). |
| `onTap` / `onPressed` with no tracking call | Key `ui:<class>:<widget>.<callback>:<discriminator>:<n>` | Only when the interaction sits inside a dynamic component, or contains no navigation. A tap that only navigates is covered by `screen_view` events. |

Names for interactions are placeholders built from static facts: screen id, a literal label or the collection identifier, and the trigger (`tap` / `press`). Examples: `profile_save_press`, `settings_items_item_tap`. Rename them with `journey events rename`. Collisions get `_2`, `_3`. Tracking-call names are never changed.

**Keys, not line numbers, give an event its identity.** Moving code, adding blank lines or reformatting does not change a key, name or id, so decisions stay attached. Adding a new identical widget before an existing one can shift the trailing ordinal `n`.

**Confidence** is the analyzer's confidence in the interaction, one level lower when the callback body could not be inspected.

## Persistence: `.journey/event-config.json`

Developer-owned, meant to be committed. It is written only by commands that record a decision or an edit (`review`, `approve`, `reject`, `rename`, `set-property`, `remove-property`). `journey events`, `show` and `analyze` never write it.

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
| `pending_review` | Review started (`journey events review`) or the event was edited | decision |
| `approved` | The developer approved the definition (the decision) | decision |
| `rejected` | The developer rejected it | decision |
| `integration_required` | Approved, but no `trackAction('<name>')` call exists in source | derived |
| `integrated` | Approved, and a call with that name exists | derived |

Only the decision (`suggested`, `pending_review`, `approved`, `rejected`) is stored. For an approved event the displayed status is always refined to `integration_required` or `integrated` by checking the current analysis. `journey events --status approved` matches both.

Rules:
- **Approval is explicit.** Nothing is approved by analysis, merging or review.
- **Approving needs every property to have a type and a valid binding** and valid constraints. The error lists what is missing.
- **Any edit returns the event to `pending_review`** and clears `decided_at`, so an approved definition cannot change without being approved again.
- A rejected event can be approved later; rejecting an approved event is allowed.
- When an existing call differs from the configuration (missing required property, different expression, extra property), `show` lists the differences as notes.

## Commands

```
journey events [--status <s>]                 list (read-only); same as `events list`
journey events show <name>                    source, trigger, properties, bindings; code once approved
journey events review                         list events awaiting a decision; mark suggestions pending_review
journey events approve <name>
journey events reject <name> [--reason text]
journey events rename <name> <new-name>
journey events set-property <name> <property> [--type t] [--binding b] [--required|--optional]
                            [--allowed a,b] [--min n] [--max n] [--max-length n] [--clear-constraints]
journey events remove-property <name> <property>
```

All accept `--project-path`. `<name>` can also be the event `id`.

**Why flags and not an interactive editor.** Commands that take flags are scriptable, testable and consistent with the rest of the CLI, which has no prompts. For bulk changes, edit `event-config.json` directly. A graphical workbench is out of scope.

## Bindings

A binding says which value the developer passes for a property: `option.symbol`. It is **metadata** pasted into suggested code. It is never evaluated.

To keep it safe and unambiguous, a binding must be a plain reference path: identifiers joined by `.` or `?.`, with an optional `!`. Calls, indexing, operators, literals, quotes, whitespace and reserved words are rejected, on the command line and when loading the file. If a value needs computing, add a variable or getter in your code and bind to it. Bindings must refer to variables that are in scope at the call site; for dynamic components `show` prints the current item expression (for example `options[index]`) to help.

## Generated tracking code

For approved events, `show` prints:

```dart
JourneySDK.trackAction(
  'select_option_strike',
  properties: {
    'underlying': option.symbol,
    'strike_price': option.strikePrice,
    'option_type': option.optionType,
  },
);
```

with the target file and line (the callback that should contain the call, or the existing call), the trigger, notes about binding scope, and why explicit tracking is needed: `NavigatorObserver` only sees route changes, not which widget was tapped or what values it shows. The CLI never inserts the code.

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

Approving a manifest is a separate step (`journey approve`, Phase 6). Nothing in this workflow creates or modifies a manifest.

## Future SDK validation

For `JourneySDK.trackAction(name, properties: ...)` the SDK can validate against the approved manifest:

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
- `journey events` re-runs the analysis on every call. This is fast for typical projects.
