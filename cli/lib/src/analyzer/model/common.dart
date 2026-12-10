/// How certain the analyzer is about a finding.
///
/// - [high]: resolved directly from the source without guessing.
/// - [medium]: resolved by name matching or lookup across files.
/// - [low]: inferred from partial information, or not resolved.
enum Confidence {
  high,
  medium,
  low;

  String toJson() => name;

  /// Parses a stored value, or returns null when it is not a confidence level.
  static Confidence? tryParse(Object? value) {
    for (final c in values) {
      if (c.name == value) return c;
    }
    return null;
  }
}

/// Whether the destination of a navigation operation was determined.
enum DestinationStatus {
  resolved('resolved'),
  unresolved('unresolved'),

  /// Operations without a static destination, such as `Navigator.pop`.
  notApplicable('not_applicable');

  const DestinationStatus(this.json);
  final String json;
  String toJson() => json;
}

/// A position in a source file. [file] is relative to the project root and
/// uses forward slashes. [line] and [column] are 1-based.
class SourceLocation implements Comparable<SourceLocation> {
  const SourceLocation(this.file, this.line, this.column);

  final String file;
  final int line;
  final int column;

  @override
  int compareTo(SourceLocation other) {
    final byFile = file.compareTo(other.file);
    if (byFile != 0) return byFile;
    final byLine = line.compareTo(other.line);
    return byLine != 0 ? byLine : column.compareTo(other.column);
  }

  @override
  String toString() => '$file:$line:$column';

  Map<String, dynamic> toJson() =>
      {'file': file, 'line': line, 'column': column};

  /// Parses `{file, line, column}`, or returns null when malformed.
  static SourceLocation? tryParse(Object? value) {
    if (value is! Map) return null;
    final file = value['file'];
    final line = value['line'];
    final column = value['column'];
    if (file is! String || line is! int || column is! int) return null;
    return SourceLocation(file, line, column);
  }
}
