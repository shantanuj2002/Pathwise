import 'package:args/command_runner.dart';

import '../project/flutter_project.dart';
import '../project/journey_config.dart';
import '../util/json_files.dart';

/// A Flutter project that has been through `journey init`.
class InitializedProject {
  const InitializedProject(this.project, this.config);

  final FlutterProject project;
  final JourneyConfig config;
}

/// Base class for commands that operate on a target Flutter project.
abstract class ProjectCommand extends Command<int> {
  ProjectCommand({required this.out}) {
    argParser.addOption(
      'project-path',
      abbr: 'p',
      help: 'Root directory of the target Flutter project.',
      defaultsTo: '.',
      valueHelp: 'path',
    );
  }

  /// Where normal output goes. Injected so tests can capture it.
  final StringSink out;

  /// The `--project-path` given to this command, else the one given to its
  /// parent (`journey events -p path show name`), else the default.
  String get projectPath {
    final own = argResults!;
    if (own.wasParsed('project-path')) return own['project-path'] as String;
    final inherited = parent?.argResults;
    if (inherited != null &&
        inherited.options.contains('project-path') &&
        inherited.wasParsed('project-path')) {
      return inherited['project-path'] as String;
    }
    return own['project-path'] as String;
  }

  /// Loads and validates the target project. Throws `JourneyException`.
  FlutterProject loadProject() => FlutterProject.load(projectPath);

  /// Like [loadProject], and also requires `.journey/config.json`.
  InitializedProject loadInitialized() => loadInitializedProject(projectPath);
}

/// Loads the Flutter project at [projectPath] and its `.journey/config.json`.
/// Throws `JourneyException` when either is missing or invalid.
InitializedProject loadInitializedProject(String projectPath) {
  final project = FlutterProject.load(projectPath);
  final paths = project.paths;
  if (!paths.configFile.existsSync()) {
    throw JourneyException(
        'Journey Intelligence is not initialized in ${paths.projectRoot}. Run: journey init --project-path ${paths.projectRoot}');
  }
  final config = JourneyConfig.fromJson(readJsonObject(paths.configFile),
      origin: paths.config);
  return InitializedProject(project, config);
}
