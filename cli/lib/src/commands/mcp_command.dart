import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../mcp/pathwise_mcp.dart';

/// `pathwise mcp`: runs the MCP server on stdin/stdout for AI assistants.
///
/// stdout carries protocol messages only. Diagnostics go to stderr.
class McpCommand extends Command<int> {
  McpCommand({this.clock}) {
    argParser
      ..addOption('project-path',
          abbr: 'p',
          help:
              'Default Flutter app folder when a tool call does not pass project_path. '
              'Defaults to the current directory.',
          valueHelp: 'path')
      ..addOption('sdk-path',
          help:
              'Folder of the pathwise Flutter package, used in setup instructions. '
              'Defaults to \$PATHWISE_SDK_PATH, then sdk/flutter next to this tool.',
          valueHelp: 'path');
  }

  final DateTime Function()? clock;

  @override
  String get name => 'mcp';

  @override
  String get description =>
      'Run the Model Context Protocol server (stdio) so AI assistants such as Kiro, Claude Code '
      'and Cursor can analyze the app and manage its events.';

  @override
  Future<int> run() async {
    final args = argResults!;
    final server = PathwiseMcp(
      defaultProjectPath: args['project-path'] as String?,
      sdkPath: (args['sdk-path'] as String?) ?? locateSdk(),
      clock: clock,
      log: stderr,
    ).build();
    stderr.writeln('pathwise mcp: ready (stdio)');
    await server.serve(stdin, stdout.writeln);
    await stdout.flush();
    return 0;
  }

  /// `$PATHWISE_SDK_PATH`, else an `sdk/flutter` folder holding `pathwise`
  /// found by walking up from this program (works for `dart run` and for a
  /// binary compiled into `cli/build/`).
  static String? locateSdk() {
    final fromEnv = Platform.environment['PATHWISE_SDK_PATH'];
    if (fromEnv != null && fromEnv.isNotEmpty) {
      return p.normalize(p.absolute(fromEnv));
    }
    final starts = <String>[
      if (Platform.script.scheme == 'file')
        p.dirname(Platform.script.toFilePath()),
      p.dirname(Platform.resolvedExecutable),
    ];
    for (final start in starts) {
      var dir = start;
      for (var i = 0; i < 5; i++) {
        final candidate = p.join(dir, 'sdk', 'flutter');
        final pubspec = File(p.join(candidate, 'pubspec.yaml'));
        if (pubspec.existsSync() &&
            pubspec.readAsStringSync().contains(
                RegExp(r'^name:\s*pathwise\s*$', multiLine: true))) {
          return p.normalize(candidate);
        }
        final parent = p.dirname(dir);
        if (parent == dir) break;
        dir = parent;
      }
    }
    return null;
  }
}
