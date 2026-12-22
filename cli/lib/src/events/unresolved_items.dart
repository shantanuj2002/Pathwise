import '../analyzer/model/common.dart';
import 'binding_validator.dart';
import 'event_catalog.dart';
import 'event_config.dart';
import 'event_suggestion.dart';
import 'stable_id.dart';

/// What an unresolved item affects.
enum UnresolvedScope {
  /// The developer must decide something before an event is right.
  events,

  /// Concerns the navigation graph only. Events are not affected.
  navigation,
}

/// Something that could not be decided automatically, with the exact steps to
/// settle it. Rendered into `.pathwise/UNRESOLVED.md`.
class UnresolvedItem {
  const UnresolvedItem({
    required this.id,
    required this.scope,
    required this.kind,
    required this.title,
    required this.why,
    this.location,
    this.eventName,
    this.fixes = const [],
    this.options = const [],
  });

  /// `u_` plus a hash of what the item is about. Stable across runs.
  final String id;
  final UnresolvedScope scope;

  /// `name_clash`, `name_in_source`, `no_item_fields`, `property_details`,
  /// `source_missing`, `event_name_dynamic`, `navigation_target`,
  /// `route_target`, `dynamic_route`.
  final String kind;
  final String title;
  final String why;
  final SourceLocation? location;
  final String? eventName;

  /// Commands or edits that settle the item.
  final List<String> fixes;

  /// Closed set of answers, when there is one.
  final List<String> options;
}

/// A binding hint is worth offering only if it is a valid binding.
String? _offerable(String? hint) =>
    hint != null && validateBinding(hint) == null ? hint : null;

String _id(String kind, String subject) =>
    'u_${stableHash('$kind|$subject').substring(0, 8)}';

/// Builds the work list from the merged catalog. Rejected events are skipped.
/// Order: items about events (in event order), then navigation items by location.
List<UnresolvedItem> buildUnresolvedItems(EventCatalog catalog) {
  final items = <UnresolvedItem>[];

  for (final event in catalog.config.events) {
    if (event.decision == EventDecision.rejected) continue;
    final d = event.detected;
    final name = event.name;

    // Name problems.
    final note = d.nameNote;
    if (note != null && d.key.startsWith('track:')) {
      items.add(UnresolvedItem(
        id: _id('name_in_source', event.key),
        scope: UnresolvedScope.events,
        kind: 'name_in_source',
        title: 'Event name in source is not valid',
        why: note,
        location: d.source,
        eventName: name,
        fixes: [
          'Change the string passed to Pathwise.trackAction in source to "$name".',
        ],
      ));
    } else if (note != null && name == d.name) {
      items.add(UnresolvedItem(
        id: _id('name_clash', event.key),
        scope: UnresolvedScope.events,
        kind: 'name_clash',
        title: 'Event name was changed to avoid a clash',
        why: note,
        location: d.source,
        eventName: name,
        fixes: ['pathwise events rename $name <better_name>'],
      ));
    }

    // Dynamic item without any parameters.
    final waiting = event.decision == EventDecision.suggested ||
        event.decision == EventDecision.pendingReview;
    if (waiting &&
        d.origin == EventOrigin.interaction &&
        d.component != null &&
        event.properties.isEmpty) {
      final component = d.component!;
      final only = d.candidates.where((c) => c.usage == 'other').toList();
      final String why;
      if (component.itemType == null) {
        why =
            'The class of the items in ${_collection(component)} could not be read from source '
            '(it is not a field declared as List<SomeClass>), so the fields shown in the item are unknown.';
      } else if (d.candidates.isEmpty) {
        why =
            'The item widget does not read any field of ${component.itemType}, '
            'so there is nothing to suggest as a parameter.';
      } else {
        why =
            'Fields of ${component.itemType} are read only in logic, none is shown to the user '
            '(${only.map((c) => c.bindingHint ?? c.name).join(', ')}).';
      }
      final item = component.itemVariable ?? 'item';
      items.add(UnresolvedItem(
        id: _id('no_item_fields', event.key),
        scope: UnresolvedScope.events,
        kind: 'no_item_fields',
        title: 'Which parameters should this event carry?',
        why: why,
        location: d.source,
        eventName: name,
        fixes: [
          'pathwise events set-property $name <property> --type <string|number|integer|boolean> --binding $item.<field>',
          'or approve the event as it is if it needs no parameters: pathwise events approve $name',
        ],
        options: [
          for (final c in only)
            if (c.bindingHint != null) c.bindingHint!,
        ],
      ));
    }

    // Properties that are not ready for approval.
    if (waiting && event.properties.isNotEmpty) {
      final missing = <String>[];
      final fixes = <String>[];
      for (final entry in event.properties.entries) {
        final lacksType = entry.value.type == null;
        final lacksBinding = event.bindings[entry.key] == null;
        if (!lacksType && !lacksBinding) continue;
        final candidate =
            d.candidates.where((c) => c.name == entry.key).firstOrNull;
        final what =
            [if (lacksType) 'type', if (lacksBinding) 'binding'].join(' and ');
        missing.add('${entry.key}: no $what');
        fixes.add('pathwise events set-property $name ${entry.key}'
            '${lacksType ? ' --type <string|number|integer|boolean>' : ''}'
            '${lacksBinding ? ' --binding ${_offerable(candidate?.bindingHint) ?? '<variable.field>'}' : ''}');
      }
      if (missing.isNotEmpty) {
        items.add(UnresolvedItem(
          id: _id('property_details', event.key),
          scope: UnresolvedScope.events,
          kind: 'property_details',
          title: 'Parameters need a type or a value',
          why:
              'The analyzer could not determine everything for: ${missing.join('; ')}.',
          location: d.source,
          eventName: name,
          fixes: fixes,
        ));
      }
    }

    if (!event.sourcePresent) {
      items.add(UnresolvedItem(
        id: _id('source_missing', event.key),
        scope: UnresolvedScope.events,
        kind: 'source_missing',
        title: 'The code for this event was not found',
        why:
            'It was detected earlier at ${d.source}, but the latest analysis no longer finds it.',
        location: d.source,
        eventName: name,
        fixes: [
          'If the code was removed: pathwise events reject $name',
          'If it moved or was renamed, run `pathwise setup` again and check the list.',
        ],
      ));
    }
  }

  // Findings from the analyzer.
  for (final u in catalog.analysis.unresolved) {
    switch (u.kind) {
      case 'event_name':
        items.add(UnresolvedItem(
          id: _id('event_name_dynamic', u.id),
          scope: UnresolvedScope.events,
          kind: 'event_name_dynamic',
          title: 'Event name is not a string literal',
          why: u.reason,
          location: u.location,
          fixes: [
            'Pass a string literal as the first argument of Pathwise.trackAction, '
                'for example Pathwise.trackAction(\'select_option\').',
          ],
        ));
      case 'navigation_target' || 'route_target' || 'dynamic_route':
        items.add(UnresolvedItem(
          id: _id(u.kind, u.id),
          scope: UnresolvedScope.navigation,
          kind: u.kind,
          title: switch (u.kind) {
            'navigation_target' => 'Navigation target could not be resolved',
            'route_target' => 'Route destination could not be resolved',
            _ => 'Routes are built at runtime',
          },
          why: u.reason,
          location: u.location,
          options: u.candidates,
          fixes: const [
            'Nothing is needed for events. This matters when the navigation graph is built.'
          ],
        ));
    }
  }
  return items;
}

String _collection(SuggestionComponent c) =>
    c.collection == null ? 'the ${c.widget}' : '`${c.collection}`';
