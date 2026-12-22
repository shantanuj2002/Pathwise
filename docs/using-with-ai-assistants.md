# Using Journey Intelligence with an AI assistant

The CLI does the deterministic work (find interactions, name events, find the parameters a list item shows, flag what it cannot decide). An AI assistant in your IDE can then help settle the open items and add the tracking code. Journey Intelligence calls no AI service, holds no API key and sends nothing anywhere. The assistant works through two things any agent has: **files** it can read and **shell commands** it can run.

## Install (local project)

The tool is not published. From this repository:

```
dart pub global activate --source path <path-to-journey-intelligence>/cli
```

This puts `journey` on your PATH (ensure `~/.pub-cache/bin` is on it). Without installing, run `dart run <path>/cli/bin/journey.dart ...` instead. The Flutter SDK includes Dart.

Suggested code calls `JourneySDK.trackAction` from the runtime SDK in `sdk/flutter` (`journey_sdk`). Add it as a `path:` dependency in your app's `pubspec.yaml` and initialize it in `main()`; see [sdk/flutter/README.md](../sdk/flutter/README.md). The tool never edits `pubspec.yaml`.

## Daily flow

```
cd your_flutter_app
journey setup                 # initialize, analyze, suggest events, write the files below
```

| File | Purpose |
| --- | --- |
| `.journey/EVENTS.md` | Every event: where it comes from, its parameters, the code to add |
| `.journey/UNRESOLVED.md` | What the tool could not decide, with exact commands to settle each item |
| `.journey/AGENT_GUIDE.md` | Instructions for an AI assistant (rules, allowed commands) |
| `.journey/event-config.json` | Your decisions. Commit it. Change it only with `journey events` commands |

Then, either by hand:

```
journey events                       # list
journey events show select_option    # details and code
journey events set-property ...      # fix an item from UNRESOLVED.md
journey events approve select_option # you approve
```

or with your assistant:

> Follow `.journey/AGENT_GUIDE.md`. Work through `.journey/UNRESOLVED.md`.

Typical split of work:

| Who | Does |
| --- | --- |
| `journey` | Finds events, names them, extracts the fields a list item shows, validates every change |
| Assistant | Reads `UNRESOLVED.md`, inspects the code at each location, proposes names and bindings, runs the listed `journey events ...` commands, adds approved tracking calls as normal edits |
| App (debug build) | Prints every event as it fires, for example `[journey] #4 action add_to_cart {product_id: p2} on product_detail` |

From decision to code:

1. The assistant names an event and its parameters (`journey events rename`, `set-property`). Status: `pending_review`.
2. You approve it (`journey events approve <name>`). Status: `integration_required`. `EVENTS.md` now shows the exact call and where it goes.
3. The assistant inserts that `JourneySDK.trackAction(...)` call as the first statement of the callback, as a diff you review. Status: `integrated`. The event keeps its id and decision; no duplicate is created.
4. Run the app and tap through: the console shows each event with its values.

After step 3 every tracked handler shows in the code what it reports. Conflicts and open questions stay in `UNRESOLVED.md` until settled.
| You | Review the assistant's changes, run `journey events approve`, accept or reject code diffs |

## Why this works with any assistant

The contract is a command line and Markdown files, so no assistant-specific code is needed. The assistant must be able to read project files and run shell commands. The tool refuses invalid names, bindings and types, so a wrong answer from the assistant is rejected, not stored. Approval is a separate command that the guide tells the assistant not to run.

## Per-assistant setup

Nothing below is required: telling the assistant "follow `.journey/AGENT_GUIDE.md`" works everywhere. These make it automatic. The tool writes only inside `.journey/`, so you add these yourself.

### Kiro
- **Steering (loads when you ask):** create `.kiro/steering/journey.md` with
  ```
  ---
  inclusion: manual
  ---
  #[[file:.journey/AGENT_GUIDE.md]]
  #[[file:.journey/UNRESOLVED.md]]
  ```
  and type `#journey` in chat to bring both files into context.
- **Permissions:** Kiro asks before running shell commands. Allow `journey events show*`, `journey events` and `journey setup`; keep `journey events approve*` on **ask** so you see every approval. Kiro stores workspace permission rules per user, so they cannot be committed.
- **Edits:** use Supervised mode so each tracking call arrives as a diff you accept or reject.
- A skill (`.kiro/skills/journey-events/SKILL.md`) or an MCP server are possible later, but are not needed.

### Claude Code
- Add a line to `CLAUDE.md` that points at the guide, for example `Analytics events: follow .journey/AGENT_GUIDE.md` (Claude Code can also import files into `CLAUDE.md`; see its documentation for the syntax your version supports).
- Claude Code asks before running commands; configure its permissions so `journey events approve` is never auto-allowed.

### Antigravity
- Point its agent rules (or an `AGENTS.md` it reads) at `.journey/AGENT_GUIDE.md`. I could not confirm from official documentation how Antigravity loads project rules, so check its current docs for the exact file and format.
- As with the others, do not auto-allow `journey events approve`.

## Limits

- An assistant that can run shell commands can run `journey events approve`. The guide forbids it and your permission settings can force a prompt, but neither is a technical lock. Review what the assistant did, and read the status in `EVENTS.md`.
- The assistant sees whatever your IDE gives it, which is usually the whole project. This design does not reduce that. It avoids adding a second external service.
- Names produced without an assistant are mechanical (`select_option`, `profile_save_press`). A domain name such as `select_option_strike` comes from you or the assistant.
