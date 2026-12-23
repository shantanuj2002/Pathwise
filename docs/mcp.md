# MCP server

`pathwise mcp` runs a Model Context Protocol server on stdio. AI assistants
(Kiro, Claude Code, Cursor, VS Code) connect to it and get tools that run the
same engine as the CLI: analyze the app, suggest events, name them, record the
user's approval, show the tracking code and verify it is in place.

The server writes only inside `<app>/.pathwise/`, like the CLI. Source changes
(SDK setup, tracking calls) are made by the assistant as normal edits the user
reviews.

## Build

```
cd cli
dart compile exe bin/pathwise.dart -o build/pathwise
```

Use the compiled binary in MCP configs. `dart run` and `dart pub global run`
can print build messages to stdout, which breaks the protocol.

React and Next.js apps are analyzed by the TypeScript analyzer in
`cli/analyzers/web`, which needs Node.js 20 or later. Build it once:

```
cd cli/analyzers/web
npm install && npm run build
```

The server finds `analyzers/web/dist/cli.js` next to the binary, and `node` on
the `PATH` (or in Homebrew and nvm folders). `$PATHWISE_WEB_ANALYZER` and
`$PATHWISE_NODE` point to other locations.

## Connect

Kiro, workspace `.kiro/settings/mcp.json` in the app folder (Flutter, React or
Next.js):

```json
{
  "mcpServers": {
    "pathwise": {
      "command": "<repo>/cli/build/pathwise",
      "args": ["mcp", "--project-path", "<absolute path of the app>"],
      "autoApprove": ["setup_project", "list_events", "list_open_items", "get_event",
                      "rename_event", "set_event_property", "remove_event_property",
                      "describe_event", "get_sdk_setup", "check_integration",
                      "get_tracking_plan"]
    }
  }
}
```

Keep `approve_event`, `approve_events`, `reject_event` and `reject_events` out of `autoApprove`,
so Kiro asks the user before a decision is recorded. With `approve_events` the
user confirms the whole agreed list once.

Claude Code, from the app folder:

```
claude mcp add pathwise -- <repo>/cli/build/pathwise mcp --project-path "$PWD"
```

Options: `--project-path` is the default app when a call has no `project_path`
(otherwise the server's working directory). Flutter apps get the SDK from
pub.dev ([`pathwise`](https://pub.dev/packages/pathwise)); `get_sdk_setup`
suggests `pathwise: ^0.1.0`. React and Next.js apps get `pathwise-web` from npm
(`npm install pathwise-web@^0.1.0`, not published yet).

For developing Pathwise itself: `--sdk-path` (or `$PATHWISE_SDK_PATH`)
suggests a local copy of the Flutter SDK, and `--web-sdk-path` (or
`$PATHWISE_WEB_SDK_PATH`) a local `pathwise-web`: either the `sdk/web` folder,
which `get_sdk_setup` then tells the assistant to build and `npm pack`, or a
packed `.tgz`. A folder is never installed directly, because a linked folder
loads a second copy of React.

## Tools

| Tool | Writes | Purpose |
| --- | --- | --- |
| `setup_project` | `.pathwise/` | Initialize and analyze; list the suggested events |
| `list_events` | no | Events and statuses, optionally filtered |
| `list_open_items` | `.pathwise/` docs | What needs a decision (`UNRESOLVED.md`) |
| `get_event` | no | Details, source around the trigger, tracking code once approved |
| `rename_event` | `event-config.json` | Meaningful snake_case name |
| `set_event_property` | `event-config.json` | Parameter type, binding, required, constraints |
| `remove_event_property` | `event-config.json` | Remove a parameter |
| `describe_event` | `event-config.json` | One plain-language line, "When someone ..."; does not change approval |
| `approve_event` | `event-config.json` | Record the user's approval of one event; requires `user_confirmed: true` |
| `approve_events` | `event-config.json` | Approve the whole agreed list in one call; all or nothing; already approved ones are skipped |
| `reject_event` | `event-config.json` | Record the user's rejection; requires `user_confirmed: true` |
| `reject_events` | `event-config.json` | Leave out the suggestions the agreed plan does not use, in one call; unknown names change nothing |
| `get_sdk_setup` | no | Flutter: `pathwise` dependency, `initialize`, observer, key file, consent. React and Next.js: `pathwise-web` dependency, `pathwise.init`, `.env.local` key, `.gitignore`, consent banner. Gives exact edits; never asks for the key in chat |
| `check_integration` | `.pathwise/*.md` | Per approved event: is the call in the code and does it match. Refreshes the generated files |
| `get_tracking_plan` | `.pathwise/*.md` | Plain-language plan by screen; refreshes `.pathwise/TRACKING_PLAN.md` |

The server instructions include the rules for a good tracking plan (outcomes
first, one event per choice list, on/off results, consistent parameter names,
no personal data, nothing typed into forms, record an action where it
succeeds). The same rules are in `AGENT_GUIDE.md`, so assistants that use the
CLI get them too. `AGENT_GUIDE.md` explains how to insert the calls for the
app's framework: `Pathwise.trackAction` in Flutter callbacks, or
`pathwise.track` in React handlers (`onClick={() => { pathwise.track(...); doIt(); }}`).

Prompt: `add_analytics` runs the whole workflow for a non-technical user: plain
language, a short plan to confirm, then approval, SDK setup, code and a check.
In Kiro it appears in the `#` menu.

All tool inputs are validated against their schema; the engine then validates
names, bindings and types as it does for the CLI. Errors come back as tool
errors with a message the assistant can act on.

## Approval is the user's

`approve_event` requires `user_confirmed: true`, and its description tells the
model to set it only after the user said yes. This is guidance, not a lock: a
model can still set the flag. The lock is the client: leave `approve_event` and
`reject_event` out of auto-approval so the user confirms each call.

## Protocol

Newline-delimited JSON-RPC 2.0 on stdio. Legacy revisions 2024-11-05 to
2025-11-25 (`initialize` handshake, used by current clients) and revision
2026-07-28 (per-request `_meta`, `server/discover`). Tools and prompts only;
no resources, sampling or HTTP transport. Diagnostics go to stderr.
`cli/lib/src/mcp/` holds the server; tests are in `cli/test/mcp/`, including a
subprocess test that checks stdout carries protocol messages only.

## Without MCP

Assistants that cannot use MCP servers can work through files and shell
commands. `pathwise setup` writes `.pathwise/AGENT_GUIDE.md` (rules, allowed
commands, how to add tracking code), `UNRESOLVED.md` (the work list),
`EVENTS.md` and `TRACKING_PLAN.md`. Tell the assistant to follow
`AGENT_GUIDE.md`; for example a line in `CLAUDE.md`, or a Kiro steering file
with `#[[file:.pathwise/AGENT_GUIDE.md]]`. The commands validate every input,
as the MCP tools do.

## Limits

- Approval is guarded by the client's permission prompt and by
  `user_confirmed`, not by a technical lock. Keep the approve and reject tools
  out of auto-approval, and review what the assistant did in `TRACKING_PLAN.md`.
- The assistant sees whatever the IDE gives it, usually the whole project. The
  server adds no other service; it reads and writes only the app folder.
