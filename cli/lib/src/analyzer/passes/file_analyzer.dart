import '../ast/ast_support.dart';
import '../parsing/dart_file_parser.dart';
import 'declaration_pass.dart';
import 'dynamic_component_pass.dart';
import 'fact_linker.dart';
import 'interaction_pass.dart';
import 'navigation_pass.dart';
import 'raw_facts.dart';
import 'route_pass.dart';
import 'tracking_call_pass.dart';

/// Runs every per-file pass over one parsed file. Each pass is a separate
/// traversal with a single responsibility; they share only [FileFacts].
FileFacts analyzeFile(ParsedFile file) {
  final ctx = FileContext(file);
  final facts = FileFacts(file.path);

  // Declarations first: the interaction pass looks up method ranges.
  file.unit.accept(DeclarationPass(ctx, facts));
  file.unit.accept(NavigationPass(ctx, facts));
  file.unit.accept(RoutePass(ctx, facts));
  file.unit.accept(InteractionPass(ctx, facts));
  file.unit.accept(DynamicComponentPass(ctx, facts));
  file.unit.accept(TrackingCallPass(ctx, facts));

  linkFacts(facts);
  return facts;
}
