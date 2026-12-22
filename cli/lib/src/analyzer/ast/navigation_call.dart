import 'package:analyzer/dart/ast/ast.dart';

import '../model/common.dart';
import '../model/findings.dart';
import 'ast_support.dart';

/// A method call recognized as a navigation operation, with its arguments
/// classified by role. Shared by the navigation and route passes so both
/// agree on what counts as a navigation call.
class NavigationCall {
  const NavigationCall({
    required this.node,
    required this.method,
    required this.action,
    required this.detectionMethod,
    required this.confidence,
    required this.routeExpression,
    required this.nameExpression,
    required this.lookupByName,
    required this.hasResult,
  });

  final MethodInvocation node;

  /// Display name, e.g. `Navigator.push` or `context.go`.
  final String method;
  final NavigationAction action;

  /// `navigator_static_call`, `navigator_of_call`, `context_extension_call`,
  /// `go_router_of_call`.
  final String detectionMethod;

  /// Confidence in the recognition alone. `Navigator.*` is a distinctive
  /// name; `context.go` could belong to an unrelated extension.
  final Confidence confidence;

  /// Argument holding a page route (`Navigator.push`).
  final Expression? routeExpression;

  /// Argument holding a route name or path (`pushNamed`, `context.go`).
  final Expression? nameExpression;

  /// True for go_router `*Named` methods, which look a route up by its
  /// `name`. `Navigator.pushNamed` and go_router path methods look up by path.
  final bool lookupByName;

  /// True for a pop that returns a value (`Navigator.pop(context, choice)`):
  /// the user picked something, so it is more than closing a screen.
  final bool hasResult;
}

// Navigator static / Navigator.of(context) methods. Value: (action, argument role).
const _navigatorMethods = <String, (NavigationAction, _Arg)>{
  'push': (NavigationAction.push, _Arg.route),
  'pushReplacement': (NavigationAction.pushReplacement, _Arg.route),
  'pushAndRemoveUntil': (NavigationAction.pushAndRemoveUntil, _Arg.route),
  'pushNamed': (NavigationAction.pushNamed, _Arg.name),
  'pushReplacementNamed': (NavigationAction.pushReplacement, _Arg.name),
  'pushNamedAndRemoveUntil': (NavigationAction.pushAndRemoveUntil, _Arg.name),
  'pop': (NavigationAction.pop, _Arg.none),
  'maybePop': (NavigationAction.pop, _Arg.none),
  'popUntil': (NavigationAction.pop, _Arg.none),
};

/// Pop methods whose first argument (after `context`) is a result value.
const _popWithResult = {'pop', 'maybePop'};

// go_router extension methods on BuildContext / GoRouter.
const _goRouterMethods = <String, (NavigationAction, _Arg)>{
  'go': (NavigationAction.go, _Arg.name),
  'goNamed': (NavigationAction.go, _Arg.name),
  'push': (NavigationAction.push, _Arg.name),
  'pushNamed': (NavigationAction.pushNamed, _Arg.name),
  'pushReplacement': (NavigationAction.pushReplacement, _Arg.name),
  'pushReplacementNamed': (NavigationAction.pushReplacement, _Arg.name),
  'replace': (NavigationAction.pushReplacement, _Arg.name),
  'replaceNamed': (NavigationAction.pushReplacement, _Arg.name),
  'pop': (NavigationAction.pop, _Arg.none),
};

enum _Arg { route, name, none }

final _contextName = RegExp(r'^_?(ctx|context)$|Context$');

bool _isNavigatorOf(Expression? e) =>
    e is MethodInvocation &&
    e.target is SimpleIdentifier &&
    (e.target as SimpleIdentifier).name == 'Navigator' &&
    (e.methodName.name == 'of' || e.methodName.name == 'maybeOf');

bool _isGoRouterOf(Expression? e) =>
    e is MethodInvocation &&
    e.target is SimpleIdentifier &&
    (e.target as SimpleIdentifier).name == 'GoRouter' &&
    (e.methodName.name == 'of' || e.methodName.name == 'maybeOf');

/// Recognizes [node] as a navigation call, or returns null.
NavigationCall? matchNavigationCall(MethodInvocation node) {
  final target = node.target;
  final name = node.methodName.name;
  final positional = positionalArgumentsOf(node.argumentList);

  Expression? at(int i) => i < positional.length ? positional[i] : null;

  // Navigator.push(context, route)
  if (target is SimpleIdentifier && target.name == 'Navigator') {
    final spec = _navigatorMethods[name];
    if (spec == null) return null;
    return _build(
        node, 'Navigator.$name', spec, 'navigator_static_call', Confidence.high,
        argAt: (i) => at(i + 1));
  }

  // Navigator.of(context).push(route)
  if (_isNavigatorOf(target)) {
    final spec = _navigatorMethods[name];
    if (spec == null) return null;
    return _build(
        node, 'Navigator.$name', spec, 'navigator_of_call', Confidence.high,
        argAt: at);
  }

  // GoRouter.of(context).go('/path')
  if (_isGoRouterOf(target)) {
    final spec = _goRouterMethods[name];
    if (spec == null) return null;
    return _build(
        node, 'GoRouter.$name', spec, 'go_router_of_call', Confidence.medium,
        argAt: at, goRouter: true);
  }

  // context.go('/path')
  if (target is SimpleIdentifier && _contextName.hasMatch(target.name)) {
    final spec = _goRouterMethods[name];
    if (spec == null) return null;
    return _build(node, 'context.$name', spec, 'context_extension_call',
        Confidence.medium,
        argAt: at, goRouter: true);
  }

  return null;
}

NavigationCall _build(
  MethodInvocation node,
  String method,
  (NavigationAction, _Arg) spec,
  String detection,
  Confidence confidence, {
  required Expression? Function(int) argAt,
  bool goRouter = false,
}) {
  final (action, role) = spec;
  return NavigationCall(
    node: node,
    method: method,
    action: action,
    detectionMethod: detection,
    confidence: confidence,
    routeExpression: role == _Arg.route ? argAt(0) : null,
    nameExpression: role == _Arg.name ? argAt(0) : null,
    lookupByName: goRouter && node.methodName.name.endsWith('Named'),
    hasResult:
        _popWithResult.contains(node.methodName.name) && argAt(0) != null,
  );
}
