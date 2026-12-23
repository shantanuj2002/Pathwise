// The analysis report, in the same JSON shape the Dart analyzer writes
// (`cli/lib/src/analyzer/model`). The Pathwise engine reads it without
// knowing which language it came from.

export type Confidence = 'high' | 'medium' | 'low';
export type DestinationStatus = 'resolved' | 'unresolved' | 'not_applicable';

export type SourceLocation = { file: string; line: number; column: number };

export type ScreenCandidate = {
  id: string;
  class_name: string;
  location: SourceLocation;
  confidence: Confidence;
  base_class: string | null;
  state_class: string | null;
  reasons: { code: string; detail: string }[];
};

export type RouteFinding = {
  id: string;
  /** `next_app_page`, `next_pages_page` or `react_router_route`. */
  kind: string;
  path: string | null;
  name: string | null;
  destination_screen: string | null;
  destination_expression: string | null;
  destination_status: DestinationStatus;
  detection_method: string;
  location: SourceLocation;
  confidence: Confidence;
  unresolved_id: string | null;
};

export type NavigationFinding = {
  id: string;
  source_class: string | null;
  source_screen: string | null;
  navigation_method: string;
  /** `push`, `push_replacement` or `pop`. */
  action: string;
  destination_screen: string | null;
  destination_route: string | null;
  destination_expression: string | null;
  destination_status: DestinationStatus;
  resolution_method: string | null;
  condition: string | null;
  interaction_ids: string[];
  detection_method: string;
  location: SourceLocation;
  confidence: Confidence;
  unresolved_id: string | null;
};

export type InteractionFinding = {
  id: string;
  owner_class: string | null;
  screen: string | null;
  widget_type: string;
  constructor: string | null;
  callback: string;
  callback_kind: 'inline_closure' | 'reference' | 'expression';
  callback_reference: string | null;
  callback_analyzed: boolean;
  contains_navigation: boolean;
  navigation_ids: string[];
  tracking_call_ids: string[];
  label: string | null;
  dynamic_component_id: string | null;
  location: SourceLocation;
  callback_location: SourceLocation;
  confidence: Confidence;
  navigates_forward: boolean;
  returns_result: boolean;
  only_navigates: boolean;
  forwards_callback: boolean;
  icon: string | null;
  label_hint: string | null;
  /**
   * The handler does something besides navigating (calls a function that is
   * not a router call, a state setter or event plumbing). `Place order`
   * that saves and then redirects is work; `() => router.push('/x')` is not.
   */
  performs_work: boolean;
};

export type ItemField = {
  expression: string;
  path: string;
  displayed: boolean;
  bindable: boolean;
  declared_type: string | null;
  via: string | null;
};

export type DynamicComponentFinding = {
  id: string;
  owner_class: string | null;
  screen: string | null;
  widget_type: string;
  constructor: string | null;
  item_source: string;
  location: SourceLocation;
  item_builder_location: SourceLocation | null;
  item_count_expression: string | null;
  collection_expression: string | null;
  item_parameter: string | null;
  item_expression: string | null;
  item_widget: string | null;
  item_type: string | null;
  item_variable: string | null;
  item_fields: ItemField[];
  interaction_ids: string[];
  tracking_call_ids: string[];
  confidence: Confidence;
};

export type TrackingCallFinding = {
  id: string;
  owner_class: string | null;
  screen: string | null;
  event_name: string | null;
  property_types: Record<string, string>;
  property_expressions: Record<string, string>;
  properties_analyzed: boolean;
  interaction_id: string | null;
  dynamic_component_id: string | null;
  location: SourceLocation;
  confidence: Confidence;
  unresolved_id: string | null;
};

export type UnresolvedFinding = {
  id: string;
  kind: string;
  reason: string;
  related_ids: string[];
  candidates: string[];
  location: SourceLocation;
};

export type AnalysisWarning = {
  code: string;
  message: string;
  file: string | null;
  line: number | null;
  column: number | null;
};

export type AnalyzedFile = { path: string; status: string; diagnostic_count: number };

export type AnalysisResult = {
  /** `nextjs`, `react-router` or `react`. Extra field; the engine may ignore it. */
  framework: string;
  summary: Record<string, number>;
  files: AnalyzedFile[];
  screens: ScreenCandidate[];
  routes: RouteFinding[];
  navigation: NavigationFinding[];
  interactions: InteractionFinding[];
  dynamic_components: DynamicComponentFinding[];
  tracking_calls: TrackingCallFinding[];
  unresolved: UnresolvedFinding[];
  warnings: AnalysisWarning[];
};

export function compareLocations(a: SourceLocation, b: SourceLocation): number {
  if (a.file !== b.file) return a.file < b.file ? -1 : 1;
  if (a.line !== b.line) return a.line - b.line;
  return a.column - b.column;
}
