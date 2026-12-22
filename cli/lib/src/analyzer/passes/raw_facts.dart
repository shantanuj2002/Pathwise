import '../ast/destination.dart';
import '../model/common.dart';
import '../model/findings.dart';

/// A half-open source range [start, end) in character offsets.
class OffsetRange {
  const OffsetRange(this.start, this.end);
  final int start;
  final int end;

  int get length => end - start;
  bool contains(OffsetRange other) => other.start >= start && other.end <= end;
}

/// A class declaration and the signals relevant to screen classification.
class ClassFact {
  const ClassFact({
    required this.name,
    required this.location,
    required this.baseName,
    required this.stateWidget,
    required this.hasScaffold,
    required this.methods,
    required this.fields,
    required this.fieldReads,
  });

  final String name;
  final SourceLocation location;
  final String? baseName;

  /// For `State<W>` subclasses, the widget class `W`; otherwise null.
  final String? stateWidget;
  final bool hasScaffold;

  /// Method name to the range of its declaration.
  final Map<String, OffsetRange> methods;

  /// Instance field and getter names to their declared type as written
  /// (`double`, `List<Option>?`). Fields declared with `var` or without a type
  /// are omitted.
  final Map<String, String> fields;

  /// For each field of this class, the sub-fields read from it inside the
  /// class body (`option` to `option.symbol`, `option.strikePrice`). In a
  /// `State` class these are reads through `widget.` and belong to the widget.
  final Map<String, List<ItemField>> fieldReads;
}

/// A widget that receives the current list item as a constructor argument:
/// `OptionTile(option: option)`.
class ItemConsumer {
  const ItemConsumer({required this.widget, required this.parameter});

  final String widget;

  /// Named argument; null for a positional argument.
  final String? parameter;
}

class RawRoute {
  const RawRoute({
    required this.id,
    required this.kind,
    required this.pathChain,
    required this.name,
    required this.destination,
    required this.detectionMethod,
    required this.location,
    required this.destinationExpected,
  });

  final String id;
  final RouteKind kind;

  /// Path keys from the outermost parent route to this route.
  final List<RouteKey> pathChain;
  final RouteKey? name;
  final DestinationRef destination;
  final String detectionMethod;
  final SourceLocation location;

  /// False for routes that legitimately have no builder (redirect-only or
  /// grouping routes), so a missing destination is not reported as unresolved.
  final bool destinationExpected;
}

class RawNavigation {
  RawNavigation({
    required this.id,
    required this.ownerClass,
    required this.declaringClass,
    required this.method,
    required this.action,
    required this.destination,
    required this.condition,
    required this.detectionMethod,
    required this.baseConfidence,
    required this.location,
    required this.range,
    this.hasResult = false,
  });

  final String id;
  final String? ownerClass;
  final String? declaringClass;
  final String method;
  final NavigationAction action;
  final DestinationRef destination;
  final String? condition;
  final String detectionMethod;
  final Confidence baseConfidence;
  final SourceLocation location;
  final OffsetRange range;

  /// A pop that returns a value to the caller (a choice in a sheet or dialog).
  final bool hasResult;

  /// Set by the linker: interactions whose callback contains this operation.
  final interactionIds = <String>[];
}

class RawInteraction {
  RawInteraction({
    required this.id,
    required this.ownerClass,
    required this.declaringClass,
    required this.widgetType,
    required this.constructor,
    required this.callback,
    required this.callbackKind,
    required this.callbackReference,
    required this.callbackRange,
    required this.label,
    required this.location,
    required this.callbackLocation,
    required this.confidence,
    required this.range,
    this.onlyNavigates = false,
    this.forwardsCallback = false,
    this.icon,
    this.labelHint,
  });

  final String id;
  final String? ownerClass;
  final String? declaringClass;
  final String widgetType;
  final String? constructor;
  final String callback;
  final String callbackKind;
  final String? callbackReference;

  /// Range inspected for navigation: the closure, or the referenced method.
  /// Null when the callback body is not available.
  final OffsetRange? callbackRange;
  final String? label;
  final SourceLocation location;
  final SourceLocation callbackLocation;
  final Confidence confidence;

  /// Range of the whole widget expression.
  final OffsetRange range;

  /// The callback body consists only of navigation calls, for example
  /// `() => Navigator.pop(context)`.
  final bool onlyNavigates;

  /// The callback is the widget's own field passed through unchanged
  /// (`onTap: onTap`, `onTap: widget.onTap`). The real handler is wherever
  /// the widget is used, which is reported there.
  final bool forwardsCallback;

  /// Name of the `Icons.*` constant the widget shows (`add`, `favorite`).
  /// Tells unlabeled buttons apart.
  final String? icon;

  /// Static words of a label that is not a plain literal (a ternary's first
  /// branch, an interpolation's leading text). For naming only.
  final String? labelHint;

  /// Set by the linker.
  final navigationIds = <String>[];
  final trackingCallIds = <String>[];
  String? dynamicComponentId;
}

class RawDynamicComponent {
  RawDynamicComponent({
    required this.id,
    required this.ownerClass,
    required this.widgetType,
    required this.constructor,
    required this.itemSource,
    required this.location,
    required this.itemBuilderLocation,
    required this.itemBuilderRange,
    required this.itemCountExpression,
    required this.collectionExpression,
    required this.itemParameter,
    required this.itemExpression,
    required this.itemWidget,
    required this.itemVariable,
    required this.itemFields,
    required this.itemConsumers,
    required this.confidence,
  });

  final String id;
  final String? ownerClass;
  final String widgetType;
  final String? constructor;
  final String itemSource;
  final SourceLocation location;
  final SourceLocation? itemBuilderLocation;
  final OffsetRange? itemBuilderRange;
  final String? itemCountExpression;
  final String? collectionExpression;
  final String? itemParameter;
  final String? itemExpression;
  final String? itemWidget;

  /// Local variable (or closure parameter) holding the current item.
  final String? itemVariable;

  /// Fields read from the item variable inside the item builder.
  final List<ItemField> itemFields;

  /// Widgets in the builder that receive the item as an argument.
  final List<ItemConsumer> itemConsumers;
  final Confidence confidence;

  /// Set by the linker.
  final interactionIds = <String>[];
  final trackingCallIds = <String>[];
}

class RawTrackingCall {
  RawTrackingCall({
    required this.id,
    required this.ownerClass,
    required this.eventName,
    required this.propertyTypes,
    required this.propertyExpressions,
    required this.propertiesAnalyzed,
    required this.location,
    required this.offset,
    required this.confidence,
    required this.unresolvedId,
  });

  final String id;
  final String? ownerClass;
  final String? eventName;
  final Map<String, String> propertyTypes;
  final Map<String, String> propertyExpressions;
  final bool propertiesAnalyzed;
  final SourceLocation location;
  final int offset;
  final Confidence confidence;
  final String? unresolvedId;

  /// Set by the linker.
  String? interactionId;
  String? dynamicComponentId;
}

/// Everything one file contributes, before cross-file resolution.
class FileFacts {
  FileFacts(this.path);

  final String path;
  final classes = <ClassFact>[];
  final constants = <String, String>{};
  final routes = <RawRoute>[];
  final navigation = <RawNavigation>[];
  final interactions = <RawInteraction>[];
  final dynamicComponents = <RawDynamicComponent>[];
  final trackingCalls = <RawTrackingCall>[];

  /// Findings already in final form (for example `onGenerateRoute` usage).
  final unresolved = <UnresolvedFinding>[];
}
