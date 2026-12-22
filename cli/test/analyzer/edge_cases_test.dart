import 'dart:io';

import 'package:pathwise_cli/pathwise_cli.dart';
import 'package:pathwise_cli/src/analyzer/discovery/source_discovery.dart';
import 'package:pathwise_cli/src/util/glob.dart';
import 'package:test/test.dart';

import 'support.dart';

const _widgetImport = "import 'package:flutter/material.dart';\n";

void main() {
  trackingLinkTests();

  group('navigation resolution', () {
    test(
        'two public classes with the same name are reported as ambiguous, not guessed',
        () {
      final result = analyzeSource({
        'a/detail_screen.dart':
            '${_widgetImport}class DetailScreen extends StatelessWidget {}\n',
        'b/detail_screen.dart':
            '${_widgetImport}class DetailScreen extends StatelessWidget {}\n',
        'home.dart': '''
${_widgetImport}class Home extends StatelessWidget {
  void go(BuildContext context) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const DetailScreen()));
  }
}
''',
      });

      final n = result.navigation.single;
      expect(n.destinationStatus, DestinationStatus.unresolved);
      expect(n.destinationScreen, isNull);
      final u = result.unresolved.single;
      expect(u.reason, contains('more than one file'));
      expect(
          u.candidates,
          unorderedEquals([
            'lib/a/detail_screen.dart#DetailScreen',
            'lib/b/detail_screen.dart#DetailScreen'
          ]));
    });

    test('a private class name resolves within its own file', () {
      final result = analyzeSource({
        'a.dart': '''
${_widgetImport}class A extends StatelessWidget {
  void go(BuildContext context) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const _Panel()));
  }
}
class _Panel extends StatelessWidget {}
''',
        'b.dart': '${_widgetImport}class _Panel extends StatelessWidget {}\n',
      });

      final n = result.navigation.single;
      expect(n.destinationStatus, DestinationStatus.resolved);
      expect(n.destinationScreen, '_Panel');
    });

    test('a route name held in a variable is unresolved', () {
      final result = analyzeSource({
        'a.dart': '''
class A {
  void go(BuildContext context, String name) {
    Navigator.pushNamed(context, name);
  }
}
''',
      });

      final n = result.navigation.single;
      expect(n.destinationStatus, DestinationStatus.unresolved);
      expect(n.sourceScreen, isNull);
      expect(result.unresolved.single.reason, contains('constant'));
    });

    test('a constant that is not a string literal is unresolved', () {
      final result = analyzeSource({
        'routes.dart':
            "class Routes { static final home = buildPath('/home'); }\n",
        'a.dart': '''
class A {
  void go(BuildContext context) {
    Navigator.pushNamed(context, Routes.home);
  }
}
''',
      });

      expect(result.navigation.single.destinationStatus,
          DestinationStatus.unresolved);
      expect(result.unresolved.single.reason, contains('Routes.home'));
    });

    test('else branches are recorded as negated conditions', () {
      final result = analyzeSource({
        'a.dart': '''
${_widgetImport}class A extends StatelessWidget {
  void go(BuildContext context, bool vip) {
    if (vip) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const Gold()));
    } else {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const Basic()));
    }
  }
}
class Gold extends StatelessWidget {}
class Basic extends StatelessWidget {}
''',
      });

      expect(result.navigation.map((n) => n.condition), ['vip', '!(vip)']);
      expect(
          result.navigation.map((n) => n.destinationScreen), ['Gold', 'Basic']);
    });

    test('a condition outside the enclosing closure does not apply to it', () {
      final result = analyzeSource({
        'a.dart': '''
${_widgetImport}class A extends StatelessWidget {
  Widget build(BuildContext context, bool enabled) {
    return enabled
        ? TextButton(onPressed: () => Navigator.pop(context), child: Text('x'))
        : const SizedBox();
  }
}
''',
      });

      expect(result.navigation.single.condition, isNull);
    });

    test('direct navigation with a CupertinoPageRoute and PageRouteBuilder',
        () {
      final result = analyzeSource({
        'a.dart': '''
${_widgetImport}class A extends StatelessWidget {
  void go(BuildContext context) {
    Navigator.push(context, CupertinoPageRoute(builder: (_) => const B()));
    Navigator.push(context, PageRouteBuilder(pageBuilder: (c, a, s) => const B()));
  }
}
class B extends StatelessWidget {}
''',
      });

      expect(result.navigation.map((n) => n.destinationScreen), ['B', 'B']);
    });
  });

  group('GoRouter routes', () {
    test('constant paths and nested routes are joined', () {
      final result = analyzeSource({
        'paths.dart': "class Paths { static const shop = '/shop'; }\n",
        'router.dart': '''
final r = GoRouter(routes: [
  GoRoute(
    path: Paths.shop,
    builder: (c, s) => const ShopScreen(),
    routes: [
      GoRoute(path: 'cart', builder: (c, s) => const CartScreen()),
    ],
  ),
]);
class ShopScreen extends StatelessWidget {}
class CartScreen extends StatelessWidget {}
''',
      });

      expect(result.routes.map((r) => r.path), ['/shop', '/shop/cart']);
      expect(result.routes.map((r) => r.destinationScreen),
          ['ShopScreen', 'CartScreen']);
    });

    test('pageBuilder with a page wrapper resolves the child widget', () {
      final result = analyzeSource({
        'router.dart': '''
final r = GoRouter(routes: [
  GoRoute(path: '/a', pageBuilder: (c, s) => MaterialPage(child: const AScreen())),
]);
class AScreen extends StatelessWidget {}
''',
      });

      expect(result.routes.single.destinationScreen, 'AScreen');
    });

    test('a redirect-only GoRoute is not reported as unresolved', () {
      final result = analyzeSource({
        'router.dart': '''
final r = GoRouter(routes: [
  GoRoute(path: '/old', redirect: (c, s) => '/new'),
]);
''',
      });

      final route = result.routes.single;
      expect(route.status, DestinationStatus.notApplicable);
      expect(result.unresolved, isEmpty);
    });

    test(
        'a path template matching several routes is unresolved with candidates',
        () {
      final result = analyzeSource({
        'router.dart': '''
final r = GoRouter(routes: [
  GoRoute(path: '/a', builder: (c, s) => const AScreen()),
  GoRoute(path: '/b', builder: (c, s) => const BScreen()),
]);
class AScreen extends StatelessWidget {}
class BScreen extends StatelessWidget {}
class Nav {
  void go(BuildContext context, String tab) {
    context.go('/\$tab');
  }
}
''',
      });

      final n = result.navigation.single;
      expect(n.destinationStatus, DestinationStatus.unresolved);
      expect(result.unresolved.single.candidates, ['AScreen', 'BScreen']);
    });

    test('a non-literal routes: argument is recorded as unresolved', () {
      final result = analyzeSource({
        'app.dart': '''
class App {
  Widget build(BuildContext context) => MaterialApp(routes: appRoutes);
}
''',
      });

      expect(result.routes, isEmpty);
      expect(result.unresolved.single.kind, 'route_target');
    });
  });

  group('screen classification', () {
    test('a class inheriting from a project base widget is a widget', () {
      final result = analyzeSource({
        'base.dart':
            '${_widgetImport}abstract class BaseScreen extends StatelessWidget {}\n',
        'a.dart': '''
class LoginPage extends BaseScreen {
  Widget build(BuildContext context) => Scaffold();
}
''',
      });

      final login =
          result.screens.singleWhere((s) => s.className == 'LoginPage');
      expect(
          login.reasons.map((r) => r.code),
          containsAll([
            'widget_base',
            'contains_scaffold',
            'screen_base_class',
            'name_suffix'
          ]));
      expect(login.confidence, Confidence.high);
    });

    test(
        'a Scaffold in an unknown-base class gets medium confidence and a flag',
        () {
      final result = analyzeSource({
        'a.dart': '''
class Thing extends GetView<Controller> {
  Widget build(BuildContext context) => Scaffold();
}
class Other extends SomeUnknownBase {
  Widget build(BuildContext context) => Scaffold();
}
''',
      });

      // GetView is a known widget base.
      expect(
          result.screens.singleWhere((s) => s.className == 'Thing').confidence,
          Confidence.medium);
      final other = result.screens.singleWhere((s) => s.className == 'Other');
      expect(other.confidence, Confidence.medium);
      expect(
          other.reasons.map((r) => r.code), contains('widget_base_unverified'));
    });

    test('a destination class with an unknown base is a screen with a flag',
        () {
      final result = analyzeSource({
        'a.dart': '''
class Home extends StatelessWidget {
  void go(BuildContext context) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => Mystery()));
  }
}
class Mystery extends ExternalBase {}
''',
      });

      final mystery =
          result.screens.singleWhere((s) => s.className == 'Mystery');
      expect(mystery.confidence, Confidence.medium);
      expect(mystery.reasons.map((r) => r.code),
          contains('widget_base_unverified'));
    });

    test('a plain helper widget is not a screen', () {
      final result = analyzeSource({
        'a.dart':
            '${_widgetImport}class Chip2 extends StatelessWidget { Widget build(BuildContext c) => Text(\'x\'); }\n',
      });

      expect(result.screens, isEmpty);
    });
  });

  group('interactions and dynamic components', () {
    test(
        'a navigation inside a nested dialog closure belongs to the innermost callback',
        () {
      final result = analyzeSource({
        'a.dart': '''
${_widgetImport}class A extends StatelessWidget {
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: () {
        showDialog(
          builder: (_) => TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Close'),
          ),
        );
      },
      child: Text('Open'),
    );
  }
}
''',
      });

      final outer = result.interactions.singleWhere((i) => i.label == 'Open');
      final inner = result.interactions.singleWhere((i) => i.label == 'Close');
      expect(inner.containsNavigation, isTrue);
      expect(outer.containsNavigation, isFalse);
    });

    test('new-style and const-less builder constructors are found', () {
      final result = analyzeSource({
        'a.dart': '''
${_widgetImport}class A extends StatelessWidget {
  Widget build(BuildContext context) {
    return Column(children: [
      new ListView.builder(itemCount: 3, itemBuilder: (c, i) => Text('\$i')),
      PageView.builder(itemBuilder: (c, i) => Text('p')),
      GridView.builder(itemBuilder: (c, i) => Text('g'), gridDelegate: d),
      ListView.separated(itemBuilder: (c, i) => Text('s'), separatorBuilder: (c, i) => Divider(), itemCount: 2),
    ]);
  }
}
''',
      });

      expect(
          result.dynamicComponents
              .map((d) => '${d.widgetType}.${d.constructor}'),
          [
            'ListView.builder',
            'PageView.builder',
            'GridView.builder',
            'ListView.separated'
          ]);
    });

    test(
        'a ListView.builder without an inline closure is reported at medium confidence',
        () {
      final result = analyzeSource({
        'a.dart': '''
class A {
  Widget build(BuildContext context) => ListView.builder(itemBuilder: _item);
}
''',
      });

      final d = result.dynamicComponents.single;
      expect(d.confidence, Confidence.medium);
      expect(d.itemExpression, isNull);
    });

    test(
        'a callback that is not an inline closure or in-class method is not analyzed',
        () {
      final result = analyzeSource({
        'a.dart': '''
class A extends StatelessWidget {
  A({this.onTap});
  final VoidCallback? onTap;
  Widget build(BuildContext context) => InkWell(onTap: onTap);
}
''',
      });

      final i = result.interactions.single;
      expect(i.callbackKind, 'reference');
      expect(i.callbackAnalyzed, isFalse);
      expect(i.containsNavigation, isFalse);
    });

    test(
        'a trackAction with a non-literal event name is unresolved and never expanded',
        () {
      final result = analyzeSource({
        'a.dart': '''
class A {
  void f(String symbol) {
    Pathwise.trackAction('select_' + symbol);
    Pathwise.trackAction(symbol, properties: {...extra, 'a': 1});
  }
}
''',
      });

      expect(result.trackingCalls.map((t) => t.eventName), [null, null]);
      expect(result.trackingCalls.every((t) => t.confidence == Confidence.low),
          isTrue);
      expect(
          result.unresolved.where((u) => u.kind == 'event_name'), hasLength(2));
      expect(result.trackingCalls.last.propertiesAnalyzed, isFalse);
    });
  });

  group('parse errors', () {
    test(
        'are reported as warnings and the rest of the project is still analyzed',
        () {
      final result = analyzeSource({
        'broken.dart': 'class Broken { void f( { }\n',
        'good.dart': '''
${_widgetImport}class GoodScreen extends StatelessWidget {
  Widget build(BuildContext context) => Scaffold();
}
''',
      });

      expect(
          result.files
              .singleWhere((f) => f.path.endsWith('broken.dart'))
              .status,
          'parsed_with_errors');
      expect(
          result.files.singleWhere((f) => f.path.endsWith('good.dart')).status,
          'parsed');
      final warnings =
          result.warnings.where((w) => w.code == 'parse_error').toList();
      expect(warnings, isNotEmpty);
      expect(
          warnings.every((w) => w.file == 'lib/broken.dart' && w.line != null),
          isTrue);
      expect(result.screens.map((s) => s.className), contains('GoodScreen'));
      expect(result.filesWithProblems, 1);
    });

    test('a file that is not valid UTF-8 is a read_error warning', () {
      final project = makeProject({'lib/ok.dart': 'class Ok {}\n'});
      addTearDown(() => cleanup(project));
      File('${project.path}/lib/bad.dart').writeAsBytesSync([0xC3, 0x28, 0xFF]);

      final result = analyzeProject(project);

      expect(
          result.files.singleWhere((f) => f.path.endsWith('bad.dart')).status,
          'unreadable');
      expect(result.warnings.map((w) => w.code), contains('read_error'));
    });

    test('an empty source directory yields a no_source_files warning', () {
      final project = makeProject({'lib/readme.txt': 'x'});
      addTearDown(() => cleanup(project));

      final result = analyzeProject(project);

      expect(result.files, isEmpty);
      expect(result.warnings.single.code, 'no_source_files');
    });

    test('long error lists are truncated with a summary', () {
      final result = analyzeSource({'broken.dart': '(' * 40});

      final listed = result.warnings.where((w) => w.line != null).length;
      expect(listed, AnalysisEngine.maxDiagnosticsPerFile);
      expect(result.warnings.last.message, contains('more syntax errors'));
    });
  });

  group('source discovery', () {
    test('skips generated suffixes, build output and hidden directories', () {
      final project = makeProject({
        'lib/a.dart': '',
        'lib/a.g.dart': '',
        'lib/a.freezed.dart': '',
        'lib/b.gr.dart': '',
        'lib/b.mocks.dart': '',
        'lib/build/c.dart': '',
        'lib/.hidden/d.dart': '',
        'lib/nested/e.dart': '',
        'lib/l10n/app_localizations.dart': '',
      });
      addTearDown(() => cleanup(project));

      final found = SourceDiscovery(
        paths: PathwisePaths(project.path),
        sourceDir: 'lib',
        exclude: ['lib/l10n/**'],
      ).discover();

      expect(found.files.map((f) => f.relativePath),
          ['lib/a.dart', 'lib/nested/e.dart']);
      expect(found.excludedCount, 7);
    });

    test('rejects a source dir outside the project', () {
      final project = makeProject({'lib/a.dart': ''});
      addTearDown(() => cleanup(project));

      expect(
        () => SourceDiscovery(
                paths: PathwisePaths(project.path), sourceDir: '../..')
            .discover(),
        throwsA(isA<PathwiseException>()),
      );
    });

    test('rejects a missing source dir', () {
      final project = makeProject({'README.md': ''});
      addTearDown(() => cleanup(project));

      expect(
        () => SourceDiscovery(
                paths: PathwisePaths(project.path), sourceDir: 'lib')
            .discover(),
        throwsA(isA<PathwiseException>()),
      );
    });

    test('does not follow symbolic links out of the source directory', () {
      final project = makeProject({'lib/a.dart': ''});
      addTearDown(() => cleanup(project));
      final outside = Directory('${project.parent.path}/outside')..createSync();
      File('${outside.path}/secret.dart').writeAsStringSync('class Secret {}');
      Link('${project.path}/lib/link').createSync(outside.path);

      final found =
          SourceDiscovery(paths: PathwisePaths(project.path), sourceDir: 'lib')
              .discover();

      expect(found.files.map((f) => f.relativePath), ['lib/a.dart']);
    });
  });

  group('Glob', () {
    test('matches ** across directories, * within one, and ? for one character',
        () {
      expect(Glob('**/*.g.dart').matches('lib/a/b.g.dart'), isTrue);
      expect(Glob('**/*.g.dart').matches('b.g.dart'), isTrue);
      expect(Glob('**/*.g.dart').matches('lib/b.dart'), isFalse);
      expect(Glob('lib/*.dart').matches('lib/a.dart'), isTrue);
      expect(Glob('lib/*.dart').matches('lib/x/a.dart'), isFalse);
      expect(Glob('lib/a?.dart').matches('lib/ab.dart'), isTrue);
      expect(Glob('lib/l10n/**').matches('lib/l10n/x/y.dart'), isTrue);
    });

    test('escapes regular expression characters', () {
      expect(Glob('lib/a+b.dart').matches('lib/a+b.dart'), isTrue);
      expect(Glob('lib/a.dart').matches('lib/aXdart'), isFalse);
    });
  });
}

void trackingLinkTests() {
  group('tracking call linking', () {
    test(
        'a call in a method referenced by a callback links to that interaction',
        () {
      final result = analyzeSource({
        'a.dart': '''
class A extends StatelessWidget {
  void _log() {
    Pathwise.trackAction('saved', properties: {'id': item.id});
  }
  Widget build(BuildContext context) => TextButton(onPressed: _log, child: Text('Save'));
}
''',
      });

      final i = result.interactions.single;
      final t = result.trackingCalls.single;
      expect(i.trackingCallIds, [t.id]);
      expect(t.interactionId, i.id);
    });

    test('a call outside any callback has no interaction', () {
      final result = analyzeSource({
        'a.dart': '''
class A {
  void init() {
    Pathwise.trackAction('opened');
  }
}
''',
      });

      expect(result.trackingCalls.single.interactionId, isNull);
    });

    test('a call in a nested closure belongs to the innermost callback only',
        () {
      final result = analyzeSource({
        'a.dart': '''
class A extends StatelessWidget {
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: () {
        showDialog(builder: (_) => TextButton(
          onPressed: () => Pathwise.trackAction('inner'),
          child: Text('Inner'),
        ));
      },
      child: Text('Outer'),
    );
  }
}
''',
      });

      final outer = result.interactions.singleWhere((i) => i.label == 'Outer');
      final inner = result.interactions.singleWhere((i) => i.label == 'Inner');
      expect(inner.trackingCallIds, hasLength(1));
      expect(outer.trackingCallIds, isEmpty);
    });
  });
}
