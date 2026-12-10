import 'dart:io';

import '../events/event_config.dart';
import '../project/journey_config.dart';
import '../util/json_files.dart';
import 'project_command.dart';

/// Phase 2 scope: reports initialization and which artifacts exist.
/// Analysis and manifest details are added with later phases.
class StatusCommand extends ProjectCommand {
  StatusCommand({required super.out});

  @override
  String get name => 'status';

  @override
  String get description =>
      'Show Journey Intelligence status for a Flutter project.';

  @override
  Future<int> run() async {
    final project = loadProject();
    final paths = project.paths;

    if (!paths.configFile.existsSync()) {
      out.writeln('Project:     ${paths.projectRoot}');
      out.writeln('Initialized: no');
      out.writeln('Run: journey init --project-path ${paths.projectRoot}');
      return 0;
    }

    final config = JourneyConfig.fromJson(readJsonObject(paths.configFile),
        origin: paths.config);

    out.writeln('Project:     ${paths.projectRoot}');
    out.writeln('Initialized: yes');
    out.writeln('Application: ${config.applicationId}');
    out.writeln('');
    out.writeln('Approved manifest: ${_manifestSummary(paths.manifestFile)}');
    out.writeln(
        'Pending manifest:  ${_manifestSummary(paths.pendingManifestFile)}');
    out.writeln(
        'Analysis report:   ${paths.analysisReportFile.existsSync() ? 'present' : 'none'}');
    out.writeln(
        'Event config:      ${_eventConfigSummary(paths.eventConfigFile)}');
    out.writeln('Event files:       ${_countEventFiles(paths.eventsDir)}');
    return 0;
  }

  String _manifestSummary(File file) {
    if (!file.existsSync()) return 'none';
    try {
      final version = readJsonObject(file)['manifest_version'];
      return version == null ? 'present' : 'version $version';
    } on JourneyException {
      return 'present (unreadable)';
    }
  }

  int _countEventFiles(String dir) {
    final d = Directory(dir);
    if (!d.existsSync()) return 0;
    return d
        .listSync()
        .whereType<File>()
        .where(
            (f) => RegExp(r'events_\d{4}-\d{2}-\d{2}\.jsonl$').hasMatch(f.path))
        .length;
  }

  String _eventConfigSummary(File file) {
    if (!file.existsSync()) return 'none';
    try {
      final config =
          EventConfig.fromJson(readJsonObject(file), origin: file.path);
      final counts = <String, int>{};
      for (final e in config.events) {
        counts.update(e.decision.json, (n) => n + 1, ifAbsent: () => 1);
      }
      if (counts.isEmpty) return '0 events';
      final parts = [for (final e in counts.entries) '${e.value} ${e.key}'];
      return '${config.events.length} events (${parts.join(', ')})';
    } on JourneyException {
      return 'present (invalid; see `journey events`)';
    }
  }
}
