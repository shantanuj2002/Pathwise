# Storage Design

## Interface (SDK)

```dart
abstract class JourneyEventStorage {
  Future<void> saveEvent(JourneyEvent event);
  Future<List<JourneyEvent>> getEvents();
  Future<void> clearEvents();
}
```

Contract for every implementation:

- `saveEvent` never throws for transient I/O problems it can report otherwise. It may throw; the SDK catches, keeps the event queued, and retries on the next flush.
- `saveEvent` is idempotent with respect to `event_id` where the backend can guarantee it. Local JSONL does not deduplicate on write; readers deduplicate.
- `getEvents` returns events in write order. Malformed lines are skipped, not fatal.
- `clearEvents` removes only Journey Intelligence's own event data.

`LocalJsonStorage implements JourneyEventStorage` is the only implementation in the MVP. `RemoteEventStorage` is explicitly not implemented.

## Event pipeline (SDK)

```
trackAction / observer / lifecycle
        │  build JourneyEvent (session, sequence, timestamp, manifest_version)
        ▼
 in-memory queue (bounded, default 1000)
        │  flush when: batch size reached (default 20), timer fires (default 5 s),
        │  app goes to background, or JourneySDK.flush() is called
        ▼
 JourneyEventStorage.saveEvent (one at a time, serialized)
```

- Emitting an event is synchronous and only appends to the queue. UI code never awaits disk.
- Flushes are serialized so file writes never interleave.
- `dart:io` file operations are asynchronous and run off the UI isolate's event loop; the events are small, so no extra isolate is used.
- On write failure: the batch stays queued, the next flush retries, and a counter of failures is kept. When the queue exceeds its cap the oldest events are dropped and a counter records how many. Reconstruction detects drops through `sequence` gaps.
- Errors are reported through an optional `onError` callback in `JourneyConfig`. They are never thrown into app code.
- On lifecycle `paused`/`detached` the SDK flushes immediately. This is best effort; the OS may kill the app before the write finishes.

## LocalJsonStorage

- Constructor takes a directory: `LocalJsonStorage(directory: ...)`. The default directory is `<application documents>/journey/events`. For desktop development a project path such as `<project>/.journey/data/events` can be passed.
- File name: `events_YYYY-MM-DD.jsonl`, with the date taken from the event's UTC `timestamp`.
- Write: serialize to one line, append with `FileMode.append`, flush. The file is opened per flush batch, not per event.
- Read: read all `events_*.jsonl` files in name order; for each line, JSON-decode and skip lines that fail to parse (a crash can leave a partial last line).
- Rotation: by day only. No size-based rotation or retention in the MVP.
- Single writer assumption: one app process writes to a directory at a time.

## Project files (CLI side)

| Path | Written by | Source of truth? | Rebuildable? |
| --- | --- | --- | --- |
| `.journey/config.json` | `init`, developer | yes | n/a |
| `.journey/event-config.json` | `events` commands, developer | yes (event decisions, properties, bindings) | no, except the `detected` snapshots |
| `.journey/manifest.json` | `approve` | yes (approved structure) | no, versioned history |
| `.journey/manifest.pending.json` | `analyze`, `sync` | no | yes, from source |
| `.journey/analysis-report.json` | `analyze`, `sync` | no | yes, from source |
| `.journey/data/events/*.jsonl` | SDK (or `import`) | **yes** (raw events) | no |
| `.journey/data/sessions/` | `journeys` | no | yes, from events |
| `.journey/data/journeys/` | `journeys` | no | yes, from events |
| `.journey/reports/` | `report` | no | yes |

All CLI writes of JSON documents are atomic: write to a temp file in the same directory, then rename.

`.journey/.gitignore` created by `init` excludes `data/` and `reports/`. `config.json`, `manifest.json` and `manifest.pending.json` are meant to be committed.

## Manifest loading (SDK)

```dart
abstract class ManifestLoader {
  Future<Manifest?> load();
}
```

Implementations: `AssetManifestLoader` (default on devices; reads a bundled asset) and `FileManifestLoader` (desktop and tests). If loading fails, the SDK logs, sets `manifest_version` to null on events, and continues tracking. Raw route names are recorded as `name` so events stay usable.

The SDK only reads fields it needs (`manifest_version`, `application.id`, `screens`, `routes`). Unknown fields are ignored.

## Derived data

`journey journeys` reads events through `EventReader` (CLI) and writes:

- `data/sessions/sessions.json`: one summary per session (id, start, end, event count, manifest versions seen, gap count).
- `data/journeys/journeys.json`: one journey per session as an ordered list of steps (screen id or action name), plus aggregated paths with counts.

Both files are overwritten atomically on each run and include `generated_at` and the count of input events. Deleting them loses nothing.

## Moving to a remote backend

1. Implement `RemoteEventStorage` against the future ingestion API; serialize with the existing `JourneyEvent.toJson`.
2. Pass it to `JourneySDK.initialize`.
3. Upload historical events with `LocalJsonStorage.getEvents()`. Deduplication on the server uses `event_id`.
4. Upload approved manifests by `manifest_version`.

No change to tracking, session or navigation code.
