/// Minimal glob matcher for forward-slash relative paths.
///
/// Supports `**` (any number of path segments), `*` (within a segment) and
/// `?` (one character within a segment). Everything else matches literally.
class Glob {
  Glob(this.pattern) : _regex = _compile(pattern);

  final String pattern;
  final RegExp _regex;

  bool matches(String path) => _regex.hasMatch(path);

  static RegExp _compile(String pattern) {
    final buffer = StringBuffer('^');
    var i = 0;
    while (i < pattern.length) {
      final c = pattern[i];
      if (c == '*') {
        if (i + 1 < pattern.length && pattern[i + 1] == '*') {
          // `**/` matches zero or more whole segments; a trailing `**` matches the rest.
          if (i + 2 < pattern.length && pattern[i + 2] == '/') {
            buffer.write('(?:.*/)?');
            i += 3;
          } else {
            buffer.write('.*');
            i += 2;
          }
        } else {
          buffer.write('[^/]*');
          i++;
        }
      } else if (c == '?') {
        buffer.write('[^/]');
        i++;
      } else {
        buffer.write(RegExp.escape(c));
        i++;
      }
    }
    buffer.write(r'$');
    return RegExp(buffer.toString());
  }
}
