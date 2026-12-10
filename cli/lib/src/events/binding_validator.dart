/// Validation for runtime binding expressions.
///
/// A binding records which value the developer passes for a property, such as
/// `option.symbol`. It is integration metadata, not code: Journey Intelligence
/// never evaluates it. The only use is to print it into a suggested
/// `JourneySDK.trackAction(...)` call for the developer to paste. To keep that
/// safe and unambiguous, a binding must be a plain reference path:
///
/// - identifiers separated by `.` or `?.`
/// - an optional `!` after an identifier
///
/// Calls, indexing, operators, literals, whitespace and string quotes are
/// rejected. If a value needs computing, the developer adds a variable or
/// getter in their code and binds to that.
final _bindingPattern = RegExp(r'^[A-Za-z_]\w*!?(?:\??\.[A-Za-z_]\w*!?)*$');

const maxBindingLength = 120;

/// Words that cannot start a reference path. `this` is allowed.
const _reservedWords = {
  'assert',
  'await',
  'break',
  'case',
  'catch',
  'class',
  'const',
  'continue',
  'default',
  'do',
  'else',
  'enum',
  'extends',
  'false',
  'final',
  'finally',
  'for',
  'if',
  'in',
  'is',
  'new',
  'null',
  'rethrow',
  'return',
  'super',
  'switch',
  'throw',
  'true',
  'try',
  'var',
  'void',
  'while',
  'with',
  'yield',
};

/// Returns why [binding] is not acceptable, or null when it is valid.
String? validateBinding(String binding) {
  if (binding.isEmpty) return 'binding is empty';
  if (binding.length > maxBindingLength) {
    return 'binding is longer than $maxBindingLength characters';
  }
  if (!_bindingPattern.hasMatch(binding)) {
    return 'binding "$binding" must be a plain reference such as option.symbol '
        '(identifiers joined by "." or "?."); calls, operators, indexes and literals are not allowed';
  }
  final first = binding.split(RegExp(r'[.?!]')).first;
  if (_reservedWords.contains(first)) {
    return 'binding "$binding" starts with the reserved word "$first"';
  }
  return null;
}
