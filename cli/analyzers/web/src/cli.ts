#!/usr/bin/env node
import { analyze } from './analyzer.js';

// Usage: pathwise-web-analyzer <project folder>
// Writes the analysis report as JSON to stdout; errors go to stderr.
const root = process.argv[2] ?? '.';
try {
  process.stdout.write(`${JSON.stringify(analyze(root))}\n`);
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`);
  process.exitCode = 1;
}
