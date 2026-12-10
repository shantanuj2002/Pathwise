/// Manifest screen id for a Dart class name (see docs/manifest-spec.md).
///
/// A trailing `Screen` or `Page` is dropped and the rest is snake_cased:
/// `OptionChainScreen` becomes `option_chain`. The manifest generator reuses
/// this rule so event configuration and the manifest agree on screen ids.
/// Two classes can map to the same id; the manifest phase disambiguates.
String deriveScreenId(String className) {
  var name = className.replaceFirst(RegExp(r'^_+'), '');
  final stripped = name.replaceFirst(RegExp(r'(Screen|Page)$'), '');
  if (stripped.isNotEmpty) name = stripped;
  return toSnakeCase(name);
}

/// `OptionChain` becomes `option_chain`; `HTTPPage` becomes `http_page`.
/// Characters other than letters and digits become `_`. Always returns a
/// value starting with a letter (`x` is prepended otherwise).
String toSnakeCase(String input) {
  var s = input
      .replaceAllMapped(
          RegExp(r'([A-Z]+)([A-Z][a-z])'), (m) => '${m[1]}_${m[2]}')
      .replaceAllMapped(RegExp(r'([a-z0-9])([A-Z])'), (m) => '${m[1]}_${m[2]}')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  if (s.isEmpty || !RegExp(r'^[a-z]').hasMatch(s)) s = 'x$s';
  return s;
}
