import '../analyzer/model/analysis_result.dart';
import '../analyzer/model/common.dart';
import '../analyzer/model/findings.dart';
import '../manifest/screen_id.dart';
import 'binding_validator.dart';
import 'event_suggestion.dart';
import 'stable_id.dart';

/// Valid event and property names (same pattern as the manifest schema).
final eventNamePattern = RegExp(r'^[a-z][a-z0-9_]*$');
const maxEventNameLength = 64;

/// Derives [EventSuggestion]s from an [AnalysisResult].
///
/// Pure: reads findings only, never source files, so the same analysis always
/// yields the same suggestions. Rules:
///
/// - Every `Pathwise.trackAction('literal')` call becomes a suggestion named
///   after its literal (calls with the same name are one event).
/// - An interaction becomes a suggestion when it has no tracking call yet and
///   either sits inside a dynamic component, or does not open another screen
///   and is more than a plain close. Opening a screen is already covered by
///   `screen_view` events; a bare `Navigator.pop(context)` (Cancel, Close)
///   is not a business action. Popping with a value (a choice in a sheet) and
///   doing work before popping (Place order) are suggested.
/// - A widget that only forwards its own `onTap`/`onPressed` field is skipped;
///   the interaction is suggested where the widget is used.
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

    // Types of item fields, by the expression that reads them. A call that
    // passes `option.symbol` gets the declared type of `Option.symbol`.
    final fieldTypes = {
      if (component != null)
        for (final f in component.itemFields)
          f.expression: _propertyType(f.declaredType),
    };

    // First call that mentions a property wins; later calls add new names only.
    final candidates = <String, CandidateProperty>{};
    for (final call in calls) {
      for (final property in call.propertyTypes.entries) {
        final hint = call.propertyExpressions[property.key];
        final type =
            property.value == 'unknown' ? fieldTypes[hint] : property.value;
        candidates.putIfAbsent(
          property.key,
          () => CandidateProperty(
            name: property.key,
            type: type,
            bindingHint: hint,
          ),
        );
      }
    }

    // Item fields the call does not pass are offered, never seeded.
    if (component != null) {
      final passed = {
        for (final c in candidates.values)
          if (c.bindingHint != null) c.bindingHint,
      };
      for (final c in _fieldCandidates(component)) {
        if (candidates.containsKey(c.name) || passed.contains(c.bindingHint)) {
          continue;
        }
        candidates[c.name] = CandidateProperty(
          name: c.name,
          type: c.type,
          bindingHint: c.bindingHint,
          usage: 'available',
        );
      }
    }

    final screen = interaction?.screen ?? primary.screen;
    final key = 'track:$rawName';
    final name = sanitizeEventName(rawName);
    return EventSuggestion(
      id: _idFor(key),
      key: key,
      name: name,
      nameNote: name == rawName
          ? null
          : 'Source uses "$rawName", which is not a valid event name. '
              'Suggested "$name"; change the string in source to match.',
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
      if (i.forwardsCallback) continue; // Reported where the widget is used.
      final component = i.dynamicComponentId == null
          ? null
          : components[i.dynamicComponentId];
      if (component == null && _coveredByNavigation(i)) continue;
      // An instrumented interaction emits no suggestion (its tracking call
      // does) but still takes its ordinal below, so adding a call to one
      // button does not shift the keys of the buttons after it.
      final instrumented = i.trackingCallIds.isNotEmpty;

      final widget = _widgetName(i.widgetType, i.constructor);
      final prefix = i.screen != null
          ? deriveScreenId(i.screen!)
          : i.ownerClass != null
              ? toSnakeCase(i.ownerClass!)
              : 'app';
      final verb = _verb(i);

      // Keys use only what older versions used (literal labels), so stored
      // decisions stay attached; names may use more (icons, label hints).
      final String discriminator;
      final String name;
      if (component != null) {
        final collection = _collectionName(component.collectionExpression);
        name = _clip('${_itemAction(i)}_${_itemNoun(component, collection)}');
        discriminator =
            'dyn:${collection ?? _widgetName(component.widgetType, component.constructor)}';
      } else if (i.label != null && i.label!.trim().isNotEmpty) {
        final noun = toSnakeCase(i.label!);
        name = _clip('${prefix}_${noun}_$verb');
        discriminator = 'label:$noun';
      } else {
        final hint = i.labelHint ?? i.icon;
        final noun = hint != null && hint.trim().isNotEmpty
            ? toSnakeCase(hint)
            : toSnakeCase(widget);
        name = _clip('${prefix}_${noun}_$verb');
        discriminator = '';
      }

      final base =
          'ui:${i.ownerClass ?? i.location.file}:$widget.${i.callback}:$discriminator';
      final ordinal = ordinals.update(base, (n) => n + 1, ifAbsent: () => 1);
      final key = '$base:$ordinal';
      if (instrumented) continue;

      suggestions.add(EventSuggestion(
        id: _idFor(key),
        key: key,
        name: name,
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
        candidates: component == null ? const [] : _fieldCandidates(component),
        // An uninspected callback body makes "contains no navigation" weaker.
        confidence: i.callbackAnalyzed ? i.confidence : _lowered(i.confidence),
        findingIds: [i.id, if (component != null) component.id],
      ));
    }
    return suggestions;
  }

  // Helpers

  /// Whether `screen_view` events already describe this interaction.
  bool _coveredByNavigation(InteractionFinding i) {
    // Opening a screen is a screen view, unless the handler does work first
    // (web: Place order saves, then goes home).
    if (i.navigatesForward && !i.performsWork) return true;
    return i.onlyNavigates && !i.returnsResult; // Cancel, Close, Back.
  }

  /// Last word of a generated name, from the callback.
  String _verb(InteractionFinding i) => switch (i.callback) {
        'onClick' => 'click',
        'onDoubleClick' => 'double_click',
        'onSubmit' => 'submit',
        'onValueChange' || 'onSelect' => 'select',
        'onCheckedChange' || 'onPressedChange' => 'toggle',
        'onPressed' => 'press',
        'onLongPress' => 'long_press',
        'onDoubleTap' => 'double_tap',
        'onDismissed' => 'swipe',
        'onChanged' ||
        'onChange' ||
        'onSelected' ||
        'onSelectionChanged' =>
          _isToggle(i.widgetType) ? 'toggle' : 'select',
        'onDestinationSelected' => 'select',
        'onTap' => 'tap',
        final custom when _isCustomHandler(custom) => _handlerWords(custom),
        _ => 'tap',
      };

  static const _standardCallbacks = {
    'onTap',
    'onPressed',
    'onLongPress',
    'onDoubleTap',
    'onSelected',
    'onChanged',
    'onDestinationSelected',
    'onDismissed',
    'onSelectionChanged',
    'onClick',
    'onDoubleClick',
    'onSubmit',
    'onChange',
    'onSelect',
    'onValueChange',
    'onCheckedChange',
    'onPressedChange',
  };

  static const _webCallbacks = {'onClick', 'onDoubleClick', 'onSubmit'};

  /// A component's own handler prop (`onFavorite`, `onQuickAdd`).
  bool _isCustomHandler(String callback) =>
      !_standardCallbacks.contains(callback) &&
      RegExp(r'^on[A-Z]').hasMatch(callback);

  /// `onQuickAdd` gives `quick_add`.
  String _handlerWords(String callback) => toSnakeCase(callback.substring(2));

  /// First words of a name for an item of a list: the component's handler
  /// (`favorite_product`), else the control's label (`remove_cart_item`,
  /// `increase_quantity_cart_item`), else a verb from the callback.
  String _itemAction(InteractionFinding i) {
    if (_isCustomHandler(i.callback)) return _handlerWords(i.callback);
    // Web lists put several labelled buttons on one row (−, +, Remove);
    // Flutter item labels are usually the item's own text, not an action.
    final words =
        _webCallbacks.contains(i.callback) ? (i.label ?? i.labelHint) : null;
    if (words != null &&
        RegExp(r'[A-Za-z]{3}').hasMatch(words) &&
        words.length <= 30) {
      return toSnakeCase(words);
    }
    return _itemVerb(i);
  }

  /// First word of a generated name for an item of a list or grid.
  String _itemVerb(InteractionFinding i) => switch (i.callback) {
        'onLongPress' => 'long_press',
        'onDoubleTap' => 'double_tap',
        'onDismissed' => 'remove',
        'onChanged' ||
        'onChange' =>
          _isToggle(i.widgetType) ? 'toggle' : 'select',
        'onDoubleClick' => 'double_click',
        'onCheckedChange' || 'onPressedChange' => 'toggle',
        _ => 'select',
      };

  bool _isToggle(String widget) =>
      const {
        'Switch',
        'SwitchListTile',
        'CupertinoSwitch',
        'Checkbox',
        'CheckboxListTile',
        'FilterChip',
        'checkbox',
        'radio',
        'Toggle',
      }.contains(widget) ||
      RegExp(r'(Switch|Checkbox|Toggle)$').hasMatch(widget);

  /// Makes generated names unique. When names clash, each one gets its screen
  /// as a prefix (`select_option` becomes `option_chain_select_option`); a
  /// remaining clash gets `_2`, `_3`, ... Every clashing suggestion carries a
  /// note so the developer reviews it. Names taken from tracking calls are
  /// never changed.
  List<EventSuggestion> _withUniqueNames(List<EventSuggestion> suggestions) {
    final used = {
      for (final s in suggestions)
        if (s.origin == EventOrigin.trackingCall) s.name,
    };
    final counts = <String, int>{};
    for (final s in suggestions) {
      if (s.origin != EventOrigin.trackingCall) {
        counts.update(s.name, (n) => n + 1, ifAbsent: () => 1);
      }
    }

    return [
      for (final s in suggestions)
        if (s.origin == EventOrigin.trackingCall)
          s
        else
          _deduplicated(s, counts[s.name]! > 1 || used.contains(s.name), used),
    ];
  }

  EventSuggestion _deduplicated(
      EventSuggestion s, bool clashes, Set<String> used) {
    if (!clashes) {
      used.add(s.name);
      return s;
    }
    var name = s.name;
    final prefix = s.screenId ??
        (s.ownerClass != null ? toSnakeCase(s.ownerClass!) : 'app');
    if (!name.startsWith('${prefix}_')) name = _clip('${prefix}_$name');
    name = _uniqueName(name, used);
    return s.withName(
        name,
        name == s.name
            ? 'Several events would be named "${s.name}"; give this one a specific name.'
            : 'Several events would be named "${s.name}"; this one was changed to "$name".');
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

  /// Noun for `select_<noun>`: the item class (`Option`), else the variable
  /// holding the item (`option`), else the collection (`watchlist`).
  String _itemNoun(DynamicComponentFinding component, String? collection) {
    final type = component.itemType;
    const generic = {
      'string',
      'number',
      'boolean',
      'String',
      'int',
      'double',
      'num',
      'bool',
      'Object',
      'dynamic',
      'Map',
      'List',
      'Set',
      'Iterable',
    };
    if (type != null && !generic.contains(type)) return toSnakeCase(type);
    final variable = component.itemVariable;
    if (variable != null) return toSnakeCase(variable);
    if (collection != null) return collection;
    return '${toSnakeCase(_widgetName(component.widgetType, component.constructor))}_item';
  }

  /// Properties for a dynamic component's item: the fields read from the item,
  /// displayed ones first. Types come from the item class declaration; a
  /// binding is offered only when it is a valid plain reference.
  List<CandidateProperty> _fieldCandidates(DynamicComponentFinding component) {
    final result = <String, CandidateProperty>{};
    final ordered = [
      ...component.itemFields.where((f) => f.displayed),
      ...component.itemFields.where((f) => !f.displayed),
    ];
    for (final field in ordered) {
      final name = toSnakeCase(field.path.replaceAll('.', '_'));
      result.putIfAbsent(
        name,
        () => CandidateProperty(
          name: name,
          type: _propertyType(field.declaredType),
          bindingHint:
              field.bindable && validateBinding(field.expression) == null
                  ? field.expression
                  : null,
          usage: field.displayed ? 'displayed' : 'other',
        ),
      );
    }
    return result.values.toList();
  }

  /// Dart type text to a manifest property type; null when unknown.
  String? _propertyType(String? declared) {
    final type = declared?.replaceAll(RegExp(r'[?!\s]'), '');
    return switch (type) {
      'String' || 'string' => 'string',
      'int' => 'integer',
      'double' || 'num' || 'number' => 'number',
      'bool' || 'boolean' => 'boolean',
      _ => null,
    };
  }

  SuggestionComponent _componentOf(DynamicComponentFinding d) =>
      SuggestionComponent(
        id: d.id,
        widget: _widgetName(d.widgetType, d.constructor),
        itemExpression: d.itemExpression,
        itemParameter: d.itemParameter,
        collection: d.collectionExpression,
        itemType: d.itemType,
        itemVariable: d.itemVariable,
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

  static String _idFor(String key) => 'evt_${stableHash(key)}';
}
