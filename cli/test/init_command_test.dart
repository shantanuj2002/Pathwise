import 'dart:convert';
import 'dart:io';

import 'package:pathwise_cli/pathwise_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _flutterPubspec = '''
name: sample_app
description: A sample.
environment:
  sdk: ^3.5.0
dependencies:
  flutter:
    sdk: flutter
''';

void main() {
  late Directory tmp;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pathwise_cli_test_');
    out = StringBuffer();
    err = StringBuffer();
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<int> run(List<String> args) =>
      PathwiseRunner(out: out, err: err).run(args);

  Directory makeProject({String pubspec = _flutterPubspec}) {
    final dir = Directory(p.join(tmp.path, 'app'))..createSync();
    File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync(pubspec);
    Directory(p.join(dir.path, 'lib')).createSync();
    File(p.join(dir.path, 'lib', 'main.dart'))
        .writeAsStringSync('void main() {}');
    return dir;
  }

  Map<String, String> snapshotOutsidePathwise(Directory project) => {
        for (final f in project.listSync(recursive: true).whereType<File>())
          if (!p.isWithin(p.join(project.path, '.pathwise'), f.path))
            f.path: f.readAsStringSync(),
      };

  group('pathwise init', () {
    test('creates the .pathwise layout and config', () async {
      final project = makeProject();

      final code = await run(['init', '--project-path', project.path]);

      expect(code, 0, reason: err.toString());
      final j = p.join(project.path, '.pathwise');
      for (final d in [
        'data/events',
        'data/sessions',
        'data/journeys',
        'reports'
      ]) {
        expect(Directory(p.join(j, d)).existsSync(), isTrue, reason: d);
      }
      expect(
          File(p.join(j, '.gitignore')).readAsStringSync(), contains('data/'));

      final config =
          jsonDecode(File(p.join(j, 'config.json')).readAsStringSync()) as Map;
      expect(config['schema_version'], '1.0');
      expect(config['application'], {
        'id': 'sample_app',
        'name': 'sample_app',
        'framework': 'flutter',
      });
      expect((config['project'] as Map)['source_dir'], 'lib');
    });

    test('does not create manifest files', () async {
      final project = makeProject();
      await run(['init', '-p', project.path]);

      final j = p.join(project.path, '.pathwise');
      expect(File(p.join(j, 'manifest.json')).existsSync(), isFalse);
      expect(File(p.join(j, 'manifest.pending.json')).existsSync(), isFalse);
    });

    test('does not modify any file outside .pathwise/', () async {
      final project = makeProject();
      final before = snapshotOutsidePathwise(project);

      await run(['init', '-p', project.path]);

      expect(snapshotOutsidePathwise(project), before);
    });

    test('is idempotent and keeps an edited config', () async {
      final project = makeProject();
      await run(['init', '-p', project.path]);

      final configFile = File(p.join(project.path, '.pathwise', 'config.json'));
      final edited =
          jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
      (edited['application'] as Map)['name'] = 'My App';
      configFile.writeAsStringSync(jsonEncode(edited));

      out.clear();
      final code = await run(['init', '-p', project.path]);

      expect(code, 0);
      expect(out.toString(), contains('Already initialized'));
      expect(
          (jsonDecode(configFile.readAsStringSync()) as Map)['application']
              ['name'],
          'My App');
    });

    test('recreates deleted directories without touching config', () async {
      final project = makeProject();
      await run(['init', '-p', project.path]);
      Directory(p.join(project.path, '.pathwise', 'reports')).deleteSync();

      out.clear();
      await run(['init', '-p', project.path]);

      expect(
          Directory(p.join(project.path, '.pathwise', 'reports')).existsSync(),
          isTrue);
      expect(out.toString(), contains('created .pathwise/reports/'));
      expect(out.toString(), isNot(contains('config.json')));
    });

    test('--force overwrites config', () async {
      final project = makeProject();
      await run(['init', '-p', project.path]);
      final configFile = File(p.join(project.path, '.pathwise', 'config.json'));
      configFile.writeAsStringSync('{"broken": true}');

      final code = await run(['init', '-p', project.path, '--force']);

      expect(code, 0);
      expect(
          (jsonDecode(configFile.readAsStringSync()) as Map)['schema_version'],
          '1.0');
    });

    test('fails with a clear message on an invalid existing config', () async {
      final project = makeProject();
      await run(['init', '-p', project.path]);
      File(p.join(project.path, '.pathwise', 'config.json'))
          .writeAsStringSync('{"broken": true}');

      final code = await run(['init', '-p', project.path]);

      expect(code, 1);
      expect(err.toString(), contains('Invalid config'));
    });

    test('rejects a directory without pubspec.yaml', () async {
      final empty = Directory(p.join(tmp.path, 'empty'))..createSync();

      final code = await run(['init', '-p', empty.path]);

      expect(code, 1);
      expect(err.toString(), contains('No pubspec.yaml'));
      expect(Directory(p.join(empty.path, '.pathwise')).existsSync(), isFalse);
    });

    test('rejects a Dart project that is not Flutter', () async {
      final project =
          makeProject(pubspec: 'name: cli_tool\nenvironment:\n  sdk: ^3.5.0\n');

      final code = await run(['init', '-p', project.path]);

      expect(code, 1);
      expect(err.toString(), contains('Flutter'));
      expect(
          Directory(p.join(project.path, '.pathwise')).existsSync(), isFalse);
    });

    test('rejects a missing project path', () async {
      final code = await run(['init', '-p', p.join(tmp.path, 'nope')]);

      expect(code, 1);
      expect(err.toString(), contains('does not exist'));
    });
  });

  group('pathwise status', () {
    test('reports an uninitialized project', () async {
      final project = makeProject();

      final code = await run(['status', '-p', project.path]);

      expect(code, 0);
      expect(out.toString(), contains('Initialized: no'));
    });

    test('reports artifacts after init', () async {
      final project = makeProject();
      await run(['init', '-p', project.path]);
      File(p.join(project.path, '.pathwise', 'manifest.json'))
          .writeAsStringSync('{"manifest_version": 3}');
      File(p.join(project.path, '.pathwise', 'data', 'events',
              'events_2025-01-15.jsonl'))
          .writeAsStringSync('');
      out.clear();

      final code = await run(['status', '-p', project.path]);

      expect(code, 0);
      final text = out.toString();
      expect(text, contains('Initialized: yes'));
      expect(text, contains('Application: sample_app'));
      expect(text, contains('Approved manifest: version 3'));
      expect(text, contains('Pending manifest:  none'));
      expect(text, contains('Event files:       1'));
    });
  });

  test('unknown command returns usage error code', () async {
    final code = await run(['bogus']);

    expect(code, 64);
    expect(err.toString(), contains('Could not find a command named'));
  });
}
