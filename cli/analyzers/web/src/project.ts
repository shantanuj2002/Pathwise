import fs from 'node:fs';
import path from 'node:path';
import ts from 'typescript';

export type Framework = 'nextjs' | 'react-router' | 'react';

export type WebProject = {
  root: string;
  framework: Framework;
  /** Source files to analyze, absolute. */
  files: string[];
  excludedCount: number;
  program: ts.Program;
  checker: ts.TypeChecker;
};

const ignoredDirs = new Set([
  'node_modules',
  '.next',
  '.git',
  'dist',
  'build',
  'out',
  'coverage',
  '.turbo',
  '.vercel',
  '.pathwise',
  'public',
]);
const sourceExtensions = /\.(tsx|ts|jsx|js|mjs)$/;
const excludedFile =
  /(\.d\.ts$)|(\.(test|spec|stories)\.[jt]sx?$)|(^|\/)(next|vite|vitest|tailwind|postcss|eslint|jest|playwright)\.config\.[cm]?[jt]s$|(^|\/)__tests__\//;

/** Reads `package.json` and decides which framework the app uses. */
export function detectFramework(root: string): Framework | null {
  const file = path.join(root, 'package.json');
  if (!fs.existsSync(file)) return null;
  const pkg = JSON.parse(fs.readFileSync(file, 'utf8')) as Record<string, Record<string, string> | undefined>;
  const deps = { ...pkg.dependencies, ...pkg.devDependencies };
  if (!deps.react) return null;
  if (deps.next) return 'nextjs';
  if (deps['react-router-dom'] || deps['react-router'] || deps['@tanstack/react-router']) return 'react-router';
  return 'react';
}

function walk(dir: string, root: string, out: string[], excluded: { count: number }): void {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (entry.name.startsWith('.') && entry.isDirectory()) continue;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      if (!ignoredDirs.has(entry.name)) walk(full, root, out, excluded);
    } else if (sourceExtensions.test(entry.name)) {
      const rel = toPosix(path.relative(root, full));
      if (excludedFile.test(rel)) {
        excluded.count++;
      } else {
        out.push(full);
      }
    }
  }
}

export function toPosix(p: string): string {
  return p.split(path.sep).join('/');
}

/** Finds the source files and builds a TypeScript program over them. */
export function loadProject(root: string): WebProject {
  const absRoot = path.resolve(root);
  const framework = detectFramework(absRoot);
  if (!framework) {
    throw new Error(`${absRoot} is not a React app (no package.json with "react" in its dependencies).`);
  }
  const files: string[] = [];
  const excluded = { count: 0 };
  walk(absRoot, absRoot, files, excluded);
  files.sort();

  let options: ts.CompilerOptions = {
    allowJs: true,
    jsx: ts.JsxEmit.Preserve,
    target: ts.ScriptTarget.ES2022,
    module: ts.ModuleKind.ESNext,
    moduleResolution: ts.ModuleResolutionKind.Bundler,
    skipLibCheck: true,
    noEmit: true,
  };
  const configPath = ts.findConfigFile(absRoot, ts.sys.fileExists, 'tsconfig.json');
  if (configPath && path.dirname(configPath) === absRoot) {
    const read = ts.readConfigFile(configPath, ts.sys.readFile);
    if (!read.error) {
      const parsed = ts.parseJsonConfigFileContent(read.config, ts.sys, absRoot);
      options = { ...parsed.options, allowJs: true, noEmit: true, skipLibCheck: true };
      delete options.plugins;
    }
  }
  const program = ts.createProgram({ rootNames: files, options });
  return { root: absRoot, framework, files, excludedCount: excluded.count, program, checker: program.getTypeChecker() };
}
