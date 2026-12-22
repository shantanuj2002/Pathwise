import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../analyzer/support.dart';

/// Starts `pathwise mcp` as a real subprocess, as Kiro or Claude Code would,
/// and checks that stdout carries only protocol messages.
void main() {
  test('stdio session: initialize, list tools, call a tool, exit on EOF',
      () async {
    final project = copyDirectory(
      Directory(fixturePath),
      Directory(p.join(
          Directory.systemTemp.createTempSync('pathwise_mcp_proc_').path,
          'app')),
    );
    addTearDown(() => cleanup(project));

    final process = await Process.start(
      Platform.resolvedExecutable,
      ['run', p.join('bin', 'pathwise.dart'), 'mcp'],
      workingDirectory: Directory.current.path,
    );
    final lines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .asBroadcastStream();
    final stderrText = StringBuffer();
    process.stderr.transform(utf8.decoder).listen(stderrText.write);

    Future<Map<String, dynamic>> send(Map<String, Object?> message) async {
      final next = lines.first.timeout(const Duration(seconds: 60));
      process.stdin.writeln(jsonEncode(message));
      final line = await next;
      return jsonDecode(line) as Map<String, dynamic>; // Fails if not JSON.
    }

    final init = await send({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {
        'protocolVersion': '2025-06-18',
        'capabilities': {},
        'clientInfo': {'name': 'test', 'version': '1'},
      },
    });
    expect((init['result'] as Map)['protocolVersion'], '2025-06-18');
    process.stdin.writeln(
        jsonEncode({'jsonrpc': '2.0', 'method': 'notifications/initialized'}));

    final tools =
        await send({'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'});
    expect(((tools['result'] as Map)['tools'] as List), hasLength(15));

    final setup = await send({
      'jsonrpc': '2.0',
      'id': 3,
      'method': 'tools/call',
      'params': {
        'name': 'setup_project',
        'arguments': {'project_path': project.path},
      },
    });
    final result = setup['result'] as Map;
    expect(result['isError'], isFalse,
        reason: '${result['content']}\n$stderrText');

    // Everything else the server printed must have gone to stderr.
    final extra = <String>[];
    final sub = lines.listen(extra.add);
    await process.stdin.close();
    final code = await process.exitCode.timeout(const Duration(seconds: 30));
    await sub.cancel();
    expect(code, 0);
    expect(extra, isEmpty, reason: 'stdout must carry protocol messages only');
    expect(stderrText.toString(), contains('pathwise mcp: setup_project'));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
