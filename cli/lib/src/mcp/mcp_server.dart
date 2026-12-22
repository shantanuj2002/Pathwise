import 'dart:async';
import 'dart:convert';

/// Minimal Model Context Protocol server over newline-delimited JSON-RPC 2.0
/// (the stdio transport). Supports tools and prompts.
///
/// Speaks both protocol eras:
/// - legacy (`initialize` handshake), revisions 2024-11-05 to 2025-11-25,
///   which current clients (Kiro, Claude Code, Cursor) use;
/// - modern (per-request `_meta`, `server/discover`), revision 2026-07-28.
///
/// Requests are handled one at a time. Nothing but protocol messages is
/// written to the output; diagnostics go to [log] (stderr).
class McpServer {
  McpServer({
    required this.name,
    required this.title,
    required this.version,
    required this.instructions,
    required List<McpTool> tools,
    List<McpPrompt> prompts = const [],
    StringSink? log,
  })  : _tools = {for (final t in tools) t.name: t},
        _prompts = {for (final p in prompts) p.name: p},
        _log = log;

  final String name;
  final String title;
  final String version;
  final String instructions;
  final Map<String, McpTool> _tools;
  final Map<String, McpPrompt> _prompts;
  final StringSink? _log;

  static const legacyVersions = [
    '2025-11-25',
    '2025-06-18',
    '2025-03-26',
    '2024-11-05'
  ];
  static const modernVersions = ['2026-07-28'];

  static const _versionKey = 'io.modelcontextprotocol/protocolVersion';
  static const _capabilitiesKey = 'io.modelcontextprotocol/clientCapabilities';
  static const _serverInfoKey = 'io.modelcontextprotocol/serverInfo';

  /// Results that carry caching hints in the modern protocol.
  static const _cacheable = {'server/discover', 'tools/list', 'prompts/list'};
  static const _listTtlMs = 3600000;

  Map<String, Object?> get _serverInfo =>
      {'name': name, 'title': title, 'version': version};

  Map<String, Object?> get _capabilities => {
        'tools': {'listChanged': false},
        if (_prompts.isNotEmpty) 'prompts': {'listChanged': false},
      };

  /// Reads messages from [input] until it closes, writing responses with
  /// [write] (one JSON document per call, without the trailing newline).
  Future<void> serve(
      Stream<List<int>> input, void Function(String) write) async {
    final lines = input.transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      if (line.trim().isEmpty) continue;
      final response = await handleLine(line);
      if (response != null) write(jsonEncode(response));
    }
  }

  /// Handles one raw line. Returns the response, or null for notifications.
  Future<Map<String, Object?>?> handleLine(String line) async {
    final Object? message;
    try {
      message = jsonDecode(line);
    } on FormatException {
      return _error(null, -32700, 'Parse error');
    }
    return handle(message);
  }

  /// Handles one decoded message. Returns the response, or null for
  /// notifications and responses sent by the client.
  Future<Map<String, Object?>?> handle(Object? message) async {
    if (message is List) {
      return _error(null, -32600, 'Batch requests are not supported');
    }
    if (message is! Map) return _error(null, -32600, 'Invalid request');
    final id = message['id'];
    final method = message['method'];
    final hasId = message.containsKey('id');
    if (method == null &&
        (message.containsKey('result') || message.containsKey('error'))) {
      return null; // A response sent by the client; this server sends no requests.
    }
    if (message['jsonrpc'] != '2.0' || method is! String) {
      return hasId ? _error(id, -32600, 'Invalid request') : null;
    }
    if (id != null && id is! String && id is! num) {
      return _error(null, -32600, 'Invalid request id');
    }
    if (!hasId) return null; // Notification: initialized, cancelled, ...

    final rawParams = message['params'];
    if (rawParams != null && rawParams is! Map) {
      return _error(id, -32602, 'params must be an object');
    }
    final params = (rawParams as Map?)?.cast<String, Object?>() ?? const {};

    // Modern requests carry their protocol version in _meta.
    final meta = params['_meta'];
    final modernVersion = meta is Map ? meta[_versionKey] : null;
    final modern = modernVersion != null;
    if (modern) {
      if (modernVersion is! String || !modernVersions.contains(modernVersion)) {
        return _error(id, -32022, 'Unsupported protocol version', {
          'supported': [...modernVersions, ...legacyVersions],
          'requested': modernVersion,
        });
      }
      if ((meta as Map)[_capabilitiesKey] is! Map) {
        return _error(id, -32602, 'Missing _meta["$_capabilitiesKey"]');
      }
    }

    try {
      final result = await _dispatch(method, params);
      if (result == null) {
        return _error(id, -32601, 'Method not found: $method');
      }
      if (modern) {
        result['resultType'] = 'complete';
        result['_meta'] = {_serverInfoKey: _serverInfo};
        if (_cacheable.contains(method)) {
          // Required on these results since 2026-07-28. The lists are fixed
          // for the life of the process and hold no user data.
          result['ttlMs'] = _listTtlMs;
          result['cacheScope'] = 'public';
        }
      }
      return {'jsonrpc': '2.0', 'id': id, 'result': result};
    } on McpProtocolError catch (e) {
      return _error(id, e.code, e.message);
    } on Object catch (e, st) {
      _log?.writeln('pathwise mcp: internal error in $method: $e\n$st');
      return _error(id, -32603, 'Internal error: $e');
    }
  }

  Future<Map<String, Object?>?> _dispatch(
      String method, Map<String, Object?> params) async {
    switch (method) {
      case 'initialize':
        final requested = params['protocolVersion'];
        return {
          'protocolVersion': legacyVersions.contains(requested)
              ? requested
              : legacyVersions.first,
          'capabilities': _capabilities,
          'serverInfo': _serverInfo,
          'instructions': instructions,
        };
      case 'server/discover':
        return {
          'supportedVersions': modernVersions,
          'capabilities': _capabilities,
          'instructions': instructions,
        };
      case 'ping':
        return {};
      case 'tools/list':
        return {
          'tools': [for (final t in _tools.values) t.toJson()]
        };
      case 'tools/call':
        return _callTool(params);
      case 'prompts/list':
        return {
          'prompts': [for (final p in _prompts.values) p.toJson()]
        };
      case 'prompts/get':
        return _getPrompt(params);
      default:
        return null;
    }
  }

  Future<Map<String, Object?>> _callTool(Map<String, Object?> params) async {
    final name = params['name'];
    final tool = name is String ? _tools[name] : null;
    if (tool == null) throw McpProtocolError(-32602, 'Unknown tool: $name');
    final rawArgs = params['arguments'];
    if (rawArgs != null && rawArgs is! Map) {
      throw const McpProtocolError(-32602, 'arguments must be an object');
    }
    final args = (rawArgs as Map?)?.cast<String, Object?>() ?? const {};

    final problems = validateArguments(tool.inputSchema, args);
    if (problems.isNotEmpty) {
      return ToolResult.error(
              'Invalid arguments for ${tool.name}:\n- ${problems.join('\n- ')}')
          .toJson();
    }
    _log?.writeln('pathwise mcp: ${tool.name} ${jsonEncode(args)}');
    try {
      return (await tool.handler(args)).toJson();
    } on Object catch (e) {
      return ToolResult.error('${tool.name} failed: $e').toJson();
    }
  }

  Map<String, Object?> _getPrompt(Map<String, Object?> params) {
    final name = params['name'];
    final prompt = name is String ? _prompts[name] : null;
    if (prompt == null) throw McpProtocolError(-32602, 'Unknown prompt: $name');
    final rawArgs = params['arguments'];
    final args = rawArgs is Map
        ? {for (final e in rawArgs.entries) '${e.key}': '${e.value}'}
        : <String, String>{};
    for (final a in prompt.arguments.where((a) => a.required)) {
      if ((args[a.name] ?? '').isEmpty) {
        throw McpProtocolError(-32602, 'Missing prompt argument: ${a.name}');
      }
    }
    return {
      'description': prompt.description,
      'messages': [
        {
          'role': 'user',
          'content': {'type': 'text', 'text': prompt.build(args)},
        }
      ],
    };
  }

  Map<String, Object?> _error(Object? id, int code, String message,
          [Object? data]) =>
      {
        'jsonrpc': '2.0',
        'id': id,
        'error': {
          'code': code,
          'message': message,
          if (data != null) 'data': data,
        },
      };
}

class McpProtocolError implements Exception {
  const McpProtocolError(this.code, this.message);
  final int code;
  final String message;
}

typedef ToolHandler = Future<ToolResult> Function(Map<String, Object?> args);

class McpTool {
  const McpTool({
    required this.name,
    required this.title,
    required this.description,
    required this.inputSchema,
    required this.handler,
    this.readOnly = false,
    this.idempotent = false,
  });

  final String name;
  final String title;
  final String description;
  final Map<String, Object?> inputSchema;
  final ToolHandler handler;
  final bool readOnly;
  final bool idempotent;

  Map<String, Object?> toJson() => {
        'name': name,
        'title': title,
        'description': description,
        'inputSchema': inputSchema,
        'annotations': {
          'title': title,
          'readOnlyHint': readOnly,
          'destructiveHint': false,
          'idempotentHint': idempotent,
          'openWorldHint': false,
        },
      };
}

class ToolResult {
  const ToolResult(this.text, {this.isError = false, this.structured});
  const ToolResult.error(this.text)
      : isError = true,
        structured = null;

  final String text;
  final bool isError;
  final Map<String, Object?>? structured;

  Map<String, Object?> toJson() => {
        'content': [
          {'type': 'text', 'text': text}
        ],
        if (structured != null) 'structuredContent': structured,
        'isError': isError,
      };
}

class McpPromptArgument {
  const McpPromptArgument(this.name, this.description, {this.required = false});
  final String name;
  final String description;
  final bool required;

  Map<String, Object?> toJson() =>
      {'name': name, 'description': description, 'required': required};
}

class McpPrompt {
  const McpPrompt({
    required this.name,
    required this.title,
    required this.description,
    required this.build,
    this.arguments = const [],
  });

  final String name;
  final String title;
  final String description;
  final List<McpPromptArgument> arguments;
  final String Function(Map<String, String> args) build;

  Map<String, Object?> toJson() => {
        'name': name,
        'title': title,
        'description': description,
        'arguments': [for (final a in arguments) a.toJson()],
      };
}

/// Checks [args] against the subset of JSON Schema the tools use: an object
/// with `properties`, `required` and `additionalProperties: false`; property
/// types `string`, `boolean`, `integer`, `number` and `array` of strings;
/// `enum`, `const` and `minLength`.
List<String> validateArguments(
    Map<String, Object?> schema, Map<String, Object?> args) {
  final problems = <String>[];
  final properties =
      (schema['properties'] as Map?)?.cast<String, Object?>() ?? const {};
  for (final name in (schema['required'] as List?) ?? const []) {
    if (!args.containsKey(name) || args[name] == null) {
      problems.add('"$name" is required');
    }
  }
  for (final entry in args.entries) {
    final spec = (properties[entry.key] as Map?)?.cast<String, Object?>();
    if (spec == null) {
      if (schema['additionalProperties'] == false) {
        problems.add('unknown argument "${entry.key}"');
      }
      continue;
    }
    final value = entry.value;
    if (value == null) continue;
    final problem = _checkValue(entry.key, spec, value);
    if (problem != null) problems.add(problem);
  }
  return problems;
}

String? _checkValue(String name, Map<String, Object?> spec, Object value) {
  final ok = switch (spec['type']) {
    'string' => value is String,
    'boolean' => value is bool,
    'integer' =>
      value is int || (value is double && value == value.roundToDouble()),
    'number' => value is num,
    'array' => value is List && value.every((v) => v is String),
    _ => true,
  };
  if (!ok) {
    final expected =
        spec['type'] == 'array' ? 'a list of strings' : 'a ${spec['type']}';
    return '"$name" must be $expected';
  }
  final allowed = spec['enum'];
  if (allowed is List && !allowed.contains(value)) {
    return '"$name" must be one of ${allowed.join(', ')}';
  }
  if (spec.containsKey('const') && spec['const'] != value) {
    return '"$name" must be ${jsonEncode(spec['const'])}';
  }
  final minLength = spec['minLength'];
  if (minLength is int && value is String && value.trim().length < minLength) {
    return '"$name" must not be empty';
  }
  return null;
}
