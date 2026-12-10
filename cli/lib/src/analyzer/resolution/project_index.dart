import '../ast/destination.dart';
import '../passes/raw_facts.dart';

class ClassResolution {
  const ClassResolution.found(ClassFact this.declaration)
      : reason = null,
        candidates = const [];
  const ClassResolution.notFound(String this.reason,
      [this.candidates = const []])
      : declaration = null;

  final ClassFact? declaration;
  final String? reason;
  final List<String> candidates;

  bool get resolved => declaration != null;
}

/// A route key after constants were substituted.
class ResolvedKey {
  const ResolvedKey.parts(List<String> this.parts) : problem = null;
  const ResolvedKey.problem(String this.problem) : parts = null;

  /// Literal pieces; interpolations sit between them. A literal has one part.
  final List<String>? parts;
  final String? problem;

  bool get ok => parts != null;
  bool get isLiteral => parts != null && parts!.length == 1;
  String get literal => parts!.single;
}

/// Lookup tables built from every file's declarations.
class ProjectIndex {
  ProjectIndex(Iterable<FileFacts> files) {
    for (final f in files) {
      for (final c in f.classes) {
        if (c.stateWidget == null) {
          _classes.putIfAbsent(c.name, () => []).add(c);
        } else {
          _stateClassesByWidget.putIfAbsent(c.stateWidget!, () => []).add(c);
        }
        _allClasses.add(c);
      }
      f.constants.forEach((key, value) {
        _constants.putIfAbsent(key, () => {}).add(value);
      });
    }
  }

  final _classes = <String, List<ClassFact>>{};
  final _stateClassesByWidget = <String, List<ClassFact>>{};
  final _allClasses = <ClassFact>[];
  final _constants = <String, Set<String>>{};

  /// Non-State classes, in discovery order.
  Iterable<ClassFact> get classes => _classes.values.expand((l) => l);

  List<ClassFact> stateClassesOf(String widgetName) =>
      _stateClassesByWidget[widgetName] ?? const [];

  /// All classes with this name; private names are file-local in Dart.
  List<ClassFact> classesNamed(String name, {String? fromFile}) {
    final all = _classes[name] ?? const <ClassFact>[];
    if (name.startsWith('_') && fromFile != null) {
      return [
        for (final c in all)
          if (c.location.file == fromFile) c
      ];
    }
    return all;
  }

  /// Resolves a constructed class name to its single project declaration.
  /// [wrapped] lists other classes seen inside the expression; they are
  /// offered as candidates only when [name] itself is not a project class.
  ClassResolution resolveClass(String name, String fromFile,
      [List<String> wrapped = const []]) {
    final matches = classesNamed(name, fromFile: fromFile);
    if (matches.length == 1) return ClassResolution.found(matches.single);
    if (matches.length > 1) {
      return ClassResolution.notFound(
        'class $name is declared in more than one file; the target cannot be chosen by name',
        [for (final m in matches) '${m.location.file}#$name'],
      );
    }
    final candidates = [
      for (final w in wrapped)
        if (classesNamed(w, fromFile: fromFile).length == 1) w,
    ];
    return ClassResolution.notFound(
      candidates.isEmpty
          ? 'class $name is not declared in the analyzed sources'
          : 'class $name is not declared in the analyzed sources; it may wrap one of the candidates',
      candidates,
    );
  }

  /// Substitutes constants in [key]. Fails when a constant is unknown or has
  /// conflicting definitions.
  ResolvedKey resolveKey(RouteKey key) {
    if (!key.isConstRef) return ResolvedKey.parts(key.parts);
    for (final ref in key.constRefs) {
      final values = _constants[ref];
      if (values == null) continue;
      if (values.length == 1) return ResolvedKey.parts([values.single]);
      return ResolvedKey.problem('constant $ref has conflicting definitions');
    }
    return ResolvedKey.problem(
        'constant ${key.constRefs.last} is not a const string literal in the analyzed sources');
  }
}
