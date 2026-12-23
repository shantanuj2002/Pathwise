import 'findings.dart';

/// Complete output of one analysis run. Pure data. Contains no timestamps, so
/// the same source always yields an identical result. Later phases (graph,
/// manifest) consume this without reading source files again.
class AnalysisResult {
  const AnalysisResult({
    required this.files,
    required this.excludedFileCount,
    required this.screens,
    required this.routes,
    required this.navigation,
    required this.interactions,
    required this.dynamicComponents,
    required this.trackingCalls,
    required this.unresolved,
    required this.warnings,
    this.framework = 'flutter',
  });

  /// `flutter`, `nextjs`, `react-router` or `react`.
  final String framework;

  bool get isWeb => framework != 'flutter';

  final List<AnalyzedFile> files;
  final int excludedFileCount;
  final List<ScreenCandidate> screens;
  final List<RouteFinding> routes;
  final List<NavigationFinding> navigation;
  final List<InteractionFinding> interactions;
  final List<DynamicComponentFinding> dynamicComponents;
  final List<TrackingCallFinding> trackingCalls;
  final List<UnresolvedFinding> unresolved;
  final List<AnalysisWarning> warnings;

  int get filesWithProblems => files.where((f) => f.status != 'parsed').length;

  Map<String, dynamic> summaryJson() => {
        'files_discovered': files.length,
        'files_excluded': excludedFileCount,
        'files_with_problems': filesWithProblems,
        'screens': screens.length,
        'routes': routes.length,
        'navigation_operations': navigation.length,
        'navigation_unresolved': navigation
            .where((n) => n.destinationStatus.json == 'unresolved')
            .length,
        'interactions': interactions.length,
        'dynamic_components': dynamicComponents.length,
        'tracking_calls': trackingCalls.length,
        'unresolved': unresolved.length,
        'warnings': warnings.length,
      };

  Map<String, dynamic> toJson() => {
        'framework': framework,
        'summary': summaryJson(),
        'files': [for (final f in files) f.toJson()],
        'screens': [for (final s in screens) s.toJson()],
        'routes': [for (final r in routes) r.toJson()],
        'navigation': [for (final n in navigation) n.toJson()],
        'interactions': [for (final i in interactions) i.toJson()],
        'dynamic_components': [for (final d in dynamicComponents) d.toJson()],
        'tracking_calls': [for (final t in trackingCalls) t.toJson()],
        'unresolved': [for (final u in unresolved) u.toJson()],
        'warnings': [for (final w in warnings) w.toJson()],
      };
}
