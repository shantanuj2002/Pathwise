import '../project/project_initializer.dart';
import 'project_command.dart';

class InitCommand extends ProjectCommand {
  InitCommand({required super.out}) {
    argParser.addFlag(
      'force',
      negatable: false,
      help: 'Overwrite an existing .journey/config.json.',
    );
  }

  @override
  String get name => 'init';

  @override
  String get description =>
      'Initialize Journey Intelligence in a Flutter project (creates .journey/).';

  @override
  Future<int> run() async {
    final project = loadProject();
    final result = ProjectInitializer()
        .initialize(project, force: argResults!['force'] as bool);

    if (result.alreadyInitialized) {
      out.writeln('Already initialized: ${result.paths.journeyDir}');
      out.writeln('Use --force to overwrite config.json.');
      return 0;
    }

    out.writeln(
        'Initialized Journey Intelligence in ${result.paths.projectRoot}');
    for (final path in result.created) {
      out.writeln('  created $path');
    }
    out.writeln('');
    out.writeln('Application: ${result.config.applicationId}');
    out.writeln('Source dir:  ${result.config.sourceDir}');
    out.writeln('');
    out.writeln(
        'Next: journey analyze --project-path ${result.paths.projectRoot}');
    out.writeln('No files outside .journey/ were modified.');
    return 0;
  }
}
