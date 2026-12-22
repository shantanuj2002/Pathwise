import 'dart:io';

import 'package:path/path.dart' as p;

import '../../project/pathwise_paths.dart';
import '../../util/glob.dart';
import '../../util/json_files.dart';

class SourceFile {
  const SourceFile({required this.absolutePath, required this.relativePath});

  final String absolutePath;

  /// Relative to the project root, forward slashes.
  final String relativePath;
}

class DiscoveryResult {
  const DiscoveryResult({required this.files, required this.excludedCount});

  /// Eligible Dart files, sorted by [SourceFile.relativePath].
  final List<SourceFile> files;
  final int excludedCount;
}

/// Finds the Dart files to analyze. Never reads file contents and never
/// follows symbolic links.
class SourceDiscovery {
  SourceDiscovery(
      {required this.paths,
      required this.sourceDir,
      List<String> exclude = const []})
      : _exclude = [for (final pattern in exclude) Glob(pattern)];

  final PathwisePaths paths;
  final String sourceDir;
  final List<Glob> _exclude;

  /// Generated-code suffixes that are always skipped.
  static const generatedSuffixes = [
    '.g.dart',
    '.freezed.dart',
    '.gr.dart',
    '.mocks.dart'
  ];

  /// Directory names that are always skipped.
  static const ignoredDirectories = {'build', '.dart_tool'};

  DiscoveryResult discover() {
    final root = p.normalize(p.join(paths.projectRoot, sourceDir));
    if (!p.isWithin(paths.projectRoot, root) && root != paths.projectRoot) {
      throw PathwiseException(
          'Source directory "$sourceDir" resolves outside the project. Check .pathwise/config.json.');
    }
    final dir = Directory(root);
    if (!dir.existsSync()) {
      throw PathwiseException(
          'Source directory not found: ${paths.relative(root)}. Check "project.source_dir" in .pathwise/config.json.');
    }

    final files = <SourceFile>[];
    var excluded = 0;
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final relative = paths.relative(entity.path);
      if (_isExcluded(relative, p.relative(entity.path, from: root))) {
        excluded++;
        continue;
      }
      files.add(SourceFile(absolutePath: entity.path, relativePath: relative));
    }
    files.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    return DiscoveryResult(files: files, excludedCount: excluded);
  }

  bool _isExcluded(String relativeToProject, String relativeToSourceDir) {
    if (generatedSuffixes.any(relativeToProject.endsWith)) return true;
    final segments = p.split(relativeToSourceDir);
    // Skip hidden and build directories anywhere below the source dir.
    for (final segment in segments.take(segments.length - 1)) {
      if (ignoredDirectories.contains(segment) || segment.startsWith('.')) {
        return true;
      }
    }
    return _exclude.any((g) => g.matches(relativeToProject));
  }
}
