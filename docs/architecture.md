# Journey Intelligence: Architecture

Journey Intelligence is a local-first, developer-controlled tool. It analyzes a Flutter app's source, produces a manifest the developer reviews and approves, and ships an SDK that records runtime events against that manifest. The MVP has no backend. All data is JSON or JSONL on disk.

## Principles

1. The analyzed app is never modified by the tool. The CLI writes only inside `<project>/.journey/`.
2. The manifest (static structure) and events (runtime behavior) are separate artifacts with separate lifecycles.
3. Raw events are the source of truth. Sessions and journeys are derived and can be rebuilt at any time.
4. Storage, manifest loading and journey reconstruction sit behind small interfaces. The MVP provides one local implementation of each.
5. Analysis never guesses. Anything the analyzer cannot resolve is recorded in `unresolved` with a confidence level.
6. AI integrations are optional consumers of the manifest and reports. The core has no dependency on them.

## Components

```
journey-intelligence/
  cli/                      Pure Dart. Commands + analyzer + graph + manifest + reporting.
  sdk/flutter/              Flutter package. Runtime tracking. No dependency on cli/.
  shared/
    manifest-schema/        JSON Schema + examples. Contract between CLI and SDK.
    event-schema/           JSON Schema + examples. Contract between SDK and CLI.
  ai-integrations/kiro/     Optional. Reads manifest/report files only.
  sdk/flutter/example/        Shop sample app; also the SDK example on pub.dev
  docs/
```

`cli/` and `sdk/flutter/` communicate only through files that conform to the two schemas in `shared/`. Neither imports the other. Both have contract tests that load the same example files from `shared/`.

### CLI internals (`cli/lib/src/`)

| Module | Responsibility | Depends on |
| --- | --- | --- |
| `commands/` | Argument parsing, output formatting, exit codes. No analysis logic. | everything below |
| `project/` | Locate the Flutter project, `.journey/` paths, `config.json`. | none |
| `analyzer/` | Discover files, parse Dart to AST, run passes, resolve across files, emit an **analysis result** (findings). See [analyzer.md](analyzer.md). | `project/` |
| `graph/` | Build the navigation graph from the analysis model. Resolve targets, record unresolved. | analysis model |
| `events/` | Derive event suggestions from analysis, hold developer-configured events and bindings, review workflow, tracking-code recommendations. See [event-configuration.md](event-configuration.md). | analysis result |
| `manifest/` | Turn graph + model into a manifest; validate; diff; approve. Today: `screen_id.dart`, the screen id rule shared with event configuration. | graph, schema |
| `journeys/` | Reconstruct sessions and journeys from events. | event reader |
| `reporting/` | Aggregate events and journeys into the text report. | journeys |

Data flows one way: source files → analysis model → graph → manifest. Each stage has its own model types so that, for example, a change to manifest format does not touch the parser.

### SDK internals (`sdk/flutter/lib/src/`)

| Module | Responsibility |
| --- | --- |
| `configuration/` | `JourneyConfig`: flush interval, batch size, queue cap, session timeout. |
| `events/` | `JourneyEvent` model and JSON serialization. Knows nothing about storage. |
| `session/` | Anonymous session ID, sequence counter, timeout rules. |
| `navigation/` | `JourneyNavigatorObserver`, route-to-screen mapping using the manifest. |
| `tracking/` | `JourneySDK` facade, explicit `trackAction`, lifecycle observer, in-memory queue and flush. |
| `storage/` | `JourneyEventStorage` interface, `LocalJsonStorage`, `ManifestLoader` interface and implementations. |

## Interfaces that must stay stable

```dart
// SDK
abstract class JourneyEventStorage {
  Future<void> saveEvent(JourneyEvent event);
  Future<List<JourneyEvent>> getEvents();
  Future<void> clearEvents();
}

abstract class ManifestLoader {
  Future<Manifest?> load();   // null when unavailable; SDK keeps running
}
```

```dart
// CLI
abstract class EventReader {
  Stream<JourneyEvent> read({DateTimeRange? range});
}

abstract class JourneyReconstructor {
  List<Journey> reconstruct(Iterable<JourneyEvent> events, Manifest? manifest);
}
```

A future `RemoteEventStorage` implements `JourneyEventStorage` and is passed to `JourneySDK.initialize(storage: ...)`. Nothing in `tracking/`, `navigation/` or `session/` changes. Batching is handled by the queue in `tracking/`, which calls `saveEvent` per event today. If a remote implementation needs batch calls, add `saveEvents(List<JourneyEvent>)` with a default loop implementation at that time. It is not added now.

## Where files actually live (important constraint)

The layout `.journey/manifest.json` and `.journey/data/events/` describes the **developer's machine**. A running app generally cannot read or write the project directory:

| Run target | Manifest | Events |
| --- | --- | --- |
| Desktop (macOS, Linux, Windows) and `flutter test` | Can read `.journey/manifest.json` directly | Can write to `<project>/.journey/data/events` if configured with that directory |
| iOS/Android device or simulator | Must be bundled as a Flutter asset (developer adds `.journey/manifest.json` to `pubspec.yaml` assets; `journey init` prints this instruction and does not edit `pubspec.yaml`) | Written to the app sandbox (application documents directory). Must be copied to the project to be analyzed |

Consequence: the CLI needs a way to read events from a directory other than `.journey/data/events`. The plan is a `--events-dir` option on `journeys` and `report`, plus a small `journey import <dir>` command that copies JSONL files into `.journey/data/events` with deduplication on `event_id`. `import` is not in the requested command list. See open questions.

## Storage layout (target project)

```
.journey/
  config.json                 project settings (created by init)
  event-config.json           developer's event decisions, properties and bindings (created by `events` commands; commit it)
  manifest.json               last approved manifest (created by first approve)
  manifest.pending.json       latest analysis result awaiting approval
  analysis-report.json        analyzer findings, unresolved items, statistics
  data/
    events/events_YYYY-MM-DD.jsonl   raw events, one file per UTC day
    sessions/                        derived session summaries
    journeys/                        derived journeys
  reports/                    generated text/JSON reports
  .gitignore                  ignores data/ and reports/
```

`init` does not create `manifest.json`. Its absence means nothing has been approved, and the SDK treats it as "no manifest" instead of reading an empty one. This deviates from the layout in the brief, which lists the file under init output.

## CLI command behavior

| Command | Reads | Writes |
| --- | --- | --- |
| `init` | `pubspec.yaml` | `.journey/` skeleton, `config.json` |
| `analyze` | `lib/**/*.dart` | `analysis-report.json` (Phase 3). `manifest.pending.json` is added in Phase 5 |
| `sync` | source, `manifest.json`, `manifest.pending.json` | same as `analyze`, but leaves the pending file untouched when `content_hash` is unchanged; reports what changed |
| `graph` | pending (or approved with `--approved`) | stdout |
| `events` (+ `show`, `review`, `approve`, `reject`, `rename`, `set-property`, `remove-property`) | source analysis, `event-config.json` | `list` and `show` are read-only; the others write `event-config.json` only. See [event-configuration.md](event-configuration.md) |
| `validate` | pending (or approved) | stdout; exit 1 on schema or reference errors |
| `review` | approved + pending | stdout diff |
| `approve` | pending | `manifest.json` (version = previous + 1, `approved_at` set); removes pending. Refuses when validation fails or when the approved version changed since the pending file was generated |
| `journeys` | events, approved manifest | `data/sessions/`, `data/journeys/` |
| `report` | events, derived data | stdout, `reports/report_<timestamp>.txt` |
| `status` | all of the above | stdout |

`analyze` and `sync` differ only in how they treat an existing pending file. There is no incremental or cached analysis in the MVP.

## Static analysis approach

Analysis uses `package:analyzer` to parse each Dart file into an AST, **without type resolution** (`parseString`). This keeps analysis fast, avoids requiring `flutter pub get` in the target project, and avoids analyzer/SDK version conflicts with the target. `Navigator.push` is therefore recognized by name rather than by resolved type. A resolved mode can be added later behind the same analysis model.

Stage details, supported patterns, the report format and known limitations are in [analyzer.md](analyzer.md).

Confidence levels (applied per finding):

- `high`: recognized by a distinctive name and resolved directly from the source (for example `Navigator.push(context, MaterialPageRoute(builder: (_) => HomeScreen()))`).
- `medium`: resolved through a lookup (route table, constant), or recognized by a name that could belong to something else (`context.go`).
- `low`: weak signals only, or not resolved.
- Not resolved: recorded in `unresolved`. No destination is invented.

## Future remote backend

Compatibility is carried by data, not by code:

- Event IDs are UUIDs, so ingestion can deduplicate.
- Timestamps are UTC.
- Every event has `manifest_version` and `application_id`, so a server can store and serve manifests by version.
- Events are self-contained lines. A batch is a list of lines.
- `LocalJsonStorage` can read back its files, so existing events can be exported into a remote store.
- Replacing storage means passing a different `JourneyEventStorage` to `initialize`.

Not built and not designed in detail: auth, retry policy for network upload, multi-device identity, schema negotiation.
