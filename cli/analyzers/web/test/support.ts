import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { analyze } from '../src/analyzer.js';
import type { AnalysisResult } from '../src/model.js';

/** Writes [files] into a temp React project and analyzes it. */
export function analyzeFiles(
  files: Record<string, string>,
  dependencies: Record<string, string> = { react: '^19.0.0', next: '^16.0.0' },
): AnalysisResult {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pathwise-web-'));
  try {
    fs.writeFileSync(path.join(root, 'package.json'), JSON.stringify({ name: 'app', dependencies }));
    fs.writeFileSync(
      path.join(root, 'tsconfig.json'),
      JSON.stringify({ compilerOptions: { jsx: 'preserve', strict: true, baseUrl: '.', paths: { '@/*': ['./*'] } } }),
    );
    for (const [rel, content] of Object.entries(files)) {
      const file = path.join(root, rel);
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, content);
    }
    return analyze(root);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

export const viteDeps = { react: '^19.0.0', 'react-router-dom': '^7.0.0' };

export const examples = path.resolve(__dirname, '../../../../sdk/web/examples');
