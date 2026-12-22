import 'dart:convert';
import 'dart:io';

import 'package:pathwise_cli/src/mcp/pathwise_mcp.dart';
import 'package:pathwise_cli/src/mcp/mcp_server.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../analyzer/support.dart';

void main() {
  late Directory project;
  late McpServer server;
  var nextId = 1;

  setUp(() {
    project = copyDirectory(
      Directory(fixturePath),
      Directory(p.join(
          Directory.systemTemp.createTempSync('pathwise_mcp_').path, 'app')),
    );
    server = PathwiseMcp(
      clock: () => DateTime.utc(2025, 1, 15, 10),
    ).build();
  });
  tearDown(() => cleanup(project));

  /// Calls [tool] and returns (text, isError).
  Future<(String, bool)> call(String tool,
      [Map<String, Object?> args = const {}]) async {
    final response = (await server.handle({
      'jsonrpc': '2.0',
      'id': nextId++,
      'method': 'tools/call',
      'params': {
        'name': tool,
        'arguments': {'project_path': project.path, ...args},
      },
    }))!;
    expect(response['error'], isNull, reason: '$response');
    final result = response['result'] as Map;
    final text = ((result['content'] as List).single as Map)['text'] as String;
    return (text, result['isError'] as bool);
  }

  Map<String, dynamic> eventConfig() =>
      jsonDecode(File(p.join(project.path, '.pathwise', 'event-config.json'))
          .readAsStringSync()) as Map<String, dynamic>;

  test('lists the tools in a fixed order, each with a strict schema', () async {
    final response = (await server
        .handle({'jsonrpc': '2.0', 'id': 1, 'method': 'tools/list'}))!;
    final tools = ((response['result'] as Map)['tools'] as List).cast<Map>();
    expect(tools.map((t) => t['name']), [
      'setup_project',
      'list_events',
      'list_open_items',
      'get_event',
      'rename_event',
      'set_event_property',
      'remove_event_property',
      'describe_event',
      'approve_event',
      'approve_events',
      'reject_event',
      'reject_events',
      'get_sdk_setup',
      'check_integration',
      'get_tracking_plan',
    ]);
    for (final t in tools) {
      final schema = t['inputSchema'] as Map;
      expect(schema['additionalProperties'], isFalse, reason: '${t['name']}');
      expect((schema['properties'] as Map).containsKey('project_path'), isTrue);
    }
  });

  test('setup_project analyzes the app and lists the events', () async {
    final (text, isError) = await call('setup_project');
    expect(isError, isFalse, reason: text);
    expect(text, contains('select_option_strike'));
    expect(text, contains('profile_save_press'));
    expect(
        File(p.join(project.path, '.pathwise', 'event-config.json'))
            .existsSync(),
        isTrue);
  });

  test('a folder that is not a Flutter app gets an actionable error', () async {
    final empty = Directory.systemTemp.createTempSync('pathwise_mcp_empty_');
    addTearDown(() => empty.deleteSync(recursive: true));
    final response = (await server.handle({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'tools/call',
      'params': {
        'name': 'setup_project',
        'arguments': {'project_path': empty.path},
      },
    }))!;
    final result = response['result'] as Map;
    expect(result['isError'], isTrue);
    expect(((result['content'] as List).single as Map)['text'],
        contains('Pass the absolute path of the Flutter app'));
    expect(Directory(p.join(empty.path, '.pathwise')).existsSync(), isFalse);
  });

  test('get_event includes the source around the trigger', () async {
    await call('setup_project');
    final (text, isError) =
        await call('get_event', {'name': 'profile_save_press'});
    expect(isError, isFalse, reason: text);
    expect(text, contains('Source (lib/screens/profile_screen.dart'));
    expect(text, contains("debugPrint('saved');"));
    expect(text, contains('>'));
  });

  test('approval needs user_confirmed: true', () async {
    await call('setup_project');
    final (text, isError) = await call('approve_event',
        {'name': 'profile_save_press', 'user_confirmed': false});
    expect(isError, isTrue);
    expect(text, contains('"user_confirmed" must be true'));
    final (missing, missingError) =
        await call('approve_event', {'name': 'profile_save_press'});
    expect(missingError, isTrue);
    expect(missing, contains('"user_confirmed" is required'));
    final event = (eventConfig()['events'] as List).cast<Map>().singleWhere(
        (e) => (e['definition'] as Map)['name'] == 'profile_save_press');
    expect(event['decision'], isNot('approved'));
  });

  test('full loop: name, set parameters, approve, add code, verify', () async {
    await call('setup_project');
    var (text, isError) = await call('rename_event',
        {'name': 'profile_save_press', 'new_name': 'save_profile'});
    expect(isError, isFalse, reason: text);

    (text, isError) = await call(
        'rename_event', {'name': 'save_profile', 'new_name': 'Bad Name'});
    expect(isError, isTrue, reason: 'the engine still validates names');

    (text, isError) = await call(
        'approve_event', {'name': 'save_profile', 'user_confirmed': true});
    expect(isError, isFalse, reason: text);
    expect(text, contains('integration_required'));

    (text, isError) = await call('check_integration');
    expect(text, contains('TODO save_profile: integration_required'));
    expect(text, contains('SDK setup is incomplete'));

    (text, _) = await call('get_sdk_setup');
    expect(text, contains('[ ] pubspec.yaml depends on pathwise'));
    expect(text, contains('PostHogOptions(apiKey: _posthogKey'));
    expect(text, contains('never ask them to paste the key in chat'));
    expect(text, contains('Are many of your users in Europe?'));
    expect(text, contains("applicationId: 'sample_app',"));
    expect(text, contains('pathwise: ^0.1.0'));
    expect(text, isNot(contains('path:')));

    // What the assistant does: SDK setup and the tracking call.
    final pubspec = File(p.join(project.path, 'pubspec.yaml'));
    pubspec.writeAsStringSync(pubspec.readAsStringSync().replaceFirst(
        'dependencies:\n',
        'dependencies:\n  pathwise:\n    path: ../sdk/flutter\n'));
    final main = File(p.join(project.path, 'lib', 'main.dart'));
    main.writeAsStringSync('${main.readAsStringSync()}\n'
        '// Pathwise.initialize( and Pathwise.navigatorObserver are set up here.\n');
    final screen =
        File(p.join(project.path, 'lib', 'screens', 'profile_screen.dart'));
    screen.writeAsStringSync(screen.readAsStringSync().replaceFirst(
        "debugPrint('saved');",
        "Pathwise.trackAction('save_profile');\n          debugPrint('saved');"));

    (text, isError) = await call('check_integration');
    expect(isError, isFalse, reason: text);
    expect(text, contains('OK   save_profile: integrated'));
    expect(text, contains('not sent to PostHog yet'));

    // PostHog: options, consent, key file and gitignore.
    main.writeAsStringSync('${main.readAsStringSync()}\n'
        '// PostHogOptions( and Pathwise.setConsent( are used here.\n');
    File(p.join(project.path, 'analytics.env.json')).writeAsStringSync(
        '{"POSTHOG_API_KEY": "phc_test", "POSTHOG_HOST": "https://us.i.posthog.com"}');
    File(p.join(project.path, '.gitignore'))
        .writeAsStringSync('analytics.env.json\n');
    (text, _) = await call('get_sdk_setup');
    expect(text, contains('Everything is set up'));
    expect(text, isNot(contains('phc_test')),
        reason: 'the key is never echoed');
    (text, _) = await call('check_integration');
    expect(text, contains('SDK setup: complete; events go to PostHog.'));
    expect(text, contains('Everything approved is in the code'));
  });

  test('set_event_property maps every option to the engine', () async {
    await call('setup_project');
    final (text, isError) = await call('set_event_property', {
      'name': 'select_option_strike',
      'property': 'option_type',
      'type': 'string',
      'required': true,
      'allowed_values': ['CE', 'PE'],
    });
    expect(isError, isFalse, reason: text);
    final event = (eventConfig()['events'] as List).cast<Map>().singleWhere(
        (e) => (e['definition'] as Map)['name'] == 'select_option_strike');
    expect((event['properties'] as Map)['option_type'], {
      'type': 'string',
      'required': true,
      'constraints': {
        'allowed_values': ['CE', 'PE']
      },
    });
  });

  test('a bad binding is refused by the engine', () async {
    await call('setup_project');
    final (text, isError) = await call('set_event_property', {
      'name': 'profile_save_press',
      'property': 'label',
      'type': 'string',
      'binding': 'compute()',
    });
    expect(isError, isTrue);
    expect(text, isNotEmpty);
  });

  test('list_open_items returns the unresolved list', () async {
    final (text, isError) = await call('list_open_items');
    expect(isError, isFalse, reason: text);
    expect(text, startsWith('# Unresolved'));
  });

  test('the add_analytics prompt needs no arguments and names the app',
      () async {
    final withDefault = PathwiseMcp(defaultProjectPath: project.path).build();
    final list = (await withDefault
        .handle({'jsonrpc': '2.0', 'id': 1, 'method': 'prompts/list'}))!;
    final prompt = (((list['result'] as Map)['prompts'] as List).single as Map);
    expect(prompt['arguments'], isEmpty);
    final response = (await withDefault.handle({
      'jsonrpc': '2.0',
      'id': 2,
      'method': 'prompts/get',
      'params': {'name': 'add_analytics'},
    }))!;
    final messages = (response['result'] as Map)['messages'] as List;
    final text = ((messages.single as Map)['content'] as Map)['text'] as String;
    expect(text, contains(project.path));
    expect(text, contains('plain language'));
    expect(text, contains('confirm'));
  });

  test('approve_events approves the agreed list in one call', () async {
    await call('setup_project');
    await call('rename_event',
        {'name': 'profile_save_press', 'new_name': 'save_profile'});
    var (text, isError) = await call('approve_events', {
      'names': ['save_profile', 'select_item'],
      'user_confirmed': true,
    });
    expect(isError, isFalse, reason: text);
    expect(text, contains('Approved "save_profile"'));
    expect(text, contains('Approved "select_item"'));

    // Again, with one already approved: skipped, not an error.
    (text, isError) = await call('approve_events', {
      'names': ['save_profile'],
      'user_confirmed': true,
    });
    expect(isError, isFalse, reason: 'repeating the call is harmless');
    expect(text, contains('Already approved: save_profile'));
    expect(text, contains('Nothing new to approve.'));
  });

  test('approve_events approves nothing when one event is not ready', () async {
    await call('setup_project');
    final (text, isError) = await call('approve_events', {
      'names': ['profile_save_press', 'select_option_strike'],
      'user_confirmed': true,
    });
    expect(isError, isTrue);
    expect(text, contains('Nothing was approved'));
    expect(text, contains('select_option_strike'));
    final decisions = {
      for (final e in (eventConfig()['events'] as List).cast<Map>())
        (e['definition'] as Map)['name']: e['decision'],
    };
    expect(decisions['profile_save_press'], isNot('approved'));
  });

  test('approve_events requires confirmation and a non-empty list', () async {
    await call('setup_project');
    var (text, isError) = await call('approve_events', {
      'names': ['profile_save_press']
    });
    expect(isError, isTrue);
    expect(text, contains('"user_confirmed" is required'));
    (text, isError) =
        await call('approve_events', {'names': [], 'user_confirmed': true});
    expect(isError, isTrue);
    expect(text, contains('at least one event'));
  });

  test('describe_event and get_tracking_plan speak plain language', () async {
    await call('setup_project');
    await call('rename_event',
        {'name': 'profile_save_press', 'new_name': 'save_profile'});
    var (text, isError) = await call('describe_event', {
      'name': 'save_profile',
      'description': 'When someone saves their profile',
    });
    expect(isError, isFalse, reason: text);
    await call('approve_events', {
      'names': ['save_profile'],
      'user_confirmed': true,
    });
    (text, isError) = await call('get_tracking_plan');
    expect(isError, isFalse, reason: text);
    expect(text, contains('## Profile'));
    expect(
        text,
        contains(
            '- **When someone saves their profile**: no details. `save_profile`'));
    expect(text, contains('*Approved, not in the code yet.*'));
    expect(text, contains('waiting for a decision'));
    expect(
        File(p.join(project.path, '.pathwise', 'TRACKING_PLAN.md'))
            .readAsStringSync(),
        text,
        reason: 'the file and the tool agree');
  });

  test('the instructions carry the tracking plan rules', () async {
    final response = (await server.handle({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {'protocolVersion': '2025-06-18'},
    }))!;
    final instructions = (response['result'] as Map)['instructions'] as String;
    expect(instructions, contains('Start with the outcomes'));
    expect(instructions, contains('one event with the choice as a parameter'));
    expect(instructions, contains('approve_events once'));
  });

  test('check_integration refreshes the plan file after code changes',
      () async {
    await call('setup_project');
    await call('rename_event',
        {'name': 'profile_save_press', 'new_name': 'save_profile'});
    await call('approve_events', {
      'names': ['save_profile'],
      'user_confirmed': true,
    });
    final plan = File(p.join(project.path, '.pathwise', 'TRACKING_PLAN.md'));
    expect(plan.readAsStringSync(), contains('not in the code yet'));

    final screen =
        File(p.join(project.path, 'lib', 'screens', 'profile_screen.dart'));
    screen.writeAsStringSync(screen.readAsStringSync().replaceFirst(
        "debugPrint('saved');",
        "Pathwise.trackAction('save_profile');\n          debugPrint('saved');"));
    await call('check_integration');
    expect(plan.readAsStringSync(), isNot(contains('not in the code yet')));
  });

  test('reject_events leaves out several suggestions at once', () async {
    await call('setup_project');
    var (text, isError) = await call('reject_events', {
      'names': ['profile_save_press', 'select_item'],
      'reason': 'not in the plan',
      'user_confirmed': true,
    });
    expect(isError, isFalse, reason: text);
    expect(text, contains('Left out 2'));
    final decisions = {
      for (final e in (eventConfig()['events'] as List).cast<Map>())
        (e['definition'] as Map)['name']: e['decision'],
    };
    expect(decisions['profile_save_press'], 'rejected');
    expect(decisions['select_item'], 'rejected');
    expect(
        File(p.join(project.path, '.pathwise', 'TRACKING_PLAN.md'))
            .readAsStringSync(),
        contains('2 left out on purpose'));

    (text, isError) = await call('reject_events', {
      'names': ['select_item'],
      'user_confirmed': true,
    });
    expect(text, contains('Nothing new to leave out'));

    (text, isError) = await call('reject_events', {
      'names': ['select_option_strike', 'no_such_event'],
      'user_confirmed': true,
    });
    expect(isError, isTrue);
    expect(text, contains('Unknown events: no_such_event'));
    final after = {
      for (final e in (eventConfig()['events'] as List).cast<Map>())
        (e['definition'] as Map)['name']: e['decision'],
    };
    expect(after['select_option_strike'], isNot('rejected'));
  });

  test('the rules cover early returns and changed values', () async {
    expect(serverInstructions, contains('the call goes after that check'));
    expect(serverInstructions, contains('quantity_before'));
    expect(serverInstructions, contains('reject_events once'));
  });

  test('a local SDK copy is suggested only when asked for', () async {
    final local = PathwiseMcp(
      sdkPath: p.join(project.parent.path, 'sdk', 'flutter'),
    ).build();
    final response = (await local.handle({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'tools/call',
      'params': {
        'name': 'get_sdk_setup',
        'arguments': {'project_path': project.path},
      },
    }))!;
    final text = (((response['result'] as Map)['content'] as List).single
        as Map)['text'] as String;
    expect(text, contains('path: ../sdk/flutter'));
    expect(text, contains('local copy of the SDK'));
  });
}
