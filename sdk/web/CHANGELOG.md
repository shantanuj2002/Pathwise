## 0.1.0

First release.

- `pathwise.init`, `pathwise.track`: page views on every route change (Next.js and React Router) and tracked actions, sent to PostHog through posthog-js.
- Consent: opt-in by default, with no cookies or storage before the visitor agrees; `setConsent`, `consentDecision`, `ConsentBanner` and `usePathwiseConsent` from `pathwise-web/react`.
- Identity: `identify` for logged-in users (emails and phone numbers are refused) and `reset` after logout.
- Properties limited to strings, numbers, booleans and null; autocapture and session recording off by default.
- Does nothing on the server, so it is safe to import from shared code.
