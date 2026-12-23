# Pathwise

[![pub package](https://img.shields.io/pub/v/pathwise.svg)](https://pub.dev/packages/pathwise)

Product analytics for Flutter, React and Next.js apps, set up by the AI assistant you already use.

A founder says "add analytics to my app" in Kiro, Claude Code or Cursor. The
assistant analyzes the app, proposes a short tracking plan in plain language,
and adds the tracking code once the founder approves. Events go to
[PostHog](https://posthog.com), and the tool keeps checking that the code still
matches the plan.

## Parts

| Folder | What it is |
| --- | --- |
| `cli/` | The `pathwise` program: code analyzer, CLI commands and the MCP server (`pathwise mcp`) |
| `sdk/flutter/` | The Flutter SDK, published as [`pathwise`](https://pub.dev/packages/pathwise): screen views, actions, consent, identity, sending to PostHog |
| `sdk/flutter/example/` | A small shop app that uses the SDK and has a tracking plan |
| `sdk/web/` | The web SDK, `pathwise-web` (npm, not published yet): consent, tracked actions and page views for React and Next.js |
| `sdk/web/examples/next-shop/` | A Next.js (App Router) shop, without Pathwise, for testing the setup |
| `sdk/web/examples/vite-shop/` | The same shop with Vite and React Router |
| `shared/` | JSON schemas for events and manifests, shared by the CLI and the SDK |
| `docs/` | Design and reference documents |

## Try it on the example app

Requirements: Flutter 3.24 or later (it includes Dart).

```
cd cli
dart pub get
mkdir -p build && dart compile exe bin/pathwise.dart -o build/pathwise   # the MCP server

cd ../sdk/flutter/example
cp analytics.env.example.json analytics.env.json        # then paste your PostHog key (phc_...)
flutter run -d macos --dart-define-from-file=analytics.env.json
```

To use it from Kiro, copy `sdk/flutter/example/.kiro/settings/mcp.example.json`
to `mcp.json` in the same folder and replace `<path to Pathwise>` with the
absolute path of this repository. Open `sdk/flutter/example` in Kiro, and in
chat choose the MCP prompt **Add analytics to my app**.

## Try it on a React or Next.js app

Requirements: also Node.js 20 or later.

```
cd cli/analyzers/web && npm install && npm run build   # the web analyzer
cd ../../../sdk/web && npm install && npm run build    # the web SDK (until it is on npm)
cd examples/next-shop && npm install
```

Copy `sdk/web/examples/next-shop/.kiro/settings/mcp.example.json` to
`mcp.json`, replace `<path to Pathwise>`, open `sdk/web/examples/next-shop` in
Kiro, and choose **Add analytics to my app**. The Vite shop in
`sdk/web/examples/vite-shop` works the same way.

## Documentation

- [docs/mcp.md](docs/mcp.md): MCP server, tools, setup for Kiro and Claude Code
- [sdk/flutter/README.md](sdk/flutter/README.md): SDK setup, PostHog, consent, identity
- [docs/event-configuration.md](docs/event-configuration.md): how events are suggested, named and approved
- [docs/analyzer.md](docs/analyzer.md): what the code analyzer detects, and its limits
- [docs/event-spec.md](docs/event-spec.md): event format
- [docs/architecture.md](docs/architecture.md), [docs/roadmap.md](docs/roadmap.md)

## Tests

```
cd cli && dart test
cd sdk/flutter && flutter test
cd sdk/flutter/example && flutter test
cd sdk/web && npm install && npm test
```
