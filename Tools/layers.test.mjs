// Static checks for build #114: independent persona layers, the seal script,
// and fail-closed paths that never fall back to the real phone.
//
//   node Tools/layers.test.mjs

import fs from 'fs';

const read = (path) => fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
const fingerprint = read('Silo/Web/Fingerprint.swift');
const installer = read('Silo/Web/ScriptInstaller.swift');
const browser = read('Silo/Web/BrowserModel.swift');
const surface = read('Silo/Web/Surface.swift');
const storageRunner = read('Silo/Store/CelluSiteStorageRunner.swift');
const trustpilot = read('Silo/Store/TrustpilotReader.swift');
const selfCheck = read('Silo/Web/SelfCheck.swift');
const workflow = read('.github/workflows/ios.yml');

const failures = [];
const fail = (message) => { failures.push(message); console.error('FAIL ' + message); };
const ok = (message) => console.log('ok   ' + message);
const need = (text, pattern, message) => { if (!pattern.test(text)) { fail(message); } };
const forbid = (text, pattern, message) => { if (pattern.test(text)) { fail(message); } };

// --- layers and seal --------------------------------------------------------
need(fingerprint, /static func scriptLayers\(for silo: Silo\) -> \[String\]/, 'Fingerprint.swift has no scriptLayers');
forbid(fingerprint, /static func script\(for silo: Silo\)/, 'Fingerprint.swift still has the old combined script builder');
forbid(fingerprint, /static func plainScript\(for silo: Silo\)/, 'Fingerprint.swift still has the old plain builder');
forbid(fingerprint, /static func agentScript\(for silo: Silo\)/, 'Fingerprint.swift still has the old agent builder');
forbid(browser, /private func script\(for presentation: Presentation\)/, 'BrowserModel still has the old script(for:) dispatch');
forbid(browser, /Fingerprint\.script\(for:|Fingerprint\.plainScript|Fingerprint\.agentScript/, 'BrowserModel still calls an old script builder');
need(fingerprint, /static func plainLayers\(for silo: Silo\) -> \[String\]/, 'Fingerprint.swift has no plainLayers');
need(fingerprint, /static func sealScript\(for silo: Silo, plain: Bool = false, watch: Bool = true\) -> String\?/, 'Fingerprint.swift has no sealScript');
need(fingerprint, /private static func workerSeal\(for silo: Silo\) -> String/, 'Fingerprint.swift has no workerSeal');
need(fingerprint, /var navProto = function \(\)[\s\S]*?Object\.getPrototypeOf\(navigator\)/, 'the layer helper has no worker-safe navigator prototype');
need(fingerprint, /tool\.define\(tool\.navProto\(\), "userAgent"/, 'the worker user-agent patch names Navigator instead of navigator');
need(fingerprint, /private static func hardwarePatch[\s\S]*?tool\.navProto\(\)/, 'the worker hardware patch names Navigator instead of navigator');
need(trustpilot, /let isChallenge = html\.contains\("Verifying Connection"\)[\s\S]*?__NEXT_DATA__[\s\S]*?businessUnit/, 'the Trustpilot check page test can mistake a real page for the WAF page');
need(fingerprint, /var repairText = function \(\)/, 'seal has no text-layer repair');
need(fingerprint, /var installFont = function \(win\)/, 'seal has no font-layer repair');
need(fingerprint, /var repairGpu = function \(\)/, 'seal has no GPU-layer repair');
need(fingerprint, /var repairLatency = function \(\)/, 'seal has no audio-latency repair');
need(fingerprint, /if \(!textOK\(\)\) \{ return false; \}[\s\S]*?if \(!fontOK\(\)\) \{ return false; \}[\s\S]*?if \(!latencyOK\(\)\) \{ return false; \}/, 'seal does not check text, font and latency');
need(fingerprint, /gpuVendor !== null && !gpuOK\(\)/, 'seal does not check the GPU layer');
forbid(fingerprint, /__celluSealLayer|get\.__cellu|value:"text"|marked\(/, 'the script carries a detectable custom marker');
need(fingerprint, /let hasCores = !plain && !silo\.compatibilityMode && silo\.reportsSpoofedUserAgent && claims/, 'the seal claims cores in compatibility mode');
need(fingerprint, /var textOK = function \(\)[\s\S]*?fontOK\(\)/, 'text layer has no native-only check');
need(fingerprint, /if \(!fontOK\(\)\) \{[\s\S]*?repairText\(\)[\s\S]*?installFont\(W\)/, 'seal does not guard text and font repairs');
need(fingerprint, /static func sealScript[\s\S]*?Function\.prototype\.toString = toString/, 'seal wrappers print as native code');
need(fingerprint, /static func expectedCore\(for silo: Silo\) -> \[String: Any\]/, 'Fingerprint.swift has no expectedCore');
need(fingerprint, /static func coreProbeScript\(\) -> String/, 'Fingerprint.swift has no coreProbeScript');
need(fingerprint, /static func repairScript\(for silo: Silo\) -> String\?/, 'Fingerprint.swift has no repairScript');
need(fingerprint, /workerParts\.append\(workerSeal\(for: silo\)\)/, 'workerSeal is not in the worker persona');
need(fingerprint, /static func scriptLayers[\s\S]*?groups\.append\(\[canvasPatch\(phone\), textPatch\(phone\), fontPreferencesPatch\(phone\)\]\)/, 'canvas layer is not separated');
need(fingerprint, /static func scriptLayers[\s\S]*?groups\.append\(\[gpuPatch\(phone\), audioPatch\(phone\), audioBaseLatencyPatch\(phone\), hardwarePatch\(phone\)\]\)/, 'GPU/audio layer is not separated');
need(fingerprint, /static func sealScript[\s\S]*?location\.replace\(\"about:blank\"\)/, 'sealScript does not close a page that cannot agree');
need(fingerprint, /static func sealScript[\s\S]*?setInterval\(function \(\)/, 'sealScript has no watchdog');
need(fingerprint, /static func sealScript[\s\S]*?clearInterval\(timer\); closePage\(\)/, 'sealScript watchdog does not close on failure');
need(fingerprint, /private static func workerSeal[\s\S]*?typeof close === \"function\"[\s\S]*?close\(\)/, 'workerSeal does not stop a failed worker');
if (failures.length === 0) { ok('the persona is cut into layers and has an independent seal and worker seal'); }

// --- installation in every Cellu web view ----------------------------------
need(installer, /Fingerprint\.scriptLayers\(for: silo\)/, 'ScriptInstaller does not use the layers');
need(installer, /Fingerprint\.plainLayers\(for: silo\)/, 'ScriptInstaller does not use the plain layers');
need(installer, /watch: true/, 'ScriptInstaller does not install the early seal');
need(installer, /watch: false[\s\S]*?\.atDocumentEnd/, 'ScriptInstaller does not install the late seal at document end');
need(installer, /Fingerprint\.quietScript\(for: silo\)/, 'ScriptInstaller does not install the quiet hook');
need(browser, /ScriptInstaller\.install\(on: controller, for: silo, plain: presentation == \.plain\)/, 'BrowserModel init does not use ScriptInstaller');
need(browser, /private func present\(_ next: Presentation\)[\s\S]*?ScriptInstaller\.install\(on: controller, for: silo, plain: next == \.plain\)/, 'BrowserModel present does not use ScriptInstaller');
need(storageRunner, /ScriptInstaller\.install\(on: controller, for: silo, plain: silo\.compatibilityMode\)/, 'CelluSiteStorageRunner does not use ScriptInstaller');
need(trustpilot, /ScriptInstaller\.install\(on: controller, for: silo, plain: silo\.compatibilityMode\)/, 'TrustpilotReader does not use ScriptInstaller');
need(selfCheck, /ScriptInstaller\.install\(on: controller, for: silo, plain: false\)/, 'SelfCheck does not use ScriptInstaller');
if (failures.length === 0) { ok('all four Cellu web views install the layered scripts and seal'); }

// --- no fallback to the real phone -----------------------------------------
forbid(fingerprint, /return new Native\(url, options\)/, 'workerPatch still falls back to a native worker');
need(fingerprint, /Worker is not available\./, 'workerPatch does not fail closed');
need(fingerprint, /Canvas is not available\./, 'canvasPatch does not fail closed');
need(fingerprint, /Audio is not available\./, 'audioPatch does not fail closed');
need(fingerprint, /WebRTC is not available\./, 'webRTCPatch does not fail closed');
need(fingerprint, /StorageManager\.prototype, "estimate"[\s\S]*?1073741824/, 'storagePatch does not fail closed');
need(surface, /window\.webkit !== undefined[\s\S]*?window\.stop\(\)/, 'Surface.bridge does not fail closed');
need(surface, /window\.stop\(\)/, 'Surface.bridge does not stop a page with a readable bridge');

const stepDown = browser.slice(browser.indexOf('private func stepDown'), browser.indexOf('/// Starts the clock'));
if (!/return false/.test(stepDown)) { fail('stepDown does not refuse to step down'); }
if (/present\(/.test(stepDown) || /webView\.load|compileRules/.test(stepDown)) { fail('stepDown still reloads into another presentation'); }
forbid(browser, /agentHosts|plainHosts/, 'BrowserModel still remembers host fallbacks to agent or plain');
forbid(browser, /present\(\.agent\)/, 'BrowserModel still switches to agent presentation');
forbid(browser, /plainHosts|agentHosts/, 'BrowserModel still has automatic fallback hosts');
const plainCalls = (browser.match(/present\(\.plain\)/g) || []).length;
if (plainCalls > 1) { fail('plain presentation is used outside the manual compatibility action'); }
if (failures.length === 0) { ok('no failure path falls back to the real phone'); }

// --- Swift verification and recovery --------------------------------------
need(browser, /private func verifyPersonaAfterLoad\(\)/, 'BrowserModel has no persona verification');
need(browser, /didFinish navigation: WKNavigation![\s\S]*?verifyPersonaAfterLoad\(\)/, 'didFinish does not verify the persona');
need(browser, /didSameDocumentNavigation navigation: WKNavigation![\s\S]*?verifyPersonaAfterLoad\(\)/, 'didSameDocumentNavigation does not verify the persona');
need(browser, /personaFailures > 2[\s\S]*?failClosedPersona\(\)/, 'verification does not close the page after repeated failure');
need(browser, /private func failClosedPersona\(\)[\s\S]*?stopLoading\(\)[\s\S]*?loadHTMLString\(/, 'failClosedPersona does not replace the page');
need(fingerprint, /static func repairScript\(for silo: Silo\) -> String\? \{\s*sealScript\(for: silo, plain: silo\.compatibilityMode, watch: false\)\s*\}/, 'repairScript re-runs the patches instead of the seal alone');
need(browser, /Fingerprint\.repairScript\(for: self\.silo\)[\s\S]*?evaluateJavaScript\(repair\)/, 'verification does not run the repair script');
if (failures.length === 0) { ok('the app verifies the persona after load, repairs it and closes on failure'); }

// --- build #120: no tamper tell in the Surface layer or the toString wrappers ---
forbid(surface, /defineProperty\(fn, 'toString'/, 'Surface puts an own toString on a replaced function');
forbid(surface, /get: function \(\) \{ return value; \}/, 'Surface defines a plain function as a getter');
forbid(surface, /get: function \(\) \{ return read\(\); \}/, 'Surface defines a plain function as a live getter');
need(surface, /var shape = function \(body\)/, 'Surface replacements have no native method shape');
need(surface, /get: mask\(function \(\) \{[\s\S]*?return value;[\s\S]*?\}, 'get ' \+ name\)/, 'Surface fixed getter is not masked as a native getter');
need(surface, /get: mask\(function \(\) \{[\s\S]*?return read\(\);[\s\S]*?\}, 'get ' \+ name\)/, 'Surface live getter is not masked as a native getter');
need(surface, /function holder\(target, name\)/, 'Surface can still shadow a prototype member on an instance');
need(surface, /source\.indexOf\('return body\.apply\(this, arguments\)'\) !== -1/, 'Surface toString leaks a replacement source across frames');
const crossFrame = (fingerprint.match(/source\.indexOf\("return body\.apply\(this, arguments\)"\) !== -1/g) || []).length;
if (crossFrame < 3) { fail('a toString wrapper (layer, seal or quiet) leaks a replacement source across frames'); } else { ok('all toString wrappers answer a cross-frame call as native code'); }
need(surface, /if \(!brand\(target, this\)\) \{ throw new TypeError\('Type error'\); \}/, 'Surface getters answer on any receiver');
need(fingerprint, /var brand = function \(target, self\)/, 'the layer helper has no getter receiver check');
const brandCount = (fingerprint.match(/if \(!brand\(target, this\)\) \{ throw new TypeError\("Type error"\); \}/g) || []).length;
if (brandCount < 2) { fail('a Fingerprint getter answers on any receiver'); }
forbid(fingerprint, /tool\.replace\(clipboard, "read"/, 'clipboard methods shadow the instance');
forbid(fingerprint, /Object\.defineProperty\(navigator, "gpu"/, 'navigator.gpu shadows the instance');
if (failures.length === 0) { ok('the Surface layer and the toString wrappers leave no tamper tell'); }

need(workflow, /node Tools\/layers\.test\.mjs/, 'layers self-test is not in the CI workflow');

if (failures.length > 0) {
  console.error('\n' + failures.length + ' layer check(s) failed');
  process.exit(1);
}
console.log('\nALL LAYER CHECKS PASS');
