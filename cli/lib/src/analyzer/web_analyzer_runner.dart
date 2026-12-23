import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../util/json_files.dart';
import 'model/analysis_json.dart';
import 'model/analysis_result.dart';

/// Runs the web analyzer (`cli/analyzers/web`, a Node.js program) on a React
/// app and reads its report.
class WebAnalyzerRunner {
  WebAnalyzerRunner({String? script, String? node})
      : _script = script,
        _node = node;

  final String? _script;
  final String? _node;

  /// `$PATHWISE_WEB_ANALYZER`, else `analyzers/web/dist/cli.js` found by
  /// walking up from this program (works for `dart run`, `dart test` and a
  /// binary in `cli/build/`).
  static String? locateScript() {
    final fromEnv = Platform.environment['PATHWISE_WEB_ANALYZER'];
    if (fromEnv != null && fromEnv.trim().isNotEmpty) {
      return p.normalize(p.absolute(fromEnv));
    }
    final starts = <String>[
      if (Platform.script.scheme == 'file')
        p.dirname(Platform.script.toFilePath()),
      p.dirname(Platform.resolvedExecutable),
      Directory.current.path,
    ];
    for (final start in starts) {
      var dir = start;
      for (var i = 0; i < 6; i++) {
        for (final candidate in [
          p.join(dir, 'analyzers', 'web', 'dist', 'cli.js'),
          p.join(dir, 'cli', 'analyzers', 'web', 'dist', 'cli.js'),
        ]) {
          if (File(candidate).existsSync()) return p.normalize(candidate);
        }
        final parent = p.dirname(dir);
        if (parent == dir) break;
        dir = parent;
      }
    }
    return null;
  }

  /// `$PATHWISE_NODE`, else `node` on PATH, else the usual install folders.
  /// Apps started from the Dock (Kiro, Cursor) often have a short PATH that
  /// misses Homebrew and nvm.
  static String? locateNode() {
    final fromEnv = Platform.environment['PATHWISE_NODE'];
    if (fromEnv != null && fromEnv.trim().isNotEmpty) return fromEnv;
    final names = Platform.isWindows ? ['node.exe'] : ['node'];
    final path = Platform.environment['PATH'] ?? '';
    for (final dir in path.split(Platform.isWindows ? ';' : ':')) {
      for (final name in names) {
        final f = File(p.join(dir, name));
        if (dir.isNotEmpty && f.existsSync()) return f.path;
      }
    }
    final home = Platform.environment['HOME'] ?? '';
    final candidates = <String>[
      '/opt/homebrew/bin/node',
      '/usr/local/bin/node',
      '/usr/bin/node',
      if (Platform.isWindows) r'C:\Program Files\nodejs\node.exe',
    ];
    final nvm = Directory(p.join(home, '.nvm', 'versions', 'node'));
    if (home.isNotEmpty && nvm.existsSync()) {
      final versions = nvm
          .listSync()
          .whereType<Directory>()
          .map((d) => d.path)
          .toList()
        ..sort();
      for (final v in versions.reversed) {
        candidates.add(p.join(v, 'bin', 'node'));
      }
    }
    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    return null;
  }

  AnalysisResult analyze(String projectRoot) {
    final script = _script ?? locateScript();
    if (script == null) {
      throw PathwiseException(
          'The web analyzer is not built. In the Pathwise repository run: '
          'cd cli/analyzers/web && npm install && npm run build '
          '(or set PATHWISE_WEB_ANALYZER to its dist/cli.js).');
    }
    final node = _node ?? locateNode();
    if (node == null) {
      throw PathwiseException(
          'Node.js was not found. Install it from https://nodejs.org (or set PATHWISE_NODE to the node program).');
    }
    final ProcessResult result;
    try {
      result = Process.runSync(node, [script, projectRoot],
          stdoutEncoding: utf8, stderrEncoding: utf8);
    } on ProcessException catch (e) {
      throw PathwiseException('Could not run Node.js ($node): ${e.message}');
    }
    if (result.exitCode != 0) {
      final message = (result.stderr as String).trim();
      throw PathwiseException(
          'The web analyzer failed${message.isEmpty ? '' : ': $message'}');
    }
    try {
      final json = jsonDecode(result.stdout as String);
      if (json is! Map) {
        throw const FormatException('the report is not a JSON object');
      }
      return analysisResultFromJson(json.cast<String, dynamic>());
    } on FormatException catch (e) {
      throw PathwiseException(
          'The web analyzer wrote a report Pathwise cannot read: ${e.message}');
    }
  }
}
