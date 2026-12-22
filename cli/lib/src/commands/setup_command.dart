import '../project/project_initializer.dart';
import '../reporting/analysis_report.dart';
import '../util/json_files.dart';
import 'events_command.dart';

/// `journey setup`: one command that prepares a Flutter project.
///
/// 1. creates `.journey/` if needed (same as `journey init`);
/// 2. analyzes the source and writes `analysis-report.json`;
/// 3. suggests events and merges them with existing decisions in
///    `event-config.json` (nothing is approved);
/// 4. writes `EVENTS.md`, `UNRESOLVED.md` and `AGENT_GUIDE.md`.
///
/// Safe to run again: decisions are kept. Writes only inside `.journey/`.
class SetupCommand extends EventsCommandBase {
  SetupCommand({required super.out, required super.clock});

  @override
  String get name => 'setup';

  @override
  String get description =>
      'Initialize, analyze, suggest events and write EVENTS.md and UNRESOLVED.md.';

  @override
  Future<int> run() async {
    final project = loadProject();
    ProjectInitializer().initialize(project);
    final initialized = loadInitialized();

    final ws = openWorkspace(initialized: initialized);
    ws.save();
    ws.writeDocs();
    writeJsonAtomic(
      ws.paths.analysisReportFile,
      buildAnalysisReport(
        ws.analysis,
        applicationId: initialized.config.applicationId,
        sourceDir: initialized.config.sourceDir,
        generatedAt: clock(),
      ),
    );

    final views = ws.catalog.views;
    final byStatus = <String, int>{};
    for (final v in views) {
      byStatus.update(v.status.json, (n) => n + 1, ifAbsent: () => 1);
    }
    final needDecision =
        ws.unresolved.where((u) => u.scope.name == 'events').length;
    final navigationOnly = ws.unresolved.length - needDecision;

    out.writeln('Journey Intelligence is set up in ${ws.paths.projectRoot}');
    out.writeln('');
    out.writeln('Analyzed ${ws.analysis.files.length} files.');
    out.writeln(views.isEmpty
        ? 'Events: none found.'
        : 'Events: ${views.length} (${byStatus.entries.map((e) => '${e.value} ${e.key}').join(', ')})');
    out.writeln('Open items: $needDecision need your decision, '
        '$navigationOnly concern navigation only.');
    ws.writeAnalysisCaveat(out);
    out.writeln('');
    out.writeln('Read:   ${ws.paths.relative(ws.paths.eventsDoc)}');
    out.writeln('        ${ws.paths.relative(ws.paths.unresolvedDoc)}');
    out.writeln('Next:   journey events review');
    out.writeln(
        '        or ask your AI assistant to follow ${ws.paths.relative(ws.paths.agentGuide)}');
    out.writeln('Nothing was approved, and no source file was changed.');
    return 0;
  }
}
