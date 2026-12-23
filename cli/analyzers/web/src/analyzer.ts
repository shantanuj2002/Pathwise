import path from 'node:path';
import ts from 'typescript';
import {
  compareLocations,
  type AnalysisResult,
  type AnalysisWarning,
  type AnalyzedFile,
  type Confidence,
  type DynamicComponentFinding,
  type InteractionFinding,
  type ItemField,
  type NavigationFinding,
  type RouteFinding,
  type ScreenCandidate,
  type SourceLocation,
  type TrackingCallFinding,
  type UnresolvedFinding,
} from './model.js';
import { loadProject, toPosix, type WebProject } from './project.js';

// ---------------------------------------------------------------- helpers

type Range = { start: number; end: number; file: string };

const contains = (outer: Range, inner: Range) =>
  outer.file === inner.file && inner.start >= outer.start && inner.end <= outer.end;

function rangeOf(node: ts.Node): Range {
  return { start: node.getStart(), end: node.getEnd(), file: node.getSourceFile().fileName };
}

const isCapitalized = (name: string) => /^[A-Z]/.test(name);

function toSnake(input: string): string {
  return input
    .replace(/([A-Z]+)([A-Z][a-z])/g, '$1_$2')
    .replace(/([a-z0-9])([A-Z])/g, '$1_$2')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '_')
    .replace(/^_+|_+$/g, '');
}

function pascal(words: string[]): string {
  return words
    .flatMap((w) => w.split(/[^A-Za-z0-9]+/))
    .filter(Boolean)
    .map((w) => w[0].toUpperCase() + w.slice(1))
    .join('');
}

/** Unwraps parentheses, `as`, `!` and `satisfies`. */
function unwrap(e: ts.Expression): ts.Expression {
  let x = e;
  for (;;) {
    if (ts.isParenthesizedExpression(x) || ts.isAsExpression(x) || ts.isNonNullExpression(x) || ts.isSatisfiesExpression(x)) {
      x = x.expression;
    } else {
      return x;
    }
  }
}

function stringValue(e: ts.Expression | undefined): string | null {
  if (!e) return null;
  const x = unwrap(e);
  if (ts.isStringLiteral(x) || ts.isNoSubstitutionTemplateLiteral(x)) return x.text;
  return null;
}

function isFunctionLike(n: ts.Node): n is ts.ArrowFunction | ts.FunctionExpression | ts.FunctionDeclaration | ts.MethodDeclaration {
  return ts.isArrowFunction(n) || ts.isFunctionExpression(n) || ts.isFunctionDeclaration(n) || ts.isMethodDeclaration(n);
}

/** Module specifier a local identifier was imported from, if any. */
function importSourceOf(sf: ts.SourceFile, local: string): string | null {
  for (const st of sf.statements) {
    if (!ts.isImportDeclaration(st) || !st.importClause) continue;
    const from = (st.moduleSpecifier as ts.StringLiteral).text;
    const clause = st.importClause;
    if (clause.name?.text === local) return from;
    const bindings = clause.namedBindings;
    if (bindings && ts.isNamedImports(bindings)) {
      for (const el of bindings.elements) if (el.name.text === local) return from;
    }
    if (bindings && ts.isNamespaceImport(bindings) && bindings.name.text === local) return from;
  }
  return null;
}

const routerModules = /^(react-router|react-router-dom|@remix-run\/react)$/;
const iconModules = /(lucide|heroicons|react-icons|@radix-ui\/react-icons|phosphor|tabler|@mui\/icons-material|feather)/;

// ------------------------------------------------------------ the analyzer

class Analyzer {
  private readonly checker: ts.TypeChecker;
  private readonly sources: ts.SourceFile[];

  constructor(private readonly p: WebProject) {
    this.checker = p.checker;
    this.sources = p.files.map((f) => p.program.getSourceFile(f)).filter((s): s is ts.SourceFile => !!s);
  }

  files: AnalyzedFile[] = [];
  warnings: AnalysisWarning[] = [];
  screens: ScreenCandidate[] = [];
  routes: RouteFinding[] = [];
  navigation: NavigationFinding[] = [];
  interactions: InteractionFinding[] = [];
  dynamics: DynamicComponentFinding[] = [];
  tracking: TrackingCallFinding[] = [];
  unresolved: UnresolvedFinding[] = [];

  /** Component declaration node to its name (page components get route names). */
  private readonly componentNames = new Map<ts.Node, string>();
  private readonly screenNames = new Set<string>();
  /** Component name to the components that render it. */
  private readonly renderedBy = new Map<string, Set<string>>();
  private readonly screenOfComponent = new Map<string, string | null>();

  // Facts kept for linking, with their ranges.
  private readonly navRanges: { finding: NavigationFinding; range: Range; node: ts.Node }[] = [];
  private readonly interactionFacts: {
    finding: InteractionFinding;
    elementRange: Range;
    callbackRange: Range | null;
    kind: 'inline_closure' | 'reference' | 'expression';
    body: ts.Node | null;
  }[] = [];
  private readonly trackingFacts: { finding: TrackingCallFinding; range: Range }[] = [];
  private readonly dynamicFacts: { finding: DynamicComponentFinding; callbackRange: Range }[] = [];

  rel(sf: ts.SourceFile): string {
    return toPosix(path.relative(this.p.root, sf.fileName));
  }

  loc(node: ts.Node): SourceLocation {
    const sf = node.getSourceFile();
    const { line, character } = sf.getLineAndCharacterOfPosition(node.getStart(sf));
    return { file: this.rel(sf), line: line + 1, column: character + 1 };
  }

  text(node: ts.Node, max = 120): string {
    const t = node.getText().replace(/\s+/g, ' ').trim();
    return t.length > max ? `${t.slice(0, max - 1)}…` : t;
  }

  run(): AnalysisResult {
    for (const sf of this.sources) {
      const diagnostics = this.p.program.getSyntacticDiagnostics(sf);
      this.files.push({ path: this.rel(sf), status: diagnostics.length ? 'parsed_with_errors' : 'parsed', diagnostic_count: diagnostics.length });
      for (const d of diagnostics.slice(0, 10)) {
        const pos = d.start === undefined ? null : sf.getLineAndCharacterOfPosition(d.start);
        this.warnings.push({
          code: 'parse_error',
          message: `${ts.flattenDiagnosticMessageText(d.messageText, ' ')} (findings from this file may be incomplete)`,
          file: this.rel(sf),
          line: pos ? pos.line + 1 : null,
          column: pos ? pos.character + 1 : null,
        });
      }
    }
    if (this.sources.length === 0) {
      this.warnings.push({ code: 'no_source_files', message: 'No source files found.', file: null, line: null, column: null });
    }

    this.collectRoutes();
    this.collectRenderGraph();
    for (const sf of this.sources) this.visitFile(sf);
    this.resolveNavigation();
    this.link();
    return this.result();
  }

  // ------------------------------------------------------------ components

  /** Name of the component a function-like node declares, or null. */
  componentNameOf(fn: ts.Node): string | null {
    const known = this.componentNames.get(fn);
    if (known) return known;
    if (ts.isFunctionDeclaration(fn) && fn.name && isCapitalized(fn.name.text)) return fn.name.text;
    if (ts.isClassDeclaration(fn) && fn.name && isCapitalized(fn.name.text)) return fn.name.text;
    if (ts.isArrowFunction(fn) || ts.isFunctionExpression(fn)) {
      let parent = fn.parent;
      // memo(...), forwardRef(...)
      if (ts.isCallExpression(parent)) parent = parent.parent;
      if (ts.isVariableDeclaration(parent) && ts.isIdentifier(parent.name) && isCapitalized(parent.name.text)) {
        return parent.name.text;
      }
    }
    return null;
  }

  /** The component a node sits in. */
  ownerOf(node: ts.Node): string | null {
    for (let n: ts.Node | undefined = node; n; n = n.parent) {
      if (isFunctionLike(n) || ts.isClassDeclaration(n)) {
        const name = this.componentNameOf(n);
        if (name) return name;
      }
    }
    return null;
  }

  screenOf(owner: string | null): string | null {
    if (!owner) return null;
    if (this.screenNames.has(owner)) return owner;
    return this.screenOfComponent.get(owner) ?? null;
  }

  /** Declaration of the component a JSX tag or identifier refers to. */
  componentDeclaration(tag: ts.Node): ts.Node | null {
    let symbol = this.checker.getSymbolAtLocation(tag);
    if (symbol && symbol.flags & ts.SymbolFlags.Alias) symbol = this.checker.getAliasedSymbol(symbol);
    const decl = symbol?.declarations?.[0];
    if (!decl) return null;
    if (ts.isFunctionDeclaration(decl) || ts.isClassDeclaration(decl)) return decl;
    if (ts.isVariableDeclaration(decl) && decl.initializer) {
      let init = unwrap(decl.initializer);
      if (ts.isCallExpression(init) && init.arguments[0]) init = unwrap(init.arguments[0]);
      if (ts.isArrowFunction(init) || ts.isFunctionExpression(init)) return init;
    }
    return null;
  }

  // ---------------------------------------------------------------- routes

  private addScreen(decl: ts.Node, name: string, code: string, detail: string): void {
    this.componentNames.set(decl, name);
    if (this.screenNames.has(name)) return;
    this.screenNames.add(name);
    const sf = decl.getSourceFile();
    this.screens.push({
      id: `screen:${this.rel(sf)}#${name}`,
      class_name: name,
      location: this.loc(decl),
      confidence: 'high',
      base_class: null,
      state_class: null,
      reasons: [{ code, detail }],
    });
  }

  /** Default export of a file: the declaration node, and its own name. */
  private defaultExport(sf: ts.SourceFile): { decl: ts.Node; name: string | null } | null {
    for (const st of sf.statements) {
      const isDefault = ts.canHaveModifiers(st) && ts.getModifiers(st)?.some((m) => m.kind === ts.SyntaxKind.DefaultKeyword);
      if (ts.isFunctionDeclaration(st) && isDefault) return { decl: st, name: st.name?.text ?? null };
      if (ts.isClassDeclaration(st) && isDefault) return { decl: st, name: st.name?.text ?? null };
      if (ts.isExportAssignment(st) && !st.isExportEquals) {
        const e = unwrap(st.expression);
        if (ts.isIdentifier(e)) {
          const decl = this.componentDeclaration(e);
          if (decl) return { decl, name: e.text };
        }
        if (ts.isArrowFunction(e) || ts.isFunctionExpression(e)) return { decl: e, name: null };
        if (ts.isCallExpression(e) && e.arguments[0]) {
          const inner = unwrap(e.arguments[0]);
          if (ts.isIdentifier(inner)) {
            const decl = this.componentDeclaration(inner);
            if (decl) return { decl, name: inner.text };
          }
          if (ts.isArrowFunction(inner) || ts.isFunctionExpression(inner)) return { decl: inner, name: null };
        }
      }
    }
    return null;
  }

  private routeName(routePath: string): string {
    const parts = routePath.split('/').filter(Boolean);
    if (parts.length === 0) return 'HomePage';
    const words = parts.filter((s) => !/^[[:]/.test(s) && s !== '*');
    const detail = parts.length > 0 && /^[[:]/.test(parts[parts.length - 1]) ? ['Detail'] : [];
    return `${pascal(words.length ? words : ['Item'])}${detail.join('')}Page`;
  }

  private collectRoutes(): void {
    const pageCandidates: { sf: ts.SourceFile; routePath: string; kind: string; decl: ts.Node; own: string | null }[] = [];
    if (this.p.framework === 'nextjs') {
      for (const sf of this.sources) {
        const rel = this.rel(sf);
        let m = rel.match(/^(?:src\/)?app\/(?:(.*)\/)?page\.(tsx|jsx|ts|js)$/);
        let kind = 'next_app_page';
        let routePath: string | null = null;
        if (m) {
          const segments = (m[1] ?? '').split('/').filter((s) => s && !/^\(.*\)$/.test(s) && !s.startsWith('@'));
          routePath = `/${segments.join('/')}`;
        } else {
          m = rel.match(/^(?:src\/)?pages\/(.*)\.(tsx|jsx|ts|js)$/);
          if (m && !/^(_app|_document|_error|api\/|.*\/api\/)/.test(m[1])) {
            kind = 'next_pages_page';
            routePath = `/${m[1].replace(/(^|\/)index$/, '')}`.replace(/\/$/, '') || '/';
          }
        }
        if (routePath === null) continue;
        const exported = this.defaultExport(sf);
        if (!exported) continue;
        pageCandidates.push({ sf, routePath, kind, decl: exported.decl, own: exported.name });
      }
      // Generic or repeated names (`Page`) are replaced by route names.
      const counts = new Map<string, number>();
      for (const c of pageCandidates) if (c.own) counts.set(c.own, (counts.get(c.own) ?? 0) + 1);
      for (const c of pageCandidates) {
        const generic = !c.own || /^(Page|Default|Index|Component)$/.test(c.own) || (counts.get(c.own) ?? 0) > 1;
        const name = generic ? this.routeName(c.routePath) : c.own!;
        this.addScreen(c.decl, name, 'page_file', this.rel(c.sf));
        this.routes.push({
          id: `route:${this.loc(c.decl).file}:${this.loc(c.decl).line}:${this.loc(c.decl).column}`,
          kind: c.kind,
          path: c.routePath,
          name: null,
          destination_screen: name,
          destination_expression: null,
          destination_status: 'resolved',
          detection_method: c.kind === 'next_app_page' ? 'app_router_file' : 'pages_router_file',
          location: this.loc(c.decl),
          confidence: 'high',
          unresolved_id: null,
        });
      }
    }
    // React Router: <Route path element> and route objects.
    for (const sf of this.sources) {
      const visit = (node: ts.Node, parentPath: string): void => {
        if (ts.isJsxElement(node) || ts.isJsxSelfClosingElement(node)) {
          const opening = ts.isJsxElement(node) ? node.openingElement : node;
          const tag = opening.tagName.getText();
          if (tag === 'Route' && routerModules.test(importSourceOf(sf, 'Route') ?? '')) {
            const attrs = opening.attributes.properties;
            const attr = (name: string) =>
              attrs.find((a): a is ts.JsxAttribute => ts.isJsxAttribute(a) && a.name.getText() === name);
            const own = attr('path');
            const ownPath = own?.initializer && ts.isStringLiteral(own.initializer) ? own.initializer.text : null;
            const full = ownPath === null ? parentPath : joinPath(parentPath, ownPath);
            const element = attr('element')?.initializer;
            const component = attr('Component')?.initializer;
            let target: ts.Node | null = null;
            if (element && ts.isJsxExpression(element) && element.expression) target = jsxRoot(element.expression);
            if (component && ts.isJsxExpression(component) && component.expression) target = component.expression;
            this.addRouterRoute(target, full, node);
            if (ts.isJsxElement(node)) for (const child of node.children) visit(child, full);
            return;
          }
        }
        if (ts.isObjectLiteralExpression(node) && isRouteObject(node)) {
          const pathProp = prop(node, 'path');
          const ownPath = pathProp ? stringValue(pathProp) : null;
          const full = ownPath === null ? parentPath : joinPath(parentPath, ownPath);
          const element = prop(node, 'element');
          const component = prop(node, 'Component');
          const target = element ? jsxRoot(element) : component ?? null;
          this.addRouterRoute(target, full, node);
          const children = prop(node, 'children');
          if (children && ts.isArrayLiteralExpression(children)) for (const c of children.elements) visit(c, full);
          return;
        }
        ts.forEachChild(node, (c) => visit(c, parentPath));
      };
      visit(sf, '');
    }
  }

  private addRouterRoute(target: ts.Node | null, routePath: string, node: ts.Node): void {
    let tag: ts.Node | null = target;
    if (tag && (ts.isJsxElement(tag) || ts.isJsxSelfClosingElement(tag))) {
      tag = (ts.isJsxElement(tag) ? tag.openingElement : tag).tagName;
    }
    const decl = tag ? this.componentDeclaration(tag) : null;
    const location = this.loc(node);
    const id = `route:${location.file}:${location.line}:${location.column}`;
    if (!decl) {
      const uid = `unresolved:route_target:${location.file}:${location.line}:${location.column}`;
      this.unresolved.push({ id: uid, kind: 'route_target', reason: 'the route element is not a component declared in the project', related_ids: [id], candidates: [], location });
      this.routes.push({ id, kind: 'react_router_route', path: routePath || '/', name: null, destination_screen: null, destination_expression: target ? this.text(target) : null, destination_status: 'unresolved', detection_method: 'route_element', location, confidence: 'low', unresolved_id: uid });
      return;
    }
    const name = this.componentNameOf(decl) ?? this.routeName(routePath);
    this.addScreen(decl, name, 'route_destination', `route ${routePath || '/'}`);
    this.routes.push({ id, kind: 'react_router_route', path: routePath || '/', name: null, destination_screen: name, destination_expression: target ? this.text(target) : null, destination_status: 'resolved', detection_method: 'route_element', location, confidence: 'high', unresolved_id: null });
  }

  // ---------------------------------------------------------- render graph

  /** Which components render which, so a component used by one screen belongs to it. */
  private collectRenderGraph(): void {
    for (const sf of this.sources) {
      const visit = (node: ts.Node): void => {
        if (ts.isJsxOpeningElement(node) || ts.isJsxSelfClosingElement(node)) {
          const tag = node.tagName;
          if (ts.isIdentifier(tag) && isCapitalized(tag.text)) {
            const decl = this.componentDeclaration(tag);
            const child = decl ? this.componentNameOf(decl) : null;
            const parent = this.ownerOf(node);
            if (child && parent && child !== parent) {
              if (!this.renderedBy.has(child)) this.renderedBy.set(child, new Set());
              this.renderedBy.get(child)!.add(parent);
            }
          }
        }
        ts.forEachChild(node, visit);
      };
      visit(sf);
    }
    const screensFor = (name: string, seen: Set<string>): Set<string> => {
      if (this.screenNames.has(name)) return new Set([name]);
      if (seen.has(name)) return new Set();
      seen.add(name);
      const out = new Set<string>();
      for (const parent of this.renderedBy.get(name) ?? []) for (const s of screensFor(parent, seen)) out.add(s);
      return out;
    };
    for (const name of this.renderedBy.keys()) {
      if (this.screenNames.has(name)) continue;
      const s = screensFor(name, new Set());
      this.screenOfComponent.set(name, s.size === 1 ? [...s][0] : null);
    }
  }

  // ----------------------------------------------------------------- files

  private visitFile(sf: ts.SourceFile): void {
    const visit = (node: ts.Node): void => {
      if (ts.isCallExpression(node)) {
        this.maybeNavigationCall(node, sf);
        this.maybeTrackingCall(node, sf);
        this.maybeDynamicComponent(node);
      } else if (ts.isJsxOpeningElement(node) || ts.isJsxSelfClosingElement(node)) {
        this.maybeLinkElement(node, sf);
        this.maybeInteractions(node, sf);
      }
      ts.forEachChild(node, visit);
    };
    visit(sf);
  }

  // ------------------------------------------------------------ navigation

  /** `useRouter()` / `useNavigate()` result held by [id], or null. */
  private hookOf(id: ts.Identifier): string | null {
    const symbol = this.checker.getSymbolAtLocation(id);
    const decl = symbol?.declarations?.[0];
    if (!decl || !ts.isVariableDeclaration(decl) || !decl.initializer) return null;
    const init = unwrap(decl.initializer);
    if (ts.isCallExpression(init) && ts.isIdentifier(init.expression)) return init.expression.text;
    return null;
  }

  private addNavigation(node: ts.Node, method: string, action: string, destination: ts.Expression | null, detection: string, confidence: Confidence): void {
    const location = this.loc(node);
    const owner = this.ownerOf(node);
    const finding: NavigationFinding = {
      id: `nav:${location.file}:${location.line}:${location.column}`,
      source_class: owner,
      source_screen: this.screenOf(owner),
      navigation_method: method,
      action,
      destination_screen: null,
      destination_route: null,
      destination_expression: destination ? this.text(destination) : null,
      destination_status: action === 'pop' ? 'not_applicable' : 'unresolved',
      resolution_method: null,
      condition: null,
      interaction_ids: [],
      detection_method: detection,
      location,
      confidence,
      unresolved_id: null,
    };
    (finding as NavigationFinding & { _dest?: ts.Expression | null })._dest = destination;
    this.navigation.push(finding);
    this.navRanges.push({ finding, range: rangeOf(node), node });
  }

  private maybeNavigationCall(call: ts.CallExpression, sf: ts.SourceFile): void {
    const callee = call.expression;
    // router.push('/x'), router.replace(...), router.back()
    if (ts.isPropertyAccessExpression(callee) && ts.isIdentifier(callee.expression)) {
      const hook = this.hookOf(callee.expression);
      const method = callee.name.text;
      if (hook === 'useRouter') {
        const actions: Record<string, string> = { push: 'push', replace: 'push_replacement', back: 'pop' };
        const action = actions[method];
        if (action) this.addNavigation(call, `router.${method}`, action, action === 'pop' ? null : call.arguments[0] ?? null, 'next_router_call', 'high');
      }
      return;
    }
    if (!ts.isIdentifier(callee)) return;
    // navigate('/x'), navigate(-1)
    if (this.hookOf(callee) === 'useNavigate') {
      const arg = call.arguments[0];
      const back = arg && (ts.isPrefixUnaryExpression(unwrap(arg)) || ts.isNumericLiteral(unwrap(arg)));
      const options = call.arguments[1];
      const replace = options && ts.isObjectLiteralExpression(options) && options.properties.some((p) => p.name?.getText() === 'replace');
      this.addNavigation(call, 'navigate', back ? 'pop' : replace ? 'push_replacement' : 'push', back ? null : arg ?? null, 'react_router_navigate', 'high');
      return;
    }
    // redirect('/x') on the server
    if ((callee.text === 'redirect' || callee.text === 'permanentRedirect') && /^next\/navigation$/.test(importSourceOf(sf, callee.text) ?? '')) {
      this.addNavigation(call, callee.text, 'push_replacement', call.arguments[0] ?? null, 'next_redirect', 'high');
    }
  }

  /** `<Link href>` / `<Link to>` / `<NavLink to>` / `<Navigate to>`. */
  private maybeLinkElement(el: ts.JsxOpeningElement | ts.JsxSelfClosingElement, sf: ts.SourceFile): void {
    const tag = el.tagName.getText();
    if (tag !== 'Link' && tag !== 'NavLink' && tag !== 'Navigate') return;
    const from = importSourceOf(sf, tag) ?? '';
    if (!(from === 'next/link' || routerModules.test(from))) return;
    const attr = el.attributes.properties.find(
      (a): a is ts.JsxAttribute => ts.isJsxAttribute(a) && (a.name.getText() === 'href' || a.name.getText() === 'to'),
    );
    let dest: ts.Expression | null = null;
    if (attr?.initializer) {
      dest = ts.isJsxExpression(attr.initializer) ? attr.initializer.expression ?? null : (attr.initializer as ts.Expression);
    }
    const replace = el.attributes.properties.some((a) => ts.isJsxAttribute(a) && a.name.getText() === 'replace');
    const node = ts.isJsxOpeningElement(el) ? el.parent : el;
    this.addNavigation(node, `<${tag}>`, tag === 'Navigate' || replace ? 'push_replacement' : 'push', dest, 'link_element', 'high');
    // A link that is an item of a list is a selection, like a tapped tile.
    if (tag !== 'Navigate') this.linkInteraction(el, node, sf);
  }

  /** Matches each destination against the route table. */
  private resolveNavigation(): void {
    const patterns = this.routes
      .filter((r) => r.path && r.destination_screen)
      .map((r) => ({ segments: splitPath(r.path!), screen: r.destination_screen!, path: r.path! }));
    for (const nav of this.navigation) {
      if (nav.action === 'pop') continue;
      const dest = (nav as NavigationFinding & { _dest?: ts.Expression | null })._dest;
      const target = dest ? destinationPath(dest) : null;
      if (!target) {
        nav.confidence = 'low';
        this.unresolvedNav(nav, dest ? `destination is not a literal path (${this.text(dest, 60)})` : 'destination argument is missing');
        continue;
      }
      nav.destination_route = target.path;
      const matches = new Set<string>();
      let exact = false;
      for (const pattern of patterns) {
        const m = matchPath(pattern.segments, target.segments);
        if (m) {
          matches.add(pattern.screen);
          if (m === 'exact') exact = true;
        }
      }
      if (matches.size === 1) {
        nav.destination_screen = [...matches][0];
        nav.destination_status = 'resolved';
        nav.resolution_method = 'route_table_path';
        if (!exact) nav.confidence = 'medium';
      } else {
        nav.confidence = 'low';
        this.unresolvedNav(
          nav,
          matches.size === 0 ? `route "${target.path}" is not in the route table` : `route "${target.path}" matches several routes`,
          [...matches].sort(),
        );
      }
    }
  }

  private unresolvedNav(nav: NavigationFinding, reason: string, candidates: string[] = []): void {
    const id = `unresolved:navigation_target:${nav.id.slice('nav:'.length)}`;
    nav.destination_status = 'unresolved';
    nav.unresolved_id = id;
    this.unresolved.push({ id, kind: 'navigation_target', reason, related_ids: [nav.id], candidates, location: nav.location });
  }

  // ---------------------------------------------------------- interactions

  private interactionCallbacks(tag: string, el: ts.JsxOpeningElement | ts.JsxSelfClosingElement): (name: string) => Confidence | null {
    const isDom = /^[a-z]/.test(tag);
    const toggleLike = /switch|checkbox|select|toggle|radio|tabs|segment|rating/i.test(tag);
    const inputType = (() => {
      const a = el.attributes.properties.find((x): x is ts.JsxAttribute => ts.isJsxAttribute(x) && x.name.getText() === 'type');
      return a?.initializer && ts.isStringLiteral(a.initializer) ? a.initializer.text : null;
    })();
    return (name) => {
      if (name === 'onClick' || name === 'onDoubleClick') return 'high';
      if (isDom) {
        if (name === 'onSubmit' && tag === 'form') return 'high';
        if (name === 'onChange' && (tag === 'select' || (tag === 'input' && (inputType === 'checkbox' || inputType === 'radio')))) return 'high';
        return null;
      }
      if (['onSubmit', 'onSelect', 'onValueChange', 'onCheckedChange', 'onPressedChange'].includes(name)) return 'high';
      if (name === 'onChange') return toggleLike ? 'high' : null;
      if (/^on[A-Z]/.test(name) && !ignoredHandler.test(name)) return 'medium';
      return null;
    };
  }

  private maybeInteractions(el: ts.JsxOpeningElement | ts.JsxSelfClosingElement, sf: ts.SourceFile): void {
    const tag = el.tagName.getText();
    if (tag === 'Link' || tag === 'NavLink' || tag === 'Navigate' || tag === 'Route') return;
    const accepts = this.interactionCallbacks(tag, el);
    for (const attr of el.attributes.properties) {
      if (!ts.isJsxAttribute(attr)) continue;
      const name = attr.name.getText();
      const confidence = accepts(name);
      if (!confidence) continue;
      if (!attr.initializer || !ts.isJsxExpression(attr.initializer) || !attr.initializer.expression) continue;
      let handler = unwrap(attr.initializer.expression);
      if (handler.kind === ts.SyntaxKind.NullKeyword || (ts.isIdentifier(handler) && handler.text === 'undefined')) continue;
      if (ts.isConditionalExpression(handler)) {
        const whenTrue = unwrap(handler.whenTrue);
        const whenFalse = unwrap(handler.whenFalse);
        const empty = (e: ts.Expression) => e.kind === ts.SyntaxKind.NullKeyword || (ts.isIdentifier(e) && e.text === 'undefined');
        if (empty(whenFalse)) handler = whenTrue;
        else if (empty(whenTrue)) handler = whenFalse;
      }
      if ((ts.isArrowFunction(handler) || ts.isFunctionExpression(handler)) && onlyPlumbing(handler.body)) continue;
      this.recordInteraction(el, attr, name, handler, confidence, sf);
    }
  }

  private recordInteraction(
    el: ts.JsxOpeningElement | ts.JsxSelfClosingElement,
    attr: ts.JsxAttribute,
    callback: string,
    handler: ts.Expression,
    confidence: Confidence,
    sf: ts.SourceFile,
  ): void {
    const element = ts.isJsxOpeningElement(el) ? el.parent : el;
    const location = this.loc(element);
    const owner = this.ownerOf(element);
    let kind: 'inline_closure' | 'reference' | 'expression' = 'expression';
    let reference: string | null = null;
    let callbackRange: Range | null = null;
    let body: ts.Node | null = null;
    let forwards = false;
    if (ts.isArrowFunction(handler) || ts.isFunctionExpression(handler)) {
      kind = 'inline_closure';
      callbackRange = rangeOf(handler);
      body = handler.body;
    } else if (ts.isIdentifier(handler) || ts.isPropertyAccessExpression(handler)) {
      kind = 'reference';
      reference = handler.getText();
      const target = ts.isIdentifier(handler) ? handler : handler.name;
      let symbol = this.checker.getSymbolAtLocation(target);
      if (symbol && symbol.flags & ts.SymbolFlags.Alias) symbol = this.checker.getAliasedSymbol(symbol);
      const decl = symbol?.declarations?.[0];
      if (decl && ts.isFunctionDeclaration(decl) && decl.body) {
        callbackRange = rangeOf(decl);
        body = decl.body;
      } else if (decl && ts.isVariableDeclaration(decl) && decl.initializer) {
        let init = unwrap(decl.initializer);
        // useCallback(() => ..., [])
        if (ts.isCallExpression(init) && init.arguments[0]) init = unwrap(init.arguments[0]);
        if (ts.isArrowFunction(init) || ts.isFunctionExpression(init)) {
          callbackRange = rangeOf(init);
          body = init.body;
        }
      } else if (decl && (ts.isBindingElement(decl) || ts.isParameter(decl) || ts.isPropertySignature(decl))) {
        // A prop handed on unchanged (`onClick={onOpen}`); reported where the component is used.
        forwards = true;
      } else if (ts.isPropertyAccessExpression(handler) && /^props$/.test(handler.expression.getText())) {
        forwards = true;
      }
    }
    const { label, labelHint, icon } = this.labelOf(el, sf);
    const finding: InteractionFinding = {
      id: `interaction:${location.file}:${location.line}:${location.column}:${callback}`,
      owner_class: owner,
      screen: this.screenOf(owner),
      widget_type: widgetTypeOf(el),
      constructor: null,
      callback,
      callback_kind: kind,
      callback_reference: reference,
      callback_analyzed: callbackRange !== null,
      contains_navigation: false,
      navigation_ids: [],
      tracking_call_ids: [],
      label,
      dynamic_component_id: null,
      location,
      callback_location: this.loc(attr),
      confidence,
      navigates_forward: false,
      returns_result: false,
      only_navigates: body !== null && onlyNavigates(body, this.checker),
      // `() => { onQuickAdd(); close(); }` hands the action to the parent too.
      forwards_callback: forwards || (body !== null && callsPropHandler(body, this.checker)),
      icon,
      label_hint: labelHint,
      performs_work: body !== null && performsWork(body, this.checker),
    };
    this.interactions.push(finding);
    this.interactionFacts.push({ finding, elementRange: rangeOf(element), callbackRange, kind, body });
  }

  /** A `<Link>` inside a list: an item selection that also navigates. */
  private linkInteraction(el: ts.JsxOpeningElement | ts.JsxSelfClosingElement, node: ts.Node, sf: ts.SourceFile): void {
    if (!insideMapCallback(node)) return;
    const location = this.loc(node);
    const owner = this.ownerOf(node);
    const { label, labelHint, icon } = this.labelOf(el, sf);
    const finding: InteractionFinding = {
      id: `interaction:${location.file}:${location.line}:${location.column}:onClick`,
      owner_class: owner,
      screen: this.screenOf(owner),
      widget_type: el.tagName.getText(),
      constructor: null,
      callback: 'onClick',
      callback_kind: 'expression',
      callback_reference: null,
      callback_analyzed: true,
      contains_navigation: true,
      navigation_ids: [],
      tracking_call_ids: [],
      label,
      dynamic_component_id: null,
      location,
      callback_location: this.loc(el),
      confidence: 'high',
      navigates_forward: true,
      returns_result: false,
      only_navigates: true,
      forwards_callback: false,
      icon,
      label_hint: labelHint,
      performs_work: false,
    };
    this.interactions.push(finding);
    this.interactionFacts.push({ finding, elementRange: rangeOf(node), callbackRange: rangeOf(node), kind: 'expression', body: null });
  }

  /** Text, words or icon that say what a control does. */
  private labelOf(el: ts.JsxOpeningElement | ts.JsxSelfClosingElement, sf: ts.SourceFile): { label: string | null; labelHint: string | null; icon: string | null } {
    const attrText = (name: string) => {
      const a = el.attributes.properties.find((x): x is ts.JsxAttribute => ts.isJsxAttribute(x) && x.name.getText() === name);
      return a?.initializer && ts.isStringLiteral(a.initializer) ? a.initializer.text : null;
    };
    let label: string | null = null;
    let labelHint: string | null = null;
    let icon: string | null = null;
    const element = ts.isJsxOpeningElement(el) ? el.parent : null;
    if (element && ts.isJsxElement(element)) {
      const staticText: string[] = [];
      let dynamic = false;
      for (const child of element.children) {
        if (ts.isJsxText(child)) {
          if (child.text.trim()) staticText.push(child.text.trim());
        } else if (ts.isJsxExpression(child) && child.expression) {
          dynamic = true;
          const e = unwrap(child.expression);
          if (!labelHint && ts.isConditionalExpression(e)) labelHint = wordsOrNull(stringValue(e.whenTrue));
          if (!labelHint && ts.isTemplateExpression(e)) labelHint = wordsOrNull(e.head.text);
        } else if (ts.isJsxSelfClosingElement(child) || ts.isJsxElement(child)) {
          const tag = (ts.isJsxElement(child) ? child.openingElement : child).tagName.getText();
          if (!icon && isCapitalized(tag) && (iconModules.test(importSourceOf(sf, tag) ?? '') || /Icon$/.test(tag))) {
            icon = toSnake(tag.replace(/Icon$/, '').replace(/^Icon/, ''));
          }
        }
      }
      const joined = staticText.join(' ').replace(/\s+/g, ' ');
      const meaningful = /[A-Za-z0-9]/.test(joined);
      if (joined && meaningful && !dynamic) label = joined;
      else if (joined && meaningful && !labelHint) labelHint = joined.replace(/[^A-Za-z0-9 ]+/g, ' ').trim();
    }
    // aria-label names icon-only and emoji buttons (`♥`, `−`).
    const aria = attrText('aria-label') ?? attrText('title');
    if (!label && aria && !labelHint) label = aria;
    // <label>Sort: <select …/></label>, <label><input type="checkbox"/> Only in stock</label>
    if (!label && !labelHint) {
      const node = ts.isJsxOpeningElement(el) ? el.parent : el;
      for (let n: ts.Node | undefined = node.parent, i = 0; n && i < 3; n = n.parent, i++) {
        if (ts.isJsxElement(n) && n.openingElement.tagName.getText() === 'label') {
          const words = wordsOrNull(n.children.filter(ts.isJsxText).map((c) => c.text).join(' '));
          if (words) label = words;
          break;
        }
      }
    }
    if (!label && !labelHint) {
      for (const name of ['label', 'value', 'name']) {
        const v = attrText(name);
        if (v && /[A-Za-z]/.test(v)) {
          labelHint = v;
          break;
        }
      }
    }
    return { label, labelHint, icon };
  }

  // ------------------------------------------------------ tracking calls

  private maybeTrackingCall(call: ts.CallExpression, sf: ts.SourceFile): void {
    const callee = call.expression;
    let matched = false;
    if (ts.isPropertyAccessExpression(callee) && callee.name.text === 'track' && ts.isIdentifier(callee.expression)) {
      matched = importSourceOf(sf, callee.expression.text) === 'pathwise-web';
    } else if (ts.isIdentifier(callee)) {
      matched = importSourceOf(sf, callee.text) === 'pathwise-web' && importedName(sf, callee.text) === 'track';
    }
    if (!matched) return;
    const location = this.loc(call);
    const id = `tracking:${location.file}:${location.line}:${location.column}`;
    const nameArg = call.arguments[0];
    const name = stringValue(nameArg);
    let unresolvedId: string | null = null;
    if (name === null) {
      unresolvedId = `unresolved:event_name:${location.file}:${location.line}:${location.column}`;
      this.unresolved.push({
        id: unresolvedId,
        kind: 'event_name',
        reason: nameArg
          ? `event name is not a string literal (${this.text(nameArg, 60)}); names are not built from runtime values`
          : 'track call has no event name argument',
        related_ids: [id],
        candidates: [],
        location,
      });
    }
    const types: Record<string, string> = {};
    const expressions: Record<string, string> = {};
    let analyzed = true;
    const props = call.arguments[1];
    if (props) {
      const obj = unwrap(props);
      if (ts.isObjectLiteralExpression(obj)) {
        for (const p of obj.properties) {
          if (ts.isPropertyAssignment(p) && (ts.isIdentifier(p.name) || ts.isStringLiteral(p.name))) {
            const key = p.name.text;
            types[key] = this.typeHint(p.initializer);
            expressions[key] = this.text(p.initializer);
          } else if (ts.isShorthandPropertyAssignment(p)) {
            types[p.name.text] = this.typeHint(p.name);
            expressions[p.name.text] = p.name.text;
          } else {
            analyzed = false;
          }
        }
      } else {
        analyzed = false;
      }
    }
    const owner = this.ownerOf(call);
    const finding: TrackingCallFinding = {
      id,
      owner_class: owner,
      screen: this.screenOf(owner),
      event_name: name,
      property_types: types,
      property_expressions: expressions,
      properties_analyzed: analyzed,
      interaction_id: null,
      dynamic_component_id: null,
      location,
      confidence: name === null ? 'low' : 'high',
      unresolved_id: unresolvedId,
    };
    this.tracking.push(finding);
    this.trackingFacts.push({ finding, range: rangeOf(call) });
  }

  /** `string`, `number`, `boolean` or `unknown`, from literals or the type checker. */
  private typeHint(e: ts.Expression): string {
    const x = unwrap(e);
    if (ts.isStringLiteral(x) || ts.isNoSubstitutionTemplateLiteral(x) || ts.isTemplateExpression(x)) return 'string';
    if (ts.isNumericLiteral(x)) return 'number';
    if (x.kind === ts.SyntaxKind.TrueKeyword || x.kind === ts.SyntaxKind.FalseKeyword) return 'boolean';
    const t = this.primitiveType(x);
    return t ?? 'unknown';
  }

  /** `string`, `number` or `boolean` when the checker knows it. */
  primitiveType(e: ts.Node): string | null {
    let type = this.checker.getTypeAtLocation(e);
    type = this.checker.getNonNullableType(type);
    if (type.flags & (ts.TypeFlags.String | ts.TypeFlags.StringLiteral)) return 'string';
    if (type.flags & (ts.TypeFlags.Number | ts.TypeFlags.NumberLiteral)) return 'number';
    if (type.flags & (ts.TypeFlags.Boolean | ts.TypeFlags.BooleanLiteral)) return 'boolean';
    if (type.isUnion() && type.types.length > 0) {
      const kinds = new Set(type.types.map((t) => (t.flags & (ts.TypeFlags.StringLike) ? 'string' : t.flags & ts.TypeFlags.NumberLike ? 'number' : t.flags & ts.TypeFlags.BooleanLike ? 'boolean' : 'other')));
      if (kinds.size === 1 && !kinds.has('other')) return [...kinds][0];
    }
    return null;
  }

  // --------------------------------------------------- dynamic components

  private maybeDynamicComponent(call: ts.CallExpression): void {
    const callee = call.expression;
    if (!ts.isPropertyAccessExpression(callee) || callee.name.text !== 'map') return;
    const cb = call.arguments[0] && unwrap(call.arguments[0]);
    if (!cb || !(ts.isArrowFunction(cb) || ts.isFunctionExpression(cb))) return;
    const returned = returnedJsx(cb);
    if (!returned) return;
    const location = this.loc(call);
    const owner = this.ownerOf(call);
    const param = cb.parameters[0];
    const itemVariable = param && ts.isIdentifier(param.name) ? param.name.text : null;
    const fields = param ? this.itemFields(cb, param) : [];
    const itemType = param ? this.itemTypeName(param) : null;
    const rootTag = (ts.isJsxElement(returned) ? returned.openingElement : ts.isJsxSelfClosingElement(returned) ? returned : null)?.tagName.getText() ?? null;
    const finding: DynamicComponentFinding = {
      id: `dynamic:${location.file}:${location.line}:${location.column}`,
      owner_class: owner,
      screen: this.screenOf(owner),
      widget_type: 'map',
      constructor: null,
      item_source: 'generated_children',
      location,
      item_builder_location: this.loc(cb),
      item_count_expression: null,
      collection_expression: this.text(callee.expression),
      item_parameter: itemVariable,
      item_expression: itemVariable,
      item_widget: rootTag,
      item_type: itemType,
      item_variable: itemVariable,
      item_fields: fields,
      interaction_ids: [],
      tracking_call_ids: [],
      confidence: 'high',
    };
    this.dynamics.push(finding);
    this.dynamicFacts.push({ finding, callbackRange: rangeOf(cb) });
  }

  /** Name of the item type: `Product`, `CartItem`, `string`. */
  private itemTypeName(param: ts.ParameterDeclaration): string | null {
    const type = this.checker.getTypeAtLocation(param);
    if (type.flags & ts.TypeFlags.Any) return null;
    const primitive = this.primitiveType(param);
    if (primitive) return primitive;
    const name = type.aliasSymbol?.name ?? type.getSymbol()?.name;
    return name && name !== '__type' && name !== '__object' ? name : null;
  }

  /** Fields of the item read in the callback, and in a child component it is passed to. */
  private itemFields(cb: ts.ArrowFunction | ts.FunctionExpression, param: ts.ParameterDeclaration): ItemField[] {
    const out = new Map<string, ItemField>();
    const add = (f: ItemField) => {
      const existing = out.get(f.path);
      if (!existing) out.set(f.path, f);
      else if (f.displayed && !existing.displayed) out.set(f.path, { ...existing, displayed: true });
    };
    if (ts.isObjectBindingPattern(param.name)) {
      for (const el of param.name.elements) {
        if (!ts.isIdentifier(el.name)) continue;
        add({ expression: el.name.text, path: el.name.text, displayed: false, bindable: true, declared_type: this.primitiveType(el.name), via: null });
      }
      return [...out.values()];
    }
    if (!ts.isIdentifier(param.name)) return [];
    const item = param.name.text;
    this.collectReads(cb.body, item, item, null, add, 0);
    return [...out.values()];
  }

  /**
   * Adds reads of `[local].a.b` in [root] as fields of the item, written
   * as `[itemExpr].a.b`. Follows the item into a child component's props
   * one level deep.
   */
  private collectReads(root: ts.Node, local: string, itemExpr: string, via: string | null, add: (f: ItemField) => void, depth: number): void {
    const visit = (node: ts.Node): void => {
      if (ts.isPropertyAccessExpression(node) && ts.isIdentifier(node.expression) && node.expression.text === local) {
        // Longest property chain that is not a method call.
        let top: ts.PropertyAccessExpression = node;
        while (ts.isPropertyAccessExpression(top.parent) && top.parent.expression === top && !(ts.isCallExpression(top.parent.parent) && top.parent.parent.expression === top.parent)) {
          top = top.parent;
        }
        const segments: string[] = [];
        for (let n: ts.Expression = top; ts.isPropertyAccessExpression(n); n = n.expression) segments.unshift(n.name.text);
        if (ts.isCallExpression(top.parent) && top.parent.expression === top) segments.pop(); // item.method()
        if (segments.length > 0) {
          const pathText = segments.join('.');
          add({ expression: `${itemExpr}.${pathText}`, path: pathText, displayed: isDisplayed(top), bindable: true, declared_type: this.primitiveType(top), via });
        }
        return;
      }
      if (ts.isElementAccessExpression(node) && ts.isIdentifier(node.expression) && node.expression.text === local) {
        const key = stringValue(node.argumentExpression);
        if (key) add({ expression: this.text(node), path: key, displayed: isDisplayed(node), bindable: false, declared_type: null, via });
      }
      // <Child product={product} />: follow into Child's props.
      if (depth === 0 && (ts.isJsxOpeningElement(node) || ts.isJsxSelfClosingElement(node)) && ts.isIdentifier(node.tagName) && isCapitalized(node.tagName.text)) {
        for (const a of node.attributes.properties) {
          if (!ts.isJsxAttribute(a) || !a.initializer || !ts.isJsxExpression(a.initializer) || !a.initializer.expression) continue;
          const v = unwrap(a.initializer.expression);
          if (!ts.isIdentifier(v) || v.text !== local) continue;
          const decl = this.componentDeclaration(node.tagName);
          const fn = decl && isFunctionLike(decl) ? decl : null;
          const propsParam = fn?.parameters[0];
          if (!fn || !propsParam || !fn.body) continue;
          const propName = a.name.getText();
          const childName = this.componentNameOf(fn) ?? node.tagName.text;
          if (ts.isObjectBindingPattern(propsParam.name)) {
            const binding = propsParam.name.elements.find((e) => (e.propertyName ?? e.name).getText() === propName);
            if (binding && ts.isIdentifier(binding.name)) this.collectReads(fn.body, binding.name.text, itemExpr, childName, add, depth + 1);
          } else if (ts.isIdentifier(propsParam.name)) {
            this.collectReads(fn.body, `${propsParam.name.text}.${propName}`, itemExpr, childName, add, depth + 1);
          }
        }
      }
      ts.forEachChild(node, visit);
    };
    if (local.includes('.')) {
      // props.product: match `props.product.x` by rewriting the scan.
      const [obj, prop] = local.split('.');
      const scan = (node: ts.Node): void => {
        if (ts.isPropertyAccessExpression(node) && ts.isPropertyAccessExpression(node.expression) && ts.isIdentifier(node.expression.expression) && node.expression.expression.text === obj && node.expression.name.text === prop) {
          const pathText = node.name.text;
          add({ expression: `${itemExpr}.${pathText}`, path: pathText, displayed: isDisplayed(node), bindable: true, declared_type: this.primitiveType(node), via });
          return;
        }
        ts.forEachChild(node, scan);
      };
      scan(root);
      return;
    }
    visit(root);
  }

  // ---------------------------------------------------------------- linking

  private link(): void {
    // Navigation and tracking calls to the interactions whose callbacks contain them.
    const linkTo = (range: Range, apply: (i: InteractionFinding) => void) => {
      let innermost: (typeof this.interactionFacts)[number] | null = null;
      for (const f of this.interactionFacts) {
        if (f.kind === 'reference' || !f.callbackRange || !contains(f.callbackRange, range)) continue;
        if (!innermost || f.callbackRange.end - f.callbackRange.start < innermost.callbackRange!.end - innermost.callbackRange!.start) innermost = f;
      }
      if (innermost) apply(innermost.finding);
      for (const f of this.interactionFacts) {
        if (f.kind !== 'reference' || !f.callbackRange || !contains(f.callbackRange, range)) continue;
        // A control nested in the referenced function runs on its own.
        if (innermost?.callbackRange && contains(f.callbackRange, innermost.callbackRange)) continue;
        apply(f.finding);
      }
    };
    for (const n of this.navRanges) {
      linkTo(n.range, (i) => {
        if (!i.navigation_ids.includes(n.finding.id)) i.navigation_ids.push(n.finding.id);
        if (!n.finding.interaction_ids.includes(i.id)) n.finding.interaction_ids.push(i.id);
      });
    }
    for (const t of this.trackingFacts) {
      linkTo(t.range, (i) => {
        if (!i.tracking_call_ids.includes(t.finding.id)) i.tracking_call_ids.push(t.finding.id);
        t.finding.interaction_id ??= i.id;
      });
    }
    const navById = new Map(this.navigation.map((n) => [n.id, n]));
    for (const i of this.interactions) {
      i.contains_navigation = i.contains_navigation || i.navigation_ids.length > 0;
      i.navigates_forward = i.navigates_forward || i.navigation_ids.some((id) => navById.get(id)?.action !== 'pop');
    }
    // Interactions and tracking calls to the list they are rendered in.
    const innermostDynamic = (range: Range) => {
      let best: (typeof this.dynamicFacts)[number] | null = null;
      for (const d of this.dynamicFacts) {
        if (!contains(d.callbackRange, range)) continue;
        if (!best || d.callbackRange.end - d.callbackRange.start < best.callbackRange.end - best.callbackRange.start) best = d;
      }
      return best?.finding ?? null;
    };
    for (const f of this.interactionFacts) {
      const d = innermostDynamic(f.elementRange);
      if (d) {
        f.finding.dynamic_component_id = d.id;
        d.interaction_ids.push(f.finding.id);
      }
    }
    for (const t of this.trackingFacts) {
      const d = innermostDynamic(t.range);
      if (d) {
        t.finding.dynamic_component_id = d.id;
        d.tracking_call_ids.push(t.finding.id);
      }
    }
  }

  // ----------------------------------------------------------------- output

  private result(): AnalysisResult {
    const byLoc = <T extends { location: SourceLocation }>(xs: T[]) => xs.sort((a, b) => compareLocations(a.location, b.location));
    for (const n of this.navigation) delete (n as NavigationFinding & { _dest?: unknown })._dest;
    this.files.sort((a, b) => (a.path < b.path ? -1 : 1));
    this.screens.sort((a, b) => compareLocations(a.location, b.location) || (a.class_name < b.class_name ? -1 : 1));
    byLoc(this.routes);
    byLoc(this.navigation);
    byLoc(this.interactions);
    byLoc(this.dynamics);
    byLoc(this.tracking);
    byLoc(this.unresolved);
    return {
      framework: this.p.framework,
      summary: {
        files_discovered: this.files.length,
        files_excluded: this.p.excludedCount,
        files_with_problems: this.files.filter((f) => f.status !== 'parsed').length,
        screens: this.screens.length,
        routes: this.routes.length,
        navigation_operations: this.navigation.length,
        navigation_unresolved: this.navigation.filter((n) => n.destination_status === 'unresolved').length,
        interactions: this.interactions.length,
        dynamic_components: this.dynamics.length,
        tracking_calls: this.tracking.length,
        unresolved: this.unresolved.length,
        warnings: this.warnings.length,
      },
      files: this.files,
      screens: this.screens,
      routes: this.routes,
      navigation: this.navigation,
      interactions: this.interactions,
      dynamic_components: this.dynamics,
      tracking_calls: this.tracking,
      unresolved: this.unresolved,
      warnings: this.warnings,
    };
  }
}

// ---------------------------------------------------------- free helpers

const ignoredHandler =
  /^on(OpenChange|Load|Error|Scroll|Focus|Blur|Input|Key|Mouse|Pointer|Touch|Drag|Drop|Wheel|Resize|Animation|Transition|Copy|Cut|Paste|ContextMenu|Ended|Play|Pause|TimeUpdate|Composition|Select(ion)?Start|Invalid|Reset|Close|Change(Capture)?$|Escape|Interact|Mount|Unmount|Render|Ready|Success|Settled|Mutate)/;

function importedName(sf: ts.SourceFile, local: string): string | null {
  for (const st of sf.statements) {
    if (!ts.isImportDeclaration(st) || !st.importClause?.namedBindings || !ts.isNamedImports(st.importClause.namedBindings)) continue;
    for (const el of st.importClause.namedBindings.elements) {
      if (el.name.text === local) return (el.propertyName ?? el.name).text;
    }
  }
  return null;
}

function prop(obj: ts.ObjectLiteralExpression, name: string): ts.Expression | null {
  for (const p of obj.properties) {
    if (ts.isPropertyAssignment(p) && p.name.getText() === name) return p.initializer;
    if (ts.isShorthandPropertyAssignment(p) && p.name.text === name) return p.name;
  }
  return null;
}

/** `{ path, element }` or `{ path, Component }` inside an array (a route object). */
function isRouteObject(obj: ts.ObjectLiteralExpression): boolean {
  if (!ts.isArrayLiteralExpression(obj.parent)) return false;
  const hasPath = prop(obj, 'path') !== null || prop(obj, 'index') !== null;
  const hasTarget = prop(obj, 'element') !== null || prop(obj, 'Component') !== null;
  return hasPath && hasTarget;
}

function jsxRoot(e: ts.Expression): ts.Node | null {
  const x = unwrap(e);
  if (ts.isJsxElement(x) || ts.isJsxSelfClosingElement(x)) return x;
  return null;
}

function joinPath(parent: string, child: string): string {
  if (child.startsWith('/')) return child;
  const base = parent.endsWith('/') ? parent.slice(0, -1) : parent;
  return `${base}/${child}`;
}

function splitPath(p: string): string[] {
  return p.split(/[?#]/)[0].split('/').filter(Boolean);
}

/** A literal or template path; `${x}` becomes a wildcard segment. */
function destinationPath(e: ts.Expression): { path: string; segments: string[] } | null {
  const x = unwrap(e);
  if (ts.isStringLiteral(x) || ts.isNoSubstitutionTemplateLiteral(x)) {
    if (!x.text.startsWith('/')) return null;
    return { path: x.text, segments: splitPath(x.text) };
  }
  if (ts.isTemplateExpression(x)) {
    let text = x.head.text;
    for (const span of x.templateSpans) {
      text += '\u0000' + span.literal.text;
    }
    if (!text.startsWith('/')) return null;
    const display = text.replace(/\u0000/g, ':param');
    return { path: display, segments: splitPath(text).map((s) => (s.includes('\u0000') ? '\u0000' : s)) };
  }
  return null;
}

/** 'exact', 'pattern' or null. */
function matchPath(pattern: string[], target: string[]): 'exact' | 'pattern' | null {
  let exact = true;
  for (let i = 0; i < pattern.length; i++) {
    const p = pattern[i];
    if (/^\[\[?\.\.\./.test(p) || p === '*') return 'pattern'; // catch-all
    const t = target[i];
    if (t === undefined) return null;
    const isParam = /^\[.*\]$/.test(p) || p.startsWith(':');
    if (isParam) {
      exact = false;
      continue;
    }
    if (t === '\u0000' || t !== p) return null;
  }
  if (target.length !== pattern.length) return null;
  return exact ? 'exact' : 'pattern';
}

function returnedJsx(fn: ts.ArrowFunction | ts.FunctionExpression): ts.Node | null {
  const isJsx = (n: ts.Node) => ts.isJsxElement(n) || ts.isJsxSelfClosingElement(n) || ts.isJsxFragment(n);
  if (!ts.isBlock(fn.body)) {
    const e = unwrap(fn.body);
    if (isJsx(e)) return e;
    if (ts.isConditionalExpression(e) && (isJsx(unwrap(e.whenTrue)) || isJsx(unwrap(e.whenFalse)))) return unwrap(e.whenTrue);
    return null;
  }
  let found: ts.Node | null = null;
  const visit = (n: ts.Node): void => {
    if (found || isFunctionLike(n)) return;
    if (ts.isReturnStatement(n) && n.expression && isJsx(unwrap(n.expression))) found = unwrap(n.expression);
    ts.forEachChild(n, visit);
  };
  ts.forEachChild(fn.body, visit);
  return found;
}

/** Inside a `.map(cb)` callback that returns JSX. */
function insideMapCallback(node: ts.Node): boolean {
  for (let n: ts.Node | undefined = node.parent; n; n = n.parent) {
    if ((ts.isArrowFunction(n) || ts.isFunctionExpression(n)) && ts.isCallExpression(n.parent)) {
      const callee = n.parent.expression;
      if (ts.isPropertyAccessExpression(callee) && callee.name.text === 'map') return true;
    }
  }
  return false;
}

/** Rendered as text: a JSX child, or a label-like attribute. */
function isDisplayed(node: ts.Node): boolean {
  for (let n: ts.Node | undefined = node.parent; n; n = n.parent) {
    if (ts.isJsxExpression(n)) {
      if (ts.isJsxElement(n.parent) || ts.isJsxFragment(n.parent)) return true;
      if (ts.isJsxAttribute(n.parent)) return /^(label|title|alt|aria-label|children|text|caption|heading|description)$/.test(n.parent.name.getText());
      return false;
    }
    if (isFunctionLike(n)) return false;
  }
  return false;
}

/** The body does nothing but navigate (`() => router.push('/x')`). */
function onlyNavigates(body: ts.Node, checker: ts.TypeChecker): boolean {
  const isNav = (e: ts.Expression): boolean => {
    let x = unwrap(e);
    if (ts.isAwaitExpression(x)) x = unwrap(x.expression);
    if (!ts.isCallExpression(x)) return false;
    const callee = x.expression;
    if (ts.isPropertyAccessExpression(callee) && ts.isIdentifier(callee.expression)) {
      const symbol = checker.getSymbolAtLocation(callee.expression);
      const decl = symbol?.declarations?.[0];
      return !!decl && ts.isVariableDeclaration(decl) && !!decl.initializer && /useRouter\(/.test(decl.initializer.getText());
    }
    if (ts.isIdentifier(callee)) {
      const symbol = checker.getSymbolAtLocation(callee);
      const decl = symbol?.declarations?.[0];
      return !!decl && ts.isVariableDeclaration(decl) && !!decl.initializer && /useNavigate\(/.test(decl.initializer.getText());
    }
    return false;
  };
  if (!ts.isBlock(body)) return isNav(body as ts.Expression);
  return body.statements.length > 0 && body.statements.every((s) => ts.isExpressionStatement(s) && isNav(s.expression));
}

/** The tag, or `checkbox` / `radio` for `<input type="checkbox">`. */
function widgetTypeOf(el: ts.JsxOpeningElement | ts.JsxSelfClosingElement): string {
  const tag = el.tagName.getText();
  if (tag !== 'input') return tag;
  const type = el.attributes.properties.find((x): x is ts.JsxAttribute => ts.isJsxAttribute(x) && x.name.getText() === 'type');
  const value = type?.initializer && ts.isStringLiteral(type.initializer) ? type.initializer.text : null;
  return value === 'checkbox' || value === 'radio' ? value : tag;
}

/** Letters and digits of [text], or null when it has none (`♥`, `−`). */
function wordsOrNull(text: string | null): string | null {
  if (!text) return null;
  const words = text.replace(/[^A-Za-z0-9 ]+/g, ' ').replace(/\s+/g, ' ').trim();
  return words ? words : null;
}

const plumbing = /^(e|ev|evt|event)\.(stopPropagation|preventDefault|persist)$/;

/** `(e) => e.stopPropagation()`: event plumbing, not a user action. */
function onlyPlumbing(body: ts.Node): boolean {
  const isPlumbing = (e: ts.Expression) => {
    const x = unwrap(e);
    return ts.isCallExpression(x) && plumbing.test(x.expression.getText());
  };
  if (!ts.isBlock(body)) return isPlumbing(body as ts.Expression);
  return body.statements.length > 0 && body.statements.every((st) => ts.isExpressionStatement(st) && isPlumbing(st.expression));
}

/** Calls something other than navigation, state setters and event plumbing. */
function performsWork(body: ts.Node, checker: ts.TypeChecker): boolean {
  let found = false;
  const visit = (n: ts.Node): void => {
    if (found || (n !== body && isFunctionLike(n))) return;
    if (ts.isCallExpression(n)) {
      const callee = n.expression.getText();
      const isSetter = ts.isIdentifier(n.expression) && /^set[A-Z]/.test(callee);
      const isNavigation = onlyNavigates(n, checker);
      const isLog = /^console\./.test(callee);
      if (!isSetter && !isNavigation && !isLog && !plumbing.test(callee)) found = true;
    }
    ts.forEachChild(n, visit);
  };
  visit(body);
  return found;
}

/** The body calls a handler prop of its component (`onQuickAdd()`). */
function callsPropHandler(body: ts.Node, checker: ts.TypeChecker): boolean {
  let found = false;
  const visit = (n: ts.Node): void => {
    if (found) return;
    if (ts.isCallExpression(n)) {
      const callee = n.expression;
      const id = ts.isIdentifier(callee) ? callee : ts.isPropertyAccessExpression(callee) && /^props$/.test(callee.expression.getText()) ? callee.name : null;
      if (id && /^on[A-Z]/.test(id.text)) {
        if (!ts.isIdentifier(callee)) {
          found = true;
        } else {
          const decl = checker.getSymbolAtLocation(id)?.declarations?.[0];
          if (decl && (ts.isBindingElement(decl) || ts.isParameter(decl))) found = true;
        }
      }
    }
    if (!isFunctionLike(n)) ts.forEachChild(n, visit);
  };
  ts.forEachChild(body, visit);
  if (!ts.isBlock(body)) visit(body);
  return found;
}

/** Analyzes the React app in [root]. Throws when it is not a React app. */
export function analyze(root: string): AnalysisResult {
  return new Analyzer(loadProject(root)).run();
}
