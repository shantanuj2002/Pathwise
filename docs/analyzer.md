# Analyzer (Phase 3)

`pathwise analyze` reads the Dart source of a Flutter project and writes `.pathwise/analysis-report.json`. It does not build a graph or a manifest, and it never modifies the analyzed project.

## Pipeline

```
discovery → parsing → per-file passes → linking → cross-file resolution → result → report
```

| Stage | Code (`cli/lib/src/analyzer/`) | Responsibility |
| --- | --- | --- |
| Discovery | `discovery/source_discovery.dart` | Lists eligible `.dart` files under `project.source_dir`. Skips generated files (`.g.dart`, `.freezed.dart`, `.gr.dart`, `.mocks.dart`), `build/`, `.dart_tool/`, hidden directories, and `project.exclude` globs. Does not follow symlinks. Rejects a source dir outside the project. |
| Parsing | `parsing/dart_file_parser.dart` | `package:analyzer` `parseString`, syntax only. Syntax errors become diagnostics; unreadable files become failures. |
| Per-file passes | `passes/*_pass.dart` | One AST traversal per concern: declarations, navigation, routes, interactions, dynamic components, tracking calls. Each emits raw facts. |
| Linking | `passes/fact_linker.dart` | Connects facts of one file by source position (navigation inside which callback; interactions inside which builder). |
| Resolution | `resolution/` | Cross-file: finds classes, substitutes constants, looks routes up, classifies screens. |
| Result | `model/` | `AnalysisResult` and finding types. Pure data, no timestamps. |
| Report | `reporting/analysis_report.dart` | JSON document and terminal summary. The timestamp is added here only. |

`AnalysisEngine` (`analysis_engine.dart`) wires the stages and has no dependency on the CLI commands. The graph and manifest stages in later phases consume `AnalysisResult` and never read source.

## Supported patterns

Detection is by syntax and name. There is no type resolution, so `Navigator` means the identifier `Navigator`.

### Screens
A class is reported when it is a widget (extends a known widget base, directly or through project classes) or has a strong signal, and has at least one signal.

| Signal | Kind | Meaning |
| --- | --- | --- |
| `contains_scaffold` | strong | `Scaffold` / `CupertinoPageScaffold` built in the class, or in its `State` class |
| `navigation_destination` | strong | Resolved destination of a navigation call that builds the class directly |
| `route_destination` | strong | Destination of a `home:`, `routes:`, `GoRoute` or page route |
| `name_suffix` | weak | Name ends in `Screen` or `Page` |
| `screen_base_class` | weak | A base class in the chain is named `*Screen` / `*Page` |

Confidence: **high** = two strong, or one strong and one weak. **medium** = one strong. **low** = weak only. Classes with no signal, and non-widgets that only have a screen-like name, are not reported. `widget_base_unverified` is added when the base chain does not reach a known widget base (for example an external base class).

Known widget bases: `StatelessWidget`, `StatefulWidget`, `ConsumerWidget`, `ConsumerStatefulWidget`, `HookWidget`, `HookConsumerWidget`, `StatefulHookWidget`, `StatefulHookConsumerWidget`, `GetView`, `GetWidget`. `State<W>` and `ConsumerState<W>` classes are folded into `W`.

### Navigation

| Pattern | Action | Detection | Base confidence |
| --- | --- | --- | --- |
| `Navigator.push / pushReplacement / pushAndRemoveUntil(context, route, ...)` | push, push_replacement, push_and_remove_until | `navigator_static_call` | high |
| `Navigator.pushNamed / pushReplacementNamed / pushNamedAndRemoveUntil(context, name)` | push_named, ... | `navigator_static_call` | high |
| `Navigator.pop(context)` | pop | `navigator_static_call` | high |
| `Navigator.of(context).<same methods>` | same | `navigator_of_call` | high |
| `context.go / push / pushReplacement / replace('/path')`, `context.goNamed / pushNamed / ...('name')`, `context.pop()` | go, push, ... | `context_extension_call` | medium |
| `GoRouter.of(context).<same methods>` | same | `go_router_of_call` | medium |

`context.*` receivers are identifiers named `context`, `ctx`, or ending in `Context`. Other receivers (for example a stored `router` variable) are not matched.

Route expressions understood: `MaterialPageRoute`, `CupertinoPageRoute`, `PageRouteBuilder(pageBuilder:)`, with an inline `builder` closure returning a constructor call. Ternaries and `if`/`return` branches yield one finding per branch.

Destination resolution:
- **Constructor call** (`builder: (_) => HomeScreen()`): looked up among project classes. `high` for `Navigator.*`.
- **Route name or path**: constants (`Routes.home`) are substituted; the string is looked up in the route tables built from `MaterialApp(routes:, home:)`, `GoRoute(path:, name:)` (nested paths joined, `:param` segments match any value) and page routes with a literal `settings: RouteSettings(name:)`. Interpolated paths (`'/orders/$id'`) match a pattern only when exactly one route matches. Lookup results are at most `medium`.
- **Anything else** becomes an `UnresolvedFinding` and the navigation finding keeps `destination_screen: null`, `confidence: low`.

Conditional navigation: the `condition` field holds the text of enclosing `if`/`else`/`?:` conditions up to the nearest function boundary (else branches as `!(cond)`).

### Interactions
Named callback arguments on any constructor-like call: `onTap`, `onPressed`, `onLongPress`, `onDoubleTap`, `onSelected` (chips, popup menus), `onDestinationSelected` (navigation bars), `onDismissed` (`Dismissible` only), `onChanged` (only `Switch`, `SwitchListTile`, `CupertinoSwitch`, `Checkbox`, `CheckboxListTile`, `Radio`, `RadioListTile`, `DropdownButton`, `DropdownButtonFormField`; never text fields, which fire per keystroke and carry typed text, or sliders) and `onSelectionChanged` (`SegmentedButton`). `InkWell`, `GestureDetector`, the Material buttons (`IconButton`, `ElevatedButton`, `TextButton`, `OutlinedButton`, `FilledButton`), switches, checkboxes, chips, navigation bars, `Dismissible`, `PopupMenuButton` and `SegmentedButton` are `high`; other widgets (`ListTile`, `FloatingActionButton`, custom widgets) are `medium`. `onPressed: null` is skipped, and in `cond ? handler : null` the handler is inspected.

Also recorded per interaction: `navigates_forward` (a navigation other than a pop), `returns_result` (`Navigator.pop(context, value)`), `only_navigates` (the body is nothing but navigation calls), `forwards_callback` (the widget passes its own `onTap`-style field on unchanged, as in `InkWell(onTap: onTap)`; the call site reports the interaction), `icon` (the `Icons.*` name, style suffix removed) and `label_hint` (static words of a computed label, for naming only). Navigation methods include `popUntil` and `maybePop`.

Callback kinds: `inline_closure`, `reference` (a method of the same class is inspected; anything else sets `callback_analyzed: false`), `expression`. `contains_navigation` is true when a navigation call sits inside the inspected body. A navigation inside a nested closure is credited to the innermost closure only.

These are potential interaction points, not business events.

### Dynamic components
`ListView.builder`, `ListView.separated`, `GridView.builder`, `PageView.builder` (via `itemBuilder`), and `GridView.count` only when its `children` are generated by `.map(...).toList()`, a collection `for`, or `...x.map(...)`. A literal children list is static and not reported.

Captured: containing screen, builder location, the item class and variable, the fields read from the item (`item_fields`, with `displayed`, `declared_type` and `via` for fields read by a child widget), `itemCount` text, the collection when `itemCount` is `X.length`, the index/item parameter, the first `X[index]` expression, the widget type the builder returns, and the interactions and tracking calls inside the builder.

### Tracking calls
`Pathwise.trackAction('literal_name', properties: {...})` calls already in the source. The event name must be a string literal; otherwise the call is recorded with `event_name: null` and an `event_name` unresolved finding. Property types come from literal values only (`number`, `string`, `boolean`); everything else is `unknown`. The source text of each property value is kept in `property_expressions` (for example `option.symbol`) as a hint only. A call inside an interaction's callback (or in a method the callback references) is linked: `tracking_calls[].interaction_id` and `interactions[].tracking_call_ids`. Event suggestions are built from these findings; see [event-configuration.md](event-configuration.md). No event names are built from runtime values, so a builder produces one reusable template (`select_option_strike`), never `SENSEX_75000`.

## Report format (`analysis-report.json`, `report_version` 1.0)

Top level: `report_version`, `generated_at`, `generator`, `application`, `project` (`source_dir`, `analysis_mode`), `summary`, `files`, `screens`, `routes`, `navigation`, `interactions`, `dynamic_components`, `tracking_calls`, `unresolved`, `warnings`.

- Every finding has `id` and `location` `{file, line, column}` (file relative to the project, forward slashes, 1-based line and column) and, where meaningful, `confidence`.
- IDs are derived from locations (`nav:lib/a.dart:42:9`), so unchanged code keeps its IDs. Several results from one call get `#1`, `#2`.
- Findings are sorted by location. Re-running on unchanged source gives identical output except `generated_at`.
- `navigation[].destination_status`: `resolved`, `unresolved`, `not_applicable` (pop).
- `unresolved[].related_ids` point to the finding that could not be resolved; the finding points back through `unresolved_id`.
- `files[].status`: `parsed`, `parsed_with_errors`, `unreadable`, `failed`.
- `warnings[].code`: `parse_error`, `read_error`, `analysis_error`, `no_source_files`. Syntax errors do not stop analysis; findings from such a file may be incomplete.

Route kinds in the report (`home`, `named_routes_map`, `go_route`, `page_route`) are analyzer-level. Phase 5 maps them to the manifest's `named`, `go_route`, `material_page_route`.

## Known limitations

- **No type resolution.** `Navigator` / `context.go` are matched by name. A project-defined `Navigator` class would be misread. `context.*` calls could belong to an unrelated extension; these are capped at `medium`.
- **Widget composition is not followed.** A navigation inside a helper widget (`_Tile`) is attributed to that class, not to the screen that uses it; `source_screen` is null. Phase 4 can attribute through usage.
- **Calls through methods are not followed.** `onPressed: () => _open(context)` reports `contains_navigation: false` because the navigation is in `_open`, not in the closure. Only a direct method reference (`onPressed: _open`) is followed, and only within the same class.
- **Dynamic routing is not analyzed.** `onGenerateRoute`, route maps held in variables, and routes built from non-constant strings are recorded as unresolved. Constants must be `const` string literals; `final` fields and computed values are not evaluated.
- **Same class name in two files** is reported as ambiguous, not resolved by import analysis.
- **Early-return conditions.** In `if (x) return A(); return B();` the second return carries no condition.
- **Other routers** (auto_route, Beamer, Get) and `Navigator` state variables (`final nav = Navigator.of(context); nav.push(...)`) are not detected.
- **go_router `routes:` held in a variable** are found (every `GoRoute(...)` in the project is visited), but their grouping under a `GoRouter` is not recorded.
- **`ShellRoute` / `StatefulShellRoute`** are transparent: child routes are found, shell builders are not reported as screens.
- Property types in `trackAction` are `unknown` unless the value is a literal; event suggestions fill them from the item class when the call passes a plain field read.
- Item fields: the item class is found only from a field declared as `List<X>` / `Iterable<X>` / `Set<X>` on the widget or its `State`; local variables, providers and `dynamic` lists have no item class. Child widgets are followed one level, and only when declared in the project.
- The analyzer API (`package:analyzer` 14.x) changes between major versions; the dependency is pinned to `^14.5.0`.

## Web apps (React and Next.js)

`cli/analyzers/web` reads React apps with TypeScript 6.0's parser and type
checker and writes the same report as the Dart analyzer (plus `framework`, and
`performs_work` on interactions). Run it with
`node cli/analyzers/web/dist/cli.js <app folder>`; it prints JSON.

| Finding | Detected from |
| --- | --- |
| Framework | `package.json`: `next` gives `nextjs`; `react-router-dom`, `react-router` or `@tanstack/react-router` give `react-router`; else `react` |
| Screens and routes | Next.js `app/**/page.*` (route groups and `@slots` dropped) and `pages/**` (not `_app`, `_document`, `_error`, `api/`); React Router `<Route path element>` (nested paths joined) and route objects (`{ path, element }`, `{ path, Component }`). Page components named `Page` or used twice get a name from their route: `/products/[id]` gives `ProductsDetailPage` |
| Navigation | `<Link href>`, `<Link to>`, `<NavLink>`, `<Navigate>`; `router.push/replace/back` on a `useRouter()` result; `navigate(...)` on a `useNavigate()` result (`navigate(-1)` is a pop); `redirect()` from `next/navigation`. Literal and template paths are matched against the route table (`[id]`, `:id`, catch-alls) |
| Interactions | `onClick`, `onDoubleClick` on any element; `onSubmit` on `<form>`; `onChange` on `<select>` and checkbox or radio inputs; on components also `onSubmit`, `onSelect`, `onValueChange`, `onCheckedChange`, `onPressedChange`, `onChange` on toggle-like names, and any other `on…` handler prop except event plumbing (`onOpenChange`, `onMouse…`, `onKey…`, `onFocus`, …). Text inputs are not interactions. Handlers that only call `e.stopPropagation()` are skipped. A `<Link>` inside a list is an item selection |
| Labels | Static text children; the first branch of a conditional or the text before an interpolation as a hint; `aria-label` or `title`; the text of an enclosing `<label>`; icons from lucide, heroicons, react-icons and similar |
| Lists | `.map(item => <JSX/>)`: the collection, the item type from the type checker (`Product`), and the item's fields with their types, including fields read by a child component it is passed to (one level) |
| Tracking calls | `pathwise.track('name', {...})` and `track(...)` imported from `pathwise-web`. Property types come from the type checker |
| Screens of components | A component rendered by exactly one screen (directly or through other components) belongs to it |

`forwards_callback` is set when a handler is a prop passed on unchanged
(`onClick={onOpen}`) or calls a handler prop (`() => { onQuickAdd(); close(); }`);
the action is reported where the component is used. `performs_work` is set when
the handler calls something other than navigation, a state setter (`setX`) or
event plumbing; it separates "Place order" (saves, then navigates) from a plain
link.
