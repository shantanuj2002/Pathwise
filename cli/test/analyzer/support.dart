import 'dart:io';

import 'package:pathwise_cli/pathwise_cli.dart';
import 'package:path/path.dart' as p;

/// Location of the sample Flutter project used as analyzer input.
String get fixturePath =>
    p.join(Directory.current.path, 'test', 'fixtures', 'sample_flutter_app');

const flutterPubspec = '''
name: sample_app
environment:
  sdk: ^3.5.0
dependencies:
  flutter:
    sdk: flutter
''';

/// Copies [source] to a fresh temp directory and returns the copy.
Directory copyDirectory(Directory source, Directory destination) {
  destination.createSync(recursive: true);
  for (final entity in source.listSync(recursive: false)) {
    final name = p.basename(entity.path);
    if (entity is Directory) {
      copyDirectory(entity, Directory(p.join(destination.path, name)));
    } else if (entity is File) {
      entity.copySync(p.join(destination.path, name));
    }
  }
  return destination;
}

/// Creates a temp Flutter project containing [files] (paths relative to the
/// project root). Caller deletes the returned directory's parent via [cleanup].
Directory makeProject(Map<String, String> files, {bool withPubspec = true}) {
  final root = Directory.systemTemp.createTempSync('pathwise_analyzer_test_');
  final project = Directory(p.join(root.path, 'app'))..createSync();
  if (withPubspec) {
    File(p.join(project.path, 'pubspec.yaml'))
        .writeAsStringSync(flutterPubspec);
  }
  files.forEach((path, content) {
    final file = File(p.join(project.path, path));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  });
  return project;
}

void cleanup(Directory project) => project.parent.deleteSync(recursive: true);

AnalysisResult analyzeProject(Directory project,
    {String sourceDir = 'lib', List<String> exclude = const []}) {
  return AnalysisEngine(
    paths: PathwisePaths(project.path),
    sourceDir: sourceDir,
    exclude: exclude,
  ).analyze();
}

/// Analyzes an in-memory project made of [libFiles] (keys relative to `lib/`).
AnalysisResult analyzeSource(Map<String, String> libFiles) {
  final project =
      makeProject({for (final e in libFiles.entries) 'lib/${e.key}': e.value});
  try {
    return analyzeProject(project);
  } finally {
    cleanup(project);
  }
}

/// 1-based line of the first line of [content] containing [snippet].
int lineOf(String content, String snippet, {int occurrence = 1}) {
  var seen = 0;
  final lines = content.split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].contains(snippet) && ++seen == occurrence) return i + 1;
  }
  throw StateError('"$snippet" (occurrence $occurrence) not found');
}

/// 1-based column of [snippet] within the first line that contains it.
int columnOf(String content, String snippet) {
  final line = content.split('\n').firstWhere((l) => l.contains(snippet));
  return line.indexOf(snippet) + 1;
}

String readFixture(String relativePath) =>
    File(p.join(fixturePath, relativePath)).readAsStringSync();

/// Full content of every file under [dir], keyed by relative path.
Map<String, String> snapshot(Directory dir) => {
      for (final f in dir.listSync(recursive: true).whereType<File>())
        p.relative(f.path, from: dir.path): f.readAsStringSync(),
    };
