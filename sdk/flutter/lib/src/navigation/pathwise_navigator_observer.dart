import 'dart:async';

import 'package:flutter/widgets.dart';

import '../events/pathwise_event.dart';
import '../storage/manifest.dart';
import 'screen_resolver.dart';

/// [previous] is the screen that was visible before, if any.
typedef ScreenViewCallback = void Function(
    ResolvedScreen screen, NavigationAction action, ResolvedScreen? previous);

/// Reports a `screen_view` whenever the visible screen changes.
///
/// Keeps its own stack of screen routes. Opening or closing a dialog or
/// bottom sheet does not change the screen, so it is not reported. Attach
/// one instance per Navigator.
///
/// Pops and removals are reported once the navigation settles: `popUntil`
/// closes several screens in one go, and only the screen the user lands on
/// is a screen view. The report is sent in a microtask, or earlier through
/// [flushPending] when another event is recorded first.
class PathwiseNavigatorObserver extends NavigatorObserver {
  PathwiseNavigatorObserver({
    required this.onScreenView,
    required Manifest? Function() manifest,
    this.resolver = const ScreenResolver(inferFromBuilder: true),
  }) : _manifest = manifest;

  final ScreenViewCallback onScreenView;
  final Manifest? Function() _manifest;
  final ScreenResolver resolver;

  final List<_Entry> _stack = [];

  /// A pop or removal not reported yet: its action, and the screen that was
  /// visible before the first route of the burst closed.
  ({NavigationAction action, ResolvedScreen? previous})? _pending;

  /// The screen currently on top, if any.
  ResolvedScreen? get currentScreen =>
      _stack.isEmpty ? null : _stack.last.screen;

  _Entry? _entryOf(Route<dynamic> route) {
    for (final e in _stack) {
      if (identical(e.route, route)) return e;
    }
    return null;
  }

  void _report(NavigationAction action, ResolvedScreen? previous) {
    final top = currentScreen;
    if (top == null) return;
    onScreenView(top, action, previous);
  }

  /// Reports a pending pop or removal now. Called before any other event is
  /// recorded, so events stay in the order they happened.
  void flushPending() {
    final pending = _pending;
    if (pending == null) return;
    _pending = null;
    _report(pending.action, pending.previous);
  }

  void _defer(NavigationAction action, ResolvedScreen previous) {
    if (_pending != null) return; // Same burst: keep the first "previous".
    _pending = (action: action, previous: previous);
    scheduleMicrotask(flushPending);
  }

  /// The screen the user saw before this change: the one before a pending
  /// burst, else [fallback]. Clears the pending report, which this change
  /// replaces.
  ResolvedScreen? _takePrevious(ResolvedScreen? fallback) {
    final pending = _pending;
    _pending = null;
    return pending == null ? fallback : pending.previous;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final manifest = _manifest();
    if (!resolver.isScreen(route, manifest)) return;
    final previous = _takePrevious(currentScreen);
    _stack.add(_Entry(route, resolver.resolve(route, manifest)));
    _report(NavigationAction.push, previous);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _removeAndReport(route, NavigationAction.pop);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _removeAndReport(route, NavigationAction.remove);
  }

  void _removeAndReport(Route<dynamic> route, NavigationAction action) {
    final entry = _entryOf(route);
    if (entry == null) return;
    final wasTop = identical(entry, _stack.last);
    _stack.remove(entry);
    if (wasTop) _defer(action, entry.screen);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final old = oldRoute == null ? null : _entryOf(oldRoute);
    final manifest = _manifest();
    final isScreen = newRoute != null && resolver.isScreen(newRoute, manifest);
    if (old == null) {
      if (isScreen) didPush(newRoute, null);
      return;
    }
    final wasTop = identical(old, _stack.last);
    final index = _stack.indexOf(old);
    if (isScreen) {
      _stack[index] = _Entry(newRoute, resolver.resolve(newRoute, manifest));
    } else {
      _stack.removeAt(index);
    }
    if (wasTop) {
      _report(NavigationAction.replace, _takePrevious(old.screen));
    }
  }
}

class _Entry {
  _Entry(this.route, this.screen);

  final Route<dynamic> route;
  final ResolvedScreen screen;
}
