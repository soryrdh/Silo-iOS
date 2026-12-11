// Parses every JavaScript string Cellu injects into a page.
//
// The layer is built at runtime from Swift string literals in
// Silo/Web/Fingerprint.swift, so a typo inside one of them compiles and ships,
// and only shows up as a broken patch on a page. This reads the file, pulls out
// every multi-line literal, fills the Swift interpolations with a number, closes
// the helper function the way Fingerprint.assemble does, and compiles each one.
// Nothing is executed: this is a syntax check.
//
//   node Tools/check-injected-js.mjs [path-to-Fingerprint.swift]

import fs from 'fs';

const path = process.argv[2] || 'Silo/Web/Fingerprint.swift';

let source;
try {
  source = fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
} catch (error) {
  console.error('cannot read ' + path + ': ' + error.message);
  process.exit(1);
}

// vm.Script reports the line of a syntax error; Function() does not.
let compile;
try {
  const vm = await import('node:vm');
  compile = (code) => new vm.Script(code, { filename: 'injected.js' });
} catch (error) {
  compile = (code) => Function(code);
}

const lines = source.split('\n');
const blocks = [];
let open = null;

for (let i = 0; i < lines.length; i += 1) {
  const line = lines[i];
  const trimmed = line.trim();

  if (open === null) {
    if (trimmed.endsWith('"""')) {
      open = { line: i + 1, body: [] };
      const head = trimmed.slice(0, trimmed.length - 3);
      // A literal opened as "return """" starts with the keyword, not with JavaScript.
      if (head !== '' && !head.trim().endsWith('return')) { open.body.push(head); }
    }
    continue;
  }

  if (trimmed === '"""') {
    blocks.push(open);
    open = null;
    continue;
  }

  open.body.push(line);
}

if (open !== null) {
  console.error(path + ':' + open.line + ': a string literal is never closed');
  process.exit(1);
}

if (blocks.length === 0) {
  console.error(path + ': no injected script found; the reader is out of date');
  process.exit(1);
}

// A Swift interpolation, but not the "\(" inside a JavaScript regex.
const interpolation = /(?<!\\)\\\([^()]*\)/g;
const leftover = /(?<!\\)\\\(/;
let failures = 0;
let checked = 0;

for (const block of blocks) {
  let code = block.body.join('\n');
  // header() opens the helper function and assemble() closes it, so that one
  // literal arrives without its own end.
  if (!code.trimEnd().endsWith('})();')) {
    code += '\n})();';
  }

  const fixed = code.replace(interpolation, '0');
  if (leftover.test(fixed)) {
    failures += 1;
    console.error(path + ':' + block.line + ': an interpolation this check cannot read');
    continue;
  }
  if (fixed.trim() === '') { continue; }
  checked += 1;

  try {
    compile(fixed);
  } catch (error) {
    failures += 1;
    const message = String(error.message).split('\n')[0];
    console.error(path + ':' + block.line + ': ' + message);
    const where = String(error.stack || '').match(/injected\.js:(\d+)/);
    if (where) {
      const line = Number(where[1]);
      const text = fixed.split('\n')[line - 1];
      if (text) { console.error('  line ' + line + ': ' + text.trim()); }
    }
  }
}

if (failures > 0) {
  console.error(failures + ' injected script(s) do not parse');
  process.exit(1);
}

console.log('injected JavaScript parses: ' + checked + ' script(s) in ' + path);
