import 'dart:convert';
import 'dart:io';

/// Thrown for expected, user-facing failures. The runner prints [message]
/// without a stack trace and exits with code 1.
class PathwiseException implements Exception {
  PathwiseException(this.message);
  final String message;

  @override
  String toString() => message;
}

const _encoder = JsonEncoder.withIndent('  ');

/// Writes [data] as pretty JSON atomically: temp file in the same directory,
/// then rename. A crash never leaves a half-written target file.
void writeJsonAtomic(File file, Object? data) {
  file.parent.createSync(recursive: true);
  final tmp = File('${file.path}.tmp');
  tmp.writeAsStringSync('${_encoder.convert(data)}\n', flush: true);
  tmp.renameSync(file.path);
}

/// Reads a JSON object from [file]. Throws [PathwiseException] with the file
/// path when the file is missing, malformed, or not an object.
Map<String, dynamic> readJsonObject(File file) {
  if (!file.existsSync()) {
    throw PathwiseException('File not found: ${file.path}');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(file.readAsStringSync());
  } on FormatException catch (e) {
    throw PathwiseException('Invalid JSON in ${file.path}: ${e.message}');
  }
  if (decoded is! Map<String, dynamic>) {
    throw PathwiseException('Expected a JSON object in ${file.path}');
  }
  return decoded;
}

/// Writes [text] atomically (temp file in the same directory, then rename).
void writeTextAtomic(File file, String text) {
  file.parent.createSync(recursive: true);
  final tmp = File('${file.path}.tmp');
  tmp.writeAsStringSync(text, flush: true);
  tmp.renameSync(file.path);
}
