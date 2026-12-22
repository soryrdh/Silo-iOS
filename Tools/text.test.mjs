// Runs the injected text-metrics patch against a fake TextMetrics and checks
// that every variant of the pool scales `measureText` by its own tiny amount.
//
// The patch lives in Silo/Web/Fingerprint.swift as a Swift string literal, filled
// at runtime with the variant's shift in billionths. This pulls that literal
// out, fills it the same way, and executes it in a `node:vm` context with the
// smallest TextMetrics that answers the getters the patch replaces.
//
// It proves, in the order it prints:
//   1. all 988 variants get a shift inside ±200,000 billionths (±0.02%), and no
//      two variants share one;
//   2. `measureText` numbers move by exactly that shift, and stay the same when
//      a page reads them twice;
//   3. a zero metric stays zero;
//   4. the getter prints as a native `get width` function;
//   5. every page script carries the patch (checked by isolation-check.sh).
//
//   node Tools/text.test.mjs [path-to-Fingerprint.swift]

import fs from 'fs';
import vm from 'node:vm';

const path = process.argv[2] || 'Silo/Web/Fingerprint.swift';
const source = fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
const lines = source.split('\n');

// The pool, mirrored from UserAgentPool.swift. The constants are asserted
// against the Swift below, so a change there fails this test rather than
// silently leaving it checking a formula the app no longer uses.
const slots = 26;
const entries = 38;
const total = slots * entries;
const shiftOf = (id) => -200000 + (id * 405) % 400001;

const failures = [];
const fail = (message) => { failures.push(message); console.error('FAIL ' + message); };
const ok = (message) => console.log('ok   ' + message);

// --- the Swift still carries the formulas this test mirrors ------------------
const pool = fs.readFileSync('Silo/Models/UserAgentPool.swift', 'utf8');
const expects = [
  ['text shift range', /-200000 \+ \(id \* 405\) % 400001/],
  ['text shift field', /let textShiftBillionths: Int/],
  ['variants per entry', /variantsPerEntry = 26/]
];
for (const [name, pattern] of expects) {
  if (!pattern.test(pool)) { fail('UserAgentPool.swift no longer matches the ' + name + ' this test checks'); }
}
if (failures.length === 0) { ok('the pool formulas are the ones this test mirrors'); }

// 1. Every variant has its own shift inside the range a real phone shows.
const shifts = new Set();
const shiftRange = [-200000, 200000];
for (let id = 0; id < total; id += 1) {
  const shift = shiftOf(id);
  shifts.add(shift);
  if (shift < shiftRange[0] || shift > shiftRange[1]) {
    fail('variant ' + id + ' has a text shift of ' + shift + ' billionths, outside ±200,000');
  }
}
if (shifts.size !== total) { fail(total + ' variants share only ' + shifts.size + ' text shifts'); }
else { ok(total + ' variants, ' + total + ' distinct text shifts, all inside ±200,000 billionths (±0.02%)'); }

// --- pull the text patch out of Fingerprint.swift -----------------------------
let start = -1;
for (let i = 0; i < lines.length; i += 1) {
  if (lines[i].includes('private static func textPatch')) { start = i; break; }
}
if (start === -1) { fail('textPatch is not in ' + path); process.exit(1); }
let open = -1;
for (let i = start; i < lines.length; i += 1) {
  if (lines[i].trim().endsWith('"""')) { open = i; break; }
}
let close = -1;
for (let i = open + 1; i < lines.length; i += 1) {
  if (lines[i].trim() === '"""') { close = i; break; }
}
if (open === -1 || close === -1) { fail('textPatch has no complete string literal'); process.exit(1); }
const literal = lines.slice(open + 1, close).join('\n');
if (!literal.includes('TextMetrics.prototype')) { fail('the text patch no longer reads TextMetrics.prototype'); }

// --- the fake TextMetrics -----------------------------------------------------
const native = {
  width: 100,
  actualBoundingBoxLeft: -2,
  actualBoundingBoxRight: 102,
  actualBoundingBoxAscent: 10,
  actualBoundingBoxDescent: 2,
  fontBoundingBoxAscent: 12,
  fontBoundingBoxDescent: 3
};
const names = Object.keys(native);

function world(values) {
  class TextMetrics {}
  for (const name of names) {
    Object.defineProperty(TextMetrics.prototype, name, {
      get() { return values[name]; },
      configurable: true,
      enumerable: true
    });
  }
  const masked = [];
  const tool = {
    mask(fn, name, length) { masked.push({ fn, name, length }); return fn; }
  };
  const sandbox = { Object, isFinite, TextMetrics, tool };
  vm.createContext(sandbox);
  return { sandbox, TextMetrics, masked };
}

function install(id) {
  const w = world(native);
  const code = literal.replace('\\(phone.textShiftBillionths)', String(shiftOf(id)));
  vm.runInContext(code, w.sandbox);
  return w;
}

function measure(w) {
  const m = new w.TextMetrics();
  const out = {};
  for (const name of names) { out[name] = m[name]; }
  return out;
}

// 2. Every metric moves by the variant's own shift, and the same read gives the
//    same number twice.
let mismatched = null;
for (let id = 0; id < total && mismatched === null; id += 1) {
  const w = install(id);
  const first = measure(w);
  const second = measure(w);
  const factor = 1 + shiftOf(id) / 1000000000;
  for (const name of names) {
    const wanted = native[name] * factor;
    if (first[name] !== second[name] || Math.abs(first[name] - wanted) > 1e-9) {
      mismatched = 'variant ' + id + ' ' + name + ' = ' + first[name] + ', wanted ' + wanted;
      break;
    }
  }
}
if (mismatched) { fail(mismatched); }
else { ok('every variant scales width and bounding boxes by its own shift, stable on a second read'); }

// 3. A zero metric stays zero.
{
  const zeros = {};
  for (const name of names) { zeros[name] = 0; }
  const w = world(zeros);
  vm.runInContext(literal.replace('\\(phone.textShiftBillionths)', String(shiftOf(137))), w.sandbox);
  const out = measure(w);
  if (names.some((name) => out[name] !== 0)) { fail('a zero metric no longer reads 0'); }
  else { ok('zero metrics stay zero'); }
}

// 4. Every replaced getter still calls itself "get <name>".
{
  const w = install(3);
  const got = w.masked.map((entry) => entry.name);
  const missing = names.map((name) => 'get ' + name).filter((name) => !got.includes(name));
  if (missing.length > 0) { fail('native getter names missing: ' + missing.join(', ')); }
  else { ok('the seven metric getters keep their native names'); }
}

if (failures.length > 0) {
  console.error('\n' + failures.length + ' text check(s) failed');
  process.exit(1);
}
console.log('\nALL TEXT CHECKS PASS');
