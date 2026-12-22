import '../analyzer/analysis_engine.dart';
import '../reporting/analysis_report.dart';
import '../util/json_files.dart';
import 'project_command.dart';

/// `pathwise analyze`: statically analyzes the project and writes
/// `.pathwise/analysis-report.json`. Does not create or change any manifest.
class AnalyzeCommand extends ProjectCommand {
  AnalyzeCommand({required super.out, DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  @override
  String get name => 'analyze';

  @override
  String get description =>
      'Analyze the Flutter source and write .pathwise/analysis-report.json.';

  @override
  Future<int> run() async {
    final initialized = loadInitialized();
    final paths = initialized.project.paths;
    final config = initialized.config;

    final result = AnalysisEngine(
      paths: paths,
      sourceDir: config.sourceDir,
      exclude: config.exclude,
    ).analyze();

    writeJsonAtomic(
      paths.analysisReportFile,
      buildAnalysisReport(
        result,
        applicationId: config.applicationId,
        sourceDir: config.sourceDir,
        generatedAt: _clock(),
      ),
    );

    writeAnalysisSummary(result, out,
        reportPath: paths.relative(paths.analysisReport));
    return 0;
  }
}
