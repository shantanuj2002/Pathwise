import 'dart:io';

import 'package:yaml/yaml.dart';

import '../util/json_files.dart';
import 'journey_paths.dart';

/// Facts about the target Flutter project read from its `pubspec.yaml`.
class FlutterProject {
  FlutterProject({required this.paths, required this.name});

  final JourneyPaths paths;

  /// Package name from pubspec; also the default application id.
  final String name;

  /// Reads `pubspec.yaml` under [projectPath]. Throws [JourneyException] when
  /// the directory is not a Flutter project.
  factory FlutterProject.load(String projectPath) {
    final dir = Directory(projectPath);
    if (!dir.existsSync()) {
      throw JourneyException('Project path does not exist: $projectPath');
    }
    final paths = JourneyPaths(projectPath);
    final pubspecFile = File(paths.pubspec);
    if (!pubspecFile.existsSync()) {
      throw JourneyException(
          'No pubspec.yaml in ${paths.projectRoot}. Pass the Flutter project root with --project-path.');
    }

    final Object? doc;
    try {
      doc = loadYaml(pubspecFile.readAsStringSync());
    } on YamlException catch (e) {
      throw JourneyException('Cannot parse ${paths.pubspec}: ${e.message}');
    }
    if (doc is! Map) {
      throw JourneyException('${paths.pubspec} is not a valid pubspec.');
    }

    final name = doc['name'];
    if (name is! String || name.isEmpty) {
      throw JourneyException('${paths.pubspec} has no "name".');
    }

    final deps = doc['dependencies'];
    final usesFlutter = deps is Map &&
        deps['flutter'] is Map &&
        (deps['flutter'] as Map)['sdk'] == 'flutter';
    if (!usesFlutter) {
      throw JourneyException(
          '${paths.pubspec} does not depend on the Flutter SDK. Journey Intelligence supports Flutter apps only.');
    }

    return FlutterProject(paths: paths, name: name);
  }
}
