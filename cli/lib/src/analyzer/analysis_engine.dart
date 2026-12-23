import 'dart:io';

import 'package:yaml/yaml.dart';
import '../project/pathwise_paths.dart';
import 'discovery/source_discovery.dart';
import 'model/analysis_result.dart';
import 'model/findings.dart';
import 'parsing/dart_file_parser.dart';
import 'passes/file_analyzer.dart';
import 'passes/raw_facts.dart';
import 'resolution/destination_resolver.dart';
import 'resolution/project_index.dart';
import 'resolution/screen_classifier.dart';

/// Orchestrates one analysis run:
/// discovery, parsing, per-file passes, then cross-file resolution.
///
/// Reads source files only. Knows nothing about the CLI, manifest or graph.
class AnalysisEngine {
  AnalysisEngine({
    required this.paths,
    required this.sourceDir,
    this.exclude = const [],
  });

  final PathwisePaths paths;
  final String sourceDir;
  final List<String> exclude;

  /// Parse errors listed individually per file before the rest are summarized.
  static const maxDiagnosticsPerFile = 10;

  AnalysisResult analyze() {
    final discovery =
        SourceDiscovery(paths: paths, sourceDir: sourceDir, exclude: exclude)
            .discover();

    final warnings = <AnalysisWarning>[];
    final files = <AnalyzedFile>[];
    final facts = <FileFacts>[];

    if (discovery.files.isEmpty) {
      warnings.add(AnalysisWarning(
        code: 'no_source_files',
        message: 'No Dart files found under $sourceDir after exclusions.',
      ));
    }

    final parser =
        DartFileParser(languageVersion: projectLanguageVersion(paths.pubspec));
    for (final source in discovery.files) {
      final parsed = parser.parse(source);
      if (parsed is ParseFailure) {
        files.add(AnalyzedFile(source.relativePath, parsed.status, 0));
        warnings.add(AnalysisWarning(
          code: parsed.status == 'unreadable' ? 'read_error' : 'parse_error',
          message: parsed.message,
          file: source.relativePath,
        ));
        continue;
      }
      parsed as ParsedFile;

      try {
        facts.add(analyzeFile(parsed));
      } catch (e) {
        files.add(AnalyzedFile(
            source.relativePath, 'failed', parsed.diagnostics.length));
        warnings.add(AnalysisWarning(
          code: 'analysis_error',
          message:
              'Analysis of this file failed and its findings are missing: $e',
          file: source.relativePath,
        ));
        continue;
      }

      files.add(AnalyzedFile(
        source.relativePath,
        parsed.hasErrors ? 'parsed_with_errors' : 'parsed',
        parsed.diagnostics.length,
      ));
      warnings.addAll(_diagnosticWarnings(parsed));
    }

    return _resolve(facts, files, warnings, discovery.excludedCount);
  }

  List<AnalysisWarning> _diagnosticWarnings(ParsedFile parsed) {
    final shown = parsed.diagnostics.take(maxDiagnosticsPerFile);
    final hidden = parsed.diagnostics.length - maxDiagnosticsPerFile;
    return [
      for (final d in shown)
        AnalysisWarning(
          code: 'parse_error',
          message: '${d.message} (findings from this file may be incomplete)',
          file: parsed.path,
          line: d.line,
          column: d.column,
        ),
      if (hidden > 0)
        AnalysisWarning(
          code: 'parse_error',
          message: '$hidden more syntax errors in this file not listed.',
          file: parsed.path,
        ),
    ];
  }

  AnalysisResult _resolve(
    List<FileFacts> facts,
    List<AnalyzedFile> files,
    List<AnalysisWarning> warnings,
    int excluded,
  ) {
    final index = ProjectIndex(facts);

    final rawRoutes = [for (final f in facts) ...f.routes]
      ..sort((a, b) => a.location.compareTo(b.location));
    final rawNavigation = [for (final f in facts) ...f.navigation]
      ..sort((a, b) {
        final byLocation = a.location.compareTo(b.location);
        return byLocation != 0 ? byLocation : a.id.compareTo(b.id);
      });
    final fileUnresolved = [for (final f in facts) ...f.unresolved];

    final resolved = DestinationResolver(
      index,
      hasDynamicRoutes: fileUnresolved.any((u) => u.kind == 'dynamic_route'),
    ).resolve(rawRoutes, rawNavigation);

    final screens = ScreenClassifier(index, _evidence(resolved)).classify();
    final screenNames = {for (final s in screens) s.className};
    String? screenOf(String? owner) =>
        owner != null && screenNames.contains(owner) ? owner : null;

    final navigation = [
      for (final n in resolved.navigation)
        NavigationFinding(
          id: n.id,
          sourceClass: n.sourceClass,
          sourceScreen: screenOf(n.sourceClass),
          navigationMethod: n.navigationMethod,
          action: n.action,
          destinationScreen: n.destinationScreen,
          destinationRoute: n.destinationRoute,
          destinationExpression: n.destinationExpression,
          destinationStatus: n.destinationStatus,
          resolutionMethod: n.resolutionMethod,
          condition: n.condition,
          interactionIds: n.interactionIds,
          detectionMethod: n.detectionMethod,
          location: n.location,
          confidence: n.confidence,
          unresolvedId: n.unresolvedId,
        ),
    ];

    final rawNavById = {
      for (final f in facts)
        for (final n in f.navigation) n.id: n,
    };
    bool anyNavigation(RawInteraction i, bool Function(RawNavigation n) test) =>
        i.navigationIds.any((id) {
          final n = rawNavById[id];
          return n != null && test(n);
        });
    final interactions = [
      for (final f in facts)
        for (final i in f.interactions)
          InteractionFinding(
            id: i.id,
            ownerClass: i.ownerClass,
            screen: screenOf(i.ownerClass),
            widgetType: i.widgetType,
            constructor: i.constructor,
            callback: i.callback,
            callbackKind: i.callbackKind,
            callbackReference: i.callbackReference,
            callbackAnalyzed: i.callbackRange != null,
            containsNavigation: i.navigationIds.isNotEmpty,
            navigationIds: i.navigationIds,
            trackingCallIds: i.trackingCallIds,
            label: i.label,
            dynamicComponentId: i.dynamicComponentId,
            location: i.location,
            callbackLocation: i.callbackLocation,
            confidence: i.confidence,
            navigatesForward:
                anyNavigation(i, (n) => n.action != NavigationAction.pop),
            returnsResult: anyNavigation(i, (n) => n.hasResult),
            onlyNavigates: i.onlyNavigates,
            forwardsCallback: i.forwardsCallback,
            icon: i.icon,
            labelHint: i.labelHint,
          ),
    ]..sort((a, b) => a.location.compareTo(b.location));

    // Item classes come from the declared type of the collection, e.g.
    // `final List<Option> options` gives `Option`.
    final itemTypes = <String, String>{
      for (final f in facts)
        for (final d in f.dynamicComponents)
          if (index.itemTypeOfCollection(
                  d.ownerClass, d.collectionExpression, d.location.file)
              case final type?)
            d.id: type,
    };

    final dynamicComponents = [
      for (final f in facts)
        for (final d in f.dynamicComponents)
          DynamicComponentFinding(
            id: d.id,
            ownerClass: d.ownerClass,
            screen: screenOf(d.ownerClass),
            widgetType: d.widgetType,
            constructor: d.constructor,
            itemSource: d.itemSource,
            location: d.location,
            itemBuilderLocation: d.itemBuilderLocation,
            itemCountExpression: d.itemCountExpression,
            collectionExpression: d.collectionExpression,
            itemParameter: d.itemParameter,
            itemExpression: d.itemExpression,
            itemWidget: d.itemWidget,
            itemType: itemTypes[d.id],
            itemVariable: d.itemVariable,
            itemFields: [
              for (final f in _withChildReads(d, index))
                f.withType(itemTypes[d.id] == null || !f.bindable
                    ? null
                    : index.declaredFieldType(
                        itemTypes[d.id]!, f.path.split('.'), d.location.file)),
            ],
            interactionIds: d.interactionIds,
            trackingCallIds: d.trackingCallIds,
            confidence: d.confidence,
          ),
    ]..sort((a, b) => a.location.compareTo(b.location));

    final trackingCalls = [
      for (final f in facts)
        for (final t in f.trackingCalls)
          TrackingCallFinding(
            id: t.id,
            ownerClass: t.ownerClass,
            screen: screenOf(t.ownerClass),
            eventName: t.eventName,
            propertyTypes: t.propertyTypes,
            propertyExpressions: t.propertyExpressions,
            propertiesAnalyzed: t.propertiesAnalyzed,
            interactionId: t.interactionId,
            dynamicComponentId: t.dynamicComponentId,
            location: t.location,
            confidence: t.confidence,
            unresolvedId: t.unresolvedId,
          ),
    ]..sort((a, b) => a.location.compareTo(b.location));

    final unresolved = [...resolved.unresolved, ...fileUnresolved]
      ..sort((a, b) {
        final byLocation = a.location.compareTo(b.location);
        return byLocation != 0 ? byLocation : a.id.compareTo(b.id);
      });

    return AnalysisResult(
      files: files,
      excludedFileCount: excluded,
      screens: screens,
      routes: resolved.routes,
      navigation: navigation,
      interactions: interactions,
      dynamicComponents: dynamicComponents,
      trackingCalls: trackingCalls,
      unresolved: unresolved,
      warnings: warnings,
    );
  }

  /// Destinations that support classifying a class as a screen. Navigation
  /// resolved through a route table is covered by the route itself.
  List<DestinationEvidence> _evidence(ResolvedDestinations resolved) => [
        for (final n in resolved.navigation)
          if (n.resolutionMethod == 'page_route_builder')
            DestinationEvidence(n.destinationScreen!, 'navigation_destination',
                'destination of ${n.navigationMethod} at ${n.location}'),
        for (final r in resolved.routes)
          if (r.destinationScreen != null)
            DestinationEvidence(r.destinationScreen!, 'route_destination',
                'destination of ${_routeDescription(r)} at ${r.location}'),
      ];

  String _routeDescription(RouteFinding r) => switch (r.kind) {
        RouteKind.home => 'the home route',
        RouteKind.goRoute => 'GoRoute ${r.path ?? '(unreadable path)'}',
        RouteKind.namedRoutesMap =>
          'route ${r.path ?? '(unreadable path)'} in a routes map',
        RouteKind.pageRoute => 'a page route',
        RouteKind.nextAppPage ||
        RouteKind.nextPagesPage ||
        RouteKind.reactRouterRoute =>
          'route ${r.path ?? '(unreadable path)'}',
      };

  /// The item's own field reads plus those of child widgets that receive the
  /// item (`OptionTile(option: option)`), expressed in the builder's scope.
  /// One level only: a child that passes the item on again is not followed.
  List<ItemField> _withChildReads(RawDynamicComponent d, ProjectIndex index) {
    final merged = {for (final f in d.itemFields) f.expression: f};
    final variable = d.itemVariable;
    if (variable == null) return merged.values.toList();

    for (final consumer in d.itemConsumers) {
      final parameter = consumer.parameter ??
          index.soleField(consumer.widget, d.location.file);
      if (parameter == null) continue;
      for (final read
          in index.readsOfField(consumer.widget, parameter, d.location.file)) {
        final expression = read.bindable
            ? '$variable.${read.path}'
            : '$variable[\'${read.path}\']';
        final existing = merged[expression];
        merged[expression] = existing == null
            ? read.copyWith(expression: expression, via: consumer.widget)
            : existing.copyWith(
                displayed: existing.displayed || read.displayed);
      }
    }
    return merged.values.toList();
  }
}

/// Language version of the project: the lower bound of `environment: sdk:`
/// in [pubspecPath] (`">=3.0.0 <4.0.0"` and `^3.0.0` give `(3, 0)`). Null
/// when it cannot be read; the parser then uses its newest version.
(int, int)? projectLanguageVersion(String pubspecPath) {
  try {
    final yaml = loadYaml(File(pubspecPath).readAsStringSync());
    final environment = yaml is Map ? yaml['environment'] : null;
    final sdk = environment is Map ? environment['sdk'] : null;
    if (sdk is! String) return null;
    final match = RegExp(r'(?:>=|\^)\s*(\d+)\.(\d+)').firstMatch(sdk) ??
        RegExp(r'^\s*(\d+)\.(\d+)').firstMatch(sdk);
    if (match == null) return null;
    final version = (int.parse(match[1]!), int.parse(match[2]!));
    // Dart 2 code needs null-safety-era parsing at least; below 2.12 the
    // analyzer's legacy mode is not useful for syntax-only analysis.
    return version.$1 < 2 || (version.$1 == 2 && version.$2 < 12)
        ? (2, 12)
        : version;
  } on Object {
    return null;
  }
}
