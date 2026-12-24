import 'dart:io';

import 'package:args/command_runner.dart';

import '../util/json_files.dart';
import 'analyze_command.dart';
import 'events_command.dart';
import 'init_command.dart';
import 'mcp_command.dart';
import 'setup_command.dart';
import 'status_command.dart';

/// Entry point for the `pathwise` CLI. Returns the process exit code.
///
/// [out] and [err] default to stdout/stderr, and [clock] to the system time;
/// tests replace them.
class PathwiseRunner extends CommandRunner<int> {
  PathwiseRunner({StringSink? out, StringSink? err, DateTime Function()? clock})
      : _err = err ?? stderr,
        super('pathwise',
            'Product analytics for Flutter, React and Next.js apps, set up by your AI assistant.') {
    final sink = out ?? stdout;
    addCommand(InitCommand(out: sink));
    addCommand(AnalyzeCommand(out: sink, clock: clock));
    addCommand(SetupCommand(out: sink, clock: clock ?? DateTime.now));
    addCommand(EventsCommand(out: sink, clock: clock ?? DateTime.now));
    addCommand(StatusCommand(out: sink));
    addCommand(McpCommand(clock: clock));
  }

  final StringSink _err;

  @override
  Future<int> run(Iterable<String> args) async {
    try {
      return await super.run(_withDefaultSubcommand(args)) ?? 0;
    } on UsageException catch (e) {
      _err.writeln(e);
      return 64;
    } on PathwiseException catch (e) {
      _err.writeln('Error: ${e.message}');
      return 1;
    }
  }

  /// `pathwise events [options]` means `pathwise events list [options]`.
  ///
  /// The subcommand is the first token that is neither an option nor the
  /// value of `-p` / `--project-path`. `--status` belongs to `list`, so
  /// meeting it settles the question.
  List<String> _withDefaultSubcommand(Iterable<String> args) {
    final list = args.toList();
    if (list.isEmpty || list.first != 'events') return list;

    for (var i = 1; i < list.length; i++) {
      final token = list[i];
      if (token == '-h' || token == '--help') return list;
      if (token == '--status' || token.startsWith('--status=')) break;
      if (token == '-p' || token == '--project-path') {
        i++; // Skip the option's value.
      } else if (!token.startsWith('-')) {
        return list; // An explicit subcommand (or a typo the runner will report).
      }
    }
    return [list.first, 'list', ...list.skip(1)];
  }
}
