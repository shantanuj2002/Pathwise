import '../util/json_files.dart';
import 'app_project.dart';

/// Contents of `.pathwise/config.json`.
class PathwiseConfig {
  PathwiseConfig({
    required this.applicationId,
    required this.applicationName,
    this.sourceDir = 'lib',
    this.exclude = defaultExclude,
    this.schemaVersion = currentSchemaVersion,
    this.framework = AppFramework.flutter,
  });

  /// Settings for a new project of [framework].
  factory PathwiseConfig.forProject(AppProject project) =>
      project.framework.isWeb
          ? PathwiseConfig(
              applicationId: project.name,
              applicationName: project.name,
              sourceDir: '.',
              exclude: const [],
              framework: project.framework,
            )
          : PathwiseConfig(
              applicationId: project.name, applicationName: project.name);

  static const currentSchemaVersion = '1.0';
  static const defaultExclude = ['**/*.g.dart', '**/*.freezed.dart'];

  final String schemaVersion;
  final String applicationId;
  final String applicationName;

  /// Directory (relative to the project root) scanned by the analyzer.
  final String sourceDir;

  /// Glob patterns, relative to the project root, skipped by the analyzer.
  final List<String> exclude;

  /// `flutter`, or a web framework analyzed by `cli/analyzers/web`.
  final AppFramework framework;

  Map<String, dynamic> toJson() => {
        'schema_version': schemaVersion,
        'application': {
          'id': applicationId,
          'name': applicationName,
          'framework': framework.json,
        },
        'project': {
          'source_dir': sourceDir,
          'exclude': exclude,
        },
      };

  /// Parses and validates [json]. Throws [PathwiseException] naming [origin]
  /// (a file path) on any problem.
  factory PathwiseConfig.fromJson(Map<String, dynamic> json,
      {required String origin}) {
    Never fail(String problem) =>
        throw PathwiseException('Invalid config $origin: $problem');

    final version = json['schema_version'];
    if (version is! String || !RegExp(r'^1\.\d+$').hasMatch(version)) {
      fail('unsupported or missing "schema_version" (expected 1.x)');
    }

    final app = json['application'];
    if (app is! Map) fail('missing "application" object');
    final id = app['id'];
    if (id is! String || !RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(id)) {
      fail('"application.id" must be lowercase snake_case');
    }
    final name = app['name'];
    if (name is! String || name.isEmpty) {
      fail('"application.name" must be a non-empty string');
    }
    final framework = AppFramework.tryParse(app['framework']);
    if (framework == null) {
      fail('"application.framework" must be one of '
          '${AppFramework.values.map((f) => f.json).join(', ')}');
    }

    final project = json['project'];
    if (project is! Map) fail('missing "project" object');
    final sourceDir = project['source_dir'];
    if (sourceDir is! String || sourceDir.isEmpty) {
      fail('"project.source_dir" must be a non-empty string');
    }
    final exclude = project['exclude'];
    if (exclude is! List || exclude.any((e) => e is! String)) {
      fail('"project.exclude" must be a list of strings');
    }

    return PathwiseConfig(
      schemaVersion: version,
      applicationId: id,
      applicationName: name,
      sourceDir: sourceDir,
      exclude: List<String>.from(exclude),
      framework: framework,
    );
  }
}
