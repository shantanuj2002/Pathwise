import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/source/line_info.dart';

import '../discovery/source_discovery.dart';

class ParseDiagnostic {
  const ParseDiagnostic(this.message, this.line, this.column);
  final String message;
  final int line;
  final int column;
}

/// A successfully read and parsed file. The unit may be partial when
/// [diagnostics] is non-empty (the parser recovers from syntax errors).
class ParsedFile {
  const ParsedFile({
    required this.file,
    required this.content,
    required this.unit,
    required this.lineInfo,
    required this.diagnostics,
  });

  final SourceFile file;
  final String content;
  final CompilationUnit unit;
  final LineInfo lineInfo;
  final List<ParseDiagnostic> diagnostics;

  String get path => file.relativePath;
  bool get hasErrors => diagnostics.isNotEmpty;
}

/// Reading or parsing failed. [message] is reported as a warning.
class ParseFailure {
  const ParseFailure(this.file, this.status, this.message);
  final SourceFile file;

  /// `unreadable` or `failed`.
  final String status;
  final String message;
}

/// Syntax-only parsing. Needs no pub get and no type resolution.
class DartFileParser {
  /// Returns a [ParsedFile] or a [ParseFailure]. Never throws for bad input.
  Object parse(SourceFile file) {
    final String content;
    try {
      content = File(file.absolutePath).readAsStringSync();
    } on FileSystemException catch (e) {
      return ParseFailure(file, 'unreadable', 'Cannot read file: ${e.message}');
    } on FormatException catch (e) {
      return ParseFailure(
          file, 'unreadable', 'File is not valid UTF-8: ${e.message}');
    }

    try {
      final result = parseString(
        content: content,
        path: file.absolutePath,
        throwIfDiagnostics: false,
      );
      return ParsedFile(
        file: file,
        content: content,
        unit: result.unit,
        lineInfo: result.lineInfo,
        diagnostics: [
          for (final e in result.errors)
            ParseDiagnostic(
              e.message,
              result.lineInfo.getLocation(e.offset).lineNumber,
              result.lineInfo.getLocation(e.offset).columnNumber,
            ),
        ],
      );
    } catch (e) {
      return ParseFailure(file, 'failed', 'Parser failed: $e');
    }
  }
}
