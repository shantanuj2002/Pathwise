# Runtime Event Specification (schema 1.0)

Events are produced by the SDK and stored as JSONL: one JSON object per line, UTF-8, `\n` separated. Machine-readable schema: `shared/event-schema/event.schema.json`.

Event serialization lives in `sdk/flutter/lib/src/events/` and does not depend on any storage implementation.

## Fields

| Field | Required | Type | Notes |
| --- | --- | --- | --- |
| `schema_version` | yes | string | `"1.0"` |
| `event_id` | yes | UUID v4 | Unique. Used for deduplication |
| `type` | yes | enum | `session_start`, `session_end`, `screen_view`, `action`, `lifecycle` |
| `name` | yes | string | See below |
| `session_id` | yes | UUID v4 | Random per session. Not derived from user or device identity |
| `sequence` | yes | int ≥ 1 | Starts at 1 per session, +1 per event. Ordering authority within a session |
| `timestamp` | yes | string | UTC ISO 8601 ending in `Z`, millisecond precision or better |
| `application_id` | yes | string | Matches `application.id` in the manifest |
| `manifest_version` | yes | int or null | Version of the loaded approved manifest. Null when none loaded |
| `screen_id` | no | string or null | Manifest screen current at emit time. Null when unmapped |
| `route_name` | no | string or null | Raw `RouteSettings.name` |
| `navigation` | no | object | On `screen_view`: `action` (`push`, `pop`, `replace`, `remove`), `previous_screen_id`, `previous_route_name` |
| `properties` | no | object | Flat map; values are string, number, boolean or null |
| `sdk_version` | no | string | |

## Event types and names

| `type` | `name` | Emitted when |
| --- | --- | --- |
| `session_start` | `session_start` | SDK initializes, or app resumes after the session timeout |
| `session_end` | `session_end` | App is backgrounded longer than the timeout (emitted on the next resume, timestamped at the time of backgrounding), or `JourneySDK.endSession()` |
| `screen_view` | manifest screen id; else the raw route name; else, without a manifest, an id derived from the widget class a `MaterialPageRoute`/`CupertinoPageRoute` builds (`ProductDetailScreen` gives `product_detail`, the CLI's screen id rule); else `unknown_screen` | The visible page changes: `NavigatorObserver` sees `didPush`, `didPop`, `didReplace` or `didRemove` of a page route. On `pop` and `remove` the event names the screen returned to |
| `action` | event name | `JourneySDK.trackAction(name, properties: ...)` |
| `lifecycle` | `foreground`, `background` | `AppLifecycleState` changes |

## What is and is not captured

- Automatic: route changes seen by the `NavigatorObserver` on the Navigator it is attached to. Nested Navigators need their own observer instance. Dialogs and bottom sheets are `PopupRoute`s; they are not reported as screens unless the app gives them a route name that is mapped in the manifest.
- `screen_id` is set only when the manifest maps the screen. Without a manifest it is null and the screen is known from the preceding `screen_view` in `sequence` order. Debug builds print every event to the console (`sdk/flutter/README.md`).
- Not automatic: taps, scrolls, text input, and business values. Use `trackAction`. The observer cannot see which widget was tapped or what data it displayed.
- `trackAction` names not present in the manifest are still recorded. `journey validate`/`report` flag them as undeclared.

## Sending to PostHog

The SDK maps events to PostHog (see `sdk/flutter/README.md`): `screen_view` to `$screen`, `action` by name, `lifecycle` to `Application Opened`/`Application Backgrounded`; session events are not sent. Every PostHog event carries `distinct_id` (the anonymous install id, or the id passed to `identify`), `uuid` (the `event_id`, so retries are not counted twice) and `$session_id` (UUID v7). The JSONL format above is unchanged; the install id is not written to it.

## Properties and privacy

`properties` is flat and primitive-only. The SDK drops nested values and logs a debug warning. The SDK collects no device identifiers or free-text input by itself. It creates a random install id, kept on the device and replaced by `JourneySDK.reset()`. A user id is sent only after `JourneySDK.identify`, and emails or phone numbers are refused. Nothing is recorded before consent in the default opt-in mode. What goes into `properties` is the developer's decision.

## Sessions

- One session ID per app run.
- After a background period longer than `sessionTimeout` (default 30 minutes), the next foreground starts a new session.
- `sequence` resets to 1 with each new session.

## Ordering and reconstruction rules

1. Group by `session_id`.
2. Order by `sequence`. Ignore timestamps for order.
3. Events with identical `event_id` are duplicates; keep one.
4. Gaps in `sequence` indicate dropped events (queue overflow or write failure). Reconstruction notes the gap and continues.

## Example

```jsonl
{"schema_version":"1.0","event_id":"3f2b8c1e-5a0d-4e7e-9d11-0c8f6a2b7d44","type":"session_start","name":"session_start","session_id":"b1c7e0a2-9f3d-4a5b-8c6e-2d1f0a9b7c33","sequence":1,"timestamp":"2025-01-15T10:00:00.120Z","application_id":"sample_app","manifest_version":3,"sdk_version":"0.1.0"}
{"schema_version":"1.0","event_id":"7a9d2e44-1b6c-4f08-a3d5-6e0b4c8f1a92","type":"screen_view","name":"home","session_id":"b1c7e0a2-9f3d-4a5b-8c6e-2d1f0a9b7c33","sequence":2,"timestamp":"2025-01-15T10:00:00.310Z","application_id":"sample_app","manifest_version":3,"screen_id":"home","route_name":"/","navigation":{"action":"push","previous_screen_id":null,"previous_route_name":null}}
{"schema_version":"1.0","event_id":"c40e6b17-8d2a-4b9f-b5e3-1a7d9f0c2e68","type":"action","name":"select_option_strike","session_id":"b1c7e0a2-9f3d-4a5b-8c6e-2d1f0a9b7c33","sequence":3,"timestamp":"2025-01-15T10:00:04.870Z","application_id":"sample_app","manifest_version":3,"screen_id":"option_chain","properties":{"underlying":"NIFTY","strike_price":22500,"option_type":"CE"}}
```

## Compatibility

Readers ignore unknown fields and reject a different major `schema_version`. New optional fields are minor bumps.
