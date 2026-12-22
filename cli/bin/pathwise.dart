import 'dart:io';

import 'package:pathwise_cli/pathwise_cli.dart';

Future<void> main(List<String> args) async {
  exitCode = await PathwiseRunner().run(args);
}
