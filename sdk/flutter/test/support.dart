import 'package:pathwise/pathwise.dart';

/// In-memory storage with failure injection.
class MemoryStorage implements PathwiseEventStorage {
  final List<PathwiseEvent> saved = [];

  /// While true, every `saveEvent` throws.
  bool failing = false;
  int attempts = 0;

  @override
  Future<void> saveEvent(PathwiseEvent event) async {
    attempts++;
    if (failing) throw StateError('disk full');
    saved.add(event);
  }

  @override
  Future<List<PathwiseEvent>> getEvents() async => List.of(saved);

  @override
  Future<void> clearEvents() async => saved.clear();
}

/// Manifest loader that returns a fixed value.
class FixedManifestLoader implements ManifestLoader {
  const FixedManifestLoader(this.manifest);

  final Manifest? manifest;

  @override
  Future<Manifest?> load() async => manifest;
}

const noManifest = FixedManifestLoader(null);

const quietConfig =
    PathwiseConfig(debugLogging: false, consent: ConsentMode.optOut);

List<String> describe(Iterable<PathwiseEvent> events) =>
    [for (final e in events) '${e.type.wire}:${e.name}'];
