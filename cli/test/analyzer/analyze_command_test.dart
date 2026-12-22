import 'dart:convert';
import 'dart:io';

import 'package:pathwise_cli/pathwise_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late Directory project;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() {
    project = copyDirectory(
      Directory(fixturePath),
      Directory(p.join(
          Directory.systemTemp.createTempSync('pathwise_cmd_').path, 'app')),
    );
    out = StringBuffer();
    err = StringBuffer();
  });

  tearDown(() => cleanup(project));

  Future<int> run(List<String> args) =>
      PathwiseRunner(out: out, err: err).run(args);

  Map<String, dynamic> readReport() =>
      jsonDecode(File(p.join(project.path, '.pathwise', 'analysis-report.json'))
          .readAsStringSync()) as Map<String, dynamic>;

  group('pathwise analyze', () {
    test('requires init and says how to fix it', () async {
      final code = await run(['analyze', '-p', project.path]);

      expect(code, 1);
      expect(err.toString(), contains('pathwise init'));
      expect(
          Directory(p.join(project.path, '.pathwise')).existsSync(), isFalse);
    });

    test('rejects a project that is not a Flutter project', () async {
      final dir = makeProject({'lib/a.dart': ''}, withPubspec: false);
      addTearDown(() => cleanup(dir));

      final code = await run(['analyze', '-p', dir.path]);

      expect(code, 1);
      expect(err.toString(), contains('No pubspec.yaml'));
    });

    test('writes a structured report and prints a summary', () async {
      await run(['init', '-p', project.path]);
      out.clear();

      final code = await run(['analyze', '-p', project.path]);

      expect(code, 0, reason: err.toString());
      final report = readReport();
      expect(report['report_version'], '1.0');
      expect(
          report['application'], {'id': 'sample_app', 'framework': 'flutter'});
      expect(report['project'],
          {'source_dir': 'lib', 'analysis_mode': 'syntactic'});
      expect(report['generated_at'], matches(RegExp(r'^\d{4}-\d\d-\d\dT.*Z$')));
      for (final key in [
        'summary',
        'files',
        'screens',
        'routes',
        'navigation',
        'interactions',
        'dynamic_components',
        'tracking_calls',
        'unresolved',
        'warnings',
      ]) {
        expect(report, contains(key));
      }
      expect((report['summary'] as Map)['screens'], 10);

      final text = out.toString();
      expect(text, contains('Potential screens:    10'));
      expect(text, contains('HomeScreen'));
      expect(text, contains('Unresolved ('));
      expect(text, contains('.pathwise/analysis-report.json'));
    });

    test('uses the injected clock for the timestamp only', () async {
      await run(['init', '-p', project.path]);
      final runner = PathwiseRunner(
          out: out, err: err, clock: () => DateTime.utc(2025, 1, 15, 10));

      await runner.run(['analyze', '-p', project.path]);

      expect(readReport()['generated_at'], '2025-01-15T10:00:00.000Z');
    });

    test('does not contain absolute paths', () async {
      await run(['init', '-p', project.path]);
      await run(['analyze', '-p', project.path]);

      final text =
          File(p.join(project.path, '.pathwise', 'analysis-report.json'))
              .readAsStringSync();
      expect(text, isNot(contains(project.path)));
    });

    test('does not modify source files or create a manifest', () async {
      await run(['init', '-p', project.path]);
      final before = snapshot(Directory(p.join(project.path, 'lib')));
      final pubspecBefore =
          File(p.join(project.path, 'pubspec.yaml')).readAsStringSync();

      await run(['analyze', '-p', project.path]);

      expect(snapshot(Directory(p.join(project.path, 'lib'))), before);
      expect(File(p.join(project.path, 'pubspec.yaml')).readAsStringSync(),
          pubspecBefore);
      expect(
          File(p.join(project.path, '.pathwise', 'manifest.json')).existsSync(),
          isFalse);
      expect(
          File(p.join(project.path, '.pathwise', 'manifest.pending.json'))
              .existsSync(),
          isFalse);
    });

    test('writes nothing outside .pathwise/', () async {
      await run(['init', '-p', project.path]);
      Map<String, String> outside() => {
            for (final e in snapshot(project).entries)
              if (!e.key.startsWith('.pathwise')) e.key: e.value,
          };
      final before = outside();

      await run(['analyze', '-p', project.path]);

      expect(outside(), before);
    });

    test('is repeatable: a second run replaces the report', () async {
      await run(['init', '-p', project.path]);
      await run(['analyze', '-p', project.path]);
      final first = readReport()..remove('generated_at');

      await run(['analyze', '-p', project.path]);

      expect(readReport()..remove('generated_at'), first);
      expect(
          File(p.join(project.path, '.pathwise', 'analysis-report.json.tmp'))
              .existsSync(),
          isFalse);
    });

    test('shows parse errors in the summary and report, and still succeeds',
        () async {
      File(p.join(project.path, 'lib', 'broken.dart'))
          .writeAsStringSync('class Broken { void f( { }');
      await run(['init', '-p', project.path]);
      out.clear();

      final code = await run(['analyze', '-p', project.path]);

      expect(code, 0);
      expect(out.toString(), contains('Warnings ('));
      expect(out.toString(), contains('[parse_error] lib/broken.dart'));
      expect(out.toString(), contains('1 with problems'));
      final report = readReport();
      expect(
          (report['warnings'] as List)
              .any((w) => (w as Map)['code'] == 'parse_error'),
          isTrue);
      expect((report['screens'] as List), isNotEmpty);
    });

    test('honors project.source_dir and exclude from config.json', () async {
      await run(['init', '-p', project.path]);
      final configFile = File(p.join(project.path, '.pathwise', 'config.json'));
      final config =
          jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
      (config['project'] as Map)['exclude'] = ['lib/screens/**'];
      configFile.writeAsStringSync(jsonEncode(config));

      await run(['analyze', '-p', project.path]);

      final files = (readReport()['files'] as List)
          .map((f) => (f as Map)['path'] as String);
      expect(files.where((f) => f.startsWith('lib/screens/')), isEmpty);
      expect(files, contains('lib/main.dart'));
    });

    test('fails clearly when the configured source dir is missing', () async {
      await run(['init', '-p', project.path]);
      final configFile = File(p.join(project.path, '.pathwise', 'config.json'));
      final config =
          jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
      (config['project'] as Map)['source_dir'] = 'src';
      configFile.writeAsStringSync(jsonEncode(config));

      final code = await run(['analyze', '-p', project.path]);

      expect(code, 1);
      expect(err.toString(), contains('Source directory not found'));
    });

    test('status reports the analysis report after analyze', () async {
      await run(['init', '-p', project.path]);
      await run(['analyze', '-p', project.path]);
      out.clear();

      await run(['status', '-p', project.path]);

      expect(out.toString(), contains('Analysis report:   present'));
    });
  });
}
