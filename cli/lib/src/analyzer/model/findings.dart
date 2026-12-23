import 'common.dart';

/// Why a class was considered a potential screen.
class ScreenReason {
  const ScreenReason(this.code, this.detail);

  /// Machine-readable code: `contains_scaffold`, `navigation_destination`,
  /// `route_destination`, `name_suffix`, `screen_base_class`, `widget_base`,
  /// `widget_base_unverified`.
  final String code;
  final String detail;

  Map<String, dynamic> toJson() => {'code': code, 'detail': detail};
}

class ScreenCandidate {
  const ScreenCandidate({
    required this.id,
    required this.className,
    required this.location,
    required this.confidence,
    required this.reasons,
    this.baseClass,
    this.stateClass,
  });

  final String id;
  final String className;
  final SourceLocation location;
  final Confidence confidence;
  final List<ScreenReason> reasons;
  final String? baseClass;

  /// Name of the companion `State` class for stateful widgets.
  final String? stateClass;

  Map<String, dynamic> toJson() => {
        'id': id,
        'class_name': className,
        'location': location.toJson(),
        'confidence': confidence.toJson(),
        'base_class': baseClass,
        'state_class': stateClass,
        'reasons': [for (final r in reasons) r.toJson()],
      };
}

enum RouteKind {
  namedRoutesMap('named_routes_map'),
  home('home'),
  goRoute('go_route'),
  pageRoute('page_route'),
  nextAppPage('next_app_page'),
  nextPagesPage('next_pages_page'),
  reactRouterRoute('react_router_route');

  const RouteKind(this.json);
  final String json;
}

/// A route registration found in source: `MaterialApp(routes:)`, `home:`,
/// `GoRoute(...)`, or a standalone `MaterialPageRoute`.
class RouteFinding {
  const RouteFinding({
    required this.id,
    required this.kind,
    required this.path,
    required this.name,
    required this.destinationScreen,
    required this.destinationExpression,
    required this.status,
    required this.detectionMethod,
    required this.location,
    required this.confidence,
    this.unresolvedId,
  });

  final String id;
  final RouteKind kind;

  /// Full path (for nested GoRoutes, parent paths are joined). Null for
  /// anonymous routes or when the path is not statically readable.
  final String? path;
  final String? name;
  final String? destinationScreen;
  final String? destinationExpression;
  final DestinationStatus status;
  final String detectionMethod;
  final SourceLocation location;
  final Confidence confidence;
  final String? unresolvedId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.json,
        'path': path,
        'name': name,
        'destination_screen': destinationScreen,
        'destination_expression': destinationExpression,
        'destination_status': status.toJson(),
        'detection_method': detectionMethod,
        'location': location.toJson(),
        'confidence': confidence.toJson(),
        'unresolved_id': unresolvedId,
      };
}

enum NavigationAction {
  push('push'),
  pushNamed('push_named'),
  pushReplacement('push_replacement'),
  pushAndRemoveUntil('push_and_remove_until'),
  pop('pop'),
  go('go');

  const NavigationAction(this.json);
  final String json;
}

/// One navigation operation found in source. Not a graph edge: no graph is
/// built in this phase.
class NavigationFinding {
  const NavigationFinding({
    required this.id,
    required this.sourceClass,
    required this.sourceScreen,
    required this.navigationMethod,
    required this.action,
    required this.destinationScreen,
    required this.destinationRoute,
    required this.destinationExpression,
    required this.destinationStatus,
    required this.resolutionMethod,
    required this.condition,
    required this.interactionIds,
    required this.detectionMethod,
    required this.location,
    required this.confidence,
    required this.unresolvedId,
  });

  final String id;

  /// Class (widget, or the widget a `State` belongs to) containing the call.
  final String? sourceClass;

  /// [sourceClass] when it was classified as a potential screen, else null.
  final String? sourceScreen;

  /// For example `Navigator.push` or `context.go`.
  final String navigationMethod;
  final NavigationAction action;
  final String? destinationScreen;

  /// Route path or name when the destination is addressed by route.
  final String? destinationRoute;

  /// Source text of the destination as written. Null for operations without one.
  final String? destinationExpression;
  final DestinationStatus destinationStatus;

  /// How the destination was resolved: `page_route_builder`,
  /// `route_table_path`, `route_table_name`. Null when not resolved.
  final String? resolutionMethod;

  /// Source text of enclosing `if` / `?:` conditions, when navigation is conditional.
  final String? condition;
  final List<String> interactionIds;

  /// How the operation was recognized: `navigator_static_call`,
  /// `navigator_of_call`, `context_extension_call`, `go_router_of_call`.
  final String detectionMethod;
  final SourceLocation location;
  final Confidence confidence;
  final String? unresolvedId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'source_class': sourceClass,
        'source_screen': sourceScreen,
        'navigation_method': navigationMethod,
        'action': action.json,
        'destination_screen': destinationScreen,
        'destination_route': destinationRoute,
        'destination_expression': destinationExpression,
        'destination_status': destinationStatus.toJson(),
        'resolution_method': resolutionMethod,
        'condition': condition,
        'interaction_ids': interactionIds,
        'detection_method': detectionMethod,
        'location': location.toJson(),
        'confidence': confidence.toJson(),
        'unresolved_id': unresolvedId,
      };
}

/// A callback that may be a user interaction. A potential interaction point,
/// not a confirmed business event.
class InteractionFinding {
  const InteractionFinding({
    required this.id,
    required this.ownerClass,
    required this.screen,
    required this.widgetType,
    required this.constructor,
    required this.callback,
    required this.callbackKind,
    required this.callbackReference,
    required this.callbackAnalyzed,
    required this.containsNavigation,
    required this.navigationIds,
    required this.trackingCallIds,
    required this.label,
    required this.dynamicComponentId,
    required this.location,
    required this.callbackLocation,
    required this.confidence,
    this.navigatesForward = false,
    this.returnsResult = false,
    this.onlyNavigates = false,
    this.forwardsCallback = false,
    this.icon,
    this.labelHint,
    this.performsWork = false,
  });

  final String id;
  final String? ownerClass;
  final String? screen;
  final String widgetType;
  final String? constructor;

  /// `onTap`, `onPressed`, `onLongPress`, `onDoubleTap`, `onSelected`,
  /// `onChanged`, `onDestinationSelected`, `onDismissed` or
  /// `onSelectionChanged`.
  final String callback;

  /// `inline_closure`, `method_reference`, or `expression`.
  final String callbackKind;
  final String? callbackReference;

  /// False when the callback body could not be inspected (for example a
  /// reference to a field or a method outside the owning class).
  final bool callbackAnalyzed;
  final bool containsNavigation;
  final List<String> navigationIds;

  /// `Pathwise.trackAction` calls inside the inspected callback body.
  final List<String> trackingCallIds;
  final String? label;
  final String? dynamicComponentId;
  final SourceLocation location;
  final SourceLocation callbackLocation;
  final Confidence confidence;

  /// The body opens another screen (any navigation other than a pop).
  final bool navigatesForward;

  /// The body pops with a value (`Navigator.pop(context, choice)`).
  final bool returnsResult;

  /// The body does nothing but navigate.
  final bool onlyNavigates;

  /// The widget passes its own callback field on unchanged; the interaction
  /// is reported where the widget is used.
  final bool forwardsCallback;

  /// `Icons.*` name shown by the widget, without style suffix.
  final String? icon;

  /// Static words of a non-literal label, for naming only.
  final String? labelHint;

  /// The handler does more than navigate (web analyzer): it calls something
  /// other than a router, a state setter or event plumbing. "Place order"
  /// that saves and then navigates is work; a plain link is not.
  final bool performsWork;

  Map<String, dynamic> toJson() => {
        'id': id,
        'owner_class': ownerClass,
        'screen': screen,
        'widget_type': widgetType,
        'constructor': constructor,
        'callback': callback,
        'callback_kind': callbackKind,
        'callback_reference': callbackReference,
        'callback_analyzed': callbackAnalyzed,
        'contains_navigation': containsNavigation,
        'navigation_ids': navigationIds,
        'tracking_call_ids': trackingCallIds,
        'label': label,
        'dynamic_component_id': dynamicComponentId,
        'location': location.toJson(),
        'callback_location': callbackLocation.toJson(),
        'confidence': confidence.toJson(),
        'navigates_forward': navigatesForward,
        'returns_result': returnsResult,
        'only_navigates': onlyNavigates,
        'forwards_callback': forwardsCallback,
        'icon': icon,
        'label_hint': labelHint,
        'performs_work': performsWork,
      };
}

/// A field read from the current item inside an item builder, for example
/// `option.strikePrice` in a `ListView.builder` over `List<Option>`.
class ItemField {
  const ItemField({
    required this.expression,
    required this.path,
    required this.displayed,
    required this.bindable,
    this.declaredType,
    this.via,
  });

  /// Source text of the access, as written (`option.strikePrice`,
  /// `item['symbol']`). Text only; never evaluated.
  final String expression;

  /// Segments after the item variable, joined by dots (`strikePrice`,
  /// `price.amount`).
  final String path;

  /// True when the access sits inside `Text(...)`, `SelectableText(...)`,
  /// `TextSpan(...)` or a string interpolation: the user sees this value.
  final bool displayed;

  /// False for map access (`item['symbol']`), which cannot be a binding.
  final bool bindable;

  /// Declared type of the field (`double`, `String?`) when the item class was
  /// found in the project; null otherwise.
  final String? declaredType;

  /// Child widget class the read was found in, when the item is passed to
  /// another widget (`OptionTile`). Null for reads in the builder itself.
  final String? via;

  ItemField withType(String? type) => ItemField(
        expression: expression,
        path: path,
        displayed: displayed,
        bindable: bindable,
        declaredType: type,
        via: via,
      );

  ItemField copyWith(
          {String? expression, bool? displayed, bool? bindable, String? via}) =>
      ItemField(
        expression: expression ?? this.expression,
        path: path,
        displayed: displayed ?? this.displayed,
        bindable: bindable ?? this.bindable,
        declaredType: declaredType,
        via: via ?? this.via,
      );

  Map<String, dynamic> toJson() => {
        'expression': expression,
        'path': path,
        'displayed': displayed,
        'bindable': bindable,
        'declared_type': declaredType,
        'via': via,
      };
}

/// A builder-style widget whose items are generated at runtime.
class DynamicComponentFinding {
  const DynamicComponentFinding({
    required this.id,
    required this.ownerClass,
    required this.screen,
    required this.widgetType,
    required this.constructor,
    required this.itemSource,
    required this.location,
    required this.itemBuilderLocation,
    required this.itemCountExpression,
    required this.collectionExpression,
    required this.itemParameter,
    required this.itemExpression,
    required this.itemWidget,
    required this.itemType,
    required this.itemVariable,
    required this.itemFields,
    required this.interactionIds,
    required this.trackingCallIds,
    required this.confidence,
  });

  final String id;
  final String? ownerClass;
  final String? screen;
  final String widgetType;
  final String? constructor;

  /// `builder` (an `itemBuilder` callback) or `generated_children`
  /// (`children` built with `.map(...)` or a collection `for`).
  final String itemSource;
  final SourceLocation location;
  final SourceLocation? itemBuilderLocation;
  final String? itemCountExpression;

  /// Source expression of the underlying collection when `itemCount` is `X.length`.
  final String? collectionExpression;

  /// Name of the index (builder) or item (map) parameter.
  final String? itemParameter;

  /// Source text of the first expression reading the current item, for
  /// example `options[index]`.
  final String? itemExpression;
  final String? itemWidget;

  /// Class of the items, from the declared type of the collection
  /// (`List<Option>` gives `Option`). Null when it cannot be read from source.
  final String? itemType;

  /// Variable holding the current item inside the builder (`option`).
  final String? itemVariable;

  /// Fields read from the item inside the builder, in source order.
  final List<ItemField> itemFields;
  final List<String> interactionIds;
  final List<String> trackingCallIds;
  final Confidence confidence;

  Map<String, dynamic> toJson() => {
        'id': id,
        'owner_class': ownerClass,
        'screen': screen,
        'widget_type': widgetType,
        'constructor': constructor,
        'item_source': itemSource,
        'location': location.toJson(),
        'item_builder_location': itemBuilderLocation?.toJson(),
        'item_count_expression': itemCountExpression,
        'collection_expression': collectionExpression,
        'item_parameter': itemParameter,
        'item_expression': itemExpression,
        'item_widget': itemWidget,
        'item_type': itemType,
        'item_variable': itemVariable,
        'item_fields': [for (final f in itemFields) f.toJson()],
        'interaction_ids': interactionIds,
        'tracking_call_ids': trackingCallIds,
        'confidence': confidence.toJson(),
      };
}

/// An explicit `Pathwise.trackAction(...)` call already present in source.
class TrackingCallFinding {
  const TrackingCallFinding({
    required this.id,
    required this.ownerClass,
    required this.screen,
    required this.eventName,
    required this.propertyTypes,
    required this.propertyExpressions,
    required this.propertiesAnalyzed,
    required this.interactionId,
    required this.dynamicComponentId,
    required this.location,
    required this.confidence,
    required this.unresolvedId,
  });

  final String id;
  final String? ownerClass;
  final String? screen;

  /// Null when the name is not a string literal.
  final String? eventName;

  /// Property name to type hint (`string`, `number`, `boolean`, `unknown`).
  final Map<String, String> propertyTypes;

  /// Property name to the source text of its value, as written (for example
  /// `option.symbol`). Text only; never evaluated.
  final Map<String, String> propertyExpressions;

  /// False when `properties:` is not a map literal with literal keys.
  final bool propertiesAnalyzed;

  /// Innermost interaction whose callback contains this call, if any.
  final String? interactionId;
  final String? dynamicComponentId;
  final SourceLocation location;
  final Confidence confidence;
  final String? unresolvedId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'owner_class': ownerClass,
        'screen': screen,
        'event_name': eventName,
        'property_types': propertyTypes,
        'property_expressions': propertyExpressions,
        'properties_analyzed': propertiesAnalyzed,
        'interaction_id': interactionId,
        'dynamic_component_id': dynamicComponentId,
        'location': location.toJson(),
        'confidence': confidence.toJson(),
        'unresolved_id': unresolvedId,
      };
}

/// Something the analyzer found but could not resolve. Nothing is guessed.
class UnresolvedFinding {
  const UnresolvedFinding({
    required this.id,
    required this.kind,
    required this.reason,
    required this.relatedIds,
    required this.candidates,
    required this.location,
  });

  final String id;

  /// `navigation_target`, `route_target`, `dynamic_route`, `event_name`, `other`.
  final String kind;
  final String reason;
  final List<String> relatedIds;
  final List<String> candidates;
  final SourceLocation location;

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'reason': reason,
        'related_ids': relatedIds,
        'candidates': candidates,
        'location': location.toJson(),
      };
}

class AnalysisWarning {
  const AnalysisWarning({
    required this.code,
    required this.message,
    this.file,
    this.line,
    this.column,
  });

  /// `parse_error`, `read_error`, `analysis_error`, `no_source_files`.
  final String code;
  final String message;
  final String? file;
  final int? line;
  final int? column;

  Map<String, dynamic> toJson() => {
        'code': code,
        'message': message,
        'file': file,
        'line': line,
        'column': column,
      };
}

/// Outcome for one discovered file.
class AnalyzedFile {
  const AnalyzedFile(this.path, this.status, this.diagnosticCount);

  final String path;

  /// `parsed`, `parsed_with_errors`, `unreadable`, `failed`.
  final String status;
  final int diagnosticCount;

  Map<String, dynamic> toJson() => {
        'path': path,
        'status': status,
        'diagnostic_count': diagnosticCount,
      };
}
