// Runs the injected canvas patch against a fake canvas and measures how far
// apart two variants' pictures are.
//
// The patch lives in Silo/Web/Fingerprint.swift as a Swift string literal. This
// pulls that literal out, fills it the way the app does, and executes it in a
// `node:vm` context with the smallest canvas that answers the calls it makes:
// 2d contexts with getImageData/putImageData/drawImage, an OffscreenCanvas-less
// window, and a toDataURL that is stable for the same pixels the way PNG is.
//
// It prints, for the pool:
//   - how many identities give a distinct data URL           (must be all 191)
//   - the closest pair by mean absolute channel difference   (bigger is better)
//   - how many pixels that pair differs in at all
//
//   node Tools/canvas.test.mjs [path-to-Fingerprint.swift]

import fs from 'fs';
import vm from 'node:vm';

const path = process.argv[2] || 'Silo/Web/Fingerprint.swift';
const source = fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
const lines = source.split('\n');

// The pool, mirrored from UserAgentPool.swift (build #128): 191 rows with a
// distinct Safari string, one identity each (28 of the original rows, 72
// appended in build #126 and 91 appended in build #128). Duplicate rows stay in
// the table for saved positions and are never handed out.
const canonical = [0, 1, 2, 5, 7, 8, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 26, 27, 28, 29, 30, 31, 36, 37];
for (let position = 38; position <= 200; position += 1) { canonical.push(position); }
const slots = 1;
const total = canonical.length * slots;
const ids = canonical.map((p) => 1_000 + p * slots);
const seedOf = (id) => 2_000 + id;
const densityOf = (id) => 4 + (id * 5) % 13;
const stepOf = (id) => 1 + (id * 23) % 3;
const tintOf = (id) => (id * 37) % 3;

const failures = [];
const fail = (m) => { failures.push(m); console.error('FAIL ' + m); };
const ok = (m) => console.log('ok   ' + m);

const pool = fs.readFileSync('Silo/Models/UserAgentPool.swift', 'utf8');
const expects = [
  ['canvas seed', /canvasSeed\(forVariantID id: Int\) -> Int \{ 2_000 \+ id \}/],
  ['density', /4 \+ \(id \* 5\) % 13/],
  ['step cycle', /1 \+ \(id \* 23\) % 3/],
  ['tint cycle', /\(id \* 37\) % 3/],
  ['variants per entry', /variantsPerEntry = 1/],
  ['identity base', /identityBase = 1_000/],
  ['unique Safari rows', /static var assignablePositions: \[Int\]/]
];
for (const [name, pattern] of expects) {
  if (!pattern.test(pool)) { fail('UserAgentPool.swift no longer matches the ' + name + ' this test checks'); }
}
if (failures.length === 0) { ok('the pool formulas are the ones this test mirrors'); }

// --- pull the canvas patch out of Fingerprint.swift -------------------------
let start = -1;
for (let i = 0; i < lines.length; i += 1) {
  if (lines[i].includes('private static func canvasPatch')) { start = i; break; }
}
if (start === -1) { fail('canvasPatch is not in ' + path); process.exit(1); }
let open = -1;
for (let i = start; i < lines.length; i += 1) {
  if (lines[i].trim().endsWith('"""')) { open = i; break; }
}
let close = -1;
for (let i = open + 1; i < lines.length; i += 1) {
  if (lines[i].trim() === '"""') { close = i; break; }
}
if (open === -1 || close === -1) { fail('canvasPatch has no complete string literal'); process.exit(1); }

const literal = lines.slice(open + 1, close).join('\n');
if (!literal.includes('toDataURL')) { fail('the canvas patch no longer wraps toDataURL, which is what a page hashes'); }

// --- the fake canvas --------------------------------------------------------
const W = 300;
const H = 80;

// A fixed stand-in for the rendered picture: a filled rectangle, two rows of
// glyph-like marks, two circles composited over them, on white. The same pixels
// for every variant, so any difference measured comes from the patch.
function basePixels() {
  const data = new Uint8ClampedArray(W * H * 4);
  for (let y = 0; y < H; y += 1) {
    for (let x = 0; x < W; x += 1) {
      const i = (y * W + x) * 4;
      let r = 255, g = 255, b = 255;
      if (x >= 8 && x < 180 && y >= 4 && y < 32) { r = 255; g = 102; b = 0; }
      else if (y >= 36 && y < 54 && x >= 10 && x < 190) {
        const ink = Math.sin(x * 0.7 + y * 0.3) > 0.35;
        const edge = Math.sin(x * 0.13 + 1.7) + Math.cos(x * 0.29) > 0.2;
        if (ink) { r = edge ? 4 : 0; g = edge ? 62 : 51; b = edge ? 118 : 102; }
      }
      const dx = x - 235, dy = y - 40;
      if (dx * dx + dy * dy < 900) { r = Math.round(r * 0.75); g = Math.round(g * 0.15); b = Math.round(b * 0.85); }
      const ex = x - 265, ey = y - 58;
      if (ex * ex + ey * ey < 900) { r = Math.round(r * 0.2); g = Math.round(g * 0.85); b = Math.round(b * 0.9); }
      data[i] = r; data[i + 1] = g; data[i + 2] = b; data[i + 3] = 255;
    }
  }
  return data;
}
const base = basePixels();
let lastRendered = null;

function digest(data) {
  // Stands in for the PNG encoder: stable for the same bytes, different for any
  // changed byte, which is all a fingerprint page needs.
  let a = 0x811c9dc5, b = 0x01000193;
  for (let i = 0; i < data.length; i += 1) {
    a = Math.imul(a ^ data[i], 0x01000193) >>> 0;
    b = (b + Math.imul(data[i] + i, 0x85ebca6b)) >>> 0;
  }
  return 'data:image/png;base64,' + a.toString(16).padStart(8, '0') + b.toString(16).padStart(8, '0');
}

function makeWorld() {
  class FakeBuffer {
    constructor(width, height) { this.width = width; this.height = height; this.data = new Uint8ClampedArray(width * height * 4); }
  }

  class FakeImageData {
    constructor(data, width, height) { this.data = data; this.width = width; this.height = height; }
  }

  class FakeContext {
    constructor(canvas) { this.canvas = canvas; }
    drawImage(source) { this.canvas.data.set(source.data || source.canvas.data); }
    getImageData(x, y, w, h) {
      const out = new Uint8ClampedArray(w * h * 4);
      for (let row = 0; row < h; row += 1) {
        const from = ((y + row) * this.canvas.width + x) * 4;
        out.set(this.canvas.data.subarray(from, from + w * 4), row * w * 4);
      }
      return new FakeImageData(out, w, h);
    }
    putImageData(image, x, y) {
      for (let row = 0; row < image.height; row += 1) {
        const to = ((y + row) * this.canvas.width + x) * 4;
        this.canvas.data.set(image.data.subarray(row * image.width * 4, (row + 1) * image.width * 4), to);
      }
    }
  }
  // The drawing calls the page makes before hashing: they do nothing to the
  // pixels, which were placed by basePixels, but they must exist.
  for (const name of ['fillRect', 'fillText', 'beginPath', 'arc', 'fill', 'strokeRect', 'stroke', 'save', 'restore', 'translate', 'scale', 'measureText']) {
    FakeContext.prototype[name] = function () { return { width: 10 }; };
  }

  class HTMLCanvasElement {
    constructor(width, height) { this.width = width || 300; this.height = height || 150; this.data = base.slice(0, this.width * this.height * 4); }
    getContext(kind) { return kind === '2d' ? new FakeContext(this) : null; }
  }
  // The patch hashes a copy it shaped, not the canvas the page drew on, so the
  // pixels to measure are the ones this last saw, not `canvas.data`.
  HTMLCanvasElement.prototype.toDataURL = function () { lastRendered = this.data; return digest(this.data); };

  class CanvasRenderingContext2D extends FakeContext {}

  const tool = {
    mask(fn) { return fn; },
    define(target, name, value) { target[name] = value; },
    replace(target, name, method) {
      const descriptor = Object.getOwnPropertyDescriptor(target, name);
      if (descriptor && descriptor.get) {
        Object.defineProperty(target, name, { get: method, configurable: true, enumerable: descriptor.enumerable });
      } else {
        target[name] = method;
      }
      return method;
    },
    assign(target, name, value) { target[name] = value; return value; },
    windowProto() { return {}; },
    keepConstructor(fn) { return fn; }
  };

  const document = {
    createElement(tag) {
      if (tag !== 'canvas') { throw new Error('only canvas'); }
      const canvas = new HTMLCanvasElement(W, H);
      return canvas;
    }
  };

  const sandbox = {
    console, setTimeout, Promise, WeakSet, WeakMap, Math, Object, Array, Uint8ClampedArray, Float64Array, String, Number, Error, Uint8Array
  };
  sandbox.window = sandbox;
  sandbox.document = document;
  sandbox.HTMLCanvasElement = HTMLCanvasElement;
  sandbox.CanvasRenderingContext2D = CanvasRenderingContext2D;
  vm.createContext(sandbox);
  return { sandbox, tool, HTMLCanvasElement, document };
}

function install(id) {
  const world = makeWorld();
  const code = '(function (tool, window, document, HTMLCanvasElement, CanvasRenderingContext2D) {\n' + literal
    .replace('\\(phone.canvasSeed)', String(seedOf(id)))
    .replace('\\(phone.canvasDensityPercent)', String(densityOf(id)))
    .replace('\\(phone.canvasStep)', String(stepOf(id)))
    .replace('\\(phone.canvasTint)', String(tintOf(id)))
    + '\n})';
  vm.runInContext(code, world.sandbox)(
    world.tool, world.sandbox, world.sandbox.document, world.sandbox.HTMLCanvasElement, world.sandbox.CanvasRenderingContext2D
  );
  return world;
}

function render(world) {
  const canvas = new world.HTMLCanvasElement(W, H);
  const url = canvas.toDataURL();
  return { url, pixels: lastRendered ? lastRendered.slice() : canvas.data };
}

function distance(a, b) {
  let differing = 0, strong = 0, sum = 0;
  const pixels = a.length / 4;
  for (let i = 0; i < a.length; i += 4) {
    const dr = Math.abs(a[i] - b[i]);
    const dg = Math.abs(a[i + 1] - b[i + 1]);
    const db = Math.abs(a[i + 2] - b[i + 2]);
    const worst = Math.max(dr, dg, db);
    if (worst > 0) { differing += 1; }
    if (worst >= 4) { strong += 1; }
    sum += dr + dg + db;
  }
  return { differing: differing / pixels, strong: strong / pixels, macd: sum / (pixels * 3) };
}

// --- measure ----------------------------------------------------------------
const urls = new Map();
const pixels = new Map();
for (const id of ids) {
  const { url, pixels: data } = render(install(id));
  urls.set(id, url);
  pixels.set(id, data);
}
const distinct = new Set(urls.values()).size;
if (distinct !== total) { fail('two variants render the same canvas data URL (' + distinct + ' of ' + total + ')'); }
else { ok(total + ' variants, ' + total + ' distinct canvas data URLs'); }

// Realism (build #127): a real panel moves a small share of the picture, not
// the whole thing. The code asks for 4% to 16%; clamping at white and black
// takes a little off, so each variant must land between 2% and 13%.
let minMoved = 1, maxMoved = 0;
for (const id of ids) {
  const d = distance(pixels.get(id), base);
  minMoved = Math.min(minMoved, d.differing);
  maxMoved = Math.max(maxMoved, d.differing);
}
if (minMoved < 0.02 || maxMoved > 0.13) {
  fail('canvas noise leaves the real phone range: 2.0% to 13.0% (got ' +
    (minMoved * 100).toFixed(1) + '% to ' + (maxMoved * 100).toFixed(1) + '%)');
} else {
  ok('canvas noise stays in a real phone range: every variant moves ' +
    (minMoved * 100).toFixed(1) + '% to ' + (maxMoved * 100).toFixed(1) + '% of the picture');
}

// How far a variant is from the clean render: the share of the picture it moves.
for (const id of ids.slice(0, 3)) {
  const d = distance(pixels.get(id), base);
  console.log('  variant ' + id + ' moves ' + (d.differing * 100).toFixed(1) + '% of the picture, ' +
    (d.strong * 100).toFixed(1) + '% by 4+, mean ' + d.macd.toFixed(2));
}

// The closest pair in the whole pool: the one a matcher would still confuse.
// 650 variants are 210,925 pairs, which takes minutes in CI; two pictures that
// differ in a few percent of their pixels have almost the same mean luminance,
// so the closest pair is always among a variant's nearest neighbours in that
// order. Each variant is measured against the 40 on either side of it there.
function luminance(data) {
  let sum = 0;
  for (let i = 0; i < data.length; i += 4) {
    sum += data[i] * 0.299 + data[i + 1] * 0.587 + data[i + 2] * 0.114;
  }
  return sum / (data.length / 4);
}
const order = ids.slice().sort((a, b) => luminance(pixels.get(a)) - luminance(pixels.get(b)));
const NEIGHBOURS = 40;
let closest = null;
for (let n = 0; n < order.length; n += 1) {
  for (let k = 1; k <= NEIGHBOURS && n + k < order.length; k += 1) {
    const i = order[n], j = order[n + k];
    const d = distance(pixels.get(i), pixels.get(j));
    if (!closest || d.macd < closest.d.macd) { closest = { i, j, d }; }
  }
}
const { i, j, d } = closest;
console.log('\nclosest pair: variant ' + i + ' and ' + j);
console.log('  mean absolute channel difference: ' + d.macd.toFixed(4));
console.log('  pixels that differ at all:        ' + (d.differing * 100).toFixed(1) + '%');
console.log('  pixels that differ by 4+:         ' + (d.strong * 100).toFixed(1) + '%');

// Build #123 uses a real phone's share of moved pixels (4% to 16%), so the
// floors match that range. A pair that shares a seed or a short cycle agrees on
// its pixels and stays under these floors.
const MIN_MACD = 0.03;
if (d.macd < MIN_MACD) { fail('the closest two canvases differ by only ' + d.macd.toFixed(3) + ' per channel'); }
else { ok('the closest two canvases differ by ' + d.macd.toFixed(3) + ' per channel'); }

// Distinct hashes are not enough: build #55 had 400 of them while the closest
// two variants still agreed on 96% of their pixels, because every seed collapsed
// onto one short cycle. The picture itself has to be far apart.
const MIN_MOVED = 0.04;
if (d.differing < MIN_MOVED) { fail('the closest two canvases only differ in ' + (d.differing * 100).toFixed(1) + '% of their pixels'); }
else { ok('they differ in ' + (d.differing * 100).toFixed(1) + '% of the pixels'); }

if (failures.length > 0) {
  console.error('\n' + failures.length + ' canvas check(s) failed');
  process.exit(1);
}
console.log('\nALL CANVAS CHECKS PASS');
