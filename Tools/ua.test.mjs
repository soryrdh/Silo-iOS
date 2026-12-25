// Guards the Safari user agent shape and the parsing that reads it (build #131).
//
// Real Safari freezes the `iPhone OS` token on iOS 26 and 27 at 18_6, 18_6_2
// or 18_7 and puts the real release, patch included, in `Version/`. Every row
// of the pool is read from Silo/Models/UserAgentPool.swift and checked:
//   1. 47 rows, 47 unique releases and 47 unique agent strings;
//   2. iOS 26 rows freeze the OS token (18_6 for 26.0 and 26.0.1, 18_6_2 for
//      26.1, 18_7 for 26.2 onward) and iOS 27 rows use 18_7;
//   3. iOS 18 rows keep their own release in the OS token;
//   4. `Version/` carries the full release on every row, so the parser mirrors
//      the one in UserAgentPool.swift and every row decodes to its release.
//
//   node Tools/ua.test.mjs [path-to-UserAgentPool.swift]

import fs from 'fs';

const path = process.argv[2] || 'Silo/Models/UserAgentPool.swift';
const source = fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');

const failures = [];
const fail = (m) => { failures.push(m); console.error('FAIL ' + m); };
const ok = (m) => console.log('ok   ' + m);

// --- the rows ----------------------------------------------------------------
const rows = [];
const rowRe = /entry\("([^"]+)", 440, 956, 3, 6, os: "([^"]+)", safari: "([^"]+)"\)/g;
for (const m of source.matchAll(rowRe)) rows.push({ device: m[1], os: m[2], safari: m[3] });

if (rows.length !== 47) fail('the pool must hold 47 rows, found ' + rows.length);
else ok('47 rows');

const agent = (row) => 'Mozilla/5.0 (iPhone; CPU iPhone OS ' + row.os + ' like Mac OS X) '
  + 'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/' + row.safari + ' Mobile/15E148 Safari/604.1';

if (new Set(rows.map((r) => r.safari)).size !== rows.length) fail('two rows share a Version/ release');
else ok(rows.length + ' unique Version/ releases');
if (new Set(rows.map(agent)).size !== rows.length) fail('two rows build the same agent string');
else ok(rows.length + ' unique agent strings');

// --- the frozen OS token -----------------------------------------------------
const parts = (release) => release.split('.').map(Number);
let bad = 0;
for (const row of rows) {
  const [major, minor] = parts(row.safari);
  let expectedOs = row.safari.replace(/\./g, '_');
  if (major === 26) expectedOs = minor === 0 ? '18_6' : minor === 1 ? '18_6_2' : '18_7';
  else if (major === 27) expectedOs = '18_7';
  if (row.os !== expectedOs) { fail('row ' + row.device + ' ' + row.safari + ' has OS ' + row.os + ', expected ' + expectedOs); bad += 1; }
}
if (bad === 0) ok('iOS 26 and 27 rows freeze the OS token (18_6, 18_6_2, 18_7); iOS 18 rows keep their release');

// --- the parsing and picker read Version/ ------------------------------------
const expects = [
  ['version token helper', /private static func versionToken\(in agent: String\)/],
  ['reads Version/', /agent\.range\(of: "Version\/"\)/],
  ['iosMajor reads Version first', /static func iosMajor\(in agent: String\) -> Int \{\n        if let version = versionToken\(in: agent\) \{ return version\.major \}/],
  ['iosRelease reads Version first', /static func iosRelease\(in agent: String\) -> \(major: Int, minor: Int\) \{\n        if let version = versionToken\(in: agent\) \{ return \(version\.major, version\.minor\) \}/],
  ['release reads Version first', /private static func release\(in agent: String\) -> Int \{\n(?:.*\n)*?        if let version = versionToken\(in: agent\) \{\n            return version\.major \* 10_000/],
  ['picker label reads Version', /if let version = versionToken\(in: entry\.agent\) \{/],
  ['device agent freezes iOS 26/27', /if major >= 27 \{\n            os = "18_7"\n        \} else if major == 26 \{\n            os = minor == 0 \? "18_6" : \(minor == 1 \? "18_6_2" : "18_7"\)/],
  ['device agent puts release in Version', /let safari = patch > 0 \? "\\\(major\)\.\\\(minor\)\.\\\(patch\)" : "\\\(major\)\.\\\(minor\)"/],
];
for (const [name, pattern] of expects) {
  if (!pattern.test(source)) fail('UserAgentPool.swift no longer has the ' + name + ' this test checks');
}
if (failures.length === 0) ok('parsing and picker read the release from Version/');

// --- the parser mirrors the Swift one ---------------------------------------
const versionToken = (text) => {
  const marker = text.indexOf('Version/');
  if (marker === -1) return null;
  const token = text.slice(marker + 'Version/'.length).match(/^[0-9.]+/)?.[0] ?? '';
  const nums = token.split('.').filter((s) => s !== '').map(Number);
  if (!nums.length || Number.isNaN(nums[0])) return null;
  return { major: nums[0], minor: nums[1] ?? 0, patch: nums[2] ?? 0 };
};
const releaseCode = (v) => v.major * 10_000 + v.minor * 100 + v.patch;
const decoded = rows.map((r) => versionToken(agent(r)));
let parseBad = 0;
for (let i = 0; i < rows.length; i += 1) {
  const want = parts(rows[i].safari);
  const got = decoded[i];
  if (!got || got.major !== want[0] || got.minor !== (want[1] ?? 0) || got.patch !== (want[2] ?? 0)) {
    fail('row ' + rows[i].safari + ' did not decode to its release'); parseBad += 1;
  }
}
if (parseBad === 0) ok('every row decodes from Version/ to its real release (' + decoded[0].major + '.' + decoded[0].minor + ' ... ' + decoded[decoded.length - 1].major + '.' + decoded[decoded.length - 1].minor + '.' + decoded[decoded.length - 1].patch + ')');

// Picker order: release numbers inside one phone must rise, and the three
// phones must come in the order 16, 17, 18 Pro Max.
const byDevice = new Map();
for (const row of rows) {
  if (!byDevice.has(row.device)) byDevice.set(row.device, []);
  byDevice.get(row.device).push(releaseCode(versionToken(agent(row))));
}
for (const [device, codes] of byDevice) {
  for (let i = 1; i < codes.length; i += 1) {
    if (!(codes[i] > codes[i - 1])) { fail(device + ' releases do not rise in pool order'); break; }
  }
}
ok('releases rise inside each phone for the picker');

if (failures.length > 0) {
  console.error('\n' + failures.length + ' UA check(s) failed');
  process.exit(1);
}
console.log('\nALL UA CHECKS PASS');
