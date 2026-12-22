import 'dart:io';

import 'package:path/path.dart' as p;

/// Locations of every file and directory Pathwise uses inside a
/// target project. Pure path computation; performs no I/O.
class PathwisePaths {
  PathwisePaths(String projectRoot)
      : projectRoot = p.normalize(p.absolute(projectRoot));

  final String projectRoot;

  String get pubspec => p.join(projectRoot, 'pubspec.yaml');
  String get pathwiseDir => p.join(projectRoot, '.pathwise');
  String get config => p.join(pathwiseDir, 'config.json');
  String get manifest => p.join(pathwiseDir, 'manifest.json');
  String get pendingManifest => p.join(pathwiseDir, 'manifest.pending.json');
  String get analysisReport => p.join(pathwiseDir, 'analysis-report.json');
  String get eventConfig => p.join(pathwiseDir, 'event-config.json');
  String get eventsDoc => p.join(pathwiseDir, 'EVENTS.md');
  String get unresolvedDoc => p.join(pathwiseDir, 'UNRESOLVED.md');
  String get agentGuide => p.join(pathwiseDir, 'AGENT_GUIDE.md');
  String get trackingPlan => p.join(pathwiseDir, 'TRACKING_PLAN.md');
  String get gitignore => p.join(pathwiseDir, '.gitignore');
  String get dataDir => p.join(pathwiseDir, 'data');
  String get eventsDir => p.join(dataDir, 'events');
  String get sessionsDir => p.join(dataDir, 'sessions');
  String get journeysDir => p.join(dataDir, 'journeys');
  String get reportsDir => p.join(pathwiseDir, 'reports');

  /// Directories created by `pathwise init`.
  List<String> get directories =>
      [pathwiseDir, dataDir, eventsDir, sessionsDir, journeysDir, reportsDir];

  File get configFile => File(config);
  File get eventConfigFile => File(eventConfig);
  File get eventsDocFile => File(eventsDoc);
  File get unresolvedDocFile => File(unresolvedDoc);
  File get agentGuideFile => File(agentGuide);
  File get trackingPlanFile => File(trackingPlan);
  File get manifestFile => File(manifest);
  File get pendingManifestFile => File(pendingManifest);
  File get analysisReportFile => File(analysisReport);

  /// [path] relative to the project root, with forward slashes.
  String relative(String path) =>
      p.posix.joinAll(p.split(p.relative(path, from: projectRoot)));
}
