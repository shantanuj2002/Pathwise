import 'dart:io';

import 'package:path/path.dart' as p;

/// Locations of every file and directory Journey Intelligence uses inside a
/// target project. Pure path computation; performs no I/O.
class JourneyPaths {
  JourneyPaths(String projectRoot)
      : projectRoot = p.normalize(p.absolute(projectRoot));

  final String projectRoot;

  String get pubspec => p.join(projectRoot, 'pubspec.yaml');
  String get journeyDir => p.join(projectRoot, '.journey');
  String get config => p.join(journeyDir, 'config.json');
  String get manifest => p.join(journeyDir, 'manifest.json');
  String get pendingManifest => p.join(journeyDir, 'manifest.pending.json');
  String get analysisReport => p.join(journeyDir, 'analysis-report.json');
  String get eventConfig => p.join(journeyDir, 'event-config.json');
  String get eventsDoc => p.join(journeyDir, 'EVENTS.md');
  String get unresolvedDoc => p.join(journeyDir, 'UNRESOLVED.md');
  String get agentGuide => p.join(journeyDir, 'AGENT_GUIDE.md');
  String get trackingPlan => p.join(journeyDir, 'TRACKING_PLAN.md');
  String get gitignore => p.join(journeyDir, '.gitignore');
  String get dataDir => p.join(journeyDir, 'data');
  String get eventsDir => p.join(dataDir, 'events');
  String get sessionsDir => p.join(dataDir, 'sessions');
  String get journeysDir => p.join(dataDir, 'journeys');
  String get reportsDir => p.join(journeyDir, 'reports');

  /// Directories created by `journey init`.
  List<String> get directories =>
      [journeyDir, dataDir, eventsDir, sessionsDir, journeysDir, reportsDir];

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
