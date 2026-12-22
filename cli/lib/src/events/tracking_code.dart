import 'event_catalog.dart';

/// Source-code recommendation for an approved event. Nothing is inserted into
/// the project; this is text for the developer.
class TrackingRecommendation {
  const TrackingRecommendation({
    required this.code,
    required this.targetFile,
    required this.targetLine,
    required this.callback,
    required this.widget,
    required this.alreadyPresent,
    required this.explanation,
    required this.notes,
  });

  final String code;
  final String? targetFile;
  final int? targetLine;

  /// `onTap` / `onPressed`, when the event comes from a UI callback.
  final String? callback;
  final String? widget;

  /// True when a `trackAction` call with this name already exists at the target.
  final bool alreadyPresent;
  final String explanation;
  final List<String> notes;
}

/// Import that makes `JourneySDK` available in app code.
const sdkImport = "import 'package:journey_sdk/journey_sdk.dart';";

/// Builds the suggested `JourneySDK.trackAction(...)` call.
///
/// Names, property names and bindings are validated when stored, so they are
/// safe to print inside the call. The generator only formats.
class TrackingCodeGenerator {
  TrackingRecommendation generate(EventView view) {
    final event = view.event;
    final detected = event.detected;

    final code = StringBuffer();
    if (event.properties.isEmpty) {
      code.write("JourneySDK.trackAction('${event.name}');");
    } else {
      code
        ..writeln('JourneySDK.trackAction(')
        ..writeln("  '${event.name}',")
        ..writeln('  properties: {');
      for (final entry in event.properties.entries) {
        final binding =
            event.bindings[entry.key] ?? 'null /* no binding set */';
        final optional = entry.value.required ? '' : ' // optional';
        code.writeln("    '${entry.key}': $binding,$optional");
      }
      code
        ..writeln('  },')
        ..write(');');
    }

    final existing = view.calls.isEmpty ? null : view.calls.first;
    final target =
        existing?.location ?? detected.callbackSource ?? detected.source;
    final callback = detected.trigger?.callback;

    final notes = <String>[];
    final component = detected.component;
    if (component != null) {
      final item = component.itemExpression;
      notes.add(item == null
          ? 'This call sits inside the item builder of a ${component.widget}. Bindings must refer to '
              'variables available inside that builder.'
          : 'This call sits inside the item builder of a ${component.widget}, where the current item is `$item`. '
              'Bindings must refer to variables in scope there, for example a local assigned from `$item`.');
    }
    if (existing != null) {
      notes.add(
          'A call with this name already exists at ${existing.location}; compare it with the code above.');
    } else {
      notes.add(
          'Put the call first in the callback, before any navigation, so the event is recorded on the '
          'screen where the tap happened; if the callback returns early when it cannot go ahead, put '
          'the call after that check. The file needs `$sdkImport`.');
    }
    notes.addAll(view.integrationNotes);
    if (!event.sourcePresent) {
      notes.add(
          'The source that suggested this event was not found in the latest analysis; '
          'the target location may be out of date.');
    }

    final where = callback == null
        ? 'at the location below'
        : 'inside the $callback callback${detected.trigger == null ? '' : ' of the ${detected.trigger!.widget}'}';
    return TrackingRecommendation(
      code: code.toString(),
      targetFile: target.file,
      targetLine: target.line,
      callback: callback,
      widget: detected.trigger?.widget,
      alreadyPresent: existing != null,
      explanation:
          'NavigatorObserver only sees route changes. It cannot tell which widget was tapped or '
          'which values it displays, so this event needs an explicit call $where. '
          'Journey Intelligence does not edit your source; add the call yourself.',
      notes: notes,
    );
  }
}
