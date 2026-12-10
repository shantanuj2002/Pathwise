import '../util/json_files.dart';
import 'binding_validator.dart';
import 'event_catalog.dart';
import 'event_config.dart';

/// Changes a developer can request on a property. Null fields are left as is.
class PropertyEdit {
  const PropertyEdit({
    this.type,
    this.binding,
    this.required,
    this.allowedValues,
    this.min,
    this.max,
    this.maxLength,
    this.clearConstraints = false,
  });

  final String? type;
  final String? binding;
  final bool? required;

  /// Raw strings from the command line; parsed against the property type.
  final List<String>? allowedValues;
  final num? min;
  final num? max;
  final int? maxLength;
  final bool clearConstraints;
}

/// The review and configuration rules. Every operation changes the in-memory
/// [EventConfig] and throws [JourneyException] with an actionable message when
/// it is not allowed. Persisting is the caller's job.
///
/// Approval is explicit. Any edit to an event returns it to `pending_review`,
/// so an approved definition can never change without being approved again.
class EventWorkflow {
  EventWorkflow(this.catalog);

  final EventCatalog catalog;

  EventConfig get _config => catalog.config;

  ConfiguredEvent _event(String ref) {
    final view = catalog.find(ref);
    if (view == null) {
      throw JourneyException(
          'No event named "$ref". Run `journey events` to list events.');
    }
    return view.event;
  }

  /// Moves every `suggested` event to `pending_review` and returns the events
  /// that await a decision.
  List<EventView> startReview() {
    for (final e in _config.events) {
      if (e.decision == EventDecision.suggested) {
        e.decision = EventDecision.pendingReview;
      }
    }
    return [
      for (final e in _config.events)
        if (e.decision == EventDecision.pendingReview) catalog.view(e),
    ];
  }

  /// Why [event] cannot be approved yet. Empty when it can.
  List<String> approvalProblems(ConfiguredEvent event) {
    final problems = <String>[];
    final nameProblem = validateEventName(event.name);
    if (nameProblem != null) problems.add(nameProblem);

    for (final entry in event.properties.entries) {
      final name = entry.key;
      final schema = entry.value;
      if (schema.type == null) {
        problems.add(
            'property "$name" has no type (string, number, integer or boolean)');
      }
      final binding = event.bindings[name];
      if (binding == null) {
        problems.add(
            'property "$name" has no binding (the value to pass, for example option.symbol)');
      }
      for (final p in schema.constraints.problems(schema.type)) {
        problems.add('property "$name": $p');
      }
    }
    return problems;
  }

  void approve(String ref, {required DateTime now}) {
    final event = _event(ref);
    if (event.decision == EventDecision.approved) {
      throw JourneyException('Event "${event.name}" is already approved.');
    }
    final problems = approvalProblems(event);
    if (problems.isNotEmpty) {
      throw JourneyException(
          'Cannot approve "${event.name}":\n${problems.map((p) => '  - $p').join('\n')}\n'
          'Fix these with `journey events set-property`.');
    }
    event
      ..decision = EventDecision.approved
      ..decidedAt = now.toUtc().toIso8601String();
  }

  void reject(String ref, {required DateTime now, String? reason}) {
    final event = _event(ref);
    if (event.decision == EventDecision.rejected) {
      throw JourneyException('Event "${event.name}" is already rejected.');
    }
    event
      ..decision = EventDecision.rejected
      ..decidedAt = now.toUtc().toIso8601String();
    if (reason != null && reason.trim().isNotEmpty) event.notes = reason.trim();
  }

  void rename(String ref, String newName) {
    final event = _event(ref);
    final problem = validateEventName(newName);
    if (problem != null) throw JourneyException('Cannot rename: $problem.');
    if (newName == event.name) {
      throw JourneyException('Event is already named "$newName".');
    }
    if (_config.byName(newName) != null) {
      throw JourneyException('An event named "$newName" already exists.');
    }
    event.name = newName;
    _edited(event);
  }

  /// Creates or updates a property. A new property needs a type.
  void setProperty(String ref, String propertyName, PropertyEdit edit) {
    final event = _event(ref);
    final nameProblem = validateEventName(propertyName);
    if (nameProblem != null) {
      throw JourneyException('Invalid property name: $nameProblem.');
    }

    final existing = event.properties[propertyName];
    if (existing == null && edit.type == null) {
      throw JourneyException(
          'Property "$propertyName" does not exist on "${event.name}". Create it with --type '
          '(${propertyTypes.join(', ')}).');
    }
    if (edit.type != null && !propertyTypes.contains(edit.type)) {
      throw JourneyException(
          'Invalid type "${edit.type}". Use one of: ${propertyTypes.join(', ')}.');
    }
    if (edit.binding != null) {
      final problem = validateBinding(edit.binding!);
      if (problem != null) throw JourneyException('Invalid binding: $problem.');
    }

    final schema = existing ?? PropertySchema();
    final type = edit.type ?? schema.type;
    final constraints = _applyConstraints(schema.constraints, edit, type);

    // Validate before changing anything.
    final problems = constraints.problems(type);
    if (problems.isNotEmpty) {
      throw JourneyException(
          'Invalid constraints for "$propertyName": ${problems.join('; ')}.');
    }

    schema
      ..type = type
      ..required = edit.required ?? schema.required
      ..constraints = constraints;
    event.properties[propertyName] = schema;
    if (edit.binding != null) event.bindings[propertyName] = edit.binding!;
    _edited(event);
  }

  void removeProperty(String ref, String propertyName) {
    final event = _event(ref);
    if (!event.properties.containsKey(propertyName)) {
      throw JourneyException(
          'Event "${event.name}" has no property "$propertyName".');
    }
    event.properties.remove(propertyName);
    event.bindings.remove(propertyName);
    _edited(event);
  }

  PropertyConstraints _applyConstraints(
      PropertyConstraints current, PropertyEdit edit, String? type) {
    final result = edit.clearConstraints
        ? PropertyConstraints()
        : PropertyConstraints(
            allowedValues: current.allowedValues,
            min: current.min,
            max: current.max,
            maxLength: current.maxLength,
          );
    if (edit.min != null) result.min = edit.min;
    if (edit.max != null) result.max = edit.max;
    if (edit.maxLength != null) result.maxLength = edit.maxLength;
    if (edit.allowedValues != null) {
      result.allowedValues = [
        for (final raw in edit.allowedValues!) _parseAllowed(raw, type),
      ];
    }
    return result;
  }

  Object _parseAllowed(String raw, String? type) {
    switch (type) {
      case 'string':
        return raw;
      case 'integer':
        final v = int.tryParse(raw);
        if (v != null) return v;
      case 'number':
        final v = num.tryParse(raw);
        if (v != null) return v;
      case 'boolean':
        if (raw == 'true') return true;
        if (raw == 'false') return false;
    }
    throw JourneyException('Allowed value "$raw" is not a valid $type.');
  }

  /// A changed event must be approved again.
  void _edited(ConfiguredEvent event) {
    event
      ..decision = EventDecision.pendingReview
      ..decidedAt = null;
  }
}
