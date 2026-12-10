import '../analyzer/model/analysis_result.dart';
import '../analyzer/model/common.dart';
import '../analyzer/model/findings.dart';
import '../manifest/screen_id.dart';
import 'event_suggestion.dart';

/// Valid event and property names (same pattern as the manifest schema).
final eventNamePattern = RegExp(r'^[a-z][a-z0-9_]*$');
const maxEventNameLength = 64;

/// Derives [EventSuggestion]s from an [AnalysisResult].
///
/// Pure: reads findings only, never source files, so the same analysis always
/// yields the same suggestions. Rules:
///
/// - Every `JourneySDK.trackAction('literal')` call becomes a suggestion named
///   after its literal (calls with the same name are one event).
/// - An interaction becomes a suggestion when it has no tracking call yet and
///   either sits inside a dynamic component or contains no navigation. A tap
///   that only navigates is already covered by `screen_view` events.
/// - Names for interactions come from static facts (screen, label, collection
///   identifier, trigger). They are placeholders for the developer to rename.
///   No name is ever built from a runtime value.
class EventSuggestionBuilder {
  List<EventSuggestion> build(AnalysisResult result) {
    final interactionsById = {for (final i in result.interactions) i.id: i};
    final componentsById = {for (final d in result.dynamicComponents) d.id: d};

    final suggestions = <EventSuggestion>[
      ..._fromTrackingCalls(result, interactionsById, componentsById),
      ..._fromInteractions(result, componentsById),
    ]..sort((a, b) {
        final byLocation = a.source.compareTo(b.source);
        return byLocation != 0 ? byLocation : a.key.compareTo(b.key);
      });

    return _withUniqueNames(suggestions);
  }

  // Tracking calls

  List<EventSuggestion> _fromTrackingCalls(
    AnalysisResult result,
    Map<String, InteractionFinding> interactions,
    Map<String, DynamicComponentFinding> components,
  ) {
    final byName = <String, List<TrackingCallFinding>>{};
    for (final call in result.trackingCalls) {
      final name = call.eventName;
      if (name != null) byName.putIfAbsent(name, () => []).add(call);
    }

    return [
      for (final entry in byName.entries)
        _trackingSuggestion(entry.key, entry.value, interactions, components),
    ];
  }

  EventSuggestion _trackingSuggestion(
    String rawName,
    List<TrackingCallFinding> calls,
    Map<String, InteractionFinding> interactions,
    Map<String, DynamicComponentFinding> components,
  ) {
    final primary = calls.first;
    final interaction = primary.interactionId == null
        ? null
        : interactions[primary.interactionId];
    final component = primary.dynamicComponentId == null
        ? null
        : components[primary.dynamicComponentId];

    // First call that mentions a property wins; later calls add new names only.
    final candidates = <String, CandidateProperty>{};
    for (final call in calls) {
      for (final property in call.propertyTypes.entries) {
        final type = property.value == 'unknown' ? null : property.value;
        candidates.putIfAbsent(
          property.key,
          () => CandidateProperty(
            name: property.key,
            type: type,
            bindingHint: call.propertyExpressions[property.key],
          ),
        );
      }
    }

    final screen = interaction?.screen ?? primary.screen;
    final key = 'track:$rawName';
    return EventSuggestion(
      id: _idFor(key),
      key: key,
      name: sanitizeEventName(rawName),
      kind: interaction == null ? EventKind.custom : EventKind.interaction,
      origin: EventOrigin.trackingCall,
      screenId: screen == null ? null : deriveScreenId(screen),
      screenClass: screen,
      ownerClass: interaction?.ownerClass ?? primary.ownerClass,
      trigger: interaction == null
          ? null
          : SuggestionTrigger(
              widget:
                  _widgetName(interaction.widgetType, interaction.constructor),
              callback: interaction.callback),
      component: component == null ? null : _componentOf(component),
      label: interaction?.label,
      source: interaction?.location ?? primary.location,
      callbackSource: interaction?.callbackLocation,
      candidates: candidates.values.toList(),
      confidence: primary.confidence,
      findingIds: [
        if (interaction != null) interaction.id,
        for (final c in calls) c.id,
        if (component != null) component.id,
      ],
    );
  }

  // Interactions

  List<EventSuggestion> _fromInteractions(
    AnalysisResult result,
    Map<String, DynamicComponentFinding> components,
  ) {
    final ordinals = <String, int>{};
    final suggestions = <EventSuggestion>[];

    // `result.interactions` is sorted by location, which makes ordinals stable.
    for (final i in result.interactions) {
      if (i.trackingCallIds.isNotEmpty) continue; // Already instrumented.
      final component = i.dynamicComponentId == null
          ? null
          : components[i.dynamicComponentId];
      if (component == null && i.containsNavigation) continue;

      final widget = _widgetName(i.widgetType, i.constructor);
      final prefix = i.screen != null
          ? deriveScreenId(i.screen!)
          : i.ownerClass != null
              ? toSnakeCase(i.ownerClass!)
              : 'app';
      final verb = i.callback == 'onPressed' ? 'press' : 'tap';

      final String discriminator;
      final String noun;
      if (component != null) {
        final collection = _collectionName(component.collectionExpression);
        noun =
            '${collection ?? toSnakeCase(_widgetName(component.widgetType, component.constructor))}_item';
        discriminator =
            'dyn:${collection ?? _widgetName(component.widgetType, component.constructor)}';
      } else if (i.label != null && i.label!.trim().isNotEmpty) {
        noun = toSnakeCase(i.label!);
        discriminator = 'label:$noun';
      } else {
        noun = toSnakeCase(widget);
        discriminator = '';
      }

      final base =
          'ui:${i.ownerClass ?? i.location.file}:$widget.${i.callback}:$discriminator';
      final ordinal = ordinals.update(base, (n) => n + 1, ifAbsent: () => 1);
      final key = '$base:$ordinal';

      suggestions.add(EventSuggestion(
        id: _idFor(key),
        key: key,
        name: _clip('${prefix}_${noun}_$verb'),
        kind: EventKind.interaction,
        origin: EventOrigin.interaction,
        screenId: i.screen == null ? null : deriveScreenId(i.screen!),
        screenClass: i.screen,
        ownerClass: i.ownerClass,
        trigger: SuggestionTrigger(widget: widget, callback: i.callback),
        component: component == null ? null : _componentOf(component),
        label: i.label,
        source: i.location,
        callbackSource: i.callbackLocation,
        candidates: const [],
        // An uninspected callback body makes "contains no navigation" weaker.
        confidence: i.callbackAnalyzed ? i.confidence : _lowered(i.confidence),
        findingIds: [i.id, if (component != null) component.id],
      ));
    }
    return suggestions;
  }

  // Helpers

  /// Appends `_2`, `_3`, ... to generated names that collide. Names taken
  /// from tracking calls are never changed.
  List<EventSuggestion> _withUniqueNames(List<EventSuggestion> suggestions) {
    final used = {
      for (final s in suggestions)
        if (s.origin == EventOrigin.trackingCall) s.name,
    };
    return [
      for (final s in suggestions)
        if (s.origin == EventOrigin.trackingCall)
          s
        else
          _renamed(s, _uniqueName(s.name, used)),
    ];
  }

  String _uniqueName(String name, Set<String> used) {
    var candidate = name;
    for (var n = 2; used.contains(candidate); n++) {
      final suffix = '_$n';
      candidate = '${_clip(name, maxEventNameLength - suffix.length)}$suffix';
    }
    used.add(candidate);
    return candidate;
  }

  EventSuggestion _renamed(EventSuggestion s, String name) => name == s.name
      ? s
      : EventSuggestion(
          id: s.id,
          key: s.key,
          name: name,
          kind: s.kind,
          origin: s.origin,
          screenId: s.screenId,
          screenClass: s.screenClass,
          ownerClass: s.ownerClass,
          trigger: s.trigger,
          component: s.component,
          label: s.label,
          source: s.source,
          callbackSource: s.callbackSource,
          candidates: s.candidates,
          confidence: s.confidence,
          findingIds: s.findingIds,
        );

  SuggestionComponent _componentOf(DynamicComponentFinding d) =>
      SuggestionComponent(
        id: d.id,
        widget: _widgetName(d.widgetType, d.constructor),
        itemExpression: d.itemExpression,
        itemParameter: d.itemParameter,
        collection: d.collectionExpression,
      );

  String _widgetName(String type, String? constructor) =>
      constructor == null ? type : '$type.$constructor';

  /// The trailing identifier of a plain path (`widget.options` gives
  /// `options`). Null for anything more complex.
  String? _collectionName(String? expression) {
    if (expression == null) return null;
    final match = RegExp(r'^(?:[A-Za-z_]\w*\.)*([A-Za-z_]\w*)$')
        .firstMatch(expression.trim());
    return match == null ? null : toSnakeCase(match.group(1)!);
  }

  Confidence _lowered(Confidence c) => switch (c) {
        Confidence.high => Confidence.medium,
        _ => Confidence.low,
      };

  String _clip(String name, [int max = maxEventNameLength]) {
    if (name.length <= max) return name;
    return name.substring(0, max).replaceFirst(RegExp(r'_+$'), '');
  }

  /// A valid manifest event name for [raw]. Names already valid are unchanged.
  static String sanitizeEventName(String raw) {
    if (eventNamePattern.hasMatch(raw) && raw.length <= maxEventNameLength) {
      return raw;
    }
    final snake = toSnakeCase(raw);
    return snake.length <= maxEventNameLength
        ? snake
        : snake.substring(0, maxEventNameLength);
  }

  /// `evt_` + 16 hex digits of a 64-bit FNV-1a style hash of [key]. No
  /// cryptographic strength is needed: ids only have to be stable and distinct.
  static String _idFor(String key) {
    int fnv(String input, int seed) {
      var hash = seed;
      for (final unit in input.codeUnits) {
        hash = ((hash ^ unit) * 0x01000193) & 0xFFFFFFFF;
      }
      return hash;
    }

    final high = fnv(key, 0x811C9DC5);
    final low = fnv(key.split('').reversed.join(), 0x811C9DC5 ^ 0x5bd1e995);
    String hex(int v) => v.toRadixString(16).padLeft(8, '0');
    return 'evt_${hex(high)}${hex(low)}';
  }
}
