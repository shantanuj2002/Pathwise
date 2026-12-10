import 'dart:io';

import 'package:journey_cli/journey_cli.dart';

Future<void> main(List<String> args) async {
  exitCode = await JourneyRunner().run(args);
}
