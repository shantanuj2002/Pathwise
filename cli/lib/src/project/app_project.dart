import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../util/json_files.dart';
import 'pathwise_paths.dart';

/// What kind of app a project is.
enum AppFramework {
  flutter('flutter'),
  nextjs('nextjs'),
  reactRouter('react-router'),
  react('react');

  const AppFramework(this.json);
  final String json;

  bool get isWeb => this != flutter;

  static AppFramework? tryParse(Object? value) {
    for (final f in values) {
      if (f.json == value) return f;
    }
    return null;
  }
}

/// Facts about the target app: a Flutter app (`pubspec.yaml`) or a React
/// web app (`package.json` with `react`).
class AppProject {
  AppProject({
    required this.paths,
    required this.name,
    this.framework = AppFramework.flutter,
  });

  final PathwisePaths paths;

  /// Package name, snake_cased; also the default application id.
  final String name;
  final AppFramework framework;

  /// Reads `pubspec.yaml` or `package.json` under [projectPath]. Throws
  /// [PathwiseException] when the directory is neither a Flutter app nor a
  /// React app.
  factory AppProject.load(String projectPath) {
    final dir = Directory(projectPath);
    if (!dir.existsSync()) {
      throw PathwiseException('Project path does not exist: $projectPath');
    }
    final paths = PathwisePaths(projectPath);
    final pubspecFile = File(paths.pubspec);
    final packageFile = File(p.join(paths.projectRoot, 'package.json'));
    if (pubspecFile.existsSync()) {
      return _loadFlutter(paths, pubspecFile,
          webFallback: packageFile.existsSync() ? packageFile : null);
    }
    if (packageFile.existsSync()) return _loadWeb(paths, packageFile);
    throw PathwiseException(
        'No pubspec.yaml (Flutter) or package.json (React, Next.js) in ${paths.projectRoot}. '
        'Pass the app folder with --project-path.');
  }

  static AppProject _loadFlutter(PathwisePaths paths, File pubspecFile,
      {File? webFallback}) {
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
      if (webFallback != null) return _loadWeb(paths, webFallback);
      throw PathwiseException(
          '${paths.pubspec} does not depend on the Flutter SDK. Pathwise supports Flutter, React and Next.js apps.');
    }
    return AppProject(paths: paths, name: name);
  }

  static AppProject _loadWeb(PathwisePaths paths, File packageFile) {
    final Object? json;
    try {
      json = jsonDecode(packageFile.readAsStringSync());
    } on FormatException catch (e) {
      throw PathwiseException('Cannot parse ${packageFile.path}: ${e.message}');
    }
    if (json is! Map) {
      throw PathwiseException('${packageFile.path} is not a JSON object.');
    }
    final deps = {
      ...?(json['dependencies'] as Map?),
      ...?(json['devDependencies'] as Map?),
    };
    if (!deps.containsKey('react')) {
      throw PathwiseException(
          '${packageFile.path} does not depend on react. Pathwise supports Flutter, React and Next.js apps.');
    }
    final framework = deps.containsKey('next')
        ? AppFramework.nextjs
        : (deps.containsKey('react-router-dom') ||
                deps.containsKey('react-router') ||
                deps.containsKey('@tanstack/react-router'))
            ? AppFramework.reactRouter
            : AppFramework.react;
    return AppProject(
      paths: paths,
      name: applicationIdFor(json['name'] as String?, paths.projectRoot),
      framework: framework,
    );
  }

  /// `next-shop` gives `next_shop`, `@acme/web-app` gives `acme_web_app`.
  /// Falls back to the folder name.
  static String applicationIdFor(String? packageName, String projectRoot) {
    String snake(String s) => s
        .replaceAll(RegExp(r'([a-z0-9])([A-Z])'), r'$1_$2')
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    for (final candidate in [packageName ?? '', p.basename(projectRoot)]) {
      final id = snake(candidate);
      if (RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(id)) return id;
    }
    return 'web_app';
  }
}
