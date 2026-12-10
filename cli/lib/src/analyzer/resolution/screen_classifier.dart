import '../model/common.dart';
import '../model/findings.dart';
import '../passes/raw_facts.dart';
import 'project_index.dart';

/// Base classes that make a class a widget.
const _widgetBases = {
  'StatelessWidget',
  'StatefulWidget',
  'ConsumerWidget',
  'ConsumerStatefulWidget',
  'HookWidget',
  'HookConsumerWidget',
  'StatefulHookWidget',
  'StatefulHookConsumerWidget',
  'GetView',
  'GetWidget',
};

final _screenName = RegExp(r'.(Screen|Page)$');

/// A resolved destination pointing at [className], with a description of
/// where it was seen.
class DestinationEvidence {
  const DestinationEvidence(this.className, this.reasonCode, this.description);

  final String className;

  /// `navigation_destination` or `route_destination`.
  final String reasonCode;
  final String description;
}

/// Decides which widget classes are potential screens and why.
///
/// Signals. Strong: the class builds a `Scaffold`; the class is a resolved
/// navigation or route destination. Weak: its name ends in `Screen` or `Page`;
/// it extends a base class named that way.
///
/// Confidence. high: two strong signals, or one strong and one weak. medium:
/// one strong signal. low: weak signals only. Classes with no signal are not
/// reported, and a class is only considered when it is a widget (known base
/// chain) or has a strong signal / screen-like base that implies it is one.
class ScreenClassifier {
  ScreenClassifier(this.index, this.evidence);

  final ProjectIndex index;
  final List<DestinationEvidence> evidence;

  List<ScreenCandidate> classify() {
    final evidenceByClass = <String, List<DestinationEvidence>>{};
    for (final e in evidence) {
      evidenceByClass.putIfAbsent(e.className, () => []).add(e);
    }

    final result = <ScreenCandidate>[];
    for (final cls in index.classes) {
      final reasons = <ScreenReason>[];

      final chain = _baseChain(cls);
      final widgetKnown = chain.reachesWidgetBase;
      if (widgetKnown) {
        reasons.add(ScreenReason('widget_base', 'extends ${chain.widgetBase}'));
      }

      final states = index.stateClassesOf(cls.name);
      final scaffoldIn = cls.hasScaffold
          ? cls.name
          : states.where((s) => s.hasScaffold).map((s) => s.name).firstOrNull;
      final scaffold = scaffoldIn != null;
      if (scaffold) {
        reasons.add(ScreenReason(
            'contains_scaffold', 'builds a Scaffold in $scaffoldIn'));
      }

      final destinations = evidenceByClass[cls.name] ?? const [];
      final destinationCodes = <String>{};
      for (final d in destinations) {
        if (destinationCodes.add(d.reasonCode)) {
          final same =
              destinations.where((x) => x.reasonCode == d.reasonCode).length;
          reasons.add(ScreenReason(
              d.reasonCode,
              same == 1
                  ? d.description
                  : '${d.description} (+${same - 1} more)'));
        }
      }
      final destination = destinations.isNotEmpty;

      final screenBase = chain.screenLikeBase;
      if (screenBase != null) {
        reasons.add(ScreenReason('screen_base_class', 'extends $screenBase'));
      }
      final suffix = _screenName.hasMatch(cls.name);
      if (suffix) {
        reasons.add(
            const ScreenReason('name_suffix', 'name ends with Screen or Page'));
      }

      final strong = (scaffold ? 1 : 0) + (destination ? 1 : 0);
      final weak = (suffix ? 1 : 0) + (screenBase != null ? 1 : 0);

      // Not a widget as far as can be told, and nothing implies it is one.
      if (!widgetKnown && strong == 0 && screenBase == null) continue;
      if (strong == 0 && weak == 0) continue;
      if (!widgetKnown) {
        reasons.add(const ScreenReason('widget_base_unverified',
            'base class chain does not reach a known widget base'));
      }

      final confidence = strong >= 2 || (strong == 1 && weak >= 1)
          ? Confidence.high
          : strong == 1
              ? Confidence.medium
              : Confidence.low;

      result.add(ScreenCandidate(
        id: 'screen:${cls.location.file}#${cls.name}',
        className: cls.name,
        location: cls.location,
        confidence: confidence,
        reasons: reasons,
        baseClass: cls.baseName,
        stateClass: states.isEmpty ? null : states.first.name,
      ));
    }
    result.sort((a, b) => a.location.compareTo(b.location));
    return result;
  }

  _Chain _baseChain(ClassFact cls) {
    String? widgetBase;
    String? screenLike;
    final seen = <String>{cls.name};
    var current = cls.baseName;
    var file = cls.location.file;
    while (current != null) {
      if (_widgetBases.contains(current)) {
        widgetBase = current;
        break;
      }
      if (_screenName.hasMatch(current)) screenLike ??= current;
      if (!seen.add(current)) break; // Inheritance cycle in broken code.
      final next = index.classesNamed(current, fromFile: file);
      if (next.length != 1) break; // External or ambiguous base.
      current = next.single.baseName;
      file = next.single.location.file;
    }
    return _Chain(widgetBase, screenLike);
  }
}

class _Chain {
  const _Chain(this.widgetBase, this.screenLikeBase);
  final String? widgetBase;
  final String? screenLikeBase;
  bool get reachesWidgetBase => widgetBase != null;
}
