# pathwise-web

Product analytics for React and Next.js apps. Records page views and the
actions in your tracking plan, asks for consent, and sends events to
[PostHog](https://posthog.com) through `posthog-js`.

Pathwise is built to be set up by your AI assistant: the
[Pathwise MCP server](https://github.com/shantanuj2002/Pathwise/blob/main/docs/mcp.md)
reads your app, proposes a tracking plan, and adds the calls after you approve
it. You can also use the package on its own, as below.

## Install

```
npm install pathwise-web
```

Put your PostHog **project API key** (`phc_...`) in `.env.local`, which must
not be committed:

```
# Next.js
NEXT_PUBLIC_POSTHOG_KEY=phc_...
NEXT_PUBLIC_POSTHOG_HOST=https://us.i.posthog.com

# Vite
VITE_POSTHOG_KEY=phc_...
VITE_POSTHOG_HOST=https://us.i.posthog.com
```

EU projects use `https://eu.i.posthog.com`.

## Start it once

**Next.js** (App Router or Pages Router): create `instrumentation-client.ts`
next to `app/` or `pages/`:

```ts
import pathwise from 'pathwise-web';

pathwise.init({
  apiKey: process.env.NEXT_PUBLIC_POSTHOG_KEY,
  host: process.env.NEXT_PUBLIC_POSTHOG_HOST,
  debug: process.env.NODE_ENV !== 'production',
});
```

**Vite**: in `src/main.tsx`, before rendering:

```ts
import pathwise from 'pathwise-web';

pathwise.init({
  apiKey: import.meta.env.VITE_POSTHOG_KEY,
  host: import.meta.env.VITE_POSTHOG_HOST,
  debug: import.meta.env.DEV,
});
```

Page views are then recorded on every route change, with Next.js and React
Router alike.

## Consent

Opt-in by default: nothing is recorded, and nothing is stored in cookies or
local storage, until the visitor agrees. Add the banner once, in your root
layout (Next.js) or `App` (Vite):

```tsx
import { ConsentBanner } from 'pathwise-web/react';

<ConsentBanner />
```

It shows only while no decision was made. Pass `message`, `allowLabel`,
`declineLabel` or `className` to change it, or build your own with
`usePathwiseConsent()` or `pathwise.setConsent(true | false)`.
Use `consent: 'opt-out'` in `init` only where tracking without prior
permission is allowed, and offer a switch that calls `setConsent(false)`.

## Track actions

```ts
import pathwise from 'pathwise-web';

pathwise.track('add_to_cart', {
  product_id: product.id,
  price: product.price,
  quantity,
});
```

- Event names are snake_case literals. Never build them from runtime values.
- Property values: strings, numbers, booleans or null. Other values are dropped (with a console message in debug mode).
- Record an action where it succeeds: after the check that may stop it.
- With `debug: true`, every event is printed: `[pathwise] action add_to_cart {"product_id":"p1"}`.

## Logged-in users

```ts
pathwise.identify(user.id); // after login: an internal id, never an email or name
pathwise.reset();           // after logout
```

Emails, phone numbers and values with spaces are refused.

## Defaults

| Setting | Default | Why |
| --- | --- | --- |
| `consent` | `'opt-in'` | Nothing is recorded or stored before the visitor agrees |
| `autocapture` | `false` | Only the actions in your plan are sent; autocapture can pick up text on the page |
| Session recording | off | Not needed for product analytics |
| Page views | on every route change | Works with client-side routing |

## License

MIT
