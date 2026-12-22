import 'dart:io';

import 'package:yaml/yaml.dart';

import '../util/json_files.dart';
import 'pathwise_paths.dart';

/// Facts about the target Flutter project read from its `pubspec.yaml`.
class FlutterProject {
  FlutterProject({required this.paths, required this.name});

  final PathwisePaths paths;

  /// Package name from pubspec; also the default application id.
  final String name;

  /// Reads `pubspec.yaml` under [projectPath]. Throws [PathwiseException] when
  /// the directory is not a Flutter project.
  factory FlutterProject.load(String projectPath) {
    final dir = Directory(projectPath);
    if (!dir.existsSync()) {
      throw PathwiseException('Project path does not exist: $projectPath');
    }
    final paths = PathwisePaths(projectPath);
    final pubspecFile = File(paths.pubspec);
    if (!pubspecFile.existsSync()) {
      throw PathwiseException(
          'No pubspec.yaml in ${paths.projectRoot}. Pass the Flutter project root with --project-path.');
    }

    final Object? doc;
    try {
      doc = loadYaml(pubspecFile.readAsStringSync());
    } on YamlException catch (e) {
      throw PathwiseException('Cannot parse ${paths.pubspec}: ${e.message}');
    }
    if (doc is! Map) {
      throw PathwiseException('${paths.pubspec} is not a valid pubspec.');
    }

    final name = doc['name'];
    if (name is! String || name.isEmpty) {
      throw PathwiseException('${paths.pubspec} has no "name".');
    }

    final deps = doc['dependencies'];
    final usesFlutter = deps is Map &&
        deps['flutter'] is Map &&
        (deps['flutter'] as Map)['sdk'] == 'flutter';
    if (!usesFlutter) {
      throw PathwiseException(
          '${paths.pubspec} does not depend on the Flutter SDK. Pathwise supports Flutter apps only.');
    }

    return FlutterProject(paths: paths, name: name);
  }
}
