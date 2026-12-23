import '../analyzer/model/analysis_result.dart';
import '../analyzer/model/common.dart';
import '../version.dart';

/// Builds the `analysis-report.json` document from an [AnalysisResult].
///
/// This is the only place a timestamp enters the analysis output, so the
/// result itself stays reproducible.
Map<String, dynamic> buildAnalysisReport(
  AnalysisResult result, {
  required String applicationId,
  required String sourceDir,
  required DateTime generatedAt,
}) =>
    {
      'report_version': '1.0',
      'generated_at': generatedAt.toUtc().toIso8601String(),
      'generator': {'name': 'pathwise_cli', 'version': pathwiseCliVersion},
      'application': {'id': applicationId, 'framework': result.framework},
      'project': {
        'source_dir': sourceDir,
        'analysis_mode': result.isWeb ? 'typed' : 'syntactic',
      },
      ...result.toJson(),
    };

/// Human-readable summary printed after `pathwise analyze`.
void writeAnalysisSummary(
  AnalysisResult result,
  StringSink out, {
  required String reportPath,
  int maxListed = 8,
}) {
  final s = result.summaryJson();
  out.writeln(result.isWeb
      ? 'Analysis complete (${result.framework}, with TypeScript types)'
      : 'Analysis complete (syntactic, no type resolution)');
  out.writeln('');
  out.writeln('Files analyzed:       ${s['files_discovered']} '
      '(${s['files_excluded']} excluded, ${s['files_with_problems']} with problems)');
  out.writeln('Potential screens:    ${s['screens']}');
  out.writeln('Routes:               ${s['routes']}');
  out.writeln('Navigation operations: ${s['navigation_operations']} '
      '(${s['navigation_unresolved']} unresolved)');
  out.writeln('Interaction points:   ${s['interactions']}');
  out.writeln('Dynamic components:   ${s['dynamic_components']}');
  out.writeln('Tracking calls:       ${s['tracking_calls']}');

  if (result.screens.isNotEmpty) {
    out.writeln('');
    out.writeln('Screens:');
    for (final screen in result.screens.take(maxListed * 2)) {
      out.writeln(
          '  ${screen.className.padRight(28)} ${screen.confidence.name.padRight(7)} ${screen.location}');
    }
    _more(out, result.screens.length, maxListed * 2);
  }

  final resolved = result.navigation
      .where((n) => n.destinationStatus == DestinationStatus.resolved)
      .toList();
  if (resolved.isNotEmpty) {
    out.writeln('');
    out.writeln('Navigation (resolved):');
    for (final n in resolved.take(maxListed * 2)) {
      final from = n.sourceScreen ?? n.sourceClass ?? '(top level)';
      final condition = n.condition == null ? '' : '  if ${n.condition}';
      out.writeln('  $from -> ${n.destinationScreen}  ${n.navigationMethod} '
          '[${n.confidence.name}] ${n.location}$condition');
    }
    _more(out, resolved.length, maxListed * 2);
  }

  if (result.unresolved.isNotEmpty) {
    out.writeln('');
    out.writeln('Unresolved (${result.unresolved.length}):');
    for (final u in result.unresolved.take(maxListed * 2)) {
      out.writeln('  ${u.location}  [${u.kind}] ${u.reason}');
      if (u.candidates.isNotEmpty) {
        out.writeln('      candidates: ${u.candidates.join(', ')}');
      }
    }
    _more(out, result.unresolved.length, maxListed * 2);
  }

  if (result.warnings.isNotEmpty) {
    out.writeln('');
    out.writeln('Warnings (${result.warnings.length}):');
    for (final w in result.warnings.take(maxListed * 2)) {
      final where = w.file == null
          ? ''
          : '${w.file}${w.line == null ? '' : ':${w.line}'}  ';
      out.writeln('  [${w.code}] $where${w.message}');
    }
    _more(out, result.warnings.length, maxListed * 2);
  }

  out.writeln('');
  out.writeln('Full report: $reportPath');
}

void _more(StringSink out, int total, int shown) {
  if (total > shown) out.writeln('  ... ${total - shown} more in the report');
}
