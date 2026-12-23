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
    this.language = 'dart',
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

  /// Code fence language: `dart` or `tsx`.
  final String language;
}

/// Import that makes `Pathwise` available in Flutter app code.
const sdkImport = "import 'package:pathwise/pathwise.dart';";

/// Import that makes `pathwise` available in React and Next.js app code.
const webSdkImport = "import pathwise from 'pathwise-web';";

/// Builds the suggested tracking call: `Pathwise.trackAction(...)` for
/// Flutter, `pathwise.track(...)` for React and Next.js.
///
/// Names, property names and bindings are validated when stored, so they are
/// safe to print inside the call. The generator only formats.
class TrackingCodeGenerator {
  TrackingCodeGenerator({this.web = false});

  /// Generates the language of the analyzed app.
  factory TrackingCodeGenerator.forCatalog(EventCatalog catalog) =>
      TrackingCodeGenerator(web: catalog.analysis.isWeb);

  /// True: TypeScript for `pathwise-web`.
  final bool web;

  TrackingRecommendation generate(EventView view) =>
      web ? _generateWeb(view) : _generateDart(view);

  TrackingRecommendation _generateDart(EventView view) {
    final event = view.event;
    final detected = event.detected;

    final code = StringBuffer();
    if (event.properties.isEmpty) {
      code.write("Pathwise.trackAction('${event.name}');");
    } else {
      code
        ..writeln('Pathwise.trackAction(')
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
          'Pathwise does not edit your source; add the call yourself.',
      notes: notes,
    );
  }

  TrackingRecommendation _generateWeb(EventView view) {
    final event = view.event;
    final detected = event.detected;

    final code = StringBuffer();
    if (event.properties.isEmpty) {
      code.write("pathwise.track('${event.name}');");
    } else {
      code.writeln("pathwise.track('${event.name}', {");
      for (final entry in event.properties.entries) {
        final binding =
            event.bindings[entry.key] ?? 'null /* no binding set */';
        final optional = entry.value.required ? '' : ' // optional';
        code.writeln('  ${entry.key}: $binding,$optional');
      }
      code.write('});');
    }

    final existing = view.calls.isEmpty ? null : view.calls.first;
    final target =
        existing?.location ?? detected.callbackSource ?? detected.source;
    final trigger = detected.trigger;
    final callback = trigger?.callback;

    final notes = <String>[];
    final component = detected.component;
    if (component != null) {
      final item = component.itemExpression;
      notes.add(item == null
          ? 'This call sits inside a list rendered with ${component.widget}. Bindings must refer to '
              'variables available there.'
          : 'This call sits inside a list rendered with ${component.widget}, where the current item is '
              '`$item`. Bindings must refer to variables in scope there.');
    }
    if (existing != null) {
      notes.add(
          'A call with this name already exists at ${existing.location}; compare it with the code above.');
    } else {
      final custom = callback != null && !_domHandlers.contains(callback);
      final owner = trigger?.widget ?? 'the component';
      notes.add(
          'Put the call first in the handler, before any navigation (router.push, navigate). If the '
          'handler returns early when it cannot go ahead, put the call after that check; if it waits '
          'for the server (await placeOrder()), put it after the await, so the event means it worked. '
          '${callback == null ? '' : '`$callback={() => doIt()}` becomes `$callback={() => { pathwise.track(...); doIt(); }}`, and '
              '`$callback={doIt}` becomes `$callback={(e) => { pathwise.track(...); doIt(e); }}`; but when '
              '`doIt` is a function in this file that waits for the server or can stop early, put the '
              'call inside it instead, at the point where it worked. '}'
          '${custom ? '`$callback` is a prop of $owner: add the call here, where the prop is '
              'passed, not inside $owner. ' : ''}'
          'The file needs `$webSdkImport`.');
    }
    notes.addAll(view.integrationNotes);
    if (!event.sourcePresent) {
      notes.add(
          'The source that suggested this event was not found in the latest analysis; '
          'the target location may be out of date.');
    }

    final where = callback == null
        ? 'at the location below'
        : 'inside the $callback handler${trigger == null ? '' : ' of ${trigger.widget}'}';
    return TrackingRecommendation(
      code: code.toString(),
      targetFile: target.file,
      targetLine: target.line,
      callback: callback,
      widget: trigger?.widget,
      alreadyPresent: existing != null,
      explanation:
          'Page views are recorded automatically on every route change. They cannot tell which '
          'button was clicked or which values it shows, so this event needs an explicit call $where. '
          'Pathwise does not edit your source; add the call yourself.',
      notes: notes,
      language: 'tsx',
    );
  }

  /// DOM event props; any other `on...` prop belongs to a component.
  static const _domHandlers = {
    'onClick',
    'onDoubleClick',
    'onSubmit',
    'onChange',
    'onInput',
    'onKeyDown',
    'onKeyUp',
    'onContextMenu',
    'onPointerDown',
    'onPointerUp',
    'onMouseDown',
    'onMouseUp',
    'onFocus',
    'onBlur',
  };
}
