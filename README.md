# Journey Intelligence

Product analytics for Flutter apps, set up by the AI assistant you already use.

A founder says "add analytics to my app" in Kiro, Claude Code or Cursor. The
assistant analyzes the app, proposes a short tracking plan in plain language,
and adds the tracking code once the founder approves. Events go to
[PostHog](https://posthog.com), and the tool keeps checking that the code still
matches the plan.

## Parts

| Folder | What it is |
| --- | --- |
| `cli/` | The `journey` program: code analyzer, CLI commands and the MCP server (`journey mcp`) |
| `sdk/flutter/` | The Flutter SDK: screen views, actions, consent, identity, sending to PostHog |
| `sdk/flutter/example/` | A small shop app that uses the SDK and has a tracking plan |
| `shared/` | JSON schemas for events and manifests, shared by the CLI and the SDK |
| `docs/` | Design and reference documents |

## Try it on the example app

Requirements: Flutter 3.24 or later (it includes Dart).

```
cd cli
dart pub get
dart compile exe bin/journey.dart -o build/journey     # the MCP server

cd ../sdk/flutter/example
cp analytics.env.example.json analytics.env.json        # then paste your PostHog key (phc_...)
flutter run -d macos --dart-define-from-file=analytics.env.json
```

Open `sdk/flutter/example` in Kiro: `.kiro/settings/mcp.json` connects the MCP
server (edit its paths for your machine). In chat, choose the MCP prompt
**Add analytics to my app**.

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
```
