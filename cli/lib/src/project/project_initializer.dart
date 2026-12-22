import 'dart:io';

import '../util/json_files.dart';
import 'flutter_project.dart';
import 'pathwise_config.dart';
import 'pathwise_paths.dart';

class InitResult {
  InitResult({
    required this.paths,
    required this.config,
    required this.created,
    required this.configWritten,
  });

  final PathwisePaths paths;
  final PathwiseConfig config;

  /// Paths (relative to the project root) created by this run.
  final List<String> created;

  /// True when `config.json` was written (new project or `--force`).
  final bool configWritten;

  bool get alreadyInitialized => created.isEmpty && !configWritten;
}

const _gitignoreContent = '''
# Runtime data and generated reports stay local.
# config.json, manifest.json and manifest.pending.json are meant to be committed.
data/
reports/
*.tmp
''';

/// Creates the `.pathwise/` skeleton inside a Flutter project. Writes nothing
/// outside `.pathwise/`. Safe to run repeatedly.
class ProjectInitializer {
  InitResult initialize(FlutterProject project, {bool force = false}) {
    final paths = project.paths;
    final created = <String>[];

    for (final dir in paths.directories) {
      final d = Directory(dir);
      if (!d.existsSync()) {
        d.createSync(recursive: true);
        created.add('${paths.relative(dir)}/');
      }
    }

    final gitignore = File(paths.gitignore);
    if (!gitignore.existsSync()) {
      gitignore.writeAsStringSync(_gitignoreContent);
      created.add(paths.relative(paths.gitignore));
    }

    final configFile = paths.configFile;
    var configWritten = false;
    PathwiseConfig config;
    if (configFile.existsSync() && !force) {
      config = PathwiseConfig.fromJson(readJsonObject(configFile),
          origin: configFile.path);
    } else {
      config = PathwiseConfig(
        applicationId: project.name,
        applicationName: project.name,
      );
      writeJsonAtomic(configFile, config.toJson());
      configWritten = true;
      created.add(paths.relative(configFile.path));
    }

    return InitResult(
      paths: paths,
      config: config,
      created: created,
      configWritten: configWritten,
    );
  }
}
