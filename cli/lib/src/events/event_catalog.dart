import '../analyzer/model/analysis_result.dart';
import '../analyzer/model/findings.dart';
import 'binding_validator.dart';
import 'event_config.dart';
import 'event_suggestion.dart';
import 'suggestion_builder.dart';

/// What the developer sees for an event.
///
/// The stored [EventDecision] says what the developer decided. For approved
/// events the status is refined from the source: [integrationRequired] until a
/// `JourneySDK.trackAction('<name>')` call exists, then [integrated]. Only the
/// decision is persisted; integration state is always recomputed.
enum EventStatus {
  suggested('suggested'),
  pendingReview('pending_review'),
  rejected('rejected'),
  integrationRequired('integration_required'),
  integrated('integrated');

  const EventStatus(this.json);
  final String json;

  static EventStatus? tryParse(String value) {
    for (final s in values) {
      if (s.json == value) return s;
    }
    return null;
  }
}

/// A configured event together with what the current analysis says about it.
class EventView {
  EventView({
    required this.event,
    required this.status,
    required this.calls,
    required this.integrationNotes,
  });

  final ConfiguredEvent event;
  final EventStatus status;

  /// Existing `trackAction` calls using this event's name.
  final List<TrackingCallFinding> calls;

  /// Differences between the existing calls and the configuration.
  final List<String> integrationNotes;

  bool get isApproved => event.decision == EventDecision.approved;
}

/// Joins stored configuration with fresh suggestions and the analysis.
class EventCatalog {
  EventCatalog._(this.config, this.analysis, this.suggestions);

  final EventConfig config;
  final AnalysisResult analysis;
  final List<EventSuggestion> suggestions;

  /// Merges suggestions derived from [analysis] into [stored] (in place).
  ///
  /// - New suggestions become `suggested` entries seeded with their candidate
  ///   properties and bindings found in source.
  /// - Existing entries keep every developer-owned field and only refresh
  ///   what detection owns: the `detected` snapshot, screen and kind.
  /// - Entries whose source is gone are kept and flagged, never deleted.
  factory EventCatalog.merge(EventConfig stored, AnalysisResult analysis) {
    final suggestions = EventSuggestionBuilder().build(analysis);
    final suggestionKeys = {for (final s in suggestions) s.key};
    final seen = <String>{};

    for (final suggestion in suggestions) {
      seen.add(suggestion.key);
      final existing = stored.byKey(suggestion.key) ??
          _integratedEntry(stored, suggestion, suggestionKeys, seen);
      if (existing == null) {
        // A tracking call whose name is already configured is that event,
        // called from another place (for example after a sheet returns a
        // choice). It is not a new event.
        if (suggestion.origin == EventOrigin.trackingCall &&
            stored.byName(suggestion.name) != null) {
          continue;
        }
        stored.events.add(_seed(suggestion, stored));
      } else {
        seen.add(existing.key);
        existing
          ..detected = suggestion
          ..screenId = suggestion.screenId
          ..kind = suggestion.kind
          ..sourcePresent = true;
      }
    }
    for (final entry in stored.events) {
      if (!seen.contains(entry.key)) entry.sourcePresent = false;
    }
    return EventCatalog._(stored, analysis, suggestions);
  }

  /// The entry a new tracking call belongs to, when the developer added the
  /// call for an event that was configured from a UI callback.
  ///
  /// Adding `trackAction('add_to_cart')` to a callback removes that callback's
  /// `ui:` suggestion and creates a `track:add_to_cart` one. Without this
  /// lookup the approved entry would be orphaned and a duplicate seeded. The
  /// entry is adopted only when its own suggestion is gone and nothing else
  /// claimed it in this merge.
  static ConfiguredEvent? _integratedEntry(
    EventConfig stored,
    EventSuggestion suggestion,
    Set<String> suggestionKeys,
    Set<String> seen,
  ) {
    if (suggestion.origin != EventOrigin.trackingCall) return null;
    final entry = stored.byName(suggestion.name);
    if (entry == null ||
        entry.key == suggestion.key ||
        suggestionKeys.contains(entry.key) ||
        seen.contains(entry.key)) {
      return null;
    }
    return entry;
  }

  static ConfiguredEvent _seed(EventSuggestion s, EventConfig stored) {
    var name = s.name;
    for (var n = 2; stored.byName(name) != null; n++) {
      final suffix = '_$n';
      name =
          '${s.name.substring(0, (maxEventNameLength - suffix.length).clamp(0, s.name.length))}$suffix';
    }

    final properties = <String, PropertySchema>{};
    final bindings = <String, String>{};
    for (final c in s.candidates) {
      // Candidates the developer cannot use as-is are shown but not seeded.
      if (validateEventName(c.name) != null) continue;
      // Fields only used in logic, or merely available, are shown not seeded.
      if (c.usage == 'other' || c.usage == 'available') continue;
      properties[c.name] = PropertySchema(
        type: propertyTypes.contains(c.type) ? c.type : null,
      );
      final hint = c.bindingHint;
      if (hint != null && _isValidBinding(hint)) bindings[c.name] = hint;
    }

    return ConfiguredEvent(
      id: s.id,
      key: s.key,
      name: name,
      kind: s.kind,
      screenId: s.screenId,
      detected: s,
      properties: properties,
      bindings: bindings,
    );
  }

  static bool _isValidBinding(String hint) => validateBinding(hint) == null;

  List<EventView> get views => [for (final e in config.events) view(e)];

  /// Finds an event by name, then by id.
  EventView? find(String ref) {
    final event = config.byName(ref) ??
        config.events.where((e) => e.id == ref).firstOrNull;
    return event == null ? null : view(event);
  }

  EventView view(ConfiguredEvent event) {
    final calls = [
      for (final c in analysis.trackingCalls)
        if (c.eventName == event.name) c,
    ];
    final status = switch (event.decision) {
      EventDecision.suggested => EventStatus.suggested,
      EventDecision.pendingReview => EventStatus.pendingReview,
      EventDecision.rejected => EventStatus.rejected,
      EventDecision.approved => calls.isEmpty
          ? EventStatus.integrationRequired
          : EventStatus.integrated,
    };
    return EventView(
      event: event,
      status: status,
      calls: calls,
      integrationNotes: event.decision == EventDecision.approved
          ? _driftNotes(event, calls)
          : const [],
    );
  }

  /// Differences between existing calls and the approved configuration.
  List<String> _driftNotes(
      ConfiguredEvent event, List<TrackingCallFinding> calls) {
    final notes = <String>[];
    for (final call in calls) {
      final at = call.location;
      if (!call.propertiesAnalyzed) {
        notes.add(
            'Call at $at builds its properties dynamically; they could not be compared.');
        continue;
      }
      for (final entry in event.properties.entries) {
        final passed = call.propertyExpressions[entry.key];
        if (passed == null) {
          if (entry.value.required) {
            notes.add(
                'Call at $at does not pass required property "${entry.key}".');
          }
        } else if (event.bindings[entry.key] != null &&
            passed != event.bindings[entry.key]) {
          notes.add(
              'Call at $at passes `$passed` for "${entry.key}"; the configured binding is `${event.bindings[entry.key]}`.');
        }
      }
      for (final name in call.propertyTypes.keys) {
        if (!event.properties.containsKey(name)) {
          notes.add(
              'Call at $at passes "$name", which is not in the configured schema.');
        }
      }
    }
    return notes;
  }
}
