## 0.1.0

First release.

- `Pathwise.initialize`, `Pathwise.trackAction` and `Pathwise.navigatorObserver`: screen views, user actions and app lifecycle events.
- Sends events to PostHog (US, EU or self-hosted) in batches, from an outbox that survives offline periods and app restarts.
- Consent: opt-in by default (`Pathwise.setConsent`), or opt-out.
- Identity: random anonymous id per install; `Pathwise.identify` for logged-in users and `Pathwise.reset` after logout. Emails and phone numbers are refused as user ids.
- Sessions with a 30-minute background timeout; one screen view when several screens close at once.
- Local JSONL copy of every event for debugging (debug builds when PostHog is configured).
