# Pathwise

[![pub package](https://img.shields.io/pub/v/pathwise.svg)](https://pub.dev/packages/pathwise)

Product analytics for Flutter, React and Next.js apps, set up by the AI assistant you already use.

A founder says "add analytics to my app" in Kiro, Claude Code or Cursor. The
assistant analyzes the app, proposes a short tracking plan in plain language,
and adds the tracking code once the founder approves. Events go to
[PostHog](https://posthog.com), and the tool keeps checking that the code still
matches the plan.

**Who it is for:** solo developers, indie hackers and startup founders who
build an MVP with AI coding tools and want product analytics without setting up
analytics infrastructure.

## How it works

1. The **Pathwise MCP server** (`pathwise mcp`) runs on the founder's computer.
   Their AI assistant connects to it.
2. The server **analyzes the app's code**: screens or pages, buttons, taps,
   lists. It suggests events.
3. The assistant names the events, writes a plain-language plan, and asks the
   founder. **Only the founder approves.**
4. The assistant adds the tracking calls as normal code edits the founder can
   review, and sets up the SDK. Pathwise itself writes only inside the app's
   `.pathwise/` folder.
5. The **SDK** (`pathwise` for Flutter, `pathwise-web` for React and Next.js)
   asks visitors for consent and sends the events to the founder's own free
   PostHog account. No personal data is sent.

## Folders

| Folder | What it is |
| --- | --- |
| `cli/` | The `pathwise` program: code analyzer, CLI commands and the MCP server (`pathwise mcp`). Written in Dart |
| `cli/analyzers/web/` | The analyzer for React and Next.js code. Written in TypeScript, run with Node.js by the `pathwise` program |
| `sdk/flutter/` | The Flutter SDK, published as [`pathwise`](https://pub.dev/packages/pathwise): screen views, actions, consent, identity, sending to PostHog |
| `sdk/flutter/example/` | A small Flutter shop that uses the SDK and has an approved tracking plan (24 events) |
| `sdk/web/` | The web SDK, `pathwise-web` (npm, **not published yet**): consent banner, tracked actions and page views, sending to PostHog |
| `sdk/web/examples/next-shop/` | A Next.js (App Router) shop **without** Pathwise, for testing the setup from scratch |
| `sdk/web/examples/vite-shop/` | The same shop with Vite and React Router |
| `shared/` | JSON schemas for events and manifests |
| `docs/` | Design and reference documents |

## Status

### Done

**Flutter (complete)**
- Analyzer: screens, navigation, taps, long press, double tap, toggles, chips,
  swipes, lists and grids with their item fields, existing tracking calls.
- MCP server with 15 tools and the `add_analytics` prompt. Works in Kiro.
- Flutter SDK with PostHog, opt-in consent, anonymous id, `identify` and
  `reset`. Published on pub.dev as `pathwise` 0.1.0 (pana score 160/160).
- Full loop tested: plan, approval, code, events arriving in PostHog (US region).

**Web (React and Next.js), steps 1 to 4 of 6**
- Step 1: the two sample shops (Next.js, Vite).
- Step 2: the `pathwise-web` SDK (wraps `posthog-js`, consent banner for React).
- Step 3: the TypeScript web analyzer (pages, routes, clicks, lists, tracking calls).
- Step 4: the web analyzer connected to the CLI and MCP server: project
  detection, `pathwise.track(...)` code generation, web SDK setup checks
  (`get_sdk_setup`, `check_integration`), web instructions for the assistant.
  Tested by hand on copies of both shops, including a `next build`.

**Other**
- MIT license. Code on GitHub: <https://github.com/shantanuj2002/Pathwise>.

### Still to do, in order

1. **Web step 5: full loop in Kiro.** Run **Add analytics to my app** on
   `next-shop` and `vite-shop` until events arrive in PostHog. Then try it on
   a real open-source Next.js app and a real Vite app, and fix what breaks.
   Known noise to clean up: Keep/Cancel buttons that only close a dialog
   (`cart_keep_click`, `cart_cancel_click`), a double click on an unlabeled
   `div` (`product_div_double_click`), and a button that only opens a menu
   (`home_more_click`).
2. **Web step 6: server-side tracking in Next.js** (server actions and API
   routes, for events such as "order placed" that only the server knows about).
3. **Publish `pathwise-web` to npm.** The name is free. After that, apps get it
   with `npm install pathwise-web`, and `PATHWISE_WEB_SDK_PATH` is only needed
   for developing Pathwise.
4. **Release builds.** GitHub Actions that build the `pathwise` program for
   macOS (arm64, x64), Linux (x64, arm64) and Windows (x64), with the web
   analyzer bundled.
5. **npm installer `pathwise-mcp`**, so a founder can add the server with one
   line (`npx pathwise-mcp`). Platform packages
   `pathwise-mcp-{darwin-arm64,darwin-x64,linux-x64,linux-arm64,win32-x64}`.
   All names are free. Needs an npm account with two-factor authentication.
6. **Kiro Power and Claude Code plugin**, so the server installs from the
   assistant's own catalog.
7. **Automatic checking:** a `pathwise check` command and IDE hooks, so a code
   change that breaks a tracking call is reported.
8. **Large apps** (tested on a 1,800-file Flutter trading app): plan from the
   main outcomes first, limit analysis to one feature at a time, use Bloc event
   names and custom text widgets as naming hints, recognize screens built on a
   shared base class.
9. **One event for a list of choices** (sort options, plan tiers) with the
   choice as a parameter, suggested by the analyzer instead of only by the
   planning rules.

The MVP is complete when a non-technical founder can install Pathwise from npm
or the assistant's catalog, run **Add analytics to my app** on a Flutter, React
or Next.js app, and see events in PostHog, without help.

`docs/roadmap.md` is the original design plan. This section is the current status.

## Set up on a new computer

Works on macOS, Linux and Windows. The commands below are for macOS and Linux
(Terminal). Windows differences are listed after them.

### 1. Install the tools

| Tool | Version | Needed for | Check with |
| --- | --- | --- | --- |
| Git | any | getting the code | `git --version` |
| Flutter | 3.24 or later (includes Dart 3.5+) | the `pathwise` program, the Flutter SDK and example | `flutter --version` |
| Node.js | 20 or later (includes npm) | the web analyzer, the web SDK and the shops | `node --version` |
| Kiro (or Claude Code, Cursor) | current | trying the MCP server | |

Install Flutter from <https://docs.flutter.dev/get-started/install> and
Node.js from <https://nodejs.org> (LTS). On a Mac, `brew install node` also
works. Developed with Flutter 3.41, Dart 3.11 and Node.js 26.

### 2. Get the code

```
git clone https://github.com/shantanuj2002/Pathwise.git
cd Pathwise
```

To commit as the same GitHub account, set the identity for this repository:

```
git config user.name "shantanuj2002"
git config user.email "104200799+shantanuj2002@users.noreply.github.com"
```

### 3. Build everything

Run these from the repository folder:

```
# The pathwise program (CLI and MCP server)
cd cli
dart pub get
mkdir -p build && dart compile exe bin/pathwise.dart -o build/pathwise
cd ..

# The web analyzer (needed for React and Next.js apps)
cd cli/analyzers/web && npm install && npm run build && cd ../../..

# The web SDK (needed until pathwise-web is on npm)
cd sdk/web && npm install && npm run build && cd ../..

# The Flutter SDK and example
cd sdk/flutter && flutter pub get && cd example && flutter pub get && cd ../../..

# The sample shops
cd sdk/web/examples/next-shop && npm install && cd ../vite-shop && npm install && cd ../../../..
```

Check the program works:

```
cli/build/pathwise --help
```

Optional, to type `pathwise` anywhere instead of the full path:

```
cd cli && dart pub global activate --source path .
```

and add `~/.pub-cache/bin` to your `PATH`. MCP configs should still use the
compiled `cli/build/pathwise`: `dart run` and `dart pub global run` print build
messages that break the MCP connection.

### 4. Recreate the files that are not in git

These hold secrets or absolute paths, so they are gitignored and must be made
again on every computer. **Never commit them and never paste the PostHog key
into a chat.**

| File | What to put in it |
| --- | --- |
| `sdk/flutter/example/analytics.env.json` | Copy `analytics.env.example.json` next to it and paste your PostHog project key (`phc_...`, from PostHog, Settings, Project) |
| `sdk/flutter/example/.kiro/settings/mcp.json` | Copy `mcp.example.json` next to it and replace `<path to Pathwise>` with the absolute path of the repository |
| `sdk/web/examples/next-shop/.kiro/settings/mcp.json` | The same, from the `mcp.example.json` next to it |
| `sdk/web/examples/vite-shop/.kiro/settings/mcp.json` | The same |
| `.env.local` in a shop | Created during the Kiro test; the assistant asks you to paste the key there (`NEXT_PUBLIC_POSTHOG_KEY=` for Next.js, `VITE_POSTHOG_KEY=` for Vite) |

The PostHog account is in the US region, so the host is
`https://us.i.posthog.com`.

On Windows, write paths in `mcp.json` with forward slashes or doubled
backslashes (`C:/Users/me/Pathwise` or `C:\\Users\\me\\Pathwise`), and point
`command` to `cli/build/pathwise.exe`.

### Windows differences

- Build the program as `pathwise.exe` (PowerShell):

  ```
  cd cli
  dart pub get
  mkdir build -Force
  dart compile exe bin/pathwise.dart -o build/pathwise.exe
  ```

- Copy files with `Copy-Item` instead of `cp`. Chain commands with `;` in
  PowerShell instead of `&&` if your PowerShell version is older than 7.
- Global commands from `dart pub global activate` go in
  `%LOCALAPPDATA%\Pub\Cache\bin`; add it to `PATH`.

### Running the Flutter example on Linux or Windows

The example has Android, iOS and macOS targets. On Linux or Windows, use an
Android emulator (`flutter run -d emulator-5554 ...`), or add a desktop
target once with `flutter create --platforms=linux .` (or `windows`) inside
`sdk/flutter/example`.

### If something cannot be found

- **"Node.js was not found"**: IDEs started from the Dock or Start menu may
  not see your `PATH`. Add `"env": { "PATHWISE_NODE": "<full path to node>" }`
  to the server in `mcp.json` (`which node` on macOS and Linux,
  `where node` on Windows).
- **"The web analyzer is not built"**: run the web analyzer build from step 3,
  or set `PATHWISE_WEB_ANALYZER` to `cli/analyzers/web/dist/cli.js`.
- **The MCP server does not connect in Kiro**: rebuild `cli/build/pathwise`,
  then click Retry on the `pathwise` server in Kiro's MCP panel. Kiro's MCP log
  shows the reason (on macOS:
  `~/Library/Application Support/Kiro/logs/<date>/window<N>/exthost/kiro.kiroAgent/Kiro - MCP Logs.log`).
- **`pathwise` runs old code** after changes: rebuild `cli/build/pathwise`.
  For the global command, delete the files in
  `cli/.dart_tool/pub/bin/pathwise_cli/` and run it again.

## How to check it works

### Automated tests

| Command (from the repository folder) | What it tests | Expected |
| --- | --- | --- |
| `cd cli && dart analyze && dart test` | analyzer, events, MCP server, web integration | No issues; 370 tests pass |
| `cd cli/analyzers/web && npm test` | the web analyzer | 19 tests pass |
| `cd sdk/web && npm test` | the web SDK | 22 tests pass |
| `cd sdk/flutter && flutter test` | the Flutter SDK | 48 tests pass |
| `cd sdk/flutter/example && flutter test` | the example app's widget tests | All pass |

The web tests in `cli` that analyze `next-shop` are skipped when Node.js or the
built web analyzer is missing. Build it first (step 3) so they run.

If `flutter test` seems to hang, run it in the background and stop it when the
result appears:

```
(flutter test > /tmp/flutter-test.log 2>&1 &); for i in $(seq 1 50); do sleep 3; grep -qE "All tests|Some tests" /tmp/flutter-test.log && break; done; tail -3 /tmp/flutter-test.log; pkill -f flutter_tester
```

### Quick check without an assistant

```
cli/build/pathwise setup --project-path sdk/web/examples/next-shop
cli/build/pathwise events --project-path sdk/web/examples/next-shop
```

It should report about 25 suggested events, including `quick_add_product`,
`cart_place_order_click`, `remove_cart_item` and `select_size`. To start the
shop from scratch again afterwards, delete its `.pathwise` folder.

### Full check in Kiro (Flutter)

1. Make `sdk/flutter/example/.kiro/settings/mcp.json` and
   `analytics.env.json` (step 4).
2. Open `sdk/flutter/example` in Kiro. In the MCP panel the `pathwise` server
   should be connected.
3. Run the app: `flutter run -d macos --dart-define-from-file=analytics.env.json`.
   Accept the consent prompt and tap around. The console prints lines like
   `[pathwise] #4 action add_to_cart {...}`, and events appear in PostHog,
   Activity, within a minute.

### Full check in Kiro (Next.js or Vite)

1. Make the shop's `.kiro/settings/mcp.json` (step 4). It sets
   `PATHWISE_WEB_SDK_PATH` so the assistant installs the local `pathwise-web`.
2. Open `sdk/web/examples/next-shop` (or `vite-shop`) as the Kiro workspace.
3. In chat, choose the MCP prompt **Add analytics to my app** (`#` menu).
4. Confirm the plan it shows. It then installs the SDK, starts it, adds the
   consent banner and the tracking calls, as edits you can review.
5. When asked, paste your PostHog key into `.env.local` in the shop folder.
6. Run `npm run dev`, open the address it prints, accept the banner and click
   around. The browser console prints `[pathwise] action <name> {...}`, and
   events appear in PostHog within a minute.
7. `check_integration` (the assistant runs it) should say every approved event
   is in the code and the SDK setup is complete.

The shops are committed **without** Pathwise. After a test, undo the changes
with `git checkout -- sdk/web/examples/next-shop` and delete its `.pathwise`
folder, `.env.local` and `instrumentation-client.ts`, so the next test starts
clean. Check with `git status` first so you do not lose other work.

## Documentation

- [docs/mcp.md](docs/mcp.md): MCP server, tools, setup for Kiro and Claude Code, environment variables
- [sdk/flutter/README.md](sdk/flutter/README.md): Flutter SDK setup, PostHog, consent, identity
- [sdk/web/README.md](sdk/web/README.md): web SDK setup for Next.js and Vite
- [docs/event-configuration.md](docs/event-configuration.md): how events are suggested, named and approved
- [docs/analyzer.md](docs/analyzer.md): what the analyzers detect, and their limits
- [docs/event-spec.md](docs/event-spec.md): event format
- [docs/architecture.md](docs/architecture.md), [docs/roadmap.md](docs/roadmap.md)

## Rules the project keeps

- Pathwise writes only inside the app's `.pathwise/` folder. Source edits are
  made by the assistant, as diffs the user reviews.
- Approving events is the user's decision. Keep `approve_event`,
  `approve_events`, `reject_event` and `reject_events` out of `autoApprove` in
  MCP configs.
- No personal data: no names, emails, phone numbers, addresses or typed text.
  Consent is opt-in by default.
- The PostHog key never goes into source code, git or chat.

## License

MIT. See [LICENSE](LICENSE).
