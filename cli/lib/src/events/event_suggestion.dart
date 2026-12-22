import '../analyzer/model/common.dart';

/// Manifest event type (`events[].type`). Navigation events are produced by
/// the SDK's navigator observer and are never suggested here.
enum EventKind {
  interaction,
  custom;

  static EventKind? tryParse(Object? value) {
    for (final k in values) {
      if (k.name == value) return k;
    }
    return null;
  }
}

/// Where a suggestion came from.
enum EventOrigin {
  /// An existing `JourneySDK.trackAction('literal')` call in source.
  trackingCall('tracking_call'),

  /// A UI callback with no tracking call yet.
  interaction('interaction');

  const EventOrigin(this.json);
  final String json;

  static EventOrigin? tryParse(Object? value) {
    for (final o in values) {
      if (o.json == value) return o;
    }
    return null;
  }
}

/// A property seen in source. Only a candidate: the developer decides whether
/// it becomes part of the event schema.
class CandidateProperty {
  const CandidateProperty({
    required this.name,
    this.type,
    this.bindingHint,
    this.usage,
  });

  final String name;

  /// `string`, `number` or `boolean` from a literal value; null when unknown.
  final String? type;

  /// Source text of the value in an existing call (for example
  /// `option.symbol`). Text only.
  final String? bindingHint;

  /// For fields read from a list or grid item: `displayed` (shown to the user
  /// in the item) or `other` (only used in logic). Null for properties already
  /// passed to an existing tracking call.
  final String? usage;

  Map<String, dynamic> toJson() => {
        'name': name,
        'type': type,
        'binding_hint': bindingHint,
        'usage': usage,
      };

  static CandidateProperty? tryParse(Object? value) {
    if (value is! Map || value['name'] is! String) return null;
    final type = value['type'];
    final hint = value['binding_hint'];
    final usage = value['usage'];
    if ((type != null && type is! String) ||
        (hint != null && hint is! String) ||
        (usage != null && usage is! String)) {
      return null;
    }
    return CandidateProperty(
      name: value['name'] as String,
      type: type as String?,
      bindingHint: hint as String?,
      usage: usage as String?,
    );
  }
}

class SuggestionTrigger {
  const SuggestionTrigger({required this.widget, required this.callback});

  /// `InkWell`, `ElevatedButton.icon`, ...
  final String widget;

  /// `onTap` or `onPressed`.
  final String callback;

  Map<String, dynamic> toJson() => {'widget': widget, 'callback': callback};

  static SuggestionTrigger? tryParse(Object? value) {
    if (value is! Map ||
        value['widget'] is! String ||
        value['callback'] is! String) {
      return null;
    }
    return SuggestionTrigger(
        widget: value['widget'] as String,
        callback: value['callback'] as String);
  }
}

class SuggestionComponent {
  const SuggestionComponent({
    required this.id,
    required this.widget,
    this.itemExpression,
    this.itemParameter,
    this.collection,
    this.itemType,
    this.itemVariable,
  });

  /// Analyzer dynamic component id.
  final String id;

  /// `ListView.builder`, `GridView.count`, ...
  final String widget;

  /// Source text of the expression reading the current item, such as
  /// `options[index]`.
  final String? itemExpression;
  final String? itemParameter;
  final String? collection;

  /// Class of the items (`Option`), when it could be read from source.
  final String? itemType;

  /// Variable holding the current item inside the builder (`option`).
  final String? itemVariable;

  Map<String, dynamic> toJson() => {
        'id': id,
        'widget': widget,
        'item_expression': itemExpression,
        'item_parameter': itemParameter,
        'collection': collection,
        'item_type': itemType,
        'item_variable': itemVariable,
      };

  static SuggestionComponent? tryParse(Object? value) {
    if (value is! Map || value['id'] is! String || value['widget'] is! String) {
      return null;
    }
    String? str(String key) =>
        value[key] is String ? value[key] as String : null;
    return SuggestionComponent(
      id: value['id'] as String,
      widget: value['widget'] as String,
      itemExpression: str('item_expression'),
      itemParameter: str('item_parameter'),
      collection: str('collection'),
      itemType: str('item_type'),
      itemVariable: str('item_variable'),
    );
  }
}

/// A reusable event the developer may track, derived from analyzer findings.
///
/// Suggestions are derived data: they can be rebuilt from an `AnalysisResult`
/// at any time. Developer decisions live in `EventConfig`, attached by [key].
class EventSuggestion {
  const EventSuggestion({
    required this.id,
    required this.key,
    required this.name,
    required this.kind,
    required this.origin,
    required this.screenId,
    required this.screenClass,
    required this.ownerClass,
    required this.trigger,
    required this.component,
    required this.label,
    required this.source,
    required this.callbackSource,
    required this.candidates,
    required this.confidence,
    required this.findingIds,
    this.nameNote,
  });

  /// `evt_` plus a hash of [key]. Stable while the key is stable.
  final String id;

  /// Identity that survives edits that only move code. `track:<event_name>` for
  /// tracking calls; `ui:<class>:<widget>.<callback>:<discriminator>:<n>` for
  /// interactions.
  final String key;

  /// Suggested event name, built from static facts only.
  final String name;
  final EventKind kind;
  final EventOrigin origin;

  /// Manifest screen id, null when the code is not on a classified screen.
  final String? screenId;
  final String? screenClass;
  final String? ownerClass;
  final SuggestionTrigger? trigger;
  final SuggestionComponent? component;
  final String? label;

  /// The widget (or, without one, the tracking call).
  final SourceLocation source;

  /// The callback that should contain the tracking call.
  final SourceLocation? callbackSource;
  final List<CandidateProperty> candidates;
  final Confidence confidence;

  /// Analyzer finding ids this suggestion was derived from.
  final List<String> findingIds;

  /// Set when [name] was changed to avoid a clash with another event, or does
  /// not match the literal used in source. The developer should check it.
  final String? nameNote;

  EventSuggestion withName(String newName, String note) => EventSuggestion(
        id: id,
        key: key,
        name: newName,
        kind: kind,
        origin: origin,
        screenId: screenId,
        screenClass: screenClass,
        ownerClass: ownerClass,
        trigger: trigger,
        component: component,
        label: label,
        source: source,
        callbackSource: callbackSource,
        candidates: candidates,
        confidence: confidence,
        findingIds: findingIds,
        nameNote: note,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'key': key,
        'name': name,
        'kind': kind.name,
        'origin': origin.json,
        'screen_id': screenId,
        'screen_class': screenClass,
        'owner_class': ownerClass,
        'trigger': trigger?.toJson(),
        'component': component?.toJson(),
        'label': label,
        'source': source.toJson(),
        'callback_source': callbackSource?.toJson(),
        'candidate_properties': [for (final c in candidates) c.toJson()],
        'confidence': confidence.toJson(),
        'finding_ids': findingIds,
        'name_note': nameNote,
      };

  /// Parses a stored suggestion. Returns null when malformed.
  static EventSuggestion? tryParse(Object? value) {
    if (value is! Map) return null;
    final kind = EventKind.tryParse(value['kind']);
    final origin = EventOrigin.tryParse(value['origin']);
    final source = SourceLocation.tryParse(value['source']);
    final confidence = Confidence.tryParse(value['confidence']);
    final candidates = value['candidate_properties'];
    final findings = value['finding_ids'];
    if (value['id'] is! String ||
        value['key'] is! String ||
        value['name'] is! String ||
        kind == null ||
        origin == null ||
        source == null ||
        confidence == null ||
        candidates is! List ||
        findings is! List) {
      return null;
    }
    final parsedCandidates = [
      for (final c in candidates) CandidateProperty.tryParse(c)
    ];
    if (parsedCandidates.contains(null) || findings.any((f) => f is! String)) {
      return null;
    }
    String? str(String key) =>
        value[key] is String ? value[key] as String : null;
    return EventSuggestion(
      id: value['id'] as String,
      key: value['key'] as String,
      name: value['name'] as String,
      kind: kind,
      origin: origin,
      screenId: str('screen_id'),
      screenClass: str('screen_class'),
      ownerClass: str('owner_class'),
      trigger: SuggestionTrigger.tryParse(value['trigger']),
      component: SuggestionComponent.tryParse(value['component']),
      label: str('label'),
      source: source,
      callbackSource: SourceLocation.tryParse(value['callback_source']),
      candidates: parsedCandidates.cast<CandidateProperty>(),
      confidence: confidence,
      findingIds: findings.cast<String>(),
      nameNote: str('name_note'),
    );
  }
}
