import 'package:pathwise_cli/src/mcp/mcp_server.dart';
import 'package:test/test.dart';

McpServer server() => McpServer(
      name: 'test',
      title: 'Test',
      version: '1.0.0',
      instructions: 'Use echo.',
      tools: [
        McpTool(
          name: 'echo',
          title: 'Echo',
          description: 'Echoes text.',
          inputSchema: {
            'type': 'object',
            'properties': {
              'text': {'type': 'string', 'minLength': 1},
              'times': {'type': 'integer'},
              'mode': {
                'type': 'string',
                'enum': ['plain', 'loud']
              },
              'confirmed': {'type': 'boolean', 'const': true},
            },
            'required': ['text'],
            'additionalProperties': false,
          },
          readOnly: true,
          handler: (args) async => ToolResult(
              '${args['text']}' * ((args['times'] as num?)?.toInt() ?? 1)),
        ),
        McpTool(
          name: 'boom',
          title: 'Boom',
          description: 'Throws.',
          inputSchema: {'type': 'object', 'additionalProperties': false},
          handler: (_) async => throw StateError('kaput'),
        ),
      ],
      prompts: [
        McpPrompt(
          name: 'greet',
          title: 'Greet',
          description: 'Says hello.',
          arguments: const [McpPromptArgument('who', 'Name', required: true)],
          build: (args) => 'Hello ${args['who']}',
        ),
      ],
    );

Map<String, Object?> request(String method,
        [Map<String, Object?>? params, Object id = 1]) =>
    {
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      if (params != null) 'params': params,
    };

Map<String, Object?> modernMeta([String version = '2026-07-28']) => {
      'io.modelcontextprotocol/protocolVersion': version,
      'io.modelcontextprotocol/clientCapabilities': <String, Object?>{},
    };

void main() {
  late McpServer s;
  setUp(() => s = server());

  Future<Map<String, Object?>> result(Map<String, Object?> message) async {
    final response = (await s.handle(message))!;
    expect(response['error'], isNull, reason: '$response');
    return (response['result'] as Map).cast<String, Object?>();
  }

  Future<Map<String, Object?>> error(Object? message) async =>
      ((await s.handle(message))!['error'] as Map).cast<String, Object?>();

  group('legacy handshake', () {
    test('initialize echoes a supported version and describes the server',
        () async {
      final r = await result(request('initialize', {
        'protocolVersion': '2025-06-18',
        'capabilities': {},
        'clientInfo': {'name': 'kiro', 'version': '1'},
      }));
      expect(r['protocolVersion'], '2025-06-18');
      expect(r['serverInfo'],
          {'name': 'test', 'title': 'Test', 'version': '1.0.0'});
      expect(r['instructions'], 'Use echo.');
      expect(
          (r['capabilities'] as Map).keys, containsAll(['tools', 'prompts']));
      expect(r.containsKey('resultType'), isFalse);
    });

    test('an unknown version gets the newest legacy version', () async {
      final r = await result(
          request('initialize', {'protocolVersion': '1999-01-01'}));
      expect(r['protocolVersion'], McpServer.legacyVersions.first);
    });

    test('notifications get no response', () async {
      expect(
          await s.handle(
              {'jsonrpc': '2.0', 'method': 'notifications/initialized'}),
          isNull);
      expect(
          await s.handle({
            'jsonrpc': '2.0',
            'method': 'notifications/cancelled',
            'params': {'requestId': 3}
          }),
          isNull);
    });
  });

  group('modern requests', () {
    test('list results carry the required caching hints', () async {
      for (final method in ['server/discover', 'tools/list', 'prompts/list']) {
        final r = await result(request(method, {'_meta': modernMeta()}));
        expect(r['ttlMs'], isA<int>().having((t) => t >= 0, '>= 0', isTrue),
            reason: method);
        expect(r['cacheScope'], 'public', reason: method);
      }
      final call = await result(request('tools/call', {
        '_meta': modernMeta(),
        'name': 'echo',
        'arguments': {'text': 'hi'},
      }));
      expect(call.containsKey('ttlMs'), isFalse);
      final legacy = await result(request('tools/list'));
      expect(legacy.containsKey('ttlMs'), isFalse);
    });

    test('server/discover lists versions, capabilities and server info',
        () async {
      final r =
          await result(request('server/discover', {'_meta': modernMeta()}));
      expect(r['supportedVersions'], ['2026-07-28']);
      expect(r['resultType'], 'complete');
      expect((r['_meta'] as Map)['io.modelcontextprotocol/serverInfo'],
          containsPair('name', 'test'));
    });

    test('an unsupported version is rejected with the supported list',
        () async {
      final e = await error(
          request('tools/list', {'_meta': modernMeta('2099-01-01')}));
      expect(e['code'], -32022);
      expect((e['data'] as Map)['supported'], contains('2026-07-28'));
      expect((e['data'] as Map)['requested'], '2099-01-01');
    });

    test('missing client capabilities is invalid params', () async {
      final e = await error(request('tools/list', {
        '_meta': {'io.modelcontextprotocol/protocolVersion': '2026-07-28'}
      }));
      expect(e['code'], -32602);
    });

    test('tool calls work and are marked complete', () async {
      final r = await result(request('tools/call', {
        '_meta': modernMeta(),
        'name': 'echo',
        'arguments': {'text': 'hi'},
      }));
      expect(r['resultType'], 'complete');
      expect(r['content'], [
        {'type': 'text', 'text': 'hi'}
      ]);
    });
  });

  group('tools', () {
    test('tools/list is deterministic and carries annotations', () async {
      final a = await result(request('tools/list'));
      final b = await result(request('tools/list'));
      expect(a, b);
      final tools = (a['tools'] as List).cast<Map>();
      expect(tools.map((t) => t['name']), ['echo', 'boom']);
      expect((tools.first['annotations'] as Map)['readOnlyHint'], isTrue);
    });

    test('invalid arguments come back as a tool error the model can fix',
        () async {
      final r = await result(request('tools/call', {
        'name': 'echo',
        'arguments': {
          'times': 'two',
          'extra': 1,
          'mode': 'quiet',
          'confirmed': false
        },
      }));
      expect(r['isError'], isTrue);
      final text = ((r['content'] as List).single as Map)['text'] as String;
      expect(text, contains('"text" is required'));
      expect(text, contains('"times" must be a integer'));
      expect(text, contains('unknown argument "extra"'));
      expect(text, contains('"mode" must be one of plain, loud'));
      expect(text, contains('"confirmed" must be true'));
    });

    test('an empty string fails minLength', () async {
      final r = await result(request('tools/call', {
        'name': 'echo',
        'arguments': {'text': '  '}
      }));
      expect(r['isError'], isTrue);
    });

    test('a failing handler is a tool error, not a crash', () async {
      final r = await result(
          request('tools/call', {'name': 'boom', 'arguments': {}}));
      expect(r['isError'], isTrue);
      expect(((r['content'] as List).single as Map)['text'], contains('kaput'));
    });

    test('an unknown tool is a protocol error', () async {
      final e = await error(request('tools/call', {'name': 'nope'}));
      expect(e['code'], -32602);
    });
  });

  group('prompts', () {
    test('list and get', () async {
      final list = await result(request('prompts/list'));
      expect(((list['prompts'] as List).single as Map)['name'], 'greet');
      final got = await result(request('prompts/get', {
        'name': 'greet',
        'arguments': {'who': 'Ana'}
      }));
      final message = (got['messages'] as List).single as Map;
      expect(message['role'], 'user');
      expect((message['content'] as Map)['text'], 'Hello Ana');
    });

    test('a missing required argument is invalid params', () async {
      final e = await error(request('prompts/get', {'name': 'greet'}));
      expect(e['code'], -32602);
    });
  });

  group('malformed input', () {
    test('parse error', () async {
      final r = (await s.handleLine('{not json'))!;
      expect((r['error'] as Map)['code'], -32700);
      expect(r['id'], isNull);
    });

    test('batches, missing method and unknown methods', () async {
      expect((await error([request('ping')]))['code'], -32600);
      expect((await error({'jsonrpc': '2.0', 'id': 1}))['code'], -32600);
      expect((await error(request('resources/list')))['code'], -32601);
    });

    test('responses from the client are ignored', () async {
      expect(await s.handle({'jsonrpc': '2.0', 'id': 9, 'result': {}}), isNull);
    });

    test('ping', () async {
      expect(await result(request('ping')), isEmpty);
    });
  });
}
