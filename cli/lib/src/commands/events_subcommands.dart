import 'package:args/command_runner.dart';

import '../events/event_config.dart';
import '../events/event_workflow.dart';
import '../events/tracking_code.dart';
import '../reporting/events_report.dart';
import 'events_command.dart';

/// Reads the single `<event>` argument (and optionally more) of a subcommand.
List<String> _arguments(EventsCommandBase command, int count, String usage) {
  final rest = command.argResults!.rest;
  if (rest.length != count) {
    throw UsageException(
        'Expected ${count == 1 ? 'one argument' : '$count arguments'}: $usage',
        command.usage);
  }
  return rest;
}

class EventsShowCommand extends EventsCommandBase {
  EventsShowCommand({required super.out, required super.clock});

  @override
  String get name => 'show';

  @override
  String get description =>
      'Show an event: source, properties, bindings and, once approved, the suggested tracking code.';

  @override
  String get invocation => 'journey events show <event-name>';

  @override
  Future<int> run() async {
    final ref = _arguments(this, 1, '<event-name>').single;
    final ws = openWorkspace();
    final view = ws.catalog.find(ref);
    if (view == null) {
      throw UsageException(
          'No event named "$ref". Run `journey events` to list events.', usage);
    }
    final recommendation =
        view.isApproved ? TrackingCodeGenerator().generate(view) : null;
    writeEventDetails(view, ws.workflow, recommendation, out);
    ws.writeAnalysisCaveat(out);
    return 0;
  }
}

class EventsReviewCommand extends EventsCommandBase {
  EventsReviewCommand({required super.out, required super.clock});

  @override
  String get name => 'review';

  @override
  String get description =>
      'Start a review: list events awaiting a decision and mark new suggestions as pending review.';

  @override
  Future<int> run() async {
    final ws = openWorkspace();
    final queue = ws.workflow.startReview();
    ws.save();
    writeReviewQueue(queue, ws.workflow, out);
    out.writeln('');
    out.writeln('Saved ${ws.paths.relative(ws.paths.eventConfig)}');
    ws.writeAnalysisCaveat(out);
    return 0;
  }
}

class EventsApproveCommand extends EventsCommandBase {
  EventsApproveCommand({required super.out, required super.clock});

  @override
  String get name => 'approve';

  @override
  String get description =>
      'Approve an event. Every property needs a type and a binding first.';

  @override
  String get invocation => 'journey events approve <event-name>';

  @override
  Future<int> run() async {
    final ref = _arguments(this, 1, '<event-name>').single;
    final ws = openWorkspace();
    ws.workflow.approve(ref, now: clock());
    saved(ws);

    final view = ws.catalog.find(ref)!;
    out.writeln('Approved "${view.event.name}" (${view.status.json}).');
    if (view.status.json == 'integration_required') {
      out.writeln(
          'Add the tracking call to your source: journey events show ${view.event.name}');
    }
    return 0;
  }
}

class EventsRejectCommand extends EventsCommandBase {
  EventsRejectCommand({required super.out, required super.clock}) {
    argParser.addOption('reason',
        help: 'Why the event is rejected (stored as a note).');
  }

  @override
  String get name => 'reject';

  @override
  String get description =>
      'Reject an event so it is no longer proposed for tracking.';

  @override
  String get invocation => 'journey events reject <event-name> [--reason text]';

  @override
  Future<int> run() async {
    final ref = _arguments(this, 1, '<event-name>').single;
    final ws = openWorkspace();
    ws.workflow
        .reject(ref, now: clock(), reason: argResults!['reason'] as String?);
    saved(ws);
    out.writeln('Rejected "${ws.catalog.find(ref)?.event.name ?? ref}".');
    return 0;
  }
}

class EventsRenameCommand extends EventsCommandBase {
  EventsRenameCommand({required super.out, required super.clock});

  @override
  String get name => 'rename';

  @override
  String get description =>
      'Rename an event. The event returns to pending review.';

  @override
  String get invocation => 'journey events rename <event-name> <new-name>';

  @override
  Future<int> run() async {
    final args = _arguments(this, 2, '<event-name> <new-name>');
    final ws = openWorkspace();
    ws.workflow.rename(args[0], args[1]);
    saved(ws);
    out.writeln('Renamed to "${args[1]}". Status: pending_review.');
    return 0;
  }
}

class EventsSetPropertyCommand extends EventsCommandBase {
  EventsSetPropertyCommand({required super.out, required super.clock}) {
    argParser
      ..addOption('type',
          help: 'Property type.', allowed: propertyTypes, valueHelp: 'type')
      ..addOption('binding',
          help:
              'Value to pass at runtime, as a plain reference such as option.symbol. '
              'Recorded as metadata and never evaluated.',
          valueHelp: 'path')
      ..addFlag('required',
          negatable: false,
          help: 'Mark the property as required (default for new properties).')
      ..addFlag('optional',
          negatable: false, help: 'Mark the property as optional.')
      ..addOption('allowed',
          help: 'Comma-separated allowed values.', valueHelp: 'a,b,c')
      ..addOption('min',
          help: 'Minimum value (number or integer).', valueHelp: 'n')
      ..addOption('max',
          help: 'Maximum value (number or integer).', valueHelp: 'n')
      ..addOption('max-length',
          help: 'Maximum length (string).', valueHelp: 'n')
      ..addFlag('clear-constraints',
          negatable: false,
          help: 'Remove all constraints before applying others.');
  }

  @override
  String get name => 'set-property';

  @override
  String get description =>
      'Create or update an event property: type, binding, required/optional and constraints.';

  @override
  String get invocation =>
      'journey events set-property <event-name> <property> [options]';

  @override
  Future<int> run() async {
    final args = _arguments(this, 2, '<event-name> <property>');
    final results = argResults!;
    if (results['required'] as bool && results['optional'] as bool) {
      throw UsageException(
          'Use either --required or --optional, not both.', usage);
    }

    num? number(String option) {
      final raw = results[option] as String?;
      if (raw == null) return null;
      return num.tryParse(raw) ??
          (throw UsageException('--$option must be a number.', usage));
    }

    final maxLength = number('max-length');
    if (maxLength != null && maxLength is! int) {
      throw UsageException('--max-length must be a whole number.', usage);
    }
    final allowed = results['allowed'] as String?;
    final edit = PropertyEdit(
      type: results['type'] as String?,
      binding: results['binding'] as String?,
      required: results['required'] as bool
          ? true
          : results['optional'] as bool
              ? false
              : null,
      allowedValues: allowed?.split(',').map((v) => v.trim()).toList(),
      min: number('min'),
      max: number('max'),
      maxLength: maxLength as int?,
      clearConstraints: results['clear-constraints'] as bool,
    );

    final ws = openWorkspace();
    ws.workflow.setProperty(args[0], args[1], edit);
    saved(ws);

    final event = ws.catalog.find(args[0])!.event;
    out.writeln(
        'Updated property "${args[1]}" on "${event.name}". Status: pending_review.');
    final problems = ws.workflow.approvalProblems(event);
    if (problems.isEmpty) {
      out.writeln('Ready to approve: journey events approve ${event.name}');
    } else {
      for (final p in problems) {
        out.writeln('  still needed: $p');
      }
    }
    return 0;
  }
}

class EventsRemovePropertyCommand extends EventsCommandBase {
  EventsRemovePropertyCommand({required super.out, required super.clock});

  @override
  String get name => 'remove-property';

  @override
  String get description => 'Remove a property and its binding from an event.';

  @override
  String get invocation =>
      'journey events remove-property <event-name> <property>';

  @override
  Future<int> run() async {
    final args = _arguments(this, 2, '<event-name> <property>');
    final ws = openWorkspace();
    ws.workflow.removeProperty(args[0], args[1]);
    saved(ws);
    out.writeln('Removed property "${args[1]}". Status: pending_review.');
    return 0;
  }
}
