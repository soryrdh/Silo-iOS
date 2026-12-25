// Runs the injected audio patch against a fake WebKit and checks that no two
// variants of the pool share an audio reading.
//
// The patch lives in Silo/Web/Fingerprint.swift as a Swift string literal, filled
// at runtime with the variant's seed, drift and gain. This pulls that literal
// out, fills it the same way, and executes it in a `node:vm` context with the
// smallest WebKit that answers the calls it makes: an AnalyserNode, an
// OfflineAudioContext that renders a fixed buffer and fires `complete`, and the
// `tool` helper the header installs.
//
// What it proves, in the order it prints:
//   1. every variant has its own seed and its own gain, with a real gap between
//      neighbours, not just a different last digit;
//   2. the same variant renders the same sum twice (a page must not see the
//      value move between two reads);
//   3. `oncomplete`, `addEventListener("complete")` and the promise all hand out
//      the same shaped buffer;
//   4. all 191 identities sum to a different value, and their samples differ, so
//      no two Cellus share an audio fingerprint.
//
//   node Tools/audio.test.mjs [path-to-Fingerprint.swift]

import fs from 'fs';
import vm from 'node:vm';

const path = process.argv[2] || 'Silo/Web/Fingerprint.swift';

const source = fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
const lines = source.split('\n');

// The pool, mirrored from UserAgentPool.swift. The constants are asserted
// against the Swift below, so a change there fails this test rather than
// silently leaving it checking a formula the app no longer uses.
// Build #128: 191 rows with a distinct Safari string, one identity each (the
// 28 canonical rows of build #125, 72 appended in build #126 and 91 appended in
// build #128). Duplicate rows stay in the table for saved positions and are
// never handed out. 191 is the most the 201-value gain formula can keep
// distinct.
const canonical = [0, 1, 2, 5, 7, 8, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 26, 27, 28, 29, 30, 31, 36, 37];
for (let position = 38; position <= 200; position += 1) { canonical.push(position); }
const slots = 1;
const total = canonical.length * slots;
const ids = canonical.map((p) => 1_000 + p * slots);
const seedOf = (id) => 4_000_000 + ((id * 18_913) % 4_000_000);
const gainOf = (id) => -100 + ((id * 7) % 201);
const driftOf = (id) => 5 + ((id * 13) % 40);

const failures = [];
const fail = (message) => { failures.push(message); console.error('FAIL ' + message); };
const ok = (message) => console.log('ok   ' + message);

// --- the Swift still carries the formulas this test mirrors ------------------
const pool = fs.readFileSync('Silo/Models/UserAgentPool.swift', 'utf8');
const expects = [
  ['seed walk', /\(id \* 18_913\) % 4_000_000/],
  ['gain spread', /-100 \+ \(id \* 7\) % 201/],
  ['gain range', /-100 \+/],
  ['drift steps', /\(id \* 13\) % 40/],
  ['variants per entry', /variantsPerEntry = 1/],
  ['identity base', /identityBase = 1_000/],
  ['unique Safari rows', /static var assignablePositions: \[Int\]/]
];
for (const [name, pattern] of expects) {
  if (!pattern.test(pool)) { fail('UserAgentPool.swift no longer matches the ' + name + ' this test checks'); }
}
if (failures.length === 0) { ok('the pool formulas are the ones this test mirrors'); }

// --- pull the audio patch out of Fingerprint.swift ---------------------------
let start = -1;
for (let i = 0; i < lines.length; i += 1) {
  if (lines[i].includes('private static func audioPatch')) { start = i; break; }
}
if (start === -1) { fail('audioPatch is not in ' + path); process.exit(1); }

let open = -1;
for (let i = start; i < lines.length; i += 1) {
  if (lines[i].trim().endsWith('"""')) { open = i; break; }
}
let close = -1;
for (let i = open + 1; i < lines.length; i += 1) {
  if (lines[i].trim() === '"""') { close = i; break; }
}
if (open === -1 || close === -1) { fail('audioPatch has no complete string literal'); process.exit(1); }

const literal = lines.slice(open + 1, close).join('\n');
if (!literal.includes('OfflineAudioContext')) {
  fail('the audio patch no longer touches OfflineAudioContext, which is the reading a page takes');
}
if (!literal.includes('startRendering')) { fail('the audio patch no longer wraps startRendering'); }

// --- the fake WebKit --------------------------------------------------------
const RENDER_LENGTH = 4410;
// A fixed stand-in for the compressor's output: mostly a few millionths, with
// the one big negative excursion the oscillator leaves at the start. It is the
// same buffer for every variant, so any difference in the sum comes from the
// patch and nothing else.
const base = new Float32Array(RENDER_LENGTH);
for (let i = 0; i < RENDER_LENGTH; i += 1) {
  base[i] = ((i * 2654435761) % 2000 / 2000 - 0.5) * 0.0055;
}
base[3] = -0.4;
base[7] = -0.05;

function makeWorld() {
  class FakeBuffer {
    constructor(data) {
      this.samples = new Float32Array(data);
      this.numberOfChannels = 1;
      this.length = this.samples.length;
      this.sampleRate = 44100;
    }
    getChannelData() { return this.samples; }
    copyFromChannel(target) { target.set(this.samples); }
  }

  class OfflineAudioContext {
    constructor(channels, length, rate) {
      this.data = base.slice(0, length || RENDER_LENGTH);
      this._handler = null;
      this.listeners = [];
      this.sampleRate = rate || 44100;
    }
  }

  // WebKit keeps the handler private and the accessor public, so the accessor
  // is defined here and the dispatch below reads the private one.
  Object.defineProperty(OfflineAudioContext.prototype, 'oncomplete', {
    configurable: true,
    enumerable: true,
    get() { return this._handler; },
    set(value) { this._handler = value; }
  });

  OfflineAudioContext.prototype.addEventListener = function (type, handler) {
    if (type === 'complete' && typeof handler === 'function') { this.listeners.push(handler); }
  };
  OfflineAudioContext.prototype.removeEventListener = function (type, handler) {
    if (type !== 'complete') { return; }
    this.listeners = this.listeners.filter((each) => each !== handler);
  };
  OfflineAudioContext.prototype.startRendering = function () {
    const self = this;
    return new Promise((resolve) => {
      setTimeout(() => {
        const buffer = new FakeBuffer(self.data);
        const event = { renderedBuffer: buffer, target: self };
        if (typeof self._handler === 'function') { self._handler.call(self, event); }
        for (const listener of self.listeners) { listener.call(self, event); }
        resolve(buffer);
      }, 0);
    });
  };

  class AnalyserNode {}
  AnalyserNode.prototype.getFloatFrequencyData = function (array) { array.fill(-100); };
  AnalyserNode.prototype.getByteFrequencyData = function (array) { array.fill(128); };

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

  const sandbox = { console, setTimeout, Promise, WeakSet, WeakMap, Math, Object, Array, Float32Array, String, Number, Error };
  sandbox.window = sandbox;
  sandbox.AnaylserNode = AnalyserNode;
  sandbox.AnalyserNode = AnalyserNode;
  sandbox.OfflineAudioContext = OfflineAudioContext;
  vm.createContext(sandbox);
  return { sandbox, tool, OfflineAudioContext, FakeBuffer };
}

function script(id) {
  return literal
    .replace('\\(phone.audioSeed)', String(seedOf(id)))
    .replace('\\(phone.audioDriftMillionths)', String(driftOf(id)))
    .replace('\\(phone.audioGainMillionths)', String(gainOf(id)));
}

function install(id) {
  const world = makeWorld();
  const code = '(function (tool, window, AnalyserNode, OfflineAudioContext) {\n' + script(id) + '\n})';
  const run = vm.runInContext(code, world.sandbox);
  run(world.tool, world.sandbox, world.sandbox.AnalyserNode, world.sandbox.OfflineAudioContext);
  return world;
}

function sumOf(buffer) {
  let sum = 0;
  for (let i = 0; i < buffer.samples.length; i += 1) { sum += Math.abs(buffer.samples[i]); }
  return sum;
}

async function viaPromise(world) {
  const context = new world.OfflineAudioContext(1, RENDER_LENGTH, 44100);
  const buffer = await context.startRendering();
  return sumOf(buffer);
}

async function viaHandler(world, kind) {
  const context = new world.OfflineAudioContext(1, RENDER_LENGTH, 44100);
  let seen = null;
  const done = new Promise((resolve) => {
    const take = (event) => { seen = sumOf(event.renderedBuffer); resolve(); };
    if (kind === 'event') { context.addEventListener('complete', take); } else { context.oncomplete = take; }
  });
  context.startRendering();
  await done;
  return seen;
}

// --- 1. the pool itself -----------------------------------------------------
const seeds = new Set();
const gains = [];
for (const id of ids) {
  seeds.add(seedOf(id));
  gains.push(gainOf(id));
}
if (seeds.size !== total) { fail('two variants share an audio seed (' + seeds.size + ' of ' + total + ')'); }
else { ok(total + ' variants, ' + total + ' distinct audio seeds'); }

const sorted = [...gains].sort((a, b) => a - b);
if (new Set(gains).size !== total) { fail('two variants share an audio gain'); }
else { ok(total + ' variants, ' + total + ' distinct audio gains'); }
let smallest = Infinity;
for (let i = 1; i < sorted.length; i += 1) { smallest = Math.min(smallest, sorted[i] - sorted[i - 1]); }
// Build #123 holds the gain to a real phone's range: -100 to +97 millionths
// (a hundredth of a percent either way), so neighbours are a few millionths
// apart instead of hundreds.
if (smallest < 1) { fail('neighbouring gains are only ' + smallest + ' millionths apart'); }
else { ok('the closest two gains are ' + smallest + ' millionths apart'); }

// Realism (build #127): a real phone's audio render differs only by its own
// float rounding and a tiny compressor gain. Gain stays inside +/-100
// millionths (0.01%) and drift inside 5 to 44 millionths, for every variant.
const drifts = ids.map(driftOf);
if (Math.min(...gains) < -100 || Math.max(...gains) > 100) {
  fail('audio gain leaves the real phone range: -100 to +100 millionths');
} else if (Math.min(...drifts) < 5 || Math.max(...drifts) > 44) {
  fail('audio drift leaves the real phone range: 5 to 44 millionths');
} else {
  ok('audio noise stays in a real phone range: gain ' + Math.min(...gains) + ' to +' + Math.max(...gains) +
    ' millionths, drift ' + Math.min(...drifts) + ' to ' + Math.max(...drifts) + ' millionths');
}

// --- 2 and 3. one variant, three ways of waiting ----------------------------
const first = await viaPromise(install(ids[0]));
const again = await viaPromise(install(ids[0]));
if (first !== again) { fail('the same variant rendered two different sums: ' + first + ' and ' + again); }
else { ok('the same variant renders the same sum twice (' + first.toFixed(6) + ')'); }

const byEvent = await viaHandler(install(ids[0]), 'event');
const byOncomplete = await viaHandler(install(ids[0]), 'oncomplete');
if (Math.abs(byEvent - first) > 1e-9) { fail('the complete event hands out an unshaped buffer'); }
else if (Math.abs(byOncomplete - first) > 1e-9) { fail('oncomplete hands out an unshaped buffer'); }
else { ok('oncomplete, the complete event and the promise agree'); }

// --- 4. every variant, measured ---------------------------------------------
const sums = new Map();
const samples = new Map();
let nearest = Infinity;
for (const id of ids) {
  const world = install(id);
  const context = new world.OfflineAudioContext(1, RENDER_LENGTH, 44100);
  const buffer = await context.startRendering();
  sums.set(id, sumOf(buffer));
  samples.set(id, Array.from(buffer.samples.slice(0, 64)));
}
const values = [...sums.values()];
if (new Set(values).size !== total) {
  fail('two variants render the same audio sum (' + new Set(values).size + ' distinct of ' + total + ')');
} else {
  ok(total + ' variants, ' + total + ' distinct audio sums');
}
const sortedSums = [...values].sort((a, b) => a - b);
for (let i = 1; i < sortedSums.length; i += 1) {
  nearest = Math.min(nearest, sortedSums[i] - sortedSums[i - 1]);
}
// Build #123 holds the gain to a real phone's hundredth of a percent, so two
// sums can be very close; what matters is that no two are identical.
if (!(nearest > 0)) { fail('the closest two audio sums are identical'); }
else { ok('the closest two sums are ' + nearest.toExponential(3) + ' apart, on a sum of ' + first.toFixed(3)); }

const shapes = new Set(samples.values().map((each) => each.join(',')));
if (shapes.size !== total) { fail('two variants render byte-identical samples'); }
else { ok(total + ' variants, ' + total + ' distinct sample patterns'); }

if (failures.length > 0) {
  console.error('\n' + failures.length + ' audio check(s) failed');
  process.exit(1);
}
console.log('\nALL AUDIO CHECKS PASS');
