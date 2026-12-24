// Checks that all 988 variants of the pool are different, value by value
// (build #113).
//
// Before build #113 some per-variant values repeated:
//   - storage offset (5 + (id * 9) % 38) and daily fill (11 + (id * 13) % 19)
//     repeated as a pair every 38 ids, so variant 0 and variant 38 agreed;
//   - canvas density had 13 whole-percent values walked by 47, so the strength
//     triple repeated every 39 ids and variant 0 and variant 39 agreed;
//   - audio drift had 40 millionth values and gain had 201, so each value was
//     shared by up to 25 variants;
//   - WebKit fingerprint agents skip canvas and audio on current Safari, so
//     their visitor ID was built from shared pieces (font preferences, audio
//     base latency) and two new Cellus could still come out linked.
//
// This mirrors the Swift formulas, proves every scalar and every combination
// is its own across 988 variants, checks the ranges stay inside what a real
// phone shows, and checks the two new patches and their fields are wired in.
//
//   node Tools/variants.test.mjs

import fs from 'fs';

const pool = fs.readFileSync('Silo/Models/UserAgentPool.swift', 'utf8').replace(/\r\n/g, '\n');
const fingerprint = fs.readFileSync('Silo/Web/Fingerprint.swift', 'utf8').replace(/\r\n/g, '\n');
const store = fs.readFileSync('Silo/Store/SiloStore.swift', 'utf8').replace(/\r\n/g, '\n');
const ledger = fs.readFileSync('Silo/Models/CelluLedger.swift', 'utf8').replace(/\r\n/g, '\n');
const workflow = fs.readFileSync('.github/workflows/ios.yml', 'utf8').replace(/\r\n/g, '\n');

const slots = 26;
const entries = 38;
const total = slots * entries;

const failures = [];
const fail = (message) => { failures.push(message); console.error('FAIL ' + message); };
const ok = (message) => console.log('ok   ' + message);

// --- the Swift still carries the formulas this test mirrors ------------------
const expects = [
  ['pool size', /variantsPerEntry = 26/, pool],
  ['entry count', /static let entries: \[Entry\] = \[/, pool],
  ['canvas seed', /2_000 \+ id/, pool],
  ['canvas density', /400 \+ \(id \* 457\) % 1201/, pool],
  ['canvas step', /1 \+ \(id \* 23\) % 3/, pool],
  ['canvas tint', /\(id \* 37\) % 3/, pool],
  ['text shift', /-200000 \+ \(id \* 405\) % 400001/, pool],
  ['audio seed', /4_000_000 \+ \(id \* 18_913\) % 4_000_000/, pool],
  ['audio drift', /5_000 \+ \(id \* 13_007\) % 39_019/, pool],
  ['audio gain', /-100_000 \+ \(id \* 9_301\) % 200_003/, pool],
  ['audio base latency', /5_000 \+ \(id \* 4_001\) % 15_013/, pool],
  ['storage offset', /5 \+ \(id \* 9\) % 89/, pool],
  ['storage fill', /11 \+ \(id \* 13\) % 37/, pool],
  ['density field', /let canvasDensityHundredths: Int/, pool],
  ['drift and gain fields', /let audioDriftBillionths: Int[\s\S]*let audioGainBillionths: Int/, pool],
  ['latency field', /let audioBaseLatencyMicroseconds: Int/, pool],
  ['canvas patch reads hundredths', /\\\(phone\.canvasDensityHundredths\) \/ 10000/, fingerprint],
  ['audio patch reads billionths', /\\\(phone\.audioDriftBillionths\) \/ 1000000000[\s\S]*\\\(phone\.audioGainBillionths\) \/ 1000000000/, fingerprint],
  ['font preferences patch', /private static func fontPreferencesPatch\(_ phone: UserAgentPool\.DeviceProfile\) -> String[\s\S]*getBoundingClientRect/, fingerprint],
  ['audio latency patch', /private static func audioBaseLatencyPatch\(_ phone: UserAgentPool\.DeviceProfile\) -> String[\s\S]*baseLatency/, fingerprint],
  ['store compares new canvas density', /worn\.canvasDensityHundredths == profile\.canvasDensityHundredths/, store],
  ['store compares new audio', /worn\.audioDriftBillionths == profile\.audioDriftBillionths[\s\S]*worn\.audioGainBillionths == profile\.audioGainBillionths/, store],
  ['store compares audio latency', /worn\.audioBaseLatencyMicroseconds == profile\.audioBaseLatencyMicroseconds/, store],
  ['store compares storage', /worn\.storageOffsetGB == profile\.storageOffsetGB[\s\S]*worn\.storageFillMegabytesPerDay == profile\.storageFillMegabytesPerDay/, store],
  ['ledger keeps old fields for old rows', /var canvasDensityPercent: Int[\s\S]*var canvasDensityHundredths: Int\? = nil/, ledger],
  ['ledger compares new canvas density', /row\.canvasDensityHundredths \?\? row\.canvasDensityPercent \* 100/, ledger],
  ['ledger compares new audio', /row\.audioDriftBillionths \?\? row\.audioDriftMillionths \* 1000/, ledger],
  ['ledger compares audio latency', /row\.audioBaseLatencyMicroseconds[\s\S]*?profile\.audioBaseLatencyMicroseconds/, ledger],
  ['variants self-test in CI', /node Tools\/variants\.test\.mjs/, workflow]
];
for (const [name, pattern, text] of expects) {
  if (!pattern.test(text)) { fail('the source no longer matches the ' + name + ' this test checks'); }
}
const entryCount = (pool.match(/entry\("iPhone/g) || []).length;
if (entryCount !== entries) { fail('the pool has ' + entryCount + ' iPhone entries, expected ' + entries); }
if (failures.length === 0) { ok('the Swift, store, ledger and CI match the formulas this test mirrors'); }

// Both patches must travel in the layered persona, and the old combined
// builders must be gone (build #115).
const layersSource = fingerprint.slice(fingerprint.indexOf('static func scriptLayers'), fingerprint.indexOf('private static func workerPatch'));
for (const name of ['fontPreferencesPatch', 'audioBaseLatencyPatch']) {
  const layers = fingerprint.slice(fingerprint.indexOf('static func scriptLayers'), fingerprint.indexOf('static func expectedCore'));
  if (!layers.includes(name + '(phone)')) { fail(name + ' is missing from the layered persona'); }
  else { ok(name + ' is in the layered persona'); }
}
if (/static func script\(for|static func plainScript|static func agentScript/.test(fingerprint)) {
  fail('Fingerprint.swift still has an old combined script builder');
} else {
  ok('Fingerprint.swift has no old combined script builder');
}
if (/canvasDensityPercent|audioDriftMillionths|audioGainMillionths/.test(fingerprint)) {
  fail('Fingerprint.swift still reads an old coarse variant field');
} else if (!failures.some((each) => each.includes('coarse'))) {
  ok('Fingerprint.swift reads no old coarse variant field');
}

// The worker branches have no DOM and no AudioContext, so they must not carry
// the span-rectangle or baseLatency patches.
for (const name of ['fontPreferencesPatch', 'audioBaseLatencyPatch']) {
  const workerPart = fingerprint.slice(fingerprint.indexOf('var workerParts'), fingerprint.indexOf('let workerScript'));
  if (workerPart.includes(name)) { fail(name + ' is in the worker script, where its API does not exist'); }
}

// --- the pool, mirrored ------------------------------------------------------
const canvasSeedOf = (id) => 2_000 + id;
const densityOf = (id) => 400 + (id * 457) % 1201;
const stepOf = (id) => 1 + (id * 23) % 3;
const tintOf = (id) => (id * 37) % 3;
const textShiftOf = (id) => -200000 + (id * 405) % 400001;
const audioSeedOf = (id) => 4_000_000 + (id * 18_913) % 4_000_000;
const driftOf = (id) => 5_000 + (id * 13_007) % 39_019;
const gainOf = (id) => -100_000 + (id * 9_301) % 200_003;
const latencyOf = (id) => 5_000 + (id * 4_001) % 15_013;
const storageOffsetOf = (id) => 5 + (id * 9) % 89;
const storageFillOf = (id) => 11 + (id * 13) % 37;

const scalars = [
  ['variant ID', (id) => id, 0, total - 1],
  ['canvas seed', canvasSeedOf, 2_000, 2_987],
  ['canvas density', densityOf, 400, 1600],
  ['text shift', textShiftOf, -200000, 200000],
  ['audio seed', audioSeedOf, 4_000_000, 7_999_999],
  ['audio drift', driftOf, 5_000, 44_018],
  ['audio gain', gainOf, -100_000, 100_002],
  ['audio base latency', latencyOf, 5_000, 20_012]
];

for (const [name, fn, low, high] of scalars) {
  const seen = new Map();
  for (let id = 0; id < total; id += 1) {
    const value = fn(id);
    if (value < low || value > high) {
      fail('variant ' + id + ' has a ' + name + ' of ' + value + ', outside ' + low + '..' + high);
    }
    seen.set(value, (seen.get(value) || 0) + 1);
  }
  const repeats = [...seen.entries()].filter(([, count]) => count > 1);
  if (seen.size !== total) {
    const worst = repeats.sort((a, b) => b[1] - a[1])[0];
    fail(total + ' variants share only ' + seen.size + ' ' + name + ' values (value ' + worst[0] + ' appears ' + worst[1] + ' times)');
  } else {
    ok(total + ' variants, ' + total + ' distinct ' + name + ' values, all inside ' + low + '..' + high);
  }
}

// Combinations a page reads together must also never repeat.
const combos = [
  ['canvas strength triple', (id) => densityOf(id) + '|' + stepOf(id) + '|' + tintOf(id)],
  ['canvas reading', (id) => canvasSeedOf(id) + '|' + densityOf(id) + '|' + stepOf(id) + '|' + tintOf(id)],
  ['audio reading', (id) => audioSeedOf(id) + '|' + driftOf(id) + '|' + gainOf(id)],
  ['storage pair', (id) => storageOffsetOf(id) + '|' + storageFillOf(id)],
  ['full variant signature', (id) => [
    canvasSeedOf(id), densityOf(id), stepOf(id), tintOf(id), textShiftOf(id),
    audioSeedOf(id), driftOf(id), gainOf(id), latencyOf(id),
    storageOffsetOf(id), storageFillOf(id)
  ].join('|')]
];

for (const [name, fn] of combos) {
  const seen = new Set();
  const duplicates = [];
  for (let id = 0; id < total; id += 1) {
    const key = fn(id);
    if (seen.has(key)) { duplicates.push(id); }
    seen.add(key);
  }
  if (seen.size !== total) {
    fail(total + ' variants share only ' + seen.size + ' ' + name + ' values; first repeat is variant ' + duplicates[0]);
  } else {
    ok(total + ' variants, ' + total + ' distinct ' + name + ' values');
  }
}

// The old collisions by name: these pairs used to agree and now must not.
const oldPairs = [[0, 38], [0, 39], [1, 77], [2, 78], [26, 65], [500, 540]];
for (const [a, b] of oldPairs) {
  if (combos[3][1](a) === combos[3][1](b)) { fail('storage pair still repeats for variants ' + a + ' and ' + b); }
  if (combos[0][1](a) === combos[0][1](b)) { fail('canvas strength triple still repeats for variants ' + a + ' and ' + b); }
  if (driftOf(a) === driftOf(b)) { fail('audio drift still repeats for variants ' + a + ' and ' + b); }
  if (gainOf(a) === gainOf(b)) { fail('audio gain still repeats for variants ' + a + ' and ' + b); }
  if (latencyOf(a) === latencyOf(b)) { fail('audio base latency still repeats for variants ' + a + ' and ' + b); }
}
if (!failures.some((each) => each.includes('still repeats'))) {
  ok('the old repeating pairs no longer collide');
}

// The font-preferences patch scales a span rectangle by this variant's own
// text shift, and the audio latency patch returns this variant's own latency.
if (!fingerprint.includes('var shift = \\(phone.textShiftBillionths) / 1000000000')) {
  fail('the font preferences patch does not read the unique text shift');
}
if (!fingerprint.includes('var latency = \\(phone.audioBaseLatencyMicroseconds) / 1000000')) {
  fail('the audio latency patch does not read the unique base latency');
}
if (!fingerprint.includes('var width = box.width * (1 + shift)') || !fingerprint.includes('var height = box.height * (1 + shift)')) {
  fail('the font preferences patch no longer scales the span rectangle');
}
if (!fingerprint.includes('["contentWindow", "contentDocument"].forEach') || !fingerprint.includes('install(name === "contentWindow"')) {
  fail('the font preferences patch no longer reaches spans inside a fingerprint iframe');
}

if (failures.length > 0) {
  console.error('\n' + failures.length + ' variant check(s) failed');
  process.exit(1);
}
console.log('\nALL VARIANT CHECKS PASS');
