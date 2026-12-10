import 'dart:convert';
import 'dart:io';

import 'package:journey_cli/journey_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

/// Analyzer behavior against the sample Flutter project in
/// `test/fixtures/sample_flutter_app`. Line numbers are looked up in the
/// fixture source so the tests do not break when the fixture is edited.
void main() {
  late Directory work;
  late AnalysisResult result;

  const home = 'lib/screens/home_screen.dart';
  const chain = 'lib/screens/option_chain_screen.dart';
  const order = 'lib/screens/order_screen.dart';
  const orders = 'lib/screens/orders_screen.dart';

  setUpAll(() {
    work = copyDirectory(
        Directory(fixturePath),
        Directory(p.join(
            Directory.systemTemp.createTempSync('journey_fx_').path, 'app')));
    result = analyzeProject(work);
  });

  tearDownAll(() => cleanup(work));

  NavigationFinding nav(String file, String snippet,
      {int occurrence = 1, int index = 0}) {
    final line = lineOf(readFixture(file), snippet, occurrence: occurrence);
    final matches = result.navigation
        .where((n) => n.location.file == file && n.location.line == line)
        .toList();
    expect(matches, isNotEmpty,
        reason: 'no navigation finding at $file:$line ($snippet)');
    return matches[index];
  }

  UnresolvedFinding unresolvedFor(NavigationFinding n) =>
      result.unresolved.singleWhere((u) => u.id == n.unresolvedId);

  group('discovery', () {
    test('analyzes all hand-written files and excludes generated code', () {
      expect(result.files, hasLength(15));
      expect(result.excludedFileCount, 1);
      expect(result.files.map((f) => f.path),
          isNot(contains(contains('.g.dart'))));
      expect(result.files.every((f) => f.status == 'parsed'), isTrue);
      expect(result.warnings, isEmpty);
    });

    test('is deterministic', () {
      final again = analyzeProject(work);
      expect(jsonEncode(again.toJson()), jsonEncode(result.toJson()));
    });
  });

  group('screens', () {
    ScreenCandidate screen(String name) =>
        result.screens.singleWhere((s) => s.className == name);

    test('finds exactly the expected screen candidates', () {
      expect(result.screens.map((s) => s.className).toSet(), {
        'HomeScreen',
        'LoginScreen',
        'OptionChainScreen',
        'OrderScreen',
        'OrdersScreen',
        'OrderDetailScreen',
        'ProfileScreen',
        'PromoPage',
        'ReceiptScreen',
        'SettingsScreen',
      });
    });

    test('does not treat every widget, model or generated class as a screen',
        () {
      final names = result.screens.map((s) => s.className);
      expect(names, isNot(contains('MyApp')));
      expect(names, isNot(contains('OptionTile')));
      expect(names, isNot(contains('LegacyScreen')));
      expect(names, isNot(contains('GeneratedScreen')));
      expect(names, isNot(contains('Option')));
      expect(names, isNot(contains('_OptionChainScreenState')));
    });

    test('detects a StatelessWidget screen with reasons', () {
      final s = screen('HomeScreen');
      expect(s.confidence, Confidence.high);
      expect(s.baseClass, 'StatelessWidget');
      final codes = s.reasons.map((r) => r.code);
      expect(
          codes,
          containsAll(
              ['widget_base', 'contains_scaffold', 'route_destination']));
    });

    test('detects a StatefulWidget screen through its State class', () {
      final s = screen('OptionChainScreen');
      expect(s.baseClass, 'StatefulWidget');
      expect(s.stateClass, '_OptionChainScreenState');
      final scaffold =
          s.reasons.singleWhere((r) => r.code == 'contains_scaffold');
      expect(scaffold.detail, contains('_OptionChainScreenState'));
      expect(s.confidence, Confidence.high);
    });

    test('a name-only match is low confidence', () {
      final s = screen('PromoPage');
      expect(s.confidence, Confidence.low);
      expect(s.reasons.map((r) => r.code), ['widget_base', 'name_suffix']);
    });

    test('records the destination evidence for navigation targets', () {
      final reasons = screen('OrderScreen').reasons;
      final destination =
          reasons.firstWhere((r) => r.code == 'navigation_destination');
      expect(destination.detail, contains('Navigator.push'));
    });

    test('reports accurate source locations', () {
      final s = screen('OrderDetailScreen');
      expect(s.location.file, orders);
      expect(s.location.line,
          lineOf(readFixture(orders), 'class OrderDetailScreen'));
      expect(s.location.column,
          columnOf(readFixture(orders), 'OrderDetailScreen'));
    });
  });

  group('navigation: Navigator', () {
    test('Navigator.push with MaterialPageRoute resolves the destination', () {
      final n = nav(home, 'Navigator.push(');
      expect(n.navigationMethod, 'Navigator.push');
      expect(n.action, NavigationAction.push);
      expect(n.sourceScreen, 'HomeScreen');
      expect(n.destinationScreen, 'OptionChainScreen');
      expect(n.destinationStatus, DestinationStatus.resolved);
      expect(n.resolutionMethod, 'page_route_builder');
      expect(n.detectionMethod, 'navigator_static_call');
      expect(n.confidence, Confidence.high);
      expect(n.location.column, columnOf(readFixture(home), 'Navigator.push('));
      expect(n.unresolvedId, isNull);
    });

    test('Navigator.of(context).pushReplacement is detected', () {
      final n = nav(home, 'Navigator.of(context).pushReplacement(');
      expect(n.navigationMethod, 'Navigator.pushReplacement');
      expect(n.action, NavigationAction.pushReplacement);
      expect(n.detectionMethod, 'navigator_of_call');
      expect(n.destinationScreen, 'LoginScreen');
    });

    test(
        'Navigator.pushNamed resolves through the routes map at medium confidence',
        () {
      final n = nav(home, "Navigator.pushNamed(context, '/settings')");
      expect(n.destinationRoute, '/settings');
      expect(n.destinationScreen, 'SettingsScreen');
      expect(n.resolutionMethod, 'route_table_path');
      expect(n.confidence, Confidence.medium);
    });

    test('Navigator.pushNamed resolves a route constant', () {
      final n = nav(home, 'Navigator.pushNamed(context, Routes.profile)');
      expect(n.destinationRoute, '/profile');
      expect(n.destinationScreen, 'ProfileScreen');
    });

    test('pushAndRemoveUntil resolves its route', () {
      final n = nav(order, 'Navigator.pushAndRemoveUntil(');
      expect(n.action, NavigationAction.pushAndRemoveUntil);
      expect(n.destinationScreen, 'HomeScreen');
    });

    test('Navigator.pop has no destination and is not reported as unresolved',
        () {
      final n = nav(chain, 'Navigator.pop(context)');
      expect(n.action, NavigationAction.pop);
      expect(n.destinationStatus, DestinationStatus.notApplicable);
      expect(n.destinationScreen, isNull);
      expect(n.unresolvedId, isNull);
      // Inside _OptionChainScreenState, attributed to the widget.
      expect(n.sourceClass, 'OptionChainScreen');
      expect(n.sourceScreen, 'OptionChainScreen');
    });

    test('a navigation inside an if is recorded with its condition', () {
      final n = nav(chain, 'Navigator.push(');
      expect(n.destinationScreen, 'OrderScreen');
      expect(n.condition, 'option.isTradable');
    });

    test('a ternary in the route builder yields one finding per branch', () {
      final line = lineOf(readFixture(home), 'Navigator.push(', occurrence: 2);
      final branches = result.navigation
          .where((n) => n.location.file == home && n.location.line == line)
          .toList();
      expect(branches.map((b) => b.destinationScreen),
          ['OrderScreen', 'LoginScreen']);
      expect(branches.map((b) => b.condition), ['loggedIn', '!(loggedIn)']);
      expect(branches.map((b) => b.id).toSet(), hasLength(2));
    });
  });

  group('navigation: unresolved', () {
    test('an unknown route name is unresolved and says why', () {
      final n = nav(home, "'/unknown'");
      expect(n.destinationStatus, DestinationStatus.unresolved);
      expect(n.destinationScreen, isNull);
      expect(n.confidence, Confidence.low);
      final u = unresolvedFor(n);
      expect(u.kind, 'navigation_target');
      expect(u.reason, contains('"/unknown"'));
      expect(u.reason, contains('onGenerateRoute'));
      expect(u.relatedIds, [n.id]);
    });

    test('a builder that returns a non-constructor expression is unresolved',
        () {
      final n = nav(order, 'next!');
      expect(n.destinationStatus, DestinationStatus.unresolved);
      expect(n.destinationScreen, isNull);
      expect(n.destinationExpression, 'next!');
      expect(unresolvedFor(n).reason, contains('not a constructor call'));
    });

    test('a wrapper widget from another package is not guessed through', () {
      final n = nav(order, 'Navigator.push(', occurrence: 2);
      expect(n.destinationStatus, DestinationStatus.unresolved);
      expect(n.destinationScreen, isNull);
      final u = unresolvedFor(n);
      expect(u.reason, contains('BlocProvider'));
      expect(u.candidates, containsAll(['ReceiptScreen', 'OrderBloc']));
    });

    test('onGenerateRoute is recorded as an unresolved dynamic route', () {
      final u = result.unresolved.singleWhere((u) => u.kind == 'dynamic_route');
      expect(u.location.file, 'lib/main.dart');
      expect(u.location.line,
          lineOf(readFixture('lib/main.dart'), 'onGenerateRoute:'));
    });

    test('every unresolved navigation links back to its finding', () {
      final unresolvedNav = result.navigation
          .where((n) => n.destinationStatus == DestinationStatus.unresolved);
      expect(unresolvedNav, hasLength(4));
      for (final n in unresolvedNav) {
        expect(unresolvedFor(n).relatedIds, contains(n.id));
      }
    });
  });

  group('navigation: GoRouter', () {
    test('context.go resolves a parameterized path', () {
      final n = nav(orders, "context.go('/orders/42')");
      expect(n.navigationMethod, 'context.go');
      expect(n.action, NavigationAction.go);
      expect(n.detectionMethod, 'context_extension_call');
      expect(n.destinationScreen, 'OrderDetailScreen');
      expect(n.confidence, Confidence.medium);
    });

    test('context.push resolves an interpolated path against the route pattern',
        () {
      final n = nav(orders, r"context.push('/orders/${orderId}')");
      expect(n.destinationScreen, 'OrderDetailScreen');
      expect(n.destinationRoute, contains('orderId'));
    });

    test('context.pushNamed resolves by route name', () {
      final n = nav(orders, "context.pushNamed('orders')");
      expect(n.destinationScreen, 'OrdersScreen');
      expect(n.resolutionMethod, 'route_table_name');
    });

    test(
        'context.go to an undefined path is unresolved without the Navigator hint',
        () {
      final n = nav(orders, "context.go('/missing')");
      expect(n.destinationStatus, DestinationStatus.unresolved);
      expect(unresolvedFor(n).reason, isNot(contains('onGenerateRoute')));
    });

    test('context.pop is a pop', () {
      final n = nav(orders, 'context.pop()');
      expect(n.action, NavigationAction.pop);
      expect(n.sourceScreen, 'OrderDetailScreen');
    });
  });

  group('routes', () {
    test('finds every static route registration', () {
      expect(
          result.routes
              .map((r) => (r.kind, r.path, r.destinationScreen))
              .toSet(),
          {
            (RouteKind.home, '/', 'HomeScreen'),
            (RouteKind.namedRoutesMap, '/settings', 'SettingsScreen'),
            (RouteKind.namedRoutesMap, '/profile', 'ProfileScreen'),
            (RouteKind.pageRoute, null, 'LoginScreen'),
            (RouteKind.goRoute, '/orders', 'OrdersScreen'),
            (RouteKind.goRoute, '/orders/:id', 'OrderDetailScreen'),
          });
    });

    test('nested GoRoute paths are joined with the parent path', () {
      final child = result.routes
          .singleWhere((r) => r.destinationScreen == 'OrderDetailScreen');
      expect(child.path, '/orders/:id');
      final parent = result.routes
          .singleWhere((r) => r.destinationScreen == 'OrdersScreen');
      expect(parent.name, 'orders');
    });

    test('a route builder with a source location', () {
      final r = result.routes.singleWhere((r) => r.path == '/settings');
      expect(r.location.file, 'lib/main.dart');
      expect(r.location.line,
          lineOf(readFixture('lib/main.dart'), "'/settings':"));
    });
  });

  group('interactions', () {
    InteractionFinding interaction(String file, String snippet,
        {int occurrence = 1}) {
      final line = lineOf(readFixture(file), snippet, occurrence: occurrence);
      return result.interactions.singleWhere(
          (i) => i.location.file == file && i.location.line == line);
    }

    test('detects InkWell onTap with navigation and label', () {
      final i = interaction(home, 'InkWell(');
      expect(i.widgetType, 'InkWell');
      expect(i.callback, 'onTap');
      expect(i.callbackKind, 'inline_closure');
      expect(i.screen, 'HomeScreen');
      expect(i.label, 'Option chain');
      expect(i.containsNavigation, isTrue);
      expect(i.confidence, Confidence.high);
      expect(i.callbackLocation.line, greaterThan(i.location.line));
      final navigation =
          result.navigation.singleWhere((n) => n.id == i.navigationIds.single);
      expect(navigation.destinationScreen, 'OptionChainScreen');
      expect(navigation.interactionIds, [i.id]);
    });

    test(
        'detects GestureDetector, IconButton, TextButton, OutlinedButton and ElevatedButton',
        () {
      expect(
          interaction(chain, 'GestureDetector(').widgetType, 'GestureDetector');
      expect(interaction(home, 'IconButton(').callback, 'onPressed');
      expect(interaction(home, 'TextButton(').widgetType, 'TextButton');
      expect(
          interaction(chain, 'OutlinedButton(').widgetType, 'OutlinedButton');
      expect(interaction(home, 'ElevatedButton(').widgetType, 'ElevatedButton');
    });

    test('a method reference callback is followed into the class', () {
      final i = interaction(chain, 'OutlinedButton(');
      expect(i.callbackKind, 'reference');
      expect(i.callbackReference, '_goBack');
      expect(i.callbackAnalyzed, isTrue);
      expect(i.containsNavigation, isTrue);
    });

    test('a disabled button (onPressed: null) is not an interaction', () {
      final line = lineOf(readFixture(home), 'onPressed: null');
      expect(
          result.interactions
              .where((i) => i.location.line == line && i.location.file == home),
          isEmpty);
    });

    test(
        'other widgets with onTap / onPressed are reported at medium confidence',
        () {
      final fab = result.interactions
          .singleWhere((i) => i.widgetType == 'FloatingActionButton');
      expect(fab.confidence, Confidence.medium);
      expect(fab.screen, 'ProfileScreen');
    });

    test('a callback without navigation says so', () {
      final save = result.interactions.singleWhere((i) => i.label == 'Save');
      expect(save.callbackAnalyzed, isTrue);
      expect(save.containsNavigation, isFalse);
      expect(save.navigationIds, isEmpty);
    });

    test('a navigation inside a builder callback belongs to that callback', () {
      final tile =
          result.interactions.singleWhere((i) => i.widgetType == 'ListTile');
      expect(tile.containsNavigation, isTrue);
      expect(tile.dynamicComponentId, isNotNull);
    });
  });

  group('dynamic components', () {
    test('ListView.builder exposes builder details without runtime values', () {
      final d = result.dynamicComponents
          .singleWhere((d) => d.widgetType == 'ListView');
      expect(d.constructor, 'builder');
      expect(d.itemSource, 'builder');
      expect(d.screen, 'OptionChainScreen');
      expect(d.itemCountExpression, 'options.length');
      expect(d.collectionExpression, 'options');
      expect(d.itemParameter, 'index');
      expect(d.itemExpression, 'options[index]');
      expect(d.itemWidget, 'GestureDetector');
      expect(d.location.line, lineOf(readFixture(chain), 'ListView.builder('));
      expect(d.itemBuilderLocation!.line,
          lineOf(readFixture(chain), 'itemBuilder:'));
      expect(d.confidence, Confidence.high);
    });

    test('interactions and tracking calls inside the builder are linked', () {
      final d = result.dynamicComponents
          .singleWhere((d) => d.widgetType == 'ListView');
      final gesture = result.interactions
          .singleWhere((i) => i.widgetType == 'GestureDetector');
      expect(d.interactionIds, [gesture.id]);
      expect(gesture.dynamicComponentId, d.id);
      expect(d.trackingCallIds, hasLength(1));
    });

    test('GridView.count is reported only when its children are generated', () {
      final grids = result.dynamicComponents
          .where((d) => d.widgetType == 'GridView')
          .toList();
      expect(grids, hasLength(1),
          reason: 'the static children list must not be reported');
      final grid = grids.single;
      expect(grid.itemSource, 'generated_children');
      expect(grid.collectionExpression, 'items');
      expect(grid.itemWidget, 'ListTile');
      expect(grid.confidence, Confidence.medium);
      expect(grid.interactionIds, hasLength(1));
    });
  });

  group('tracking calls', () {
    test('finds the explicit trackAction call as an event template', () {
      expect(result.trackingCalls, hasLength(1));
      final t = result.trackingCalls.single;
      expect(t.eventName, 'select_option_strike');
      expect(t.screen, 'OptionChainScreen');
      expect(t.propertiesAnalyzed, isTrue);
      expect(t.propertyTypes, {
        'underlying': 'unknown',
        'strike_price': 'unknown',
        'option_type': 'unknown',
        'lot_size': 'number',
        'is_weekly': 'boolean',
      });
    });

    test('no event names are generated from runtime values', () {
      final names = {for (final t in result.trackingCalls) t.eventName};
      expect(names, {'select_option_strike'});
      expect(jsonEncode(result.toJson()), isNot(contains('NIFTY')));
    });
  });

  group('tracking call links and expressions', () {
    test('records the source text of each property value', () {
      final t = result.trackingCalls.single;
      expect(t.propertyExpressions, {
        'underlying': 'option.symbol',
        'strike_price': 'option.strikePrice',
        'option_type': 'option.optionType',
        'lot_size': '50',
        'is_weekly': 'true',
      });
    });

    test('links a tracking call to the interaction whose callback contains it',
        () {
      final t = result.trackingCalls.single;
      final gesture = result.interactions
          .singleWhere((i) => i.widgetType == 'GestureDetector');
      expect(t.interactionId, gesture.id);
      expect(gesture.trackingCallIds, [t.id]);
    });

    test('interactions without tracking calls have none', () {
      expect(
          result.interactions
              .where((i) => i.widgetType != 'GestureDetector')
              .every((i) => i.trackingCallIds.isEmpty),
          isTrue);
    });
  });

  group('report shape', () {
    test('every finding with a location has file, line and column', () {
      final json = result.toJson();
      for (final key in [
        'screens',
        'routes',
        'navigation',
        'interactions',
        'dynamic_components',
        'tracking_calls',
        'unresolved'
      ]) {
        for (final item in json[key] as List) {
          final loc = (item as Map)['location'] as Map;
          expect(loc['file'], isA<String>(), reason: key);
          expect(loc['line'], greaterThan(0), reason: key);
          expect(loc['column'], greaterThan(0), reason: key);
          expect((loc['file'] as String).startsWith('/'), isFalse,
              reason: 'paths are relative');
        }
      }
    });

    test('summary counts match the lists', () {
      final s = result.summaryJson();
      expect(s['screens'], result.screens.length);
      expect(s['navigation_operations'], result.navigation.length);
      expect(s['navigation_unresolved'], 4);
      expect(s['dynamic_components'], 2);
    });
  });
}
