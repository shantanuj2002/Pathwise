import '../events/event_catalog.dart';
import '../events/event_config.dart';
import '../events/event_workflow.dart';
import '../events/tracking_code.dart';

/// Terminal output for `pathwise events ...`. Formatting only.

void writeEventList(List<EventView> views, StringSink out,
    {String? statusFilter}) {
  if (views.isEmpty && statusFilter != null) {
    out.writeln('No events with status "$statusFilter".');
    return;
  }
  if (views.isEmpty) {
    out.writeln('No event suggestions found.');
    out.writeln(
        'Suggestions come from interactions inside dynamic components, interactions without');
    out.writeln(
        'navigation, and existing Pathwise.trackAction calls. Run `pathwise analyze` to see what was detected.');
    return;
  }

  final rows = [
    for (final v in views)
      [
        v.event.name,
        v.status.json,
        v.event.screenId ?? '-',
        v.event.detected.origin.json,
        v.event.detected.confidence.name,
        '${v.event.properties.length}',
        v.event.sourcePresent
            ? v.event.detected.source.toString()
            : '(source not found)',
      ],
  ];
  const headers = [
    'NAME',
    'STATUS',
    'SCREEN',
    'ORIGIN',
    'CONF',
    'PROPS',
    'SOURCE'
  ];
  final widths = [
    for (var c = 0; c < headers.length; c++)
      [headers[c], ...rows.map((r) => r[c])]
          .map((s) => s.length)
          .reduce((a, b) => a > b ? a : b),
  ];
  String line(List<String> cells) => [
        for (var c = 0; c < cells.length - 1; c++) cells[c].padRight(widths[c]),
        cells.last,
      ].join('  ');

  out.writeln('Events (${views.length})');
  out.writeln(line(headers));
  for (final row in rows) {
    out.writeln(line(row));
  }
}

void writeEventDetails(
  EventView view,
  EventWorkflow workflow,
  TrackingRecommendation? recommendation,
  StringSink out,
) {
  final e = view.event;
  final d = e.detected;

  out.writeln('Event: ${e.name}');
  out.writeln('Status:     ${view.status.json}'
      '${view.isApproved ? '  (decision: approved${e.decidedAt == null ? '' : ' at ${e.decidedAt}'})' : ''}');
  out.writeln('Id:         ${e.id}');
  out.writeln('Type:       ${e.kind.name}');
  out.writeln(
      'Screen:     ${e.screenId == null ? '-' : '${e.screenId}${d.screenClass == null ? '' : ' (${d.screenClass})'}'}');
  out.writeln('Detected:   ${d.origin.json}, confidence ${d.confidence.name}');
  out.writeln(
      'Source:     ${e.sourcePresent ? d.source : '${d.source} (no longer found in the latest analysis)'}');
  if (d.trigger != null) {
    out.writeln('Trigger:    ${d.trigger!.widget}.${d.trigger!.callback}'
        '${d.callbackSource == null ? '' : ' at ${d.callbackSource}'}'
        '${d.label == null ? '' : ' (label "${d.label}")'}');
  }
  if (d.component != null) {
    final item = d.component!.itemExpression;
    out.writeln('Component:  ${d.component!.widget}'
        '${item == null ? '' : ', current item `$item`'}'
        '${d.component!.collection == null ? '' : ', over `${d.component!.collection}`'}');
  }
  if (e.notes != null) out.writeln('Notes:      ${e.notes}');
  out.writeln('Findings:   ${d.findingIds.join(', ')}');

  out.writeln('');
  if (e.properties.isEmpty) {
    out.writeln('Properties: none configured');
  } else {
    out.writeln('Properties:');
    for (final entry in e.properties.entries) {
      final s = entry.value;
      final constraints = s.constraints.isEmpty
          ? ''
          : '  constraints ${s.constraints.toJson()}';
      out.writeln('  ${entry.key}: ${s.type ?? '(type not set)'}, '
          '${s.required ? 'required' : 'optional'}, '
          'binding ${e.bindings[entry.key] ?? '(not set)'}$constraints');
    }
  }

  final unconfigured = [
    for (final c in d.candidates)
      if (!e.properties.containsKey(c.name)) c,
  ];
  if (unconfigured.isNotEmpty) {
    out.writeln('');
    out.writeln('Detected in source but not configured:');
    for (final c in unconfigured) {
      final invalid = validateEventName(c.name) != null;
      out.writeln('  ${c.name}${c.type == null ? '' : ': ${c.type}'}'
          '${c.bindingHint == null ? '' : '  (source passes `${c.bindingHint}`)'}'
          '${invalid ? '  [not a valid property name; add it with a snake_case name]' : ''}');
    }
  }

  out.writeln('');
  if (recommendation != null) {
    out.writeln('Suggested code (not inserted into your source):');
    for (final line in recommendation.code.split('\n')) {
      out.writeln('  $line');
    }
    out.writeln('');
    out.writeln(
        'Target:     ${recommendation.targetFile}:${recommendation.targetLine}'
        '${recommendation.alreadyPresent ? ' (existing call)' : ''}');
    out.writeln('Why:        ${recommendation.explanation}');
    for (final note in recommendation.notes) {
      out.writeln('Note:       $note');
    }
  } else if (e.decision == EventDecision.rejected) {
    out.writeln('Code: not generated for a rejected event.');
  } else {
    final problems = workflow.approvalProblems(e);
    out.writeln('Code is generated after approval.');
    if (problems.isEmpty) {
      out.writeln('Ready to approve: pathwise events approve ${e.name}');
    } else {
      out.writeln('Before approval:');
      for (final p in problems) {
        out.writeln('  - $p');
      }
    }
  }
}

void writeReviewQueue(
    List<EventView> queue, EventWorkflow workflow, StringSink out) {
  if (queue.isEmpty) {
    out.writeln('No events are waiting for review.');
    return;
  }
  out.writeln('Events awaiting review (${queue.length}):');
  for (final v in queue) {
    final e = v.event;
    final d = e.detected;
    out.writeln('');
    out.writeln(e.name);
    out.writeln(
        '  ${d.origin.json}, ${d.confidence.name} confidence, ${d.source}'
        '${d.trigger == null ? '' : ', ${d.trigger!.widget}.${d.trigger!.callback}'}');
    final problems = workflow.approvalProblems(e);
    if (problems.isEmpty) {
      out.writeln('  ready: pathwise events approve ${e.name}');
    } else {
      for (final p in problems) {
        out.writeln('  needs: $p');
      }
    }
    out.writeln(
        '  inspect: pathwise events show ${e.name}   skip: pathwise events reject ${e.name}');
  }
}
