import '../util/json_files.dart';
import 'binding_validator.dart';
import 'event_suggestion.dart';
import 'suggestion_builder.dart' show eventNamePattern, maxEventNameLength;

/// Property types an event schema may declare.
const propertyTypes = ['string', 'number', 'integer', 'boolean'];

/// The developer's decision about an event. Integration state
/// (`integration_required`, `integrated`) is derived from source and is not
/// stored; see `EventStatus`.
enum EventDecision {
  suggested('suggested'),
  pendingReview('pending_review'),
  approved('approved'),
  rejected('rejected');

  const EventDecision(this.json);
  final String json;

  static EventDecision? tryParse(Object? value) {
    for (final d in values) {
      if (d.json == value) return d;
    }
    return null;
  }
}

/// Limits a future SDK enforces on a property value. Every field is optional.
class PropertyConstraints {
  PropertyConstraints({this.allowedValues, this.min, this.max, this.maxLength});

  List<Object>? allowedValues;
  num? min;
  num? max;
  int? maxLength;

  bool get isEmpty =>
      allowedValues == null && min == null && max == null && maxLength == null;

  Map<String, dynamic> toJson() => {
        if (allowedValues != null) 'allowed_values': allowedValues,
        if (min != null) 'min': min,
        if (max != null) 'max': max,
        if (maxLength != null) 'max_length': maxLength,
      };

  /// Problems that make these constraints invalid for a property of [type].
  List<String> problems(String? type) {
    final result = <String>[];
    if ((min != null || max != null) && type != 'number' && type != 'integer') {
      result.add('min/max apply to number and integer properties only');
    }
    if (min != null && max != null && min! > max!) {
      result.add('min is greater than max');
    }
    if (maxLength != null && type != 'string') {
      result.add('max_length applies to string properties only');
    }
    if (maxLength != null && maxLength! < 0) {
      result.add('max_length is negative');
    }
    final allowed = allowedValues;
    if (allowed != null) {
      if (allowed.isEmpty) result.add('allowed_values is empty');
      for (final value in allowed) {
        if (!valueMatchesType(value, type)) {
          result.add('allowed value "$value" is not a $type');
        }
      }
    }
    return result;
  }

  static PropertyConstraints? tryParse(Object? value) {
    if (value is! Map) return null;
    const known = {'allowed_values', 'min', 'max', 'max_length'};
    if (value.keys.any((k) => !known.contains(k))) return null;
    final allowed = value['allowed_values'];
    if (allowed != null &&
        (allowed is! List ||
            allowed.any((v) => v is! String && v is! num && v is! bool))) {
      return null;
    }
    final min = value['min'];
    final max = value['max'];
    final maxLength = value['max_length'];
    if ((min != null && min is! num) ||
        (max != null && max is! num) ||
        (maxLength != null && maxLength is! int)) {
      return null;
    }
    return PropertyConstraints(
      allowedValues:
          allowed == null ? null : List<Object>.from(allowed as List),
      min: min as num?,
      max: max as num?,
      maxLength: maxLength as int?,
    );
  }
}

/// Whether a literal [value] is a plausible value for a property of [type].
bool valueMatchesType(Object value, String? type) => switch (type) {
      'string' => value is String,
      'number' => value is num,
      'integer' => value is int,
      'boolean' => value is bool,
      _ => false,
    };

/// Schema of one event property: what the manifest will carry.
class PropertySchema {
  PropertySchema(
      {this.type, this.required = true, PropertyConstraints? constraints})
      : constraints = constraints ?? PropertyConstraints();

  /// Null until the developer chooses one.
  String? type;
  bool required;
  PropertyConstraints constraints;

  Map<String, dynamic> toJson() => {
        'type': type,
        'required': required,
        if (!constraints.isEmpty) 'constraints': constraints.toJson(),
      };
}

/// One event the developer is configuring. Four concerns are kept apart:
///
/// - the event definition ([name], [kind], [screenId]);
/// - the property schema ([properties]);
/// - developer-approved runtime [bindings], which are integration metadata
///   and never go into the manifest;
/// - the [detected] suggestion this entry was seeded from.
///
/// Runtime values are never stored here.
class ConfiguredEvent {
  ConfiguredEvent({
    required this.id,
    required this.key,
    required this.name,
    required this.kind,
    required this.screenId,
    required this.detected,
    this.decision = EventDecision.suggested,
    this.decidedAt,
    this.notes,
    this.description,
    this.sourcePresent = true,
    Map<String, PropertySchema>? properties,
    Map<String, String>? bindings,
  })  : properties = properties ?? {},
        bindings = bindings ?? {};

  final String id;
  final String key;
  String name;
  EventKind kind;
  String? screenId;
  EventSuggestion detected;
  EventDecision decision;

  /// UTC timestamp of the last approve or reject.
  String? decidedAt;
  String? notes;

  /// Plain-language sentence saying when the event is recorded ("When
  /// someone places an order"). Documentation for people: shown in
  /// `TRACKING_PLAN.md`, and the manifest's event `description` later.
  /// Changing it does not affect approval.
  String? description;

  /// False when the latest analysis no longer finds this event's source.
  bool sourcePresent;
  final Map<String, PropertySchema> properties;
  final Map<String, String> bindings;

  Map<String, dynamic> toJson() => {
        'id': id,
        'key': key,
        'decision': decision.json,
        'decided_at': decidedAt,
        'notes': notes,
        'definition': {
          'name': name,
          'type': kind.name,
          'screen_id': screenId,
          if (description != null) 'description': description,
        },
        'properties': {
          for (final e in properties.entries) e.key: e.value.toJson()
        },
        'bindings': bindings,
        'source_present': sourcePresent,
        'detected': detected.toJson(),
      };

  /// Strict parse of a stored entry. Throws [PathwiseException] naming [where].
  factory ConfiguredEvent.fromJson(Object? json, String where) {
    Never fail(String problem) => throw PathwiseException('$where: $problem');

    if (json is! Map) fail('expected an object');
    const known = {
      'id',
      'key',
      'decision',
      'decided_at',
      'notes',
      'definition',
      'properties',
      'bindings',
      'source_present',
      'detected',
    };
    for (final k in json.keys) {
      if (!known.contains(k)) fail('unknown field "$k"');
    }

    final id = json['id'];
    final key = json['key'];
    if (id is! String || id.isEmpty) fail('"id" must be a non-empty string');
    if (key is! String || key.isEmpty) fail('"key" must be a non-empty string');

    final decision = EventDecision.tryParse(json['decision']);
    if (decision == null) {
      fail(
          '"decision" must be one of ${EventDecision.values.map((d) => d.json).join(', ')}');
    }

    final definition = json['definition'];
    if (definition is! Map) fail('missing "definition" object');
    final name = definition['name'];
    final nameProblem = validateEventName(name);
    if (nameProblem != null) fail('definition.name: $nameProblem');
    final kind = EventKind.tryParse(definition['type']);
    if (kind == null) fail('definition.type must be "interaction" or "custom"');
    for (final k in definition.keys) {
      if (!const {'name', 'type', 'screen_id', 'description'}.contains(k)) {
        fail('definition: unknown field "$k"');
      }
    }
    final description = definition['description'];
    if (description != null) {
      final problem = validateDescription(description);
      if (problem != null) fail('definition.description: $problem');
    }
    final screenId = definition['screen_id'];
    if (screenId != null &&
        (screenId is! String || !eventNamePattern.hasMatch(screenId))) {
      fail('definition.screen_id must be null or a snake_case id');
    }

    final rawProperties = json['properties'];
    if (rawProperties is! Map) fail('"properties" must be an object');
    final properties = <String, PropertySchema>{};
    for (final entry in rawProperties.entries) {
      final propertyName = entry.key;
      final value = entry.value;
      final at = 'properties.$propertyName';
      if (propertyName is! String || !eventNamePattern.hasMatch(propertyName)) {
        fail('property name "$propertyName" must match ^[a-z][a-z0-9_]*\$');
      }
      if (value is! Map) fail('$at: expected an object');
      for (final k in value.keys) {
        if (k != 'type' && k != 'required' && k != 'constraints') {
          fail('$at: unknown field "$k"');
        }
      }
      final type = value['type'];
      if (type != null && !propertyTypes.contains(type)) {
        fail('$at.type must be one of ${propertyTypes.join(', ')} or null');
      }
      final required = value['required'];
      if (required is! bool) fail('$at.required must be true or false');
      PropertyConstraints? constraints;
      if (value.containsKey('constraints')) {
        constraints = PropertyConstraints.tryParse(value['constraints']);
        if (constraints == null) fail('$at.constraints is malformed');
      }
      properties[propertyName] = PropertySchema(
          type: type as String?, required: required, constraints: constraints);
    }

    final rawBindings = json['bindings'];
    if (rawBindings is! Map) fail('"bindings" must be an object');
    final bindings = <String, String>{};
    for (final entry in rawBindings.entries) {
      if (entry.key is! String || !properties.containsKey(entry.key)) {
        fail('binding "${entry.key}" has no matching property');
      }
      final value = entry.value;
      if (value is! String) fail('bindings.${entry.key} must be a string');
      final problem = validateBinding(value);
      if (problem != null) fail('bindings.${entry.key}: $problem');
      bindings[entry.key as String] = value;
    }

    final detected = EventSuggestion.tryParse(json['detected']);
    if (detected == null) fail('"detected" is missing or malformed');

    final decidedAt = json['decided_at'];
    final notes = json['notes'];
    final present = json['source_present'];
    if (decidedAt != null && decidedAt is! String) {
      fail('"decided_at" must be a string or null');
    }
    if (notes != null && notes is! String) {
      fail('"notes" must be a string or null');
    }
    if (present is! bool) fail('"source_present" must be true or false');

    return ConfiguredEvent(
      id: id,
      key: key,
      name: name as String,
      kind: kind,
      screenId: screenId as String?,
      detected: detected,
      decision: decision,
      decidedAt: decidedAt as String?,
      notes: notes as String?,
      description: description as String?,
      sourcePresent: present,
      properties: properties,
      bindings: bindings,
    );
  }
}

/// Longest event description, in characters.
const maxDescriptionLength = 200;

/// Why [text] is not a valid event description, or null when it is: one
/// line of plain text, at most [maxDescriptionLength] characters.
String? validateDescription(Object? text) {
  if (text is! String || text.trim().isEmpty) {
    return 'description must be a non-empty string';
  }
  if (text.length > maxDescriptionLength) {
    return 'description is longer than $maxDescriptionLength characters';
  }
  if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(text)) {
    return 'description must be a single line of plain text';
  }
  return null;
}

/// Why [name] is not a valid event or property name, or null when it is.
String? validateEventName(Object? name) {
  if (name is! String || name.isEmpty) return 'name must be a non-empty string';
  if (!eventNamePattern.hasMatch(name)) {
    return 'name "$name" must be lowercase snake_case (letters, digits, underscores; starting with a letter)';
  }
  if (name.length > maxEventNameLength) {
    return 'name is longer than $maxEventNameLength characters';
  }
  return null;
}

/// Contents of `.pathwise/event-config.json`: the developer's decisions.
class EventConfig {
  EventConfig({List<ConfiguredEvent>? events}) : events = events ?? [];

  static const currentSchemaVersion = '1.0';

  final List<ConfiguredEvent> events;

  ConfiguredEvent? byName(String name) {
    for (final e in events) {
      if (e.name == name) return e;
    }
    return null;
  }

  ConfiguredEvent? byKey(String key) {
    for (final e in events) {
      if (e.key == key) return e;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'schema_version': currentSchemaVersion,
        'events': [for (final e in events) e.toJson()],
      };

  /// Strict parse. Throws [PathwiseException] naming [origin].
  factory EventConfig.fromJson(Map<String, dynamic> json,
      {required String origin}) {
    Never fail(String problem) =>
        throw PathwiseException('Invalid event config $origin: $problem');

    for (final k in json.keys) {
      if (k != 'schema_version' && k != 'events') fail('unknown field "$k"');
    }
    final version = json['schema_version'];
    if (version is! String || !RegExp(r'^1\.\d+$').hasMatch(version)) {
      fail('unsupported or missing "schema_version" (expected 1.x)');
    }
    final raw = json['events'];
    if (raw is! List) fail('"events" must be a list');

    final events = <ConfiguredEvent>[];
    final names = <String>{};
    final keys = <String>{};
    for (var i = 0; i < raw.length; i++) {
      final event = ConfiguredEvent.fromJson(
          raw[i], 'Invalid event config $origin: events[$i]');
      if (!names.add(event.name)) {
        fail('events[$i]: duplicate event name "${event.name}"');
      }
      if (!keys.add(event.key)) {
        fail('events[$i]: duplicate key "${event.key}"');
      }
      events.add(event);
    }
    return EventConfig(events: events);
  }
}
