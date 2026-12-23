import 'analysis_result.dart';
import 'common.dart';
import 'findings.dart';

/// Reads an analysis report written by another analyzer (the web analyzer in
/// `cli/analyzers/web`), in the shape [AnalysisResult.toJson] writes.
/// Throws [FormatException] naming the first field that does not fit.
AnalysisResult analysisResultFromJson(Map<String, dynamic> json) {
  final r = _Reader(json, 'report');
  return AnalysisResult(
    files: r.list(
        'files',
        (x) => AnalyzedFile(
            x.str('path'), x.str('status'), x.integer('diagnostic_count'))),
    excludedFileCount:
        (json['summary'] as Map?)?['files_excluded'] as int? ?? 0,
    framework: r.optStr('framework') ?? 'flutter',
    screens: r.list(
      'screens',
      (x) => ScreenCandidate(
        id: x.str('id'),
        className: x.str('class_name'),
        location: x.location('location'),
        confidence: x.confidence('confidence'),
        baseClass: x.optStr('base_class'),
        stateClass: x.optStr('state_class'),
        reasons: x.list(
            'reasons', (y) => ScreenReason(y.str('code'), y.str('detail'))),
      ),
    ),
    routes: r.list(
      'routes',
      (x) => RouteFinding(
        id: x.str('id'),
        kind: x.oneOf('kind', RouteKind.values, (k) => k.json),
        path: x.optStr('path'),
        name: x.optStr('name'),
        destinationScreen: x.optStr('destination_screen'),
        destinationExpression: x.optStr('destination_expression'),
        status: x.oneOf(
            'destination_status', DestinationStatus.values, (s) => s.json),
        detectionMethod: x.str('detection_method'),
        location: x.location('location'),
        confidence: x.confidence('confidence'),
        unresolvedId: x.optStr('unresolved_id'),
      ),
    ),
    navigation: r.list(
      'navigation',
      (x) => NavigationFinding(
        id: x.str('id'),
        sourceClass: x.optStr('source_class'),
        sourceScreen: x.optStr('source_screen'),
        navigationMethod: x.str('navigation_method'),
        action: x.oneOf('action', NavigationAction.values, (a) => a.json),
        destinationScreen: x.optStr('destination_screen'),
        destinationRoute: x.optStr('destination_route'),
        destinationExpression: x.optStr('destination_expression'),
        destinationStatus: x.oneOf(
            'destination_status', DestinationStatus.values, (s) => s.json),
        resolutionMethod: x.optStr('resolution_method'),
        condition: x.optStr('condition'),
        interactionIds: x.strings('interaction_ids'),
        detectionMethod: x.str('detection_method'),
        location: x.location('location'),
        confidence: x.confidence('confidence'),
        unresolvedId: x.optStr('unresolved_id'),
      ),
    ),
    interactions: r.list(
      'interactions',
      (x) => InteractionFinding(
        id: x.str('id'),
        ownerClass: x.optStr('owner_class'),
        screen: x.optStr('screen'),
        widgetType: x.str('widget_type'),
        constructor: x.optStr('constructor'),
        callback: x.str('callback'),
        callbackKind: x.str('callback_kind'),
        callbackReference: x.optStr('callback_reference'),
        callbackAnalyzed: x.boolean('callback_analyzed'),
        containsNavigation: x.boolean('contains_navigation'),
        navigationIds: x.strings('navigation_ids'),
        trackingCallIds: x.strings('tracking_call_ids'),
        label: x.optStr('label'),
        dynamicComponentId: x.optStr('dynamic_component_id'),
        location: x.location('location'),
        callbackLocation: x.location('callback_location'),
        confidence: x.confidence('confidence'),
        navigatesForward: x.optBool('navigates_forward'),
        returnsResult: x.optBool('returns_result'),
        onlyNavigates: x.optBool('only_navigates'),
        forwardsCallback: x.optBool('forwards_callback'),
        icon: x.optStr('icon'),
        labelHint: x.optStr('label_hint'),
        performsWork: x.optBool('performs_work'),
      ),
    ),
    dynamicComponents: r.list(
      'dynamic_components',
      (x) => DynamicComponentFinding(
        id: x.str('id'),
        ownerClass: x.optStr('owner_class'),
        screen: x.optStr('screen'),
        widgetType: x.str('widget_type'),
        constructor: x.optStr('constructor'),
        itemSource: x.str('item_source'),
        location: x.location('location'),
        itemBuilderLocation: x.optLocation('item_builder_location'),
        itemCountExpression: x.optStr('item_count_expression'),
        collectionExpression: x.optStr('collection_expression'),
        itemParameter: x.optStr('item_parameter'),
        itemExpression: x.optStr('item_expression'),
        itemWidget: x.optStr('item_widget'),
        itemType: x.optStr('item_type'),
        itemVariable: x.optStr('item_variable'),
        itemFields: x.list(
          'item_fields',
          (y) => ItemField(
            expression: y.str('expression'),
            path: y.str('path'),
            displayed: y.boolean('displayed'),
            bindable: y.boolean('bindable'),
            declaredType: y.optStr('declared_type'),
            via: y.optStr('via'),
          ),
        ),
        interactionIds: x.strings('interaction_ids'),
        trackingCallIds: x.strings('tracking_call_ids'),
        confidence: x.confidence('confidence'),
      ),
    ),
    trackingCalls: r.list(
      'tracking_calls',
      (x) => TrackingCallFinding(
        id: x.str('id'),
        ownerClass: x.optStr('owner_class'),
        screen: x.optStr('screen'),
        eventName: x.optStr('event_name'),
        propertyTypes: x.stringMap('property_types'),
        propertyExpressions: x.stringMap('property_expressions'),
        propertiesAnalyzed: x.boolean('properties_analyzed'),
        interactionId: x.optStr('interaction_id'),
        dynamicComponentId: x.optStr('dynamic_component_id'),
        location: x.location('location'),
        confidence: x.confidence('confidence'),
        unresolvedId: x.optStr('unresolved_id'),
      ),
    ),
    unresolved: r.list(
      'unresolved',
      (x) => UnresolvedFinding(
        id: x.str('id'),
        kind: x.str('kind'),
        reason: x.str('reason'),
        relatedIds: x.strings('related_ids'),
        candidates: x.strings('candidates'),
        location: x.location('location'),
      ),
    ),
    warnings: r.list(
      'warnings',
      (x) => AnalysisWarning(
        code: x.str('code'),
        message: x.str('message'),
        file: x.optStr('file'),
        line: x.optInt('line'),
        column: x.optInt('column'),
      ),
    ),
  );
}

class _Reader {
  _Reader(this.json, this.where);
  final Map<String, dynamic> json;
  final String where;

  Never _fail(String key, String expected) => throw FormatException(
      '$where.$key: expected $expected, got ${json[key]}');

  String str(String key) =>
      json[key] is String ? json[key] as String : _fail(key, 'a string');
  String? optStr(String key) => json[key] == null ? null : str(key);
  int integer(String key) =>
      json[key] is int ? json[key] as int : _fail(key, 'an integer');
  int? optInt(String key) => json[key] == null ? null : integer(key);
  bool boolean(String key) =>
      json[key] is bool ? json[key] as bool : _fail(key, 'true or false');
  bool optBool(String key) => json[key] == null ? false : boolean(key);

  List<String> strings(String key) {
    final v = json[key];
    if (v is! List || v.any((e) => e is! String)) {
      _fail(key, 'a list of strings');
    }
    return List<String>.from(v);
  }

  Map<String, String> stringMap(String key) {
    final v = json[key];
    if (v is! Map || v.values.any((e) => e is! String)) {
      _fail(key, 'an object of strings');
    }
    return Map<String, String>.from(v);
  }

  SourceLocation location(String key) =>
      SourceLocation.tryParse(json[key]) ?? _fail(key, '{file, line, column}');
  SourceLocation? optLocation(String key) =>
      json[key] == null ? null : location(key);

  Confidence confidence(String key) =>
      Confidence.tryParse(json[key]) ?? _fail(key, 'high, medium or low');

  T oneOf<T>(String key, List<T> values, String Function(T) wire) {
    for (final v in values) {
      if (wire(v) == json[key]) return v;
    }
    _fail(key, 'one of ${values.map(wire).join(', ')}');
  }

  List<T> list<T>(String key, T Function(_Reader item) parse) {
    final v = json[key];
    if (v is! List) _fail(key, 'a list');
    return [
      for (var i = 0; i < v.length; i++)
        if (v[i] is Map)
          parse(
              _Reader((v[i] as Map).cast<String, dynamic>(), '$where.$key[$i]'))
        else
          throw FormatException('$where.$key[$i]: expected an object'),
    ];
  }
}
