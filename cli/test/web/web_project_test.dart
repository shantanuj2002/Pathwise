import 'dart:convert';
import 'dart:io';

import 'package:pathwise_cli/pathwise_cli.dart';
import 'package:pathwise_cli/src/analyzer/model/analysis_json.dart';
import 'package:pathwise_cli/src/analyzer/web_analyzer_runner.dart';
import 'package:pathwise_cli/src/mcp/pathwise_mcp.dart';
import 'package:pathwise_cli/src/mcp/web_sdk_setup.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../analyzer/support.dart';

/// React and Next.js support on the Dart side: project detection, config,
/// reading the web analyzer's report, generated code and SDK checks.
void main() {
  Directory webProject(Map<String, String> files) {
    final root = Directory.systemTemp.createTempSync('pathwise_web_test_');
    final project = Directory(p.join(root.path, 'app'))..createSync();
    for (final entry in files.entries) {
      File(p.join(project.path, entry.key))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(entry.value);
    }
    addTearDown(() => cleanup(project));
    return project;
  }

  String packageJson(String name, Map<String, String> deps) =>
      jsonEncode({'name': name, 'dependencies': deps});

  group('AppProject', () {
    test('detects Next.js, React Router and plain React', () {
      final next = webProject({
        'package.json': packageJson('next-shop', {'next': '16', 'react': '19'}),
      });
      final router = webProject({
        'package.json': packageJson(
            '@acme/web-app', {'react': '19', 'react-router-dom': '7'}),
      });
      final plain = webProject({
        'package.json': packageJson('Plain', {'react': '19'}),
      });
      expect(AppProject.load(next.path).framework, AppFramework.nextjs);
      expect(AppProject.load(next.path).name, 'next_shop');
      expect(AppProject.load(router.path).framework, AppFramework.reactRouter);
      expect(AppProject.load(router.path).name, 'acme_web_app');
      expect(AppProject.load(plain.path).framework, AppFramework.react);
    });

    test('refuses a package.json without react', () {
      final project = webProject({
        'package.json': packageJson('server', {'express': '5'}),
      });
      expect(
          () => AppProject.load(project.path),
          throwsA(isA<PathwiseException>().having((e) => e.message, 'message',
              contains('does not depend on react'))));
    });

    test('a pubspec without Flutter falls back to package.json', () {
      final project = webProject({
        'pubspec.yaml': 'name: tools\n',
        'package.json': packageJson('site', {'react': '19', 'vite': '8'}),
      });
      expect(AppProject.load(project.path).framework, AppFramework.react);
    });

    test('a Flutter app stays Flutter', () {
      final project = webProject({'pubspec.yaml': flutterPubspec});
      expect(AppProject.load(project.path).framework, AppFramework.flutter);
    });
  });

  group('PathwiseConfig', () {
    test('web projects analyze the whole folder and keep the framework', () {
      final project = webProject({
        'package.json': packageJson('next-shop', {'next': '16', 'react': '19'}),
      });
      final config = PathwiseConfig.forProject(AppProject.load(project.path));
      expect(config.framework, AppFramework.nextjs);
      expect(config.sourceDir, '.');
      final again = PathwiseConfig.fromJson(
          jsonDecode(jsonEncode(config.toJson())) as Map<String, dynamic>,
          origin: 'config.json');
      expect(again.framework, AppFramework.nextjs);
      expect(again.toJson(), config.toJson());
    });

    test('an unknown framework is refused', () {
      final project = webProject({
        'package.json': packageJson('next-shop', {'next': '16', 'react': '19'}),
      });
      final json =
          PathwiseConfig.forProject(AppProject.load(project.path)).toJson();
      (json['application'] as Map)['framework'] = 'angular';
      expect(
          () => PathwiseConfig.fromJson(
              jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
              origin: 'config.json'),
          throwsA(isA<PathwiseException>().having((e) => e.message, 'message',
              contains('"application.framework" must be one of'))));
    });
  });

  group('analysisResultFromJson', () {
    test('reads back what AnalysisResult.toJson writes', () {
      final work = copyDirectory(
          Directory(fixturePath),
          Directory(p.join(
              Directory.systemTemp.createTempSync('pathwise_json_').path,
              'app')));
      addTearDown(() => cleanup(work));
      final result = analyzeProject(work);
      final json =
          jsonDecode(jsonEncode(result.toJson())) as Map<String, dynamic>;
      final back = analysisResultFromJson(json);
      expect(jsonEncode(back.toJson()), jsonEncode(result.toJson()));
    });

    test('names the field that does not fit', () {
      expect(
          () => analysisResultFromJson({'files': 'nope'}),
          throwsA(isA<FormatException>()
              .having((e) => e.message, 'message', contains('files'))));
    });
  });

  group('web SDK checks', () {
    test('a bare Next.js app needs everything but .gitignore', () {
      final project = webProject({
        'package.json': packageJson('next-shop', {'next': '16', 'react': '19'}),
        'tsconfig.json': '{}',
        'app/layout.tsx': 'export default function L() { return null; }',
        '.gitignore': 'node_modules\n.env*.local\n',
      });
      final checks = WebSdkChecks.of(project.path)!;
      expect(checks.isNext, isTrue);
      expect(checks.complete, isFalse);
      expect(checks.envIgnored, isTrue);
      expect(checks.initFile, 'instrumentation-client.ts');
      expect(checks.consentFile, 'app/layout.tsx');
      final text = webSdkSetupText(checks);
      expect(text, contains('npm install pathwise-web@^'));
      expect(text, contains('process.env.NEXT_PUBLIC_POSTHOG_KEY'));
      expect(text, contains('<ConsentBanner />'));
      expect(text, isNot(contains('phc_test')));
    });

    test('a set-up Vite app is complete and sending', () {
      final project = webProject({
        'package.json': packageJson('vite-shop',
            {'react': '19', 'vite': '8', 'pathwise-web': '^0.1.0'}),
        'tsconfig.json': '{}',
        'src/main.tsx': "import pathwise from 'pathwise-web';\n"
            'pathwise.init({ apiKey: import.meta.env.VITE_POSTHOG_KEY });\n',
        'src/App.tsx': "import { ConsentBanner } from 'pathwise-web/react';\n"
            'export const App = () => <ConsentBanner />;\n',
        '.env.local': 'VITE_POSTHOG_KEY=phc_abc123\n',
        '.gitignore': '*.local\n',
        'node_modules/pathwise-web/index.js':
            "import pathwise from 'pathwise-web'; pathwise.init({});",
      });
      final checks = WebSdkChecks.of(project.path)!;
      expect(checks.isNext, isFalse);
      expect(checks.keyVar, 'VITE_POSTHOG_KEY');
      expect(checks.initFile, 'src/main.tsx');
      expect(checks.sending, isTrue);
      expect(webSdkSetupText(checks), contains('Everything is set up'));
    });

    test('a key file with the wrong variable or no phc_ key does not count',
        () {
      final project = webProject({
        'package.json': packageJson('next-shop', {'next': '16', 'react': '19'}),
        '.env.local':
            'VITE_POSTHOG_KEY=phc_abc\nNEXT_PUBLIC_POSTHOG_KEY=phx_x\n',
      });
      expect(WebSdkChecks.of(project.path)!.envHasKey, isFalse);
    });

    test('a local SDK folder is packed, not linked', () {
      final project = webProject({
        'package.json': packageJson('next-shop', {'next': '16', 'react': '19'}),
      });
      final text =
          webSdkSetupText(WebSdkChecks.of(project.path)!, localSdk: '../sdk');
      expect(text, contains('npm pack'));
      expect(text, contains('npm install ../sdk/pathwise-web-<version>.tgz'));
    });
  });

  test('get_sdk_setup over MCP uses the web checks for a package.json app',
      () async {
    final project = webProject({
      'package.json': packageJson('next-shop', {'next': '16', 'react': '19'}),
    });
    final server = PathwiseMcp().build();
    final response = (await server.handle({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'tools/call',
      'params': {
        'name': 'get_sdk_setup',
        'arguments': {'project_path': project.path},
      },
    }))!;
    final result = response['result'] as Map;
    expect(result['isError'], isNot(true));
    final text = ((result['content'] as List).single as Map)['text'] as String;
    expect(text, contains('package.json depends on pathwise-web'));
    expect(text, isNot(contains('pubspec')));
  });

  group('Next.js sample shop', () {
    final shop = p.normalize(p.join(
        Directory.current.path, '..', 'sdk', 'web', 'examples', 'next-shop'));
    final skip = WebAnalyzerRunner.locateScript() == null ||
            WebAnalyzerRunner.locateNode() == null
        ? 'needs node and cli/analyzers/web/dist (npm run build)'
        : !Directory(shop).existsSync()
            ? 'sample shop not found'
            : null;

    test('setup suggests events and TypeScript tracking code', () async {
      final copy = Directory(p.join(
          Directory.systemTemp.createTempSync('pathwise_next_').path, 'app'));
      addTearDown(() => cleanup(copy));
      _copySource(Directory(shop), copy);

      final out = StringBuffer();
      final err = StringBuffer();
      Future<int> run(List<String> args) => PathwiseRunner(
            out: out,
            err: err,
            clock: () => DateTime.utc(2025, 1, 15),
          ).run([...args, '--project-path', copy.path]);

      expect(await run(['setup']), 0, reason: '$err');
      final config = jsonDecode(
          File(p.join(copy.path, '.pathwise', 'config.json'))
              .readAsStringSync()) as Map;
      expect((config['application'] as Map)['framework'], 'nextjs');

      out.clear();
      expect(await run(['events']), 0, reason: '$err');
      for (final name in [
        'quick_add_product',
        'cart_place_order_click',
        'remove_cart_item',
        'select_size',
      ]) {
        expect(out.toString(), contains(name));
      }

      expect(await run(['events', 'approve', 'quick_add_product']), 0,
          reason: '$err');
      out.clear();
      expect(await run(['events', 'show', 'quick_add_product']), 0);
      expect(out.toString(), contains("pathwise.track('quick_add_product', {"));
      expect(out.toString(), contains('price: product.price,'));
      expect(out.toString(), contains("import pathwise from 'pathwise-web';"));
      expect(out.toString(), isNot(contains('Pathwise.trackAction')));

      final guide = File(p.join(copy.path, '.pathwise', 'AGENT_GUIDE.md'))
          .readAsStringSync();
      expect(guide, contains('pathwise-web'));
      expect(guide, isNot(contains('MaterialApp')));
      final events =
          File(p.join(copy.path, '.pathwise', 'EVENTS.md')).readAsStringSync();
      expect(events, contains('```tsx'));
    }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));
  });
}

/// Copies the app's source; `node_modules` and build output are not needed.
void _copySource(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final entity in from.listSync()) {
    final name = p.basename(entity.path);
    if (const {'node_modules', '.next', 'dist', '.pathwise'}.contains(name)) {
      continue;
    }
    if (entity is Directory) {
      _copySource(entity, Directory(p.join(to.path, name)));
    } else if (entity is File) {
      entity.copySync(p.join(to.path, name));
    }
  }
}
