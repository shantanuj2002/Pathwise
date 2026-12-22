import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'manifest.dart';

/// Loads the approved manifest. Returns null when it is unavailable; the SDK
/// keeps tracking without it.
abstract class ManifestLoader {
  Future<Manifest?> load();
}

/// Reads a manifest bundled as a Flutter asset. Add the file to `assets:` in
/// `pubspec.yaml` (the default path is `.pathwise/manifest.json`).
class AssetManifestLoader implements ManifestLoader {
  const AssetManifestLoader(
      {this.assetPath = '.pathwise/manifest.json', this.bundle});

  final String assetPath;
  final AssetBundle? bundle;

  @override
  Future<Manifest?> load() async {
    final String text;
    try {
      text = await (bundle ?? rootBundle).loadString(assetPath, cache: false);
    } on Object {
      return null; // Not bundled: no manifest approved yet, or not added to assets.
    }
    return _parse(text, assetPath);
  }
}

/// Reads a manifest from the file system (desktop and tests).
class FileManifestLoader implements ManifestLoader {
  const FileManifestLoader(this.path);

  final String path;

  @override
  Future<Manifest?> load() async {
    final file = File(path);
    if (!await file.exists()) return null;
    return _parse(await file.readAsString(), path);
  }
}

Manifest _parse(String text, String source) {
  final json = jsonDecode(text);
  if (json is! Map) throw FormatException('$source is not a JSON object');
  return Manifest.fromJson(json.cast<String, Object?>());
}
