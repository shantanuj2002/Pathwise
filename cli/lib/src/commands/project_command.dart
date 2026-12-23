import 'package:args/command_runner.dart';

import '../analyzer/analysis_engine.dart';
import '../analyzer/model/analysis_result.dart';
import '../analyzer/web_analyzer_runner.dart';

import '../project/app_project.dart';
import '../project/pathwise_config.dart';
import '../util/json_files.dart';

/// A Flutter project that has been through `pathwise init`.
class InitializedProject {
  const InitializedProject(this.project, this.config);

  final AppProject project;
  final PathwiseConfig config;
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
  /// parent (`pathwise events -p path show name`), else the default.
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

  /// Loads and validates the target project. Throws `PathwiseException`.
  AppProject loadProject() => AppProject.load(projectPath);

  /// Like [loadProject], and also requires `.pathwise/config.json`.
  InitializedProject loadInitialized() => loadInitializedProject(projectPath);
}

/// Analyzes [project]: Flutter apps with the Dart analyzer, React apps with
/// the web analyzer (`cli/analyzers/web`).
AnalysisResult analyzeApp(InitializedProject project) {
  final config = project.config;
  if (config.framework.isWeb) {
    return WebAnalyzerRunner().analyze(project.project.paths.projectRoot);
  }
  return AnalysisEngine(
    paths: project.project.paths,
    sourceDir: config.sourceDir,
    exclude: config.exclude,
  ).analyze();
}

/// Loads the app at [projectPath] and its `.pathwise/config.json`.
/// Throws `PathwiseException` when either is missing or invalid.
InitializedProject loadInitializedProject(String projectPath) {
  final project = AppProject.load(projectPath);
  final paths = project.paths;
  if (!paths.configFile.existsSync()) {
    throw PathwiseException(
        'Pathwise is not initialized in ${paths.projectRoot}. Run: pathwise init --project-path ${paths.projectRoot}');
  }
  final config = PathwiseConfig.fromJson(readJsonObject(paths.configFile),
      origin: paths.config);
  return InitializedProject(project, config);
}
