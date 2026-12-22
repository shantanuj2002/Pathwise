import 'raw_facts.dart';

/// Connects facts of one file by source position: which navigation
/// operations sit inside which callbacks, and which interactions and tracking
/// calls sit inside which dynamic components. No cross-file knowledge needed.
void linkFacts(FileFacts facts) {
  _linkNavigationToInteractions(facts);
  _linkTrackingToInteractions(facts);
  _linkToDynamicComponents(facts);
}

void _linkNavigationToInteractions(FileFacts facts) {
  for (final nav in facts.navigation) {
    // Inline closures: only the innermost one owns the operation. A dialog
    // button's closure inside a parent's closure should not credit the parent.
    RawInteraction? innermost;
    for (final i in facts.interactions) {
      final range = i.callbackRange;
      if (i.callbackKind == 'reference' ||
          range == null ||
          !range.contains(nav.range)) {
        continue;
      }
      if (innermost == null || range.length < innermost.callbackRange!.length) {
        innermost = i;
      }
    }
    if (innermost != null) _connect(nav, innermost);

    // Method references: every interaction pointing at the method shares it,
    // unless it belongs to a control nested inside that method (a
    // SnackBarAction or a sheet's button runs later, on its own tap).
    for (final i in facts.interactions) {
      final range = i.callbackRange;
      if (i.callbackKind == 'reference' &&
          range != null &&
          range.contains(nav.range) &&
          !_ownedByNested(innermost, range)) {
        _connect(nav, i);
      }
    }
  }
}

/// Same rule as navigation: the innermost inline closure owns the call, and
/// every interaction that references the containing method shares it.
void _linkTrackingToInteractions(FileFacts facts) {
  for (final t in facts.trackingCalls) {
    bool inside(OffsetRange range) =>
        t.offset >= range.start && t.offset < range.end;

    RawInteraction? innermost;
    for (final i in facts.interactions) {
      final range = i.callbackRange;
      if (i.callbackKind == 'reference' || range == null || !inside(range)) {
        continue;
      }
      if (innermost == null || range.length < innermost.callbackRange!.length) {
        innermost = i;
      }
    }
    if (innermost != null) {
      innermost.trackingCallIds.add(t.id);
      t.interactionId = innermost.id;
    }

    for (final i in facts.interactions) {
      final range = i.callbackRange;
      if (i.callbackKind == 'reference' &&
          range != null &&
          inside(range) &&
          !_ownedByNested(innermost, range)) {
        i.trackingCallIds.add(t.id);
        t.interactionId ??= i.id;
      }
    }
  }
}

/// True when [innermost], the inline callback that directly contains a call,
/// sits inside [methodRange]: the call runs when that nested control is
/// used, not when the method runs.
bool _ownedByNested(RawInteraction? innermost, OffsetRange methodRange) {
  final nested = innermost?.callbackRange;
  return nested != null && methodRange.contains(nested);
}

void _connect(RawNavigation nav, RawInteraction interaction) {
  if (!nav.interactionIds.contains(interaction.id)) {
    nav.interactionIds.add(interaction.id);
  }
  if (!interaction.navigationIds.contains(nav.id)) {
    interaction.navigationIds.add(nav.id);
  }
}

void _linkToDynamicComponents(FileFacts facts) {
  RawDynamicComponent? innermost(bool Function(OffsetRange range) inside) {
    RawDynamicComponent? best;
    for (final d in facts.dynamicComponents) {
      final range = d.itemBuilderRange;
      if (range == null || !inside(range)) continue;
      if (best == null || range.length < best.itemBuilderRange!.length) {
        best = d;
      }
    }
    return best;
  }

  for (final i in facts.interactions) {
    final d = innermost((range) => range.contains(i.range));
    if (d != null) {
      i.dynamicComponentId = d.id;
      d.interactionIds.add(i.id);
    }
  }
  for (final t in facts.trackingCalls) {
    final d =
        innermost((range) => t.offset >= range.start && t.offset < range.end);
    if (d != null) {
      t.dynamicComponentId = d.id;
      d.trackingCallIds.add(t.id);
    }
  }
}
