import '../project/journey_paths.dart';
import '../util/json_files.dart';
import 'event_config.dart';

/// Reads and writes `.journey/event-config.json`.
class EventConfigStore {
  EventConfigStore(this.paths);

  final JourneyPaths paths;

  /// An empty config when the file does not exist yet. Throws
  /// [JourneyException] when it exists but is malformed.
  EventConfig load() {
    final file = paths.eventConfigFile;
    if (!file.existsSync()) return EventConfig();
    return EventConfig.fromJson(readJsonObject(file),
        origin: paths.relative(file.path));
  }

  void save(EventConfig config) =>
      writeJsonAtomic(paths.eventConfigFile, config.toJson());
}
