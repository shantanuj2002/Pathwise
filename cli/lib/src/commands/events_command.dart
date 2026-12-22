import 'package:args/command_runner.dart';

import '../analyzer/analysis_engine.dart';
import '../analyzer/model/analysis_result.dart';
import '../events/event_catalog.dart';
import '../events/event_config_store.dart';
import '../events/event_workflow.dart';
import '../events/unresolved_items.dart';
import '../reporting/event_docs.dart';
import '../util/json_files.dart';
import '../project/pathwise_paths.dart';
import '../reporting/events_report.dart';
import 'events_subcommands.dart';
import 'project_command.dart';

/// Everything an events command works with: fresh analysis merged with the
/// developer's stored decisions.
class EventsWorkspace {
  EventsWorkspace(this.paths, this.applicationId, this.analysis, this.catalog)
      : workflow = EventWorkflow(catalog);

  final PathwisePaths paths;
  final String applicationId;
  final AnalysisResult analysis;
  final EventCatalog catalog;
  final EventWorkflow workflow;

  void save() => EventConfigStore(paths).save(catalog.config);

  /// Items the tool could not decide, for `UNRESOLVED.md` and the summary.
  late final List<UnresolvedItem> unresolved = buildUnresolvedItems(catalog);

  /// Rewrites `EVENTS.md`, `UNRESOLVED.md`, `AGENT_GUIDE.md` and
  /// `TRACKING_PLAN.md` inside
  /// `.pathwise/`. They are generated and never read back.
  void writeDocs() {
    writeTextAtomic(
      paths.eventsDocFile,
      buildEventsMarkdown(
        applicationId: applicationId,
        catalog: catalog,
        workflow: workflow,
        unresolved: unresolved,
      ),
    );
    writeTextAtomic(
        paths.unresolvedDocFile, buildUnresolvedMarkdown(unresolved));
    writeTextAtomic(paths.agentGuideFile, buildAgentGuide());
    writeTextAtomic(
      paths.trackingPlanFile,
      buildTrackingPlanMarkdown(applicationId: applicationId, catalog: catalog),
    );
  }

  /// A reminder when syntax errors may have hidden suggestions.
  void writeAnalysisCaveat(StringSink out) {
    if (analysis.filesWithProblems > 0) {
      out.writeln('');
      out.writeln(
          'Note: ${analysis.filesWithProblems} file(s) could not be fully analyzed, so some '
          'suggestions may be missing. Run `pathwise analyze` for details.');
    }
  }
}

/// Analyzes [initialized], then merges the result with `event-config.json`.
/// Nothing is written to disk.
EventsWorkspace openEventsWorkspace(InitializedProject initialized) {
  final paths = initialized.project.paths;
  final analysis = AnalysisEngine(
    paths: paths,
    sourceDir: initialized.config.sourceDir,
    exclude: initialized.config.exclude,
  ).analyze();
  final stored = EventConfigStore(paths).load();
  return EventsWorkspace(paths, initialized.config.applicationId, analysis,
      EventCatalog.merge(stored, analysis));
}

/// Shared setup for `pathwise events` and its subcommands.
abstract class EventsCommandBase extends ProjectCommand {
  EventsCommandBase({required super.out, required this.clock});

  final DateTime Function() clock;

  /// Analyzes the project, then merges the result with `event-config.json`.
  /// Nothing is written to disk.
  EventsWorkspace openWorkspace({InitializedProject? initialized}) =>
      openEventsWorkspace(initialized ?? loadInitialized());

  void saved(EventsWorkspace ws) {
    ws.save();
    ws.writeDocs();
    out.writeln('Saved ${ws.paths.relative(ws.paths.eventConfig)}');
  }
}

/// `pathwise events`: lists suggestions and configured events; subcommands
/// review, inspect and change them. With no subcommand, `pathwise events` runs
/// `pathwise events list` (see `PathwiseRunner`).
///
/// Listing is read-only. Only commands that record a decision or an edit
/// write `.pathwise/event-config.json`.
class EventsCommand extends EventsCommandBase {
  EventsCommand({required super.out, required super.clock}) {
    addSubcommand(EventsListCommand(out: out, clock: clock));
    addSubcommand(EventsShowCommand(out: out, clock: clock));
    addSubcommand(EventsReviewCommand(out: out, clock: clock));
    addSubcommand(EventsApproveCommand(out: out, clock: clock));
    addSubcommand(EventsRejectCommand(out: out, clock: clock));
    addSubcommand(EventsRenameCommand(out: out, clock: clock));
    addSubcommand(EventsSetPropertyCommand(out: out, clock: clock));
    addSubcommand(EventsRemovePropertyCommand(out: out, clock: clock));
    addSubcommand(EventsDescribeCommand(out: out, clock: clock));
  }

  @override
  String get name => 'events';

  @override
  String get description =>
      'List suggested and configured events; review, edit and approve them with subcommands.';

  @override
  String get invocation => 'pathwise events [subcommand] [arguments]';

  @override
  Future<int> run() async =>
      throw StateError('pathwise events always runs a subcommand');
}

class EventsListCommand extends EventsCommandBase {
  EventsListCommand({required super.out, required super.clock}) {
    argParser.addOption(
      'status',
      help:
          'Only list events with this status. "approved" matches approved events whether or not '
          'they are integrated yet.',
      allowed: [
        for (final s in EventStatus.values) s.json,
        'approved',
      ],
      valueHelp: 'status',
    );
  }

  @override
  String get name => 'list';

  @override
  String get description =>
      'List suggested and configured events (the default for `pathwise events`).';

  @override
  Future<int> run() async {
    if (argResults!.rest.isNotEmpty) {
      throw UsageException(
          'Unknown subcommand "${argResults!.rest.first}".', usage);
    }
    final ws = openWorkspace();
    final filter = argResults!['status'] as String?;
    final views = [
      for (final v in ws.catalog.views)
        if (filter == null ||
            v.status.json == filter ||
            (filter == 'approved' && v.isApproved))
          v,
    ];
    writeEventList(views, out, statusFilter: filter);
    if (views.isNotEmpty) {
      out.writeln('');
      out.writeln(
          'Next: pathwise events review   |   pathwise events show <name>');
    }
    ws.writeAnalysisCaveat(out);
    return 0;
  }
}
