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
              'Default app folder when a tool call does not pass project_path. '
              'Defaults to the current directory.',
          valueHelp: 'path')
      ..addOption('sdk-path',
          help:
              'Suggest a local copy of the pathwise package instead of the published one '
              '(for developing Pathwise). Defaults to \$PATHWISE_SDK_PATH; otherwise apps get '
              'pathwise from pub.dev.',
          valueHelp: 'path')
      ..addOption('web-sdk-path',
          help:
              'Suggest a local pathwise-web (a folder, or a .tgz made with npm pack) to React and '
              'Next.js apps instead of the npm package (for developing Pathwise). Defaults to '
              '\$PATHWISE_WEB_SDK_PATH.',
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
      sdkPath: (args['sdk-path'] as String?) ?? localSdkFromEnvironment(),
      webSdkPath: _absolute(args['web-sdk-path'] as String?) ??
          localSdkFromEnvironment('PATHWISE_WEB_SDK_PATH'),
      clock: clock,
      log: stderr,
    ).build();
    stderr.writeln('pathwise mcp: ready (stdio)');
    await server.serve(stdin, stdout.writeln);
    await stdout.flush();
    return 0;
  }

  /// `$PATHWISE_SDK_PATH`, when set. Apps otherwise use the published
  /// package, even when this program runs from a checkout of the repository.
  static String? localSdkFromEnvironment(
          [String variable = 'PATHWISE_SDK_PATH']) =>
      _absolute(Platform.environment[variable]);

  static String? _absolute(String? path) {
    if (path == null || path.trim().isEmpty) return null;
    return p.normalize(p.absolute(path));
  }
}
