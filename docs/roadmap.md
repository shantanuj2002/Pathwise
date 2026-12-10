# Implementation Roadmap

Each phase ends with tests and updated docs. Later phases are not started before the earlier one is reviewed.

| Phase | Scope | Main deliverables | Exit criteria |
| --- | --- | --- | --- |
| 1. Architecture & docs | Docs, schemas | `docs/*`, `shared/*/*.schema.json`, example files | Schemas parse; examples validate |
| 2. CLI init & config | `journey init`, `journey status` (basic), project detection, `.journey/` layout | `cli/` package, `config.json`, tests on temp projects | Init is idempotent; refuses non-Flutter dirs; never touches files outside `.journey/` |
| 3. Analyzer | AST parsing, analysis model, `analysis-report.json` | Detection of screens, Navigator calls, `MaterialPageRoute`, GoRouter, `onTap`/`onPressed`, `InkWell`, `GestureDetector`, `ListView.builder`, `trackAction` calls | Fixture-based tests per construct; unresolved cases recorded, none invented |
| 4. Graph | Navigation graph from analysis model | `graph/`, `journey graph` | Edges resolved with confidence; cycles and unreachable screens handled |
| 5. Manifest & validation | Manifest generation, schema + reference validation | `manifest/`, `journey analyze/sync/validate/events` | Deterministic output; hash stable across runs |
| 6. Review & approve | Diff and approval | `journey review`, `journey approve` | Version increments; stale pending rejected |
| 7. SDK & navigation | Flutter package, observer, sessions, manifest loader | `sdk/flutter/` | Widget tests for push/pop/replace; sequence and session rules |
| 8. Local storage | Queue, `LocalJsonStorage`, failure handling | `storage/`, `tracking/` | Failure injection tests; no UI-thread blocking in the emit path |
| 9. Journeys | `EventReader`, reconstruction, derived files | `journeys/`, `journey journeys`, optional `journey import` | Same events give identical output; duplicates and gaps handled |
| 10. Report & sample | `journey report`, example app, end-to-end test | `reporting/`, `examples/sample-flutter-app` | Full loop works: analyze → approve → run → journeys → report |

## Phase 1 and 2 status

- Phase 1: architecture, manifest spec, event spec and storage design are written. The JSON Schema files are in `shared/*/` (without a `$schema` property) with example files, and are tested in `cli/test/schema_test.dart`.
- Phase 2: `journey init` and a basic `journey status` in `cli/`.
- Developer-controlled event configuration (between Phases 3 and 4): `journey events` and subcommands, `.journey/event-config.json`. See [event-configuration.md](event-configuration.md).
- Phase 3: `journey analyze`, the analyzer pipeline and `analysis-report.json`. See [analyzer.md](analyzer.md). Tests run against the sample project in `cli/test/fixtures/sample_flutter_app`.

## Open questions

1. **Events from devices.** Mobile apps cannot write into the project folder. Add `journey import <dir>` and `--events-dir`? (Recommended: yes, in Phase 9.)
2. **Event model sharing.** CLI and SDK each have their own small event model, verified against shared example files. Alternative is a third pure-Dart `journey_core` package. (Recommended: keep two models for now.)
3. **`manifest.json` at init.** The brief lists it among init output. This design leaves it absent until the first approval. Confirm.
4. **Analyzer mode.** Phase 3 is syntactic only (decided). Resolved analysis stays a later option.
5. **User identity.** Events carry an anonymous session ID only. A persisted anonymous install ID for cross-session journeys is not included.
