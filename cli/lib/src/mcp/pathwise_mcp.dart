import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../commands/events_command.dart';
import '../commands/pathwise_runner.dart';
import '../commands/project_command.dart';
import '../events/event_catalog.dart';
import '../events/event_config.dart';
import '../events/tracking_code.dart';
import '../reporting/event_docs.dart';
import '../util/json_files.dart';
import '../version.dart';
import 'mcp_server.dart';
import 'web_sdk_setup.dart';

/// The Pathwise tools, exposed to AI assistants over MCP.
///
/// Every tool runs the same engine as the CLI, in process. Like the CLI, the
/// tools write only inside `<project>/.pathwise/`; source edits (tracking
/// calls, SDK setup) are made by the assistant, as diffs the user reviews.
class PathwiseMcp {
  PathwiseMcp({
    this.defaultProjectPath,
    this.sdkPath,
    this.webSdkPath,
    DateTime Function()? clock,
    this.log,
  }) : _clock = clock ?? DateTime.now;

  /// Used when a tool call has no `project_path`. Falls back to the
  /// server's working directory.
  final String? defaultProjectPath;

  /// A local copy of the `pathwise` package to suggest instead of the
  /// published one; for developing Pathwise itself. Null: pub.dev.
  final String? sdkPath;

  /// The same for React and Next.js apps: a local `pathwise-web` folder or
  /// packed `.tgz`. Null: npm.
  final String? webSdkPath;
  final DateTime Function() _clock;
  final StringSink? log;

  McpServer build() => McpServer(
        name: 'pathwise',
        title: 'Pathwise',
        version: pathwiseCliVersion,
        instructions: serverInstructions,
        tools: _tools(),
        prompts: [_addAnalyticsPrompt(defaultProjectPath)],
        log: log,
      );

  // ---------------------------------------------------------------- schema

  static const _projectPath = {
    'type': 'string',
    'description':
        'Absolute path of the app folder: the one with pubspec.yaml (Flutter) or package.json '
            '(React, Next.js). Always pass it: the server may run in a different directory.',
  };

  static const _eventName = {
    'type': 'string',
    'minLength': 1,
    'description': 'Event name (or id) as listed by list_events.',
  };

  static Map<String, Object?> _schema(Map<String, Object?> properties,
          [List<String> required = const []]) =>
      {
        'type': 'object',
        'properties': {'project_path': _projectPath, ...properties},
        'required': required,
        'additionalProperties': false,
      };

  // ----------------------------------------------------------------- tools

  List<McpTool> _tools() => [
        McpTool(
          name: 'setup_project',
          title: 'Analyze the app',
          description:
              'Start here. Analyzes the app (Flutter, React or Next.js), finds screens or pages, '
              'taps, clicks and lists, and suggests '
              'analytics events. Safe to run again at any time: saved decisions are kept. '
              'Writes only inside .pathwise/ in the app folder. Returns the events found.',
          inputSchema: _schema({}),
          idempotent: true,
          handler: (args) async {
            final project = _project(args);
            final setup = await _cli(['setup'], project);
            if (setup.isError) return setup;
            final list = await _cli(['events'], project);
            return ToolResult('${setup.text}\n${list.text}\n'
                'Next: list_open_items for what needs a decision, get_event for details.');
          },
        ),
        McpTool(
          name: 'list_events',
          title: 'List events',
          description:
              'Lists every event with its status: suggested, pending_review (named, waiting for the '
              "user's approval), integration_required (approved, tracking code not in the app yet), "
              'integrated (approved and in the code), rejected.',
          inputSchema: _schema({
            'status': {
              'type': 'string',
              'enum': [for (final s in EventStatus.values) s.json, 'approved'],
              'description': 'Only events with this status. "approved" matches '
                  'integration_required and integrated.',
            },
          }),
          readOnly: true,
          idempotent: true,
          handler: (args) async => _cli([
            'events',
            if (args['status'] != null) ...[
              '--status',
              args['status'] as String
            ],
          ], _project(args)),
        ),
        McpTool(
          name: 'list_open_items',
          title: 'List open items',
          description:
              'What the analyzer could not decide on its own, with the reason and how to settle '
              'each item: generated names that need a better one, parameters without a type, '
              'unknown list item fields. Work through these before asking the user to approve.',
          inputSchema: _schema({}),
          idempotent: true,
          handler: (args) async {
            final project = _project(args);
            final setup =
                await _cli(['setup'], project); // Refreshes UNRESOLVED.md.
            if (setup.isError) return setup;
            final ws = _workspace(project);
            return ToolResult(ws.paths.unresolvedDocFile.readAsStringSync());
          },
        ),
        McpTool(
          name: 'get_event',
          title: 'Show an event',
          description:
              'Everything about one event: where it is triggered, the source code around it, its '
              'parameters and their bindings, and, once approved, the exact tracking code to insert '
              'and where. Read the source shown here before naming the event.',
          inputSchema: _schema({'name': _eventName}, ['name']),
          readOnly: true,
          idempotent: true,
          handler: (args) async {
            final project = _project(args);
            final shown =
                await _cli(['events', 'show', args['name'] as String], project);
            if (shown.isError) return shown;
            final view =
                _workspace(project).catalog.find(args['name'] as String);
            final snippet = view == null ? null : _sourceSnippet(project, view);
            return ToolResult(
                snippet == null ? shown.text : '${shown.text}\n$snippet');
          },
        ),
        McpTool(
          name: 'rename_event',
          title: 'Rename an event',
          description:
              'Gives an event a meaningful name: lowercase snake_case verb_noun such as add_to_cart, '
              'select_product, increase_quantity, at most 64 characters, unique. Base it on what the '
              'code shows (label, icon, what the callback does). Never put a runtime value in a name. '
              'The event returns to pending_review.',
          inputSchema: _schema({
            'name': _eventName,
            'new_name': {
              'type': 'string',
              'minLength': 1,
              'description': 'New snake_case name.',
            },
          }, [
            'name',
            'new_name'
          ]),
          handler: (args) async => _cli([
            'events',
            'rename',
            args['name'] as String,
            args['new_name'] as String,
          ], _project(args)),
        ),
        McpTool(
          name: 'set_event_property',
          title: 'Set an event parameter',
          description:
              'Adds or changes a parameter (a value sent with the event, such as product_id or price). '
              'binding is the expression (Dart or TypeScript) that holds the value where the tracking call goes: a '
              'plain reference such as product.id or quantity, no calls, operators or literals. '
              'Prefer values shown to the user. Never send personal data (names, emails, phone numbers, '
              'addresses, free text the user typed).',
          inputSchema: _schema({
            'name': _eventName,
            'property': {
              'type': 'string',
              'minLength': 1,
              'description': 'Parameter name, snake_case.',
            },
            'type': {
              'type': 'string',
              'enum': propertyTypes,
              'description': 'Value type.',
            },
            'binding': {
              'type': 'string',
              'description':
                  'Reference to the value in scope at the call, e.g. product.price.',
            },
            'required': {
              'type': 'boolean',
              'description': 'true: always sent. false: optional.',
            },
            'allowed_values': {
              'type': 'array',
              'items': {'type': 'string'},
              'description': 'Only these values are valid (strings).',
            },
            'min': {
              'type': 'number',
              'description': 'Minimum (number or integer).'
            },
            'max': {
              'type': 'number',
              'description': 'Maximum (number or integer).'
            },
            'max_length': {
              'type': 'integer',
              'description': 'Maximum string length.'
            },
            'clear_constraints': {
              'type': 'boolean',
              'description': 'Remove allowed values, min, max and max length.',
            },
          }, [
            'name',
            'property'
          ]),
          handler: (args) async {
            final required = args['required'];
            final allowed = args['allowed_values'] as List?;
            return _cli([
              'events',
              'set-property',
              args['name'] as String,
              args['property'] as String,
              if (args['type'] != null) ...['--type', args['type'] as String],
              if (args['binding'] != null) ...[
                '--binding',
                args['binding'] as String
              ],
              if (required == true) '--required',
              if (required == false) '--optional',
              if (allowed != null) ...['--allowed', allowed.join(',')],
              if (args['min'] != null) ...['--min', '${args['min']}'],
              if (args['max'] != null) ...['--max', '${args['max']}'],
              if (args['max_length'] != null) ...[
                '--max-length',
                '${args['max_length']}'
              ],
              if (args['clear_constraints'] == true) '--clear-constraints',
            ], _project(args));
          },
        ),
        McpTool(
          name: 'remove_event_property',
          title: 'Remove an event parameter',
          description:
              'Removes a parameter from an event. The event returns to pending_review.',
          inputSchema: _schema({
            'name': _eventName,
            'property': {'type': 'string', 'minLength': 1},
          }, [
            'name',
            'property'
          ]),
          handler: (args) async => _cli([
            'events',
            'remove-property',
            args['name'] as String,
            args['property'] as String,
          ], _project(args)),
        ),
        McpTool(
          name: 'describe_event',
          title: 'Describe an event',
          description:
              'Sets the plain-language sentence that says when the event is recorded, starting with '
              '"When someone ...", for example "When someone places an order". Shown to the user in '
              'TRACKING_PLAN.md. Does not change approval. At most 200 characters, one line.',
          inputSchema: _schema({
            'name': _eventName,
            'description': {
              'type': 'string',
              'minLength': 1,
              'description': 'One line, starting with "When someone".',
            },
          }, [
            'name',
            'description'
          ]),
          handler: (args) async => _cli([
            'events',
            'describe',
            args['name'] as String,
            args['description'] as String,
          ], _project(args)),
        ),
        McpTool(
          name: 'approve_event',
          title: 'Approve an event (user decision)',
          description:
              "Records the user's decision to track this event. Only call it after the user has "
              'explicitly said yes to this event, or to a list that names it, in this conversation, '
              'and set user_confirmed to true only then. Never approve on your own judgement. '
              'Fails with the list of missing items (for example a parameter without a type).',
          inputSchema: _schema({
            'name': _eventName,
            'user_confirmed': {
              'type': 'boolean',
              'const': true,
              'description':
                  'true only when the user explicitly approved this event.',
            },
          }, [
            'name',
            'user_confirmed'
          ]),
          handler: (args) async => _cli(
              ['events', 'approve', args['name'] as String], _project(args)),
        ),
        McpTool(
          name: 'approve_events',
          title: 'Approve the agreed events (user decision)',
          description:
              'Approves every event the user agreed to, in one step: call it once with the whole list '
              'after the user said yes to the plan. All or nothing: if any event is not ready, nothing '
              'is approved and the reply lists what each one is missing. Events approved before are '
              'skipped. Set user_confirmed to true only when the user explicitly approved this list.',
          inputSchema: _schema({
            'names': {
              'type': 'array',
              'items': {'type': 'string'},
              'description': 'Event names (or ids) the user agreed to.',
            },
            'user_confirmed': {
              'type': 'boolean',
              'const': true,
              'description':
                  'true only when the user explicitly approved these events.',
            },
          }, [
            'names',
            'user_confirmed'
          ]),
          handler: (args) async {
            final names = [
              for (final n in args['names'] as List)
                if ((n as String).trim().isNotEmpty) n.trim(),
            ];
            if (names.isEmpty) {
              return const ToolResult.error(
                  '"names" must list at least one event.');
            }
            return _approveAll(_project(args), names);
          },
        ),
        McpTool(
          name: 'reject_event',
          title: 'Reject an event (user decision)',
          description:
              'Records that the user does not want this event tracked. Only when the user said so.',
          inputSchema: _schema({
            'name': _eventName,
            'reason': {
              'type': 'string',
              'description': 'Why, in the user\'s words.'
            },
            'user_confirmed': {
              'type': 'boolean',
              'const': true,
              'description':
                  'true only when the user explicitly rejected this event.',
            },
          }, [
            'name',
            'user_confirmed'
          ]),
          handler: (args) async => _cli([
            'events',
            'reject',
            args['name'] as String,
            if (args['reason'] != null) ...[
              '--reason',
              args['reason'] as String
            ],
          ], _project(args)),
        ),
        McpTool(
          name: 'reject_events',
          title: 'Leave out events (user decision)',
          description:
              'Records that the user does not want these events tracked, in one step. Use it right '
              'after approve_events for the suggestions the agreed plan leaves out, so later analyses '
              'only show what is new. Unknown names: nothing is changed. Already rejected: skipped. '
              'Set user_confirmed to true only when the user agreed to the plan or to this list.',
          inputSchema: _schema({
            'names': {
              'type': 'array',
              'items': {'type': 'string'},
              'description': 'Event names (or ids) to leave out.',
            },
            'reason': {
              'type': 'string',
              'description': 'Why, in plain words; stored as a note.',
            },
            'user_confirmed': {
              'type': 'boolean',
              'const': true,
              'description':
                  'true only when the user agreed to leave these out.',
            },
          }, [
            'names',
            'user_confirmed'
          ]),
          handler: (args) async {
            final names = [
              for (final n in args['names'] as List)
                if ((n as String).trim().isNotEmpty) n.trim(),
            ];
            if (names.isEmpty) {
              return const ToolResult.error(
                  '"names" must list at least one event.');
            }
            final project = _project(args);
            try {
              final ws = _workspace(project);
              final done = ws.workflow.rejectAll(names,
                  now: _clock(), reason: args['reason'] as String?);
              if (done.isEmpty) {
                return const ToolResult('Nothing new to leave out.');
              }
              ws.save();
              ws.writeDocs();
              return ToolResult('Left out ${done.length}: ${done.join(', ')}.');
            } on PathwiseException catch (e) {
              return ToolResult.error(_withHint(e.message, project));
            }
          },
        ),
        McpTool(
          name: 'get_sdk_setup',
          title: 'SDK setup',
          description:
              'Checks whether the app is set up to send events (Flutter: the pathwise package, '
              'Pathwise.initialize, the navigator observer; React and Next.js: the pathwise-web '
              'package, pathwise.init, the consent banner) and the PostHog key, and returns the '
              'exact changes to make for anything missing. Call before adding tracking code.',
          inputSchema: _schema({}),
          readOnly: true,
          idempotent: true,
          handler: (args) async => _sdkSetup(_project(args)),
        ),
        McpTool(
          name: 'check_integration',
          title: 'Check tracking code',
          description:
              'Verifies the app: for every approved event, whether its tracking call is in the code '
              'and matches the approved parameters; plus the SDK setup. Run after editing code and '
              'report the result to the user.',
          inputSchema: _schema({}),
          idempotent: true, // Refreshes the generated .pathwise/*.md files.
          handler: (args) async => _checkIntegration(_project(args)),
        ),
        McpTool(
          name: 'get_tracking_plan',
          title: 'Tracking plan',
          description:
              'What the app records, in plain language, grouped by screen: approved events with their '
              'descriptions and details, and how many suggestions are undecided or left out. The same '
              'text is kept in .pathwise/TRACKING_PLAN.md. Use it to answer "what am I tracking?".',
          inputSchema: _schema({}),
          idempotent: true, // Refreshes the generated .pathwise/*.md files.
          handler: (args) async {
            final EventsWorkspace ws;
            try {
              ws = _workspace(_project(args));
            } on PathwiseException catch (e) {
              return ToolResult.error(_withHint(e.message, _project(args)));
            }
            ws.writeDocs();
            return ToolResult(buildTrackingPlanMarkdown(
                applicationId: ws.applicationId, catalog: ws.catalog));
          },
        ),
      ];

  // --------------------------------------------------------------- helpers

  String _project(Map<String, Object?> args) {
    final given = args['project_path'] as String?;
    final path = (given != null && given.trim().isNotEmpty)
        ? given
        : (defaultProjectPath ?? Directory.current.path);
    return p.normalize(p.absolute(path));
  }

  /// Runs a CLI command in process and returns its output as a tool result.
  Future<ToolResult> _cli(List<String> args, String projectPath) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await PathwiseRunner(out: out, err: err, clock: _clock)
        .run([...args, '--project-path', projectPath]);
    final text = [out.toString().trimRight(), err.toString().trimRight()]
        .where((s) => s.isNotEmpty)
        .join('\n');
    if (code == 0) return ToolResult(text.isEmpty ? 'Done.' : text);
    return ToolResult.error(_withHint(text, projectPath));
  }

  String _withHint(String text, String projectPath) {
    if (text.contains('pubspec.yaml') ||
        text.contains('package.json') ||
        text.contains('not a Flutter project')) {
      return '$text\n\nproject_path was "$projectPath". Pass the absolute path of the app '
          'folder: the one with pubspec.yaml (Flutter) or package.json (React, Next.js).';
    }
    if (text.contains('not initialized')) {
      return '$text\n\nCall setup_project first.';
    }
    return text;
  }

  EventsWorkspace _workspace(String projectPath) =>
      openEventsWorkspace(loadInitializedProject(projectPath));

  /// Source around the event's trigger, so the assistant can name it from
  /// what the code does. Only files inside the project are read.
  String? _sourceSnippet(String projectRoot, EventView view) {
    final location =
        view.event.detected.callbackSource ?? view.event.detected.source;
    final file = p.normalize(p.join(projectRoot, location.file));
    if (!p.isWithin(projectRoot, file) || !File(file).existsSync()) return null;
    final lines = File(file).readAsLinesSync();
    final from = (location.line - 8).clamp(1, lines.length);
    final to = (location.line + 8).clamp(1, lines.length);
    final fence = location.file.endsWith('.dart') ? 'dart' : 'tsx';
    final buffer = StringBuffer(
        'Source (${location.file}, lines $from-$to):\n```$fence\n');
    for (var i = from; i <= to; i++) {
      buffer.writeln(
          '${i == location.line ? '>' : ' '}${i.toString().padLeft(5)}  ${lines[i - 1]}');
    }
    buffer.write('```');
    return buffer.toString();
  }

  /// All or nothing; events approved before are skipped, so repeating the
  /// call is harmless.
  ToolResult _approveAll(String projectRoot, List<String> names) {
    try {
      final ws = _workspace(projectRoot);
      final result = ws.workflow.approveAll(names, now: _clock());
      final out = StringBuffer();
      for (final name in result.alreadyApproved) {
        out.writeln('Already approved: $name');
      }
      if (result.approved.isNotEmpty) {
        ws.save();
        ws.writeDocs();
      }
      final todo = <String>[];
      for (final name in result.approved) {
        final view = ws.catalog.find(name)!;
        out.writeln('Approved "$name" (${view.status.json}).');
        if (view.status == EventStatus.integrationRequired) todo.add(name);
      }
      if (result.approved.isEmpty) out.writeln('Nothing new to approve.');
      if (todo.isNotEmpty) {
        out.writeln('Add the tracking code for: ${todo.join(', ')} '
            '(get_event shows the code and where it goes).');
      }
      return ToolResult(out.toString().trimRight());
    } on PathwiseException catch (e) {
      return ToolResult.error(_withHint(e.message, projectRoot));
    }
  }

  /// Flutter checks when the app has a pubspec, else web checks.
  _SetupStatus? _setupStatus(String projectRoot) {
    final flutter = _SdkChecks.of(projectRoot);
    if (flutter != null) {
      return _SetupStatus(flutter.complete, flutter.sending);
    }
    final web = WebSdkChecks.of(projectRoot);
    if (web != null) return _SetupStatus(web.complete, web.sending);
    return null;
  }

  ToolResult _sdkSetup(String projectRoot) {
    final checks = _SdkChecks.of(projectRoot);
    if (checks == null) {
      final web = WebSdkChecks.of(projectRoot);
      if (web != null) {
        final local = webSdkPath;
        return ToolResult(webSdkSetupText(web,
            localSdk: local == null
                ? null
                : _relativeOrAbsolute(local, projectRoot)));
      }
      return ToolResult.error(
          _withHint('No pubspec.yaml or package.json found.', projectRoot));
    }
    final sdk = sdkPath;
    final dependency = sdk == null
        ? '  pathwise: ^$pathwiseSdkConstraint'
        : '  pathwise:\n    path: ${_relativeOrAbsolute(sdk, projectRoot)}';
    String box(bool? ok) => ok == true ? 'x' : ' ';
    final out = StringBuffer()
      ..writeln('SDK setup for ${checks.appId}:')
      ..writeln('Recording:')
      ..writeln(
          '- [${box(checks.hasDependency)}] pubspec.yaml depends on pathwise')
      ..writeln(
          '- [${box(checks.hasInitialize)}] main() awaits Pathwise.initialize before runApp')
      ..writeln(
          '- [${box(checks.hasObserver)}] MaterialApp has navigatorObservers: [Pathwise.navigatorObserver]')
      ..writeln('Sending to PostHog:')
      ..writeln(
          '- [${box(checks.passesPostHog)}] Pathwise.initialize passes PostHogOptions')
      ..writeln(
          '- [${box(checks.keyFileHasKey)}] $analyticsEnvFile holds the project key (phc_...)')
      ..writeln(
          '- [${box(checks.keyFileIgnored)}] .gitignore lists $analyticsEnvFile')
      ..writeln(
          '- [${box(checks.hasConsentCall)}] the app asks for consent (Pathwise.setConsent)');
    if (checks.macosNetwork != null) {
      out.writeln(
          '- [${box(checks.macosNetwork)}] macOS entitlements allow outgoing network');
    }
    if (checks.androidInternet != null) {
      out.writeln(
          '- [${box(checks.androidInternet)}] Android main manifest has the INTERNET permission');
    }
    if (checks.sending) {
      out
        ..writeln('\nEverything is set up. Run the app with '
            '`flutter run --dart-define-from-file=$analyticsEnvFile`, accept the consent prompt, '
            'and events appear in PostHog (Activity, or the live events view) within a minute.')
        ..writeln(
            'To ask questions about the data in chat, the user can add PostHog\'s MCP '
            'server: https://posthog.com/docs/model-context-protocol');
      return ToolResult(out.toString());
    }
    out.writeln('\nMake these changes (as normal edits the user can review):');
    var n = 0;
    void step(String title, String body) {
      out
        ..writeln('\n${++n}. $title')
        ..writeln(body);
    }

    if (!checks.hasDependency) {
      step(
          'pubspec.yaml, under `dependencies:`',
          '```yaml\n$dependency\n```\nThen run `flutter pub get`'
              '${sdk == null ? ' (or `flutter pub add pathwise`).' : '. This is a local copy of the SDK, for developing Pathwise itself.'}');
    }
    if (!checks.hasInitialize || !checks.passesPostHog) {
      step(
          'lib/main.dart: initialize before runApp, with PostHog',
          '```dart\n$sdkImport\n\n'
              "const _posthogKey = String.fromEnvironment('POSTHOG_API_KEY');\n"
              "const _posthogHost = String.fromEnvironment('POSTHOG_HOST', defaultValue: PostHogOptions.usHost);\n\n"
              'Future<void> main() async {\n'
              '  WidgetsFlutterBinding.ensureInitialized();\n'
              '  await Pathwise.initialize(\n'
              "    applicationId: '${checks.appId}',\n"
              '    posthog: const PostHogOptions(apiKey: _posthogKey, host: _posthogHost),\n'
              '    // config: const PathwiseConfig(consent: ConsentMode.optOut), // only if the user chose opt-out\n'
              '  );\n'
              '  runApp(const MyApp()); // keep the existing runApp argument\n'
              '}\n```\n'
              'Never write the key into source code; it comes from $analyticsEnvFile at build time.');
    }
    if (!checks.hasObserver) {
      step(
          'The MaterialApp (or MaterialApp.router / CupertinoApp): add',
          '```dart\nnavigatorObservers: [Pathwise.navigatorObserver],\n```\n'
              'If it already has navigatorObservers, add Pathwise.navigatorObserver to that list.');
    }
    if (!checks.keyFileHasKey) {
      step(
          'The PostHog key (the user does this; never ask them to paste the key in chat)',
          'Ask the user, in plain words: "Do you have a PostHog account? If not, create a free one at '
              'posthog.com and choose US or EU (EU if most of your users are in Europe). Then open '
              'Settings, Project, copy the Project API key (it starts with phc_, not phx_), and paste it '
              'into $analyticsEnvFile in the app folder."\n'
              'Create the file for them with an empty key:\n'
              '```json\n{\n  "POSTHOG_API_KEY": "",\n  "POSTHOG_HOST": "https://us.i.posthog.com"\n}\n```\n'
              'For EU use "https://eu.i.posthog.com". Also create analytics.env.example.json with the same '
              'content and a placeholder key, so others know what to fill in.');
    }
    if (!checks.keyFileIgnored) {
      step('.gitignore: add the key file', '```\n$analyticsEnvFile\n```');
    }
    if (!checks.hasConsentCall) {
      step(
          'Consent',
          'Ask the user: "Are many of your users in Europe?" (or anywhere you need permission first).\n'
              '- Yes, or not sure: keep the default (opt-in) and add a one-time prompt after the first frame, '
              'shown only when `Pathwise.isInitialized && Pathwise.consentDecision == null`, with '
              '"Allow" and "No thanks", calling `Pathwise.setConsent(true)` or `(false)`. Say in one line what '
              'is shared and that no name, email or payment details are sent.\n'
              '- No: pass `config: const PathwiseConfig(consent: ConsentMode.optOut)` and add a switch in the '
              'app\'s settings that calls `Pathwise.setConsent(value)`.');
    }
    if (checks.macosNetwork == false) {
      step(
          'macOS: allow outgoing network in macos/Runner/DebugProfile.entitlements and Release.entitlements',
          '```xml\n<key>com.apple.security.network.client</key>\n<true/>\n```');
    }
    if (checks.androidInternet == false) {
      step(
          'Android: android/app/src/main/AndroidManifest.xml, inside <manifest>',
          '```xml\n<uses-permission android:name="android.permission.INTERNET"/>\n```');
    }
    out
      ..writeln(
          '\nLogged-in apps (optional): after login call `Pathwise.identify(<internal user id>)` '
          'and after logout `Pathwise.reset()`. Only internal ids; never an email, phone number or name.')
      ..writeln(
          'Run the app with `flutter run --dart-define-from-file=$analyticsEnvFile`.');
    return ToolResult(out.toString());
  }

  ToolResult _checkIntegration(String projectRoot) {
    final EventsWorkspace ws;
    try {
      ws = _workspace(projectRoot);
    } on PathwiseException catch (e) {
      return ToolResult.error(_withHint(e.message, projectRoot));
    }
    // The code may have changed since the last decision; keep the generated
    // files (TRACKING_PLAN.md "not in the code yet") in step with it.
    ws.writeDocs();
    final views = ws.catalog.views;
    final approved = views.where((v) => v.isApproved).toList();
    final waiting = views.where((v) =>
        v.status == EventStatus.suggested ||
        v.status == EventStatus.pendingReview);
    final out = StringBuffer();
    final missing = <String>[];
    if (approved.isEmpty) {
      out.writeln('No approved events yet.');
    } else {
      out.writeln('Approved events (${approved.length}):');
      for (final v in approved) {
        final ok =
            v.status == EventStatus.integrated && v.integrationNotes.isEmpty;
        if (!ok) missing.add(v.event.name);
        final String where;
        if (v.calls.isNotEmpty) {
          where = '${v.calls.first.location}';
        } else {
          final target =
              TrackingCodeGenerator.forCatalog(ws.catalog).generate(v);
          where = '${target.targetFile}:${target.targetLine}';
        }
        out.writeln(
            '- ${ok ? 'OK  ' : 'TODO'} ${v.event.name}: ${v.status.json} at $where');
        for (final note in v.integrationNotes) {
          out.writeln('      $note');
        }
      }
    }
    final sdk = _setupStatus(projectRoot);
    final web = ws.analysis.isWeb;
    out.writeln();
    if (sdk == null || !sdk.complete) {
      out.writeln('SDK setup is incomplete: call get_sdk_setup.');
    } else if (!sdk.sending) {
      out.writeln(
          'SDK setup: events are recorded ${web ? 'in the browser' : 'on the device'}, but not '
          'sent to PostHog yet: call get_sdk_setup.');
    } else {
      out.writeln('SDK setup: complete; events go to PostHog.');
    }
    if (waiting.isNotEmpty) {
      out.writeln(
          '${waiting.length} event(s) are not decided yet (suggested or pending_review).');
    }
    if (missing.isNotEmpty) {
      out.writeln(
          '\nTo do: add or fix the tracking call for ${missing.join(', ')} '
          '(get_event shows the code and where it goes).');
    } else if (approved.isNotEmpty && (sdk?.complete ?? false)) {
      out.writeln(web
          ? '\nEverything approved is in the code. Run the app with `npm run dev` and accept the '
              'consent banner: every event is printed to the browser console as '
              '"[pathwise] action <name> {...}".'
          : '\nEverything approved is in the code. Run the app in debug mode: every event '
              'is printed to the console as "[pathwise] #n action <name> {...}".');
    }
    ws.writeAnalysisCaveat(out);
    return ToolResult(out.toString(), structured: {
      'approved': [
        for (final v in approved)
          {
            'name': v.event.name,
            'status': v.status.json,
            'notes': v.integrationNotes,
          }
      ],
      'undecided': waiting.length,
      'sdk_setup_complete': sdk?.complete ?? false,
    });
  }

  static String _relativeOrAbsolute(String target, String from) {
    final relative = p.relative(target, from: from);
    return relative.split(p.separator).where((s) => s == '..').length <= 4
        ? relative
        : target;
  }
}

/// Whether events are recorded, and whether they reach PostHog.
class _SetupStatus {
  const _SetupStatus(this.complete, this.sending);
  final bool complete;
  final bool sending;
}

class _SdkChecks {
  _SdkChecks(
      this.appId, this.hasDependency, this.hasInitialize, this.hasObserver);

  final String appId;
  final bool hasDependency;
  final bool hasInitialize;
  final bool hasObserver;

  // Sending to PostHog.
  bool passesPostHog = false;
  bool hasConsentCall = false;
  bool keyFileHasKey = false;
  bool keyFileIgnored = false;
  bool? macosNetwork; // null: no macOS target
  bool? androidInternet; // null: no Android target

  /// Events are recorded on the device.
  bool get complete => hasDependency && hasInitialize && hasObserver;

  /// Events also reach PostHog.
  bool get sending =>
      complete &&
      passesPostHog &&
      hasConsentCall &&
      keyFileHasKey &&
      keyFileIgnored &&
      macosNetwork != false &&
      androidInternet != false;

  static _SdkChecks? of(String projectRoot) {
    final pubspec = File(p.join(projectRoot, 'pubspec.yaml'));
    if (!pubspec.existsSync()) return null;
    final text = pubspec.readAsStringSync();
    var appId = p.basename(projectRoot);
    var hasDependency = false;
    try {
      final yaml = loadYaml(text);
      if (yaml is YamlMap) {
        if (yaml['name'] is String) appId = yaml['name'] as String;
        final deps = yaml['dependencies'];
        hasDependency = deps is YamlMap && deps.containsKey('pathwise');
      }
    } on Object {
      hasDependency = text.contains('pathwise:');
    }
    final configFile = File(p.join(projectRoot, '.pathwise', 'config.json'));
    if (configFile.existsSync()) {
      try {
        final id = (readJsonObject(configFile)['application'] as Map?)?['id'];
        if (id is String) appId = id;
      } on Object {
        // Keep the pubspec name.
      }
    }
    final lib = Directory(p.join(projectRoot, 'lib'));
    var hasInitialize = false;
    var hasObserver = false;
    var passesPostHog = false;
    var hasConsentCall = false;
    if (lib.existsSync()) {
      for (final f in lib.listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final source = f.readAsStringSync();
        hasInitialize =
            hasInitialize || source.contains('Pathwise.initialize(');
        hasObserver =
            hasObserver || source.contains('Pathwise.navigatorObserver');
        passesPostHog = passesPostHog || source.contains('PostHogOptions(');
        hasConsentCall =
            hasConsentCall || source.contains('Pathwise.setConsent(');
      }
    }
    final checks = _SdkChecks(appId, hasDependency, hasInitialize, hasObserver)
      ..passesPostHog = passesPostHog
      ..hasConsentCall = hasConsentCall;
    final keyFile = File(p.join(projectRoot, analyticsEnvFile));
    if (keyFile.existsSync()) {
      try {
        final key =
            (jsonDecode(keyFile.readAsStringSync()) as Map)['POSTHOG_API_KEY'];
        checks.keyFileHasKey = key is String && key.trim().startsWith('phc_');
      } on Object {
        checks.keyFileHasKey = false;
      }
    }
    final ignore = File(p.join(projectRoot, '.gitignore'));
    checks.keyFileIgnored = ignore.existsSync() &&
        ignore.readAsLinesSync().any((l) =>
            l.trim() == analyticsEnvFile || l.trim() == '/$analyticsEnvFile');
    final macos = Directory(p.join(projectRoot, 'macos', 'Runner'));
    if (macos.existsSync()) {
      final files = macos
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.entitlements'))
          .toList();
      checks.macosNetwork = files.isNotEmpty &&
          files.every((f) => f
              .readAsStringSync()
              .contains('com.apple.security.network.client'));
    }
    final manifest = File(p.join(
        projectRoot, 'android', 'app', 'src', 'main', 'AndroidManifest.xml'));
    if (manifest.existsSync()) {
      checks.androidInternet =
          manifest.readAsStringSync().contains('android.permission.INTERNET');
    }
    return checks;
  }
}

/// Version constraint of the published SDK suggested to apps.
const pathwiseSdkConstraint = '0.1.0';

/// File (in the app folder) that holds the PostHog key, read at build time
/// with `--dart-define-from-file`. Never committed.
const analyticsEnvFile = 'analytics.env.json';

/// Sent to the assistant when it connects.
final serverInstructions = '''
Pathwise adds product analytics (event tracking) to Flutter, React and Next.js apps.
Always pass project_path: the absolute path of the app folder that contains pubspec.yaml (Flutter) or package.json (React, Next.js).

Workflow:
1. setup_project, then list_open_items.
2. For each event, read get_event (it includes the source). Give it a meaningful name and parameters (rename_event, set_event_property) and a one-line description starting with "When someone" (describe_event). Decide only from what the code shows; if unsure, ask the user.
3. Build the plan with the rules below and explain it to the user in plain, non-technical language: outcomes and funnel first, then extras, each with when it is recorded and which details are sent. Ask for confirmation.
4. After the user says yes, call approve_events once with every event they agreed to (user_confirmed: true), then reject_events once with the suggestions the plan leaves out. Use approve_event and reject_event only for single later changes.
5. get_sdk_setup and make the listed changes if anything is missing.
6. For each approved event, insert the code shown by get_event as the first statement of the named callback or handler, before any navigation; if it returns early when it cannot go ahead, put the call after that check; if it waits for the server (await placeOrder()), put it after the await. Arrow and expression bodies become block bodies; method and function references become closures that call them. Keep behavior identical and add the import shown (package:pathwise for Flutter, pathwise-web for React and Next.js). For a prop of the app's own component (onQuickAdd on ProductCard), add the call where the prop is passed. If an agreed event needs a call where the tool did not suggest one (a choice returned from a sheet or dialog), add it with the agreed name, run setup_project, set its parameter types, and approve it.
7. check_integration, then tell the user what is tracked; get_tracking_plan gives the plain-language summary, also saved in .pathwise/TRACKING_PLAN.md.

Rules for a good plan:
$trackingPlanRules

Never put runtime values in event names; never invent variables for bindings. Tools validate every input; if one refuses, read the message and correct the call. The tools change only files in .pathwise/; source edits are yours, as reviewable diffs.''';

/// No arguments: a non-technical user should not have to know a path. The
/// app is the server's `--project-path`, else the open workspace.
McpPrompt _addAnalyticsPrompt(String? defaultProjectPath) => McpPrompt(
      name: 'add_analytics',
      title: 'Add analytics to my app',
      description:
          'Finds what users do in the app, proposes events in plain language, and adds tracking after you confirm.',
      build: (_) {
        final where = defaultProjectPath == null
            ? 'the app in this workspace (pass the absolute path of the folder with pubspec.yaml or package.json as project_path)'
            : 'the app at ${p.normalize(p.absolute(defaultProjectPath))}';
        return '''
Add analytics to $where using the Pathwise tools.

I am not a developer, so talk to me in plain language and keep technical details out unless I ask.

1. Run setup_project and list_open_items. Read get_event for each event.
2. Give every event a clear name, the useful values to send with it, and a description starting with "When someone", based on what the code does.
3. Follow the server's rules for a good plan: the main outcomes first (purchases, sign-ups, orders), then the steps leading to them, then a few extras. Leave out events that would not help me understand how people use the app.
4. Show me the plan as a short list, one line per event, like:
   "When someone adds a product to the cart: product, price, quantity".
   Mention anything you are unsure about, then ask me to confirm.
5. After I confirm, approve the whole list I agreed to in one step (approve_events), and leave out the rest in one step (reject_events).
6. Make sure the SDK is set up (get_sdk_setup), then add the tracking code for each approved event.
7. Run check_integration and tell me in one or two sentences what is now tracked, how I can see it working, and that the full plan is in .pathwise/TRACKING_PLAN.md.''';
      },
    );
