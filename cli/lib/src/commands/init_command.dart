import '../project/project_initializer.dart';
import 'project_command.dart';

class InitCommand extends ProjectCommand {
  InitCommand({required super.out}) {
    argParser.addFlag(
      'force',
      negatable: false,
      help: 'Overwrite an existing .pathwise/config.json.',
    );
  }

  @override
  String get name => 'init';

  @override
  String get description =>
      'Initialize Pathwise in a Flutter, React or Next.js app (creates .pathwise/).';

  @override
  Future<int> run() async {
    final project = loadProject();
    final result = ProjectInitializer()
        .initialize(project, force: argResults!['force'] as bool);

    if (result.alreadyInitialized) {
      out.writeln('Already initialized: ${result.paths.pathwiseDir}');
      out.writeln('Use --force to overwrite config.json.');
      return 0;
    }

    out.writeln('Initialized Pathwise in ${result.paths.projectRoot}');
    for (final path in result.created) {
      out.writeln('  created $path');
    }
    out.writeln('');
    out.writeln('Application: ${result.config.applicationId}');
    out.writeln('Framework:   ${result.config.framework.json}');
    out.writeln('Source dir:  ${result.config.sourceDir}');
    out.writeln('');
    out.writeln(
        'Next: pathwise analyze --project-path ${result.paths.projectRoot}');
    out.writeln('No files outside .pathwise/ were modified.');
    return 0;
  }
}
