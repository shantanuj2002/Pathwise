import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'ast_support.dart';

/// A route name or path as written in source: a literal, a string template,
/// or a reference to a constant that is resolved later across files.
class RouteKey {
  const RouteKey(
      {required this.parts, required this.constRefs, required this.raw});

  /// Literal pieces of the string. Interpolations sit between consecutive
  /// parts, so a plain literal has exactly one part. Empty for const references.
  final List<String> parts;

  /// Candidate constant names, tried in order (e.g. `Owner.home`, `home`).
  final List<String> constRefs;
  final String raw;

  bool get isConstRef => constRefs.isNotEmpty;
  bool get isTemplate => parts.length > 1;
  bool get isLiteral => parts.length == 1 && constRefs.isEmpty;

  /// Parses [e] as a route key, or returns null when it is neither a string
  /// nor a constant reference.
  static RouteKey? fromExpression(Expression e, FileContext ctx,
      {String? ownerClass}) {
    final expr = unwrap(e);
    final raw = ctx.text(expr, max: 100);

    final parts = _stringParts(expr);
    if (parts != null) {
      return RouteKey(parts: parts, constRefs: const [], raw: raw);
    }

    if (expr is PrefixedIdentifier) {
      return RouteKey(
          parts: const [],
          constRefs: ['${expr.prefix.name}.${expr.identifier.name}'],
          raw: raw);
    }
    if (expr is SimpleIdentifier) {
      return RouteKey(
        parts: const [],
        constRefs: [
          if (ownerClass != null) '$ownerClass.${expr.name}',
          expr.name
        ],
        raw: raw,
      );
    }
    if (expr is PropertyAccess && expr.target is SimpleIdentifier) {
      return RouteKey(parts: const [], constRefs: [
        '${(expr.target as SimpleIdentifier).name}.${expr.propertyName.name}'
      ], raw: raw);
    }
    return null;
  }

  static List<String>? _stringParts(Expression e) {
    if (e is SimpleStringLiteral) return [e.value];
    if (e is AdjacentStrings) {
      final all = <String>[];
      var current = StringBuffer();
      for (final s in e.strings) {
        if (s is SimpleStringLiteral) {
          current.write(s.value);
        } else if (s is StringInterpolation) {
          final sub = _stringParts(s);
          if (sub == null) return null;
          current.write(sub.first);
          all.add(current.toString());
          current = StringBuffer();
          for (var i = 1; i < sub.length; i++) {
            if (i < sub.length - 1) {
              all.add(sub[i]);
            } else {
              current.write(sub[i]);
            }
          }
        } else {
          return null;
        }
      }
      all.add(current.toString());
      return all;
    }
    if (e is StringInterpolation) {
      final parts = <String>[];
      var current = StringBuffer();
      for (final element in e.elements) {
        if (element is InterpolationString) {
          current.write(element.value);
        } else {
          parts.add(current.toString());
          current = StringBuffer();
        }
      }
      parts.add(current.toString());
      return parts;
    }
    return null;
  }
}

/// Where a navigation operation or route points, as written in source and
/// before any cross-file resolution.
sealed class DestinationRef {
  const DestinationRef();
}

/// A widget class constructed in a route builder.
class ClassDestination extends DestinationRef {
  const ClassDestination({
    required this.className,
    required this.expression,
    required this.innerClassNames,
    this.wrapper,
  });

  final String className;
  final String expression;

  /// A provider or layout widget that was looked through to find
  /// [className] (`BlocProvider`), or null. Pages such as `MaterialPage`
  /// are not counted: they always hold the screen.
  final String? wrapper;

  /// Other capitalized constructor calls inside the expression, in source
  /// order. Used only as candidates when [className] is a wrapper that is
  /// not defined in the project.
  final List<String> innerClassNames;
}

/// A route addressed by name or path.
class RouteDestination extends DestinationRef {
  const RouteDestination({required this.key, required this.byName});

  final RouteKey key;
  final bool byName;
}

/// The destination is not statically readable.
class UnknownDestination extends DestinationRef {
  const UnknownDestination({
    required this.reason,
    required this.expression,
    this.candidates = const [],
  });

  final String reason;
  final String? expression;
  final List<String> candidates;
}

/// An operation with no static destination (`pop`).
class NoDestination extends DestinationRef {
  const NoDestination();
}

/// A destination together with the condition it is reached under.
class ConditionalDestination {
  const ConditionalDestination(this.destination, this.condition);
  final DestinationRef destination;
  final String? condition;
}

/// Widgets that pass their `child` through. The destination of
/// `BlocProvider(create: ..., child: OrderScreen())` is `OrderScreen`.
/// Includes pages (go_router), dependency providers (bloc, provider,
/// riverpod) and layout or scope wrappers that never are a screen.
const _pageWrappers = {
  'MaterialPage',
  'CupertinoPage',
  'NoTransitionPage',
  'CustomTransitionPage',
  'BlocProvider',
  'MultiBlocProvider',
  'RepositoryProvider',
  'MultiRepositoryProvider',
  'BlocListener',
  'MultiBlocListener',
  'ChangeNotifierProvider',
  'ListenableProvider',
  'Provider',
  'MultiProvider',
  'ProviderScope',
  'UncontrolledProviderScope',
  'SafeArea',
  'PopScope',
  'WillPopScope',
  'Theme',
  'Directionality',
  'MediaQuery',
  'Material',
};
const _pageTypes = {
  'MaterialPage',
  'CupertinoPage',
  'NoTransitionPage',
  'CustomTransitionPage',
};
const _pageRouteTypes = {
  'MaterialPageRoute',
  'CupertinoPageRoute',
  'PageRouteBuilder'
};

/// Extracts destinations from route-building expressions.
class DestinationExtractor {
  DestinationExtractor(this.ctx);

  final FileContext ctx;

  /// True when [e] constructs a page route (`MaterialPageRoute` etc.).
  static bool isPageRoute(Expression e) {
    final call = constructorCallOf(unwrap(e));
    return call != null && _pageRouteTypes.contains(call.typeName);
  }

  /// Destination(s) of a route expression passed to `Navigator.push`.
  List<ConditionalDestination> fromRouteExpression(Expression routeExpr) {
    final e = unwrap(routeExpr);
    final call = constructorCallOf(e);
    if (call == null || !_pageRouteTypes.contains(call.typeName)) {
      return [
        ConditionalDestination(
          UnknownDestination(
            reason: e is SimpleIdentifier || e is PrefixedIdentifier
                ? 'route is a variable; its construction is not analyzed'
                : 'route is not a MaterialPageRoute, CupertinoPageRoute or PageRouteBuilder literal',
            expression: ctx.text(e),
          ),
          null,
        ),
      ];
    }
    final builder =
        call.namedArgument('builder') ?? call.namedArgument('pageBuilder');
    if (builder == null) {
      return [
        ConditionalDestination(
          UnknownDestination(
              reason: '${call.typeName} has no builder argument',
              expression: ctx.text(e)),
          null,
        ),
      ];
    }
    return fromBuilder(builder);
  }

  /// Destination(s) returned by a builder closure.
  List<ConditionalDestination> fromBuilder(Expression builder) {
    final b = unwrap(builder);
    if (b is! FunctionExpression) {
      return [
        ConditionalDestination(
          UnknownDestination(
              reason: 'builder is not an inline closure',
              expression: ctx.text(b)),
          null,
        ),
      ];
    }
    final returned = returnedExpressions(b);
    if (returned.isEmpty) {
      return [
        ConditionalDestination(
          UnknownDestination(
              reason: 'builder returns nothing statically',
              expression: ctx.text(b)),
          null,
        ),
      ];
    }
    final result = <ConditionalDestination>[];
    for (final r in returned) {
      final base = enclosingCondition(r, ctx);
      for (final branch in _branches(r, base)) {
        result.add(ConditionalDestination(
            _fromWidgetExpression(branch.$1), branch.$2));
      }
    }
    return result;
  }

  /// Destination(s) of a widget expression such as `home: HomeScreen()`.
  List<ConditionalDestination> fromWidget(Expression widget) => [
        for (final branch in _branches(widget, enclosingCondition(widget, ctx)))
          ConditionalDestination(_fromWidgetExpression(branch.$1), branch.$2),
      ];

  /// Expands ternaries into one entry per branch.
  List<(Expression, String?)> _branches(Expression e, String? condition) {
    final expr = unwrap(e);
    if (expr is ConditionalExpression) {
      final cond = ctx.text(expr.condition, max: 100);
      return [
        ..._branches(expr.thenExpression, _and(condition, cond)),
        ..._branches(expr.elseExpression, _and(condition, '!($cond)')),
      ];
    }
    return [(expr, condition)];
  }

  static String? _and(String? a, String b) => a == null ? b : '$a && $b';

  DestinationRef _fromWidgetExpression(Expression e, [String? wrapper]) {
    final call = constructorCallOf(e);
    if (call == null) {
      return UnknownDestination(
        reason: e is SimpleIdentifier || e is PrefixedIdentifier
            ? 'destination is a variable, not a constructor call'
            : 'destination is not a constructor call',
        expression: ctx.text(e),
      );
    }
    if (_pageWrappers.contains(call.typeName)) {
      final child = call.namedArgument('child');
      if (child != null) {
        return _fromWidgetExpression(
            unwrap(child),
            wrapper ??
                (_pageTypes.contains(call.typeName) ? null : call.typeName));
      }
    }
    return ClassDestination(
      className: call.typeName,
      expression: ctx.text(e),
      innerClassNames: _innerClassNames(e),
      wrapper: wrapper,
    );
  }

  List<String> _innerClassNames(Expression e) {
    final collector = _InnerClassCollector(e);
    e.accept(collector);
    return collector.names;
  }
}

class _InnerClassCollector extends RecursiveAstVisitor<void> {
  _InnerClassCollector(this.root);

  final AstNode root;
  final names = <String>[];

  void _add(AstNode node) {
    if (identical(node, root)) return;
    final call = constructorCallOf(node);
    if (call != null && !names.contains(call.typeName)) {
      names.add(call.typeName);
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _add(node);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _add(node);
    super.visitInstanceCreationExpression(node);
  }
}
