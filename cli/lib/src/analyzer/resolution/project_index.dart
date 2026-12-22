import '../ast/destination.dart';
import '../model/findings.dart';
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

  /// Class of the items in the collection named by [collectionExpression]
  /// (`options`, `widget.options`), read from the declared type of a field of
  /// [ownerClass] or its `State` class: `List<Option>` gives `Option`.
  /// Returns null when the collection is not a field, or its type is not a
  /// plain `List` / `Iterable` / `Set` of a named type.
  String? itemTypeOfCollection(
      String? ownerClass, String? collectionExpression, String fromFile) {
    if (ownerClass == null || collectionExpression == null) return null;
    final name = RegExp(r'^(?:[A-Za-z_]\w*\.)*([A-Za-z_]\w*)$')
        .firstMatch(collectionExpression.trim())
        ?.group(1);
    if (name == null) return null;

    final candidates = [
      ...classesNamed(ownerClass, fromFile: fromFile),
      ...stateClassesOf(ownerClass),
    ];
    for (final cls in candidates) {
      final declared = cls.fields[name];
      if (declared == null) continue;
      final match = RegExp(
              r'^(?:List|Iterable|Set|Queue)<([A-Za-z_]\w*)(?:<.*>)?\??>\??$')
          .firstMatch(declared.replaceAll(' ', ''));
      if (match != null) return match.group(1);
    }
    return null;
  }

  /// Declared type text of `className.path` (`double`, `String?`), following
  /// nested classes one segment at a time. Null when any class on the way is
  /// not a single project class or the field is not declared with a type.
  String? declaredFieldType(
      String className, List<String> path, String fromFile) {
    var current = className;
    for (var i = 0; i < path.length; i++) {
      final matches = classesNamed(current, fromFile: fromFile);
      if (matches.length != 1) return null;
      final type = matches.single.fields[path[i]];
      if (type == null) return null;
      if (i == path.length - 1) return type;
      final next = RegExp(r'^([A-Za-z_]\w*)').firstMatch(type)?.group(1);
      if (next == null) return null;
      current = next;
    }
    return null;
  }

  /// Sub-fields read from field [field] of widget class [className], taken
  /// from the class itself and from its `State` class (through `widget.`).
  List<ItemField> readsOfField(
      String className, String field, String fromFile) {
    final matches = classesNamed(className, fromFile: fromFile);
    if (matches.length != 1) return const [];
    final result = <String, ItemField>{};
    for (final cls in [matches.single, ...stateClassesOf(className)]) {
      for (final read in cls.fieldReads[field] ?? const <ItemField>[]) {
        final existing = result[read.path];
        result[read.path] = existing == null
            ? read
            : existing.copyWith(
                displayed: existing.displayed || read.displayed);
      }
    }
    return result.values.toList();
  }

  /// The only instance field of [className], used to place a positional
  /// constructor argument. Null when there are several or none.
  String? soleField(String className, String fromFile) {
    final matches = classesNamed(className, fromFile: fromFile);
    if (matches.length != 1) return null;
    final names = matches.single.fields.keys.toList();
    return names.length == 1 ? names.single : null;
  }
}
