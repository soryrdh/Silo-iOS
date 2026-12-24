import Foundation

/// The anti-fingerprinting layer. Each silo gets a deterministic but unique
/// "device": the same numbers every launch for that silo, different numbers in
/// every other silo. Everything is wrapped in try/catch so a site that breaks
/// its own environment does not take the page down with it.
///
/// The plugin list is never invented: `pluginPatch` only makes it agree with
/// `pdfViewerEnabled` when the two already disagree.
///
/// `navigator.storage.estimate()` used to be left as the engine reports it,
/// because that number follows free disk space and a constant would have been a
/// new tell in place of the old one. It is patched as of build #23 for a reason
/// that outweighs that: the number WebKit returns belongs to this app's share of
/// the disk, not to a phone, so every book answered with the same figure and
/// named the app on every visit. A book now reports its own share taken off, on
/// top of the real free space the engine answered — see `storagePatch`.
enum Fingerprint {

    /// The persona, cut into independent layer scripts (build #114).
    /// Each layer is its own script with its own helper closure, so a failure
    /// in one layer cannot stop the others, and a page never receives an
    /// unpatched surface just because one patch could not run. This is the only
    /// script source; the old combined builders are gone (build #115).
    /// The same persona as `script(for:)`, cut into independent layers (build
    /// #114). Each layer is its own script with its own helper closure, so a
    /// failure in one layer cannot stop the others, and a page never receives
    /// an unpatched surface just because one patch could not run.
    static func scriptLayers(for silo: Silo) -> [String] {
        let claims = silo.antiFingerprinting || silo.deviceMode
        let reportsPhone = silo.reportsSpoofedUserAgent
        var groups: [[String]] = []
        var core: [String] = [clipboardLock(), pluginPatch()]
        if !reportsPhoneItself(silo) {
            core.append(localePatch(silo.localeIdentifier))
            core.append(timezonePatch(silo.timeZoneIdentifier, silo.localeIdentifier))
        }
        if reportsPhone { core.append(userAgentPatch(silo.userAgent)) }
        core.append(webRTCPatch())
        groups.append(core)

        if !silo.compatibilityMode {
            if reportsPhone && claims {
                let phone = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
                groups.append([canvasPatch(phone), textPatch(phone), fontPreferencesPatch(phone)])
                groups.append([gpuPatch(phone), audioPatch(phone), audioBaseLatencyPatch(phone), hardwarePatch(phone)])
                groups.append([storagePatch(phone, created: silo.createdAt)])
            } else if silo.deviceMode && claims {
                let phone = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
                groups.append([canvasPatch(phone), textPatch(phone), fontPreferencesPatch(phone)])
                groups.append([audioPatch(phone), audioBaseLatencyPatch(phone)])
            } else if silo.isEphemeral && !reportsPhone && claims {
                let phone = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
                groups.append([storagePatch(phone, created: silo.createdAt)])
            }
            var hardening: [String] = []
            let claimed = claimedRelease(for: silo)
            if silo.disableWebGPU { hardening.append(webGPUPatch(claimedIOS: claimed.major)) }
            if silo.disableWebTransport { hardening.append(webTransportPatch(claimedIOS: claimed)) }
            if silo.disableApplePay { hardening.append(applePayPatch()) }
            if !hardening.isEmpty { groups.append(hardening) }
        }

        groups.append([Surface.bridge(), Surface.tells(darkScheme: silo.variant % 2 == 0,
                                                       applePay: !silo.disableApplePay)])

        var workerParts: [String] = []
        if reportsPhone { workerParts.append(userAgentPatch(silo.userAgent)) }
        if !reportsPhoneItself(silo) {
            workerParts.append(localePatch(silo.localeIdentifier))
            workerParts.append(timezonePatch(silo.timeZoneIdentifier, silo.localeIdentifier))
        }
        if !silo.compatibilityMode && reportsPhone && claims {
            let phone = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
            workerParts.append(canvasPatch(phone))
            workerParts.append(textPatch(phone))
            workerParts.append(gpuPatch(phone))
            workerParts.append(audioPatch(phone))
            workerParts.append(hardwarePatch(phone))
        } else if silo.deviceMode && claims {
            let phone = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
            workerParts.append(canvasPatch(phone))
            workerParts.append(textPatch(phone))
            workerParts.append(audioPatch(phone))
        }
        workerParts.append(workerSeal(for: silo))
        workerParts.append(quietScript(for: silo))
        if let workerScript = assemble(workerParts) {
            groups.append([workerPatch(source: workerScript)])
        }
        return groups.compactMap { assemble($0) }
    }

    /// The plain presentation cut into independent layers, so the check browser
    /// gets the same per-layer failure safety as the full persona (build #114).
    static func plainLayers(for silo: Silo) -> [String] {
        let claims = silo.antiFingerprinting || silo.deviceMode
        let phone = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
        var groups: [[String]] = []
        groups.append([clipboardLock(), pluginPatch()])
        var leakCore: [String] = []
        if !reportsPhoneItself(silo) {
            leakCore.append(localePatch(silo.localeIdentifier))
            leakCore.append(timezonePatch(silo.timeZoneIdentifier, silo.localeIdentifier))
        }
        leakCore.append(webRTCPatch())
        groups.append(leakCore)
        if claims {
            var noise: [String] = [canvasPatch(phone), textPatch(phone), fontPreferencesPatch(phone),
                                   audioPatch(phone), audioBaseLatencyPatch(phone)]
            if silo.isEphemeral { noise.append(storagePatch(phone, created: silo.createdAt)) }
            groups.append(noise)
        }
        groups.append([Surface.bridge(), Surface.tells(darkScheme: silo.variant % 2 == 0,
                                                       applePay: !silo.disableApplePay)])
        return groups.compactMap { assemble($0) }
    }

    /// The values the page must answer after the persona has run, as Swift
    /// compares them (build #114). Empty in compatibility mode, where the
    /// browser is deliberately the phone's own.
    static func expectedCore(for silo: Silo) -> [String: Any] {
        guard !silo.compatibilityMode else { return [:] }
        var expected: [String: Any] = [:]
        if silo.reportsSpoofedUserAgent {
            expected["userAgent"] = silo.userAgent
            expected["platform"] = "iPhone"
            expected["maxTouchPoints"] = 5
        }
        if !reportsPhoneItself(silo) {
            expected["language"] = silo.localeIdentifier.replacingOccurrences(of: "_", with: "-")
            expected["timeZone"] = silo.timeZoneIdentifier
        }
        if silo.reportsSpoofedUserAgent && (silo.antiFingerprinting || silo.deviceMode) {
            let phone = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
            expected["hardwareConcurrency"] = phone.cores
        }
        return expected
    }

    /// Reads the values in `expectedCore` back out of the page, as JSON, so the
    /// app can tell when a script did not take effect (build #114).
    static func coreProbeScript() -> String {
        """
        (function () {
          try {
            var zone = null;
            try { zone = Intl.DateTimeFormat().resolvedOptions().timeZone; } catch (e) {}
            return JSON.stringify({
              userAgent: String(navigator.userAgent),
              platform: String(navigator.platform),
              maxTouchPoints: Number(navigator.maxTouchPoints),
              language: String(navigator.language),
              timeZone: zone === undefined ? null : zone,
              hardwareConcurrency: Number(navigator.hardwareConcurrency),
              hasWebkit: typeof window.webkit !== "undefined"
            });
          } catch (e) { return ""; }
        })();
        """
    }

    /// The seal alone, for a page where the app's probe found a missing value
    /// (build #115). The seal repairs the scalar identity plus text, font,
    /// GPU and audio-latency layers without re-running patches that already
    /// took effect, so a repair cannot double-scale a value. Runs through
    /// `evaluateJavaScript`, after the page loaded, so it is valid on its own.
    static func repairScript(for silo: Silo) -> String? {
        sealScript(for: silo, plain: silo.compatibilityMode, watch: false)
    }

    /// The last JS layer (build #114). It checks the scalar identity directly
    /// and repairs it without any of the other patches. If it still cannot make
    /// the page agree, it closes the page to `about:blank` instead of letting
    /// the page keep the real phone's values. `watch` adds a light timer that
    /// heals a value a page script put back; `late` runs it once at document
    /// end without a second timer.
    static func sealScript(for silo: Silo, plain: Bool = false, watch: Bool = true) -> String? {
        let hasAgent = !plain && silo.reportsSpoofedUserAgent
        let agentJS = hasAgent ? jsString(silo.userAgent) : "null"
        let platformJS = hasAgent ? "\"iPhone\"" : "null"
        let hasLocale = !reportsPhoneItself(silo)
        let tag = silo.localeIdentifier.replacingOccurrences(of: "_", with: "-")
        let language = tag.split(separator: "-").first.map(String.init) ?? "en"
        let tagJS = hasLocale ? jsString(tag) : "null"
        let languageJS = hasLocale ? jsString(language) : "null"
        let zoneJS = hasLocale ? jsString(silo.timeZoneIdentifier) : "null"
        let claims = silo.antiFingerprinting || silo.deviceMode
        let hasCores = !plain && !silo.compatibilityMode && silo.reportsSpoofedUserAgent && claims
        let phone = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
        let coresJS = hasCores ? String(phone.cores) : "null"
        let hasNoise = plain ? claims : (!silo.compatibilityMode && claims && (silo.reportsSpoofedUserAgent || silo.deviceMode))
        let shiftJS = hasNoise ? "\(phone.textShiftBillionths) / 1000000000" : "null"
        let latencyJS = hasNoise ? "\(phone.audioBaseLatencyMicroseconds) / 1000000" : "null"
        let hasGPU = !plain && !silo.compatibilityMode && claims && silo.reportsSpoofedUserAgent
        let gpu = phone.gpu
        let gpuVendorJS = hasGPU ? jsString(gpu.vendor) : "null"
        let gpuRendererJS = hasGPU ? jsString(gpu.renderer) : "null"
        let gpuTextureJS = hasGPU ? String(gpu.maxTextureSize) : "null"
        let gpuRenderbufferJS = hasGPU ? String(gpu.maxRenderbufferSize) : "null"
        let gpuViewportJS = hasGPU ? String(gpu.maxViewport) : "null"
        let gpuVertexJS = hasGPU ? String(gpu.vertexUniforms) : "null"
        let gpuFragmentJS = hasGPU ? String(gpu.fragmentUniforms) : "null"
        let gpuTextureUnitsJS = hasGPU ? String(gpu.textureUnits) : "null"
        let gpuCubeJS = hasGPU ? String(gpu.cubeMapSize) : "null"
        let watchJS = watch ? "true" : "false"
        return """
        (function () {
          try {
            var W = window;
            var navProto = (typeof Navigator === "function" && navProto) ? navProto : Object.getPrototypeOf(navigator);
            var agent = \(agentJS);
            var platform = \(platformJS);
            var tag = \(tagJS);
            var language = \(languageJS);
            var zone = \(zoneJS);
            var cores = \(coresJS);
            var textShift = \(shiftJS);
            var latency = \(latencyJS);
            var gpuVendor = \(gpuVendorJS);
            var gpuRenderer = \(gpuRendererJS);
            var gpuTexture = \(gpuTextureJS);
            var gpuRenderbuffer = \(gpuRenderbufferJS);
            var gpuViewport = \(gpuViewportJS);
            var gpuVertex = \(gpuVertexJS);
            var gpuFragment = \(gpuFragmentJS);
            var gpuTextureUnits = \(gpuTextureUnitsJS);
            var gpuCube = \(gpuCubeJS);
            var watch = \(watchJS);
            var fakes = new WeakMap();
            var shape = function (body) { return { call() { return body.apply(this, arguments); } }.call; };
            var mask = function (fn, name) {
              try {
                var shaped = shape(fn);
                fakes.set(shaped, "function " + name + "() { [native code] }");
                try { Object.defineProperty(shaped, "name", { value: name, configurable: true }); } catch (e) {}
                try { Object.defineProperty(shaped, "length", { value: fn.length, configurable: true }); } catch (e) {}
                return shaped;
              } catch (e) { return fn; }
            };
            var nativeToString = Function.prototype.toString;
            var toString = function () {
              try {
                var fake = fakes.get(this);
                if (fake) { return fake; }
              } catch (e) {}
              var source = nativeToString.apply(this, arguments);
              try {
                if (typeof this === "function"
                    && !Object.prototype.hasOwnProperty.call(this, "prototype")
                    && source.indexOf("return body.apply(this, arguments)") !== -1) {
                  return "function " + (this.name || "anonymous") + "() { [native code] }";
                }
              } catch (e) {}
              return source;
            };
            toString = mask(toString, "toString");
            fakes.set(nativeToString, "function toString() { [native code] }");
            try { Function.prototype.toString = toString; } catch (e) {}
            var brand = function (target, self) {
              try {
                if (self === target) { return true; }
                if (target && typeof target.isPrototypeOf === "function" && target.isPrototypeOf(self)) { return true; }
                if (typeof target === "function" && self instanceof target) { return true; }
              } catch (e) {}
              return false;
            };
            var fixed = function (target, name, value) {
              try {
                var getter = mask(function () {
                  if (!brand(target, this)) { throw new TypeError("Type error"); }
                  return value;
                }, "get " + name);
                Object.defineProperty(target, name, { get: getter, configurable: true, enumerable: true });
                return true;
              } catch (e) { return false; }
            };
            var textNames = ["width", "actualBoundingBoxLeft", "actualBoundingBoxRight",
                             "actualBoundingBoxAscent", "actualBoundingBoxDescent",
                             "fontBoundingBoxAscent", "fontBoundingBoxDescent"];
            // Text and font share one layer script, so the font rectangle is
            // the observable check for both. A missing rectangle means the
            // whole layer did not run; a native-looking marker is never added.
            var textOK = function () {
              return fontOK();
            };
            var repairText = function () {
              try {
                var proto = (typeof W.TextMetrics === "function" && W.TextMetrics.prototype) ? W.TextMetrics.prototype : null;
                if (!proto) { return; }
                for (var i = 0; i < textNames.length; i += 1) {
                  (function (name) {
                    var descriptor = Object.getOwnPropertyDescriptor(proto, name);
                    if (!descriptor || typeof descriptor.get !== "function") { return; }
                    var base = descriptor.get;
                    var wrapped = mask(function () {
                      var value = base.call(this);
                      if (typeof value !== "number" || !isFinite(value)) { return value; }
                      return value * (1 + textShift);
                    }, "get " + name);
                    Object.defineProperty(proto, name, { get: wrapped, configurable: true, enumerable: descriptor.enumerable });
                  })(textNames[i]);
                }
              } catch (e) {}
            };
            var installFont = function (win) {
              try {
                if (!win) { return; }
                var Span = win.HTMLSpanElement;
                var ElementProto = win.Element && win.Element.prototype;
                if (!Span || !ElementProto || typeof ElementProto.getBoundingClientRect !== "function") { return; }
                var own = Object.getOwnPropertyDescriptor(Span.prototype, "getBoundingClientRect");
                if (own && typeof own.value === "function" && own.value !== ElementProto.getBoundingClientRect) { return; }
                var nativeRect = ElementProto.getBoundingClientRect;
                var Rect = win.DOMRect;
                var rect = mask(function () {
                  var box = nativeRect.apply(this, arguments);
                  try {
                    var width = box.width * (1 + textShift);
                    var height = box.height * (1 + textShift);
                    if (typeof Rect === "function") { return new Rect(box.x, box.y, width, height); }
                    return { x: box.x, y: box.y, width: width, height: height,
                             top: box.top, left: box.left, right: box.left + width, bottom: box.top + height };
                  } catch (e) { return box; }
                }, "getBoundingClientRect");
                Object.defineProperty(Span.prototype, "getBoundingClientRect", {
                  value: rect, writable: true, enumerable: true, configurable: true
                });
              } catch (e) {}
            };
            var installFontFrames = function () {
              try {
                var frameProto = (typeof W.HTMLIFrameElement === "function") ? W.HTMLIFrameElement.prototype : null;
                if (!frameProto) { return; }
                var names = ["contentWindow", "contentDocument"];
                for (var i = 0; i < names.length; i += 1) {
                  (function (name) {
                    var descriptor = null;
                    var node = frameProto;
                    while (node && !descriptor) {
                      descriptor = Object.getOwnPropertyDescriptor(node, name);
                      if (!descriptor) { node = Object.getPrototypeOf(node); }
                    }
                    if (!descriptor || typeof descriptor.get !== "function") { return; }
                    var get = descriptor.get;
                    var wrapped = mask(function () {
                      var value = get.call(this);
                      try { installFont(name === "contentWindow" ? value : (value && value.defaultView)); } catch (e) {}
                      return value;
                    }, "get " + name);
                    Object.defineProperty(frameProto, name, {
                      get: wrapped, configurable: true, enumerable: descriptor.enumerable
                    });
                  })(names[i]);
                }
              } catch (e) {}
            };
            var fontOK = function () {
              try {
                var Span = W.HTMLSpanElement;
                var ElementProto = W.Element && W.Element.prototype;
                if (!Span || !ElementProto || typeof ElementProto.getBoundingClientRect !== "function") { return true; }
                var own = Object.getOwnPropertyDescriptor(Span.prototype, "getBoundingClientRect");
                if (!own || typeof own.value !== "function" || own.value === ElementProto.getBoundingClientRect) { return false; }
                return true;
              } catch (e) { return false; }
            };
            var repairLatency = function () {
              try {
                var proto = (typeof W.AudioContext === "function" && W.AudioContext.prototype) ? W.AudioContext.prototype : null;
                if (!proto) { return; }
                var descriptor = null;
                var node = proto;
                while (node && !descriptor) {
                  descriptor = Object.getOwnPropertyDescriptor(node, "baseLatency");
                  if (!descriptor) { node = Object.getPrototypeOf(node); }
                }
                if (!descriptor || typeof descriptor.get !== "function") { return; }
                var getter = mask(function () { return latency; }, "get baseLatency");
                Object.defineProperty(node, "baseLatency", {
                  get: getter, configurable: true, enumerable: descriptor.enumerable
                });
              } catch (e) {}
            };
            var latencyOK = function () {
              try {
                var proto = (typeof W.AudioContext === "function" && W.AudioContext.prototype) ? W.AudioContext.prototype : null;
                if (!proto) { return true; }
                var descriptor = null;
                var node = proto;
                while (node && !descriptor) {
                  descriptor = Object.getOwnPropertyDescriptor(node, "baseLatency");
                  if (!descriptor) { node = Object.getPrototypeOf(node); }
                }
                return !!(descriptor && typeof descriptor.get === "function");
              } catch (e) { return false; }
            };
            var gpuLimits = {
              3379: gpuTexture,
              34024: gpuRenderbuffer,
              36347: gpuVertex,
              36348: gpuFragment,
              34930: gpuTextureUnits,
              34076: gpuCube
            };
            var gpuKeep = function (native, wanted) {
              if (typeof wanted === "string") {
                return (typeof native === "string" && native !== "" && native !== "WebKit WebGL") ? native : wanted;
              }
              return (typeof native === "number" && native > 0) ? native : wanted;
            };
            var repairGpu = function () {
              try {
                var patch = function (proto) {
                  if (!proto || typeof proto.getParameter !== "function") { return; }
                  var own = Object.getOwnPropertyDescriptor(proto, "getParameter");
                  var base = proto.getParameter;
                  var wrapped = mask(function (parameter) {
                    if (parameter === 37445) { return gpuKeep(base.call(this, parameter), gpuVendor); }
                    if (parameter === 37446) { return gpuKeep(base.call(this, parameter), gpuRenderer); }
                    if (parameter === 3386) {
                      var nativeViewport = base.call(this, parameter);
                      if (nativeViewport && nativeViewport.length === 2 && nativeViewport[0] > 0) { return nativeViewport; }
                      return new Int32Array([gpuViewport, gpuViewport]);
                    }
                    if (Object.prototype.hasOwnProperty.call(gpuLimits, parameter)) {
                      return gpuKeep(base.call(this, parameter), gpuLimits[parameter]);
                    }
                    return base.apply(this, arguments);
                  }, "getParameter");
                  if (own) {
                    Object.defineProperty(proto, "getParameter", {
                      value: wrapped, writable: true, configurable: true, enumerable: own.enumerable
                    });
                  } else {
                    proto.getParameter = wrapped;
                  }
                };
                patch(W.WebGLRenderingContext && W.WebGLRenderingContext.prototype);
                patch(W.WebGL2RenderingContext && W.WebGL2RenderingContext.prototype);
              } catch (e) {}
            };
            var gpuOK = function () {
              try {
                var protos = [
                  W.WebGLRenderingContext && W.WebGLRenderingContext.prototype,
                  W.WebGL2RenderingContext && W.WebGL2RenderingContext.prototype
                ];
                for (var i = 0; i < protos.length; i += 1) {
                  var proto = protos[i];
                  if (!proto || typeof proto.getParameter !== "function") { continue; }
                }
                return true;
              } catch (e) { return false; }
            };
            var closePage = function () {
              try { W.stop(); } catch (e) {}
              try { document.documentElement.style.display = "none"; } catch (e) {}
              try { location.replace("about:blank"); } catch (e) {}
            };
            var repair = function () {
              if (agent !== null) {
                if (navigator.userAgent !== agent) { fixed(navProto, "userAgent", agent); }
                if (navigator.appVersion !== agent.replace("Mozilla/", "")) { fixed(navProto, "appVersion", agent.replace("Mozilla/", "")); }
                if (navigator.vendor !== "Apple Computer, Inc.") { fixed(navProto, "vendor", "Apple Computer, Inc."); }
                if (navigator.platform !== platform) { fixed(navProto, "platform", platform); }
                if (navigator.maxTouchPoints !== 5) { fixed(navProto, "maxTouchPoints", 5); }
              }
              if (tag !== null) {
                if (navigator.language !== tag) { fixed(navProto, "language", tag); }
                try {
                  var langs = navigator.languages;
                  var first = langs && langs[0];
                  var second = langs && langs[1];
                  var wantedSecond = tag === language ? undefined : language;
                  if (!langs || first !== tag || second !== wantedSecond) {
                    Object.defineProperty(navProto, "languages", {
                      get: mask(function () {
                        if (!brand(navProto, this)) { throw new TypeError("Type error"); }
                        return [tag].concat(tag === language ? [] : [language]);
                      }, "get languages"),
                      configurable: true, enumerable: true
                    });
                  }
                } catch (e) {
                  try {
                    Object.defineProperty(navProto, "languages", {
                      get: mask(function () { return [tag].concat(tag === language ? [] : [language]); }, "get languages"),
                      configurable: true, enumerable: true
                    });
                  } catch (e2) {}
                }
              }
              if (cores !== null && navigator.hardwareConcurrency !== cores) {
                fixed(navProto, "hardwareConcurrency", cores);
              }
              if (textShift !== null) {
                // Text and font are one layer. Repair both only when the font
                // rectangle is missing, so a working text patch is never
                // wrapped a second time.
                if (!fontOK()) {
                  repairText();
                  installFont(W);
                  installFontFrames();
                }
                repairLatency();
              }
              if (gpuVendor !== null) {
                repairGpu();
              }
              try {
                if (location.protocol !== "file:" && W.webkit !== undefined) {
                  try { delete W.webkit; } catch (e) {}
                  if (W.webkit !== undefined) { fixed(W, "webkit", undefined); }
                }
              } catch (e) {}
            };
            var check = function () {
              if (agent !== null) {
                if (navigator.userAgent !== agent) { return false; }
                if (navigator.appVersion !== agent.replace("Mozilla/", "")) { return false; }
                if (navigator.vendor !== "Apple Computer, Inc.") { return false; }
                if (navigator.platform !== platform) { return false; }
                if (navigator.maxTouchPoints !== 5) { return false; }
              }
              if (tag !== null) {
                if (navigator.language !== tag) { return false; }
                var langs = navigator.languages;
                if (!langs || langs[0] !== tag) { return false; }
                if (tag !== language && langs[1] !== language) { return false; }
                try {
                  var resolved = new Intl.DateTimeFormat().resolvedOptions();
                  var loc = String(resolved.locale || "").toLowerCase().replace(/_/g, "-");
                  if (loc && loc.indexOf(language.toLowerCase()) !== 0 && loc.indexOf(tag.toLowerCase()) !== 0) { return false; }
                  if (zone !== null && resolved.timeZone !== zone) { return false; }
                } catch (e) { return false; }
              }
              if (cores !== null && navigator.hardwareConcurrency !== cores) { return false; }
              if (textShift !== null) {
                if (!textOK()) { return false; }
                if (!fontOK()) { return false; }
                if (!latencyOK()) { return false; }
              }
              if (gpuVendor !== null && !gpuOK()) { return false; }
              try {
                if (location.protocol !== "file:" && W.webkit !== undefined) { return false; }
              } catch (e) {}
              return true;
            };
            repair();
            if (!check()) {
              repair();
              if (!check()) { closePage(); return; }
            }
            if (watch) {
              var timer = setInterval(function () {
                try {
                  if (check()) { return; }
                  repair();
                  if (!check()) { clearInterval(timer); closePage(); }
                } catch (e) { clearInterval(timer); closePage(); }
              }, 750);
            }
          } catch (e) {
            try { window.stop(); } catch (e2) {}
            try { location.replace("about:blank"); } catch (e3) {}
          }
        })();
        """
    }

    /// A worker's own last check (build #114). A worker has no window to hide,
    /// so if its persona did not take effect it stops itself instead of running
    /// a page's work on the real phone's values.
    private static func workerSeal(for silo: Silo) -> String {
        let hasAgent = silo.reportsSpoofedUserAgent
        let agentJS = hasAgent ? jsString(silo.userAgent) : "null"
        let hasLocale = !reportsPhoneItself(silo)
        let tag = silo.localeIdentifier.replacingOccurrences(of: "_", with: "-")
        let language = tag.split(separator: "-").first.map(String.init) ?? "en"
        let tagJS = hasLocale ? jsString(tag) : "null"
        let languageJS = hasLocale ? jsString(language) : "null"
        let zoneJS = hasLocale ? jsString(silo.timeZoneIdentifier) : "null"
        let claims = silo.antiFingerprinting || silo.deviceMode
        let hasCores = hasAgent && claims && !silo.compatibilityMode
        let phone = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
        let coresJS = hasCores ? String(phone.cores) : "null"
        return """
        (function () {
          try {
            var agent = \(agentJS);
            var tag = \(tagJS);
            var language = \(languageJS);
            var zone = \(zoneJS);
            var cores = \(coresJS);
            var ok = true;
            if (agent !== null) {
              if (navigator.userAgent !== agent) { ok = false; }
              if (navigator.platform !== "iPhone") { ok = false; }
              if (navigator.maxTouchPoints !== 5) { ok = false; }
            }
            if (tag !== null) {
              if (navigator.language !== tag) { ok = false; }
              var langs = navigator.languages;
              if (!langs || langs[0] !== tag) { ok = false; }
              if (tag !== language && langs && langs[1] !== language) { ok = false; }
              try {
                var resolved = new Intl.DateTimeFormat().resolvedOptions();
                if (zone !== null && resolved.timeZone !== zone) { ok = false; }
              } catch (e) { ok = false; }
            }
            if (cores !== null && navigator.hardwareConcurrency !== cores) { ok = false; }
            if (!ok) {
              try { if (typeof close === "function") { close(); } } catch (e) {}
            }
          } catch (e) {
            try { if (typeof close === "function") { close(); } } catch (e2) {}
          }
        })();
        """
    }

    /// Makes every same-origin worker run the persona script first (build #62).
    ///
    /// A worker is a second global with its own `navigator`, so leaving it alone
    /// let a page read this app's agent, cores, language and clock out of a
    /// worker while the top frame showed the phone. The wrapper fetches the
    /// worker's script, puts `source` in front of it, and builds the worker from
    /// that blob. If the script cannot be read or the wrapped worker cannot be
    /// built, the constructor fails closed (build #114): a native fallback
    /// would run the page's worker on the real phone's values.
    ///
    /// The fetched script is read synchronously: a Worker must exist when the
    /// call returns, so an asynchronous fetch would change what the page sees.
    private static func workerPatch(source: String) -> String {
        // Escaped before the literal, because the checker in Tools/ reads only a
        // simple interpolation and a call with an argument is not one.
        let escaped = jsString(source)
        return """
        (function () {
          try {
            var W = window;
            var source = "\(escaped)";
            // Only a script this page may read can be read: a worker already
            // has to be same-origin by the engine's own rule. Blob and data
            // workers are read too (build 80): their text is in the page.
            var fetchable = function (url) {
              try {
                var resolved = new URL(String(url && url.href ? url.href : url), location.href);
                if (resolved.protocol === "blob:" || resolved.protocol === "data:") {
                  return resolved.href;
                }
                if (resolved.protocol !== "http:" && resolved.protocol !== "https:") { return null; }
                if (resolved.origin !== location.origin) { return null; }
                return resolved.href;
              } catch (e) { return null; }
            };
            // A module's relative imports resolve against its own address; in a
            // blob those specifiers have no base, so they are made absolute
            // against the script's original URL (build 80).
            var absolutize = function (code, base) {
              var fix = function (specifier) {
                try { return new URL(specifier, base).href; } catch (e) { return specifier; }
              };
              code = code.replace(/(\\b(?:import|export)\\b[^"';]*?\\bfrom\\s*)(["'])((?:[.][.]?)?[/][^"']*)\\2/g,
                function (match, head, quote, specifier) {
                  return head + quote + fix(specifier) + quote;
                });
              code = code.replace(/(\\bimport\\s*\\(\\s*)(["'])((?:[.][.]?)?[/][^"']*)\\2(\\s*\\))/g,
                function (match, head, quote, specifier, tail) {
                  return head + quote + fix(specifier) + quote + tail;
                });
              code = code.replace(/(\\bimport\\s*)(["'])((?:[.][.]?)?[/][^"']*)\\2/g,
                function (match, head, quote, specifier) {
                  return head + quote + fix(specifier) + quote;
                });
              return code;
            };
            var patched = function (url, isModule) {
              try {
                var request = new XMLHttpRequest();
                request.open("GET", url, false);
                request.send(null);
                var okStatus = (request.status >= 200 && request.status < 300)
                  || (request.status === 0 && /^(blob|data):/.test(url));
                if (!okStatus) { return null; }
                var body = request.responseText || "";
                if (!body) { return null; }
                if (isModule) { body = absolutize(body, url); }
                // `window` is the worker's own global here, so every reference
                // in the persona script reaches it without one being added to
                // the worker's scope for a page to find later.
                var text = "(function (window) { " + source + " })(self); " + body;
                return URL.createObjectURL(new Blob([text], { type: "text/javascript" }));
              } catch (e) { return null; }
            };
            var wrap = function (Native, name) {
              if (typeof Native !== "function") { return; }
              var Patched = function (url, options) {
                var blob = null;
                try {
                  var isModule = !!(options && options.type === "module");
                  var target = fetchable(url);
                  if (target) { blob = patched(target, isModule); }
                } catch (e) { blob = null; }
                if (blob) {
                  try { return new Native(blob, options); } catch (e) { blob = null; }
                }
                try {
                  throw new DOMException("Worker is not available.", "SecurityError");
                } catch (e) {
                  throw new Error("Worker is not available.");
                }
              };
              try { Object.defineProperty(Patched, "name", { value: name, configurable: true }); } catch (e) {}
              try { Object.defineProperty(Patched, "length", { value: Native.length, configurable: true }); } catch (e) {}
              // The native prototype, so a worker is still an instance of the
              // constructor the page reads, and the class it says it is.
              try {
                Object.defineProperty(Patched, "prototype",
                  { value: Native.prototype, writable: false, enumerable: false, configurable: false });
              } catch (e) {}
              try { fakes.set(Patched, "function " + name + "() { [native code] }"); } catch (e) {}
              try { W[name] = Patched; } catch (e) {}
            };
            wrap(W.Worker, "Worker");
            wrap(W.SharedWorker, "SharedWorker");
            // A service worker is a global with no injection point, so while the
            // persona script runs, registering one is refused (build 80). A
            // page that checks the promise gets a rejection; nothing it stored
            // can then run unpatched.
            try {
              var container = W.navigator && W.navigator.serviceWorker;
              if (container && typeof container.register === "function") {
                var NativeRegister = container.register;
                var RefusedRegister = function () {
                  try {
                    return Promise.reject(new DOMException("The operation is insecure.", "SecurityError"));
                  } catch (e) {
                    return Promise.reject(new Error("Service worker registration is not available."));
                  }
                };
                try { Object.defineProperty(RefusedRegister, "length", { value: NativeRegister.length, configurable: true }); } catch (e) {}
                try { fakes.set(RefusedRegister, "function register() { [native code] }"); } catch (e) {}
                try {
                  Object.defineProperty(container, "register",
                    { value: RefusedRegister, configurable: true, writable: true });
                } catch (e) {}
              }
            } catch (e) {}
          } catch (e) {}
        })();
        """
    }

    /// The name a Cellu's quiet hook listens for (build #111). It comes from the
    /// Cellu's own identifier, which no page ever sees, so a page cannot guess it.
    static func quietToken(for silo: Silo) -> String {
        "q" + silo.id.uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    /// The script that lets a minimized Cellu close what its page has open
    /// without reloading the page (build #111).
    ///
    /// The dead proxy of a minimized Cellu stops new connections, but a
    /// WebSocket, an event stream, a fetch or an XHR already open lives in the
    /// network process and keeps running after the view leaves the window. This
    /// hook keeps the handles a page makes (socket, event stream, fetch
    /// controller, request and worker) in its own closure, looks like native
    /// code for every wrapper it installs, and closes them all when
    /// `quietFreezeCall(for:)` announces the Cellu's token. Nothing is added to
    /// window or document: the page cannot list the listener, and the token is
    /// not a value it can guess. The hook runs in the page's frames and in its
    /// workers too; a frame or worker passes the token on to its own children.
    static func quietScript(for silo: Silo) -> String {
        quietTemplate().replacingOccurrences(of: "__CELLU_QUIET_TOKEN__", with: quietToken(for: silo))
    }

    /// The script call that runs the quiet hook in the top frame of a page.
    static func quietFreezeCall(for silo: Silo) -> String {
        "window.dispatchEvent(new Event('" + quietToken(for: silo) + "'))"
    }

    private static func quietTemplate() -> String {
        return """
        (function () {
          try {
            var token = "__CELLU_QUIET_TOKEN__";
            var root = typeof window !== "undefined" ? window : self;
            var nativeToString = Function.prototype.toString;
            var fakes = new WeakMap();
            // A patched function must not differ from a native one in its own
            // properties (build #112): a method replacement has no own `prototype`,
            // so it is built the same way as in the main script. A plain function
            // expressed in JavaScript would carry `prototype` and give a check an
            // easy way to see that the browser was edited.
            var shape = function (body) {
              return { call() { return body.apply(this, arguments); } }.call;
            };
            var mask = function (fn, name, length) {
              try {
                if (typeof fn !== "function") { return fn; }
                var shaped = shape(fn);
                fakes.set(shaped, "function " + (name || "anonymous") + "() { [native code] }");
                try { Object.defineProperty(shaped, "name", { value: name || "", configurable: true }); } catch (e) {}
                if (typeof length === "number") {
                  try { Object.defineProperty(shaped, "length", { value: length, configurable: true }); } catch (e) {}
                }
                return shaped;
              } catch (e) {}
              return fn;
            };
            // A constructor stays constructable, so it keeps a real function. Its
            // prototype is the native one, read-only and hidden as a native
            // constructor's prototype is.
            var maskConstructor = function (fn, name, length, proto) {
              try {
                fakes.set(fn, "function " + (name || "anonymous") + "() { [native code] }");
                try { Object.defineProperty(fn, "name", { value: name || "", configurable: true }); } catch (e) {}
                if (typeof length === "number") {
                  try { Object.defineProperty(fn, "length", { value: length, configurable: true }); } catch (e) {}
                }
                if (proto) {
                  try {
                    Object.defineProperty(fn, "prototype", { value: proto, writable: false, enumerable: false, configurable: false });
                  } catch (e) {}
                }
              } catch (e) {}
              return fn;
            };
            var toString = mask(function () {
              try {
                var fake = fakes.get(this);
                if (fake) { return fake; }
              } catch (e) {}
              var source = nativeToString.apply(this, arguments);
              try {
                if (typeof this === "function"
                    && !Object.prototype.hasOwnProperty.call(this, "prototype")
                    && source.indexOf("return body.apply(this, arguments)") !== -1) {
                  return "function " + (this.name || "anonymous") + "() { [native code] }";
                }
              } catch (e) {}
              return source;
            }, "toString", 0);
            try { fakes.set(nativeToString, "function toString() { [native code] }"); } catch (e) {}
            try { Function.prototype.toString = toString; } catch (e) {}
            var sockets = [];
            var streams = [];
            var requests = [];
            var controllers = [];
            var workers = [];
            var prune = function () {
              try {
                if (sockets.length > 64) {
                  sockets = sockets.filter(function (socket) { return socket.readyState === 0 || socket.readyState === 1; });
                }
              } catch (e) {}
              try {
                if (controllers.length > 256) {
                  controllers = controllers.filter(function (ref) {
                    try { return ref && (typeof ref.deref !== "function" || ref.deref()); } catch (e) { return false; }
                  });
                }
              } catch (e) {}
            };
            var quiet = function () {
              var open = sockets;
              sockets = [];
              for (var i = 0; i < open.length; i++) {
                try {
                  var socket = open[i];
                  if (socket.readyState === 0 || socket.readyState === 1) {
                    socket.close(1001, "frozen");
                  }
                } catch (e) {
                  try { open[i].close(); } catch (e2) {}
                }
              }
              var feeds = streams;
              streams = [];
              for (var j = 0; j < feeds.length; j++) {
                try { feeds[j].close(); } catch (e) {}
              }
              var waiting = requests;
              requests = [];
              for (var k = 0; k < waiting.length; k++) {
                try { waiting[k].abort(); } catch (e) {}
              }
              var pending = controllers;
              controllers = [];
              for (var m = 0; m < pending.length; m++) {
                try {
                  var item = pending[m];
                  var controller = item && typeof item.deref === "function" ? item.deref() : item;
                  if (controller && typeof controller.abort === "function") { controller.abort(); }
                } catch (e) {}
              }
            };
            var tell = function (scope) {
              try {
                if (!scope) { return; }
                var frames = scope.frames;
                if (frames && typeof frames.length === "number") {
                  for (var i = 0; i < frames.length; i++) {
                    try { frames[i].postMessage(token, "*"); } catch (e) {}
                  }
                }
              } catch (e) {}
              try {
                for (var j = 0; j < workers.length; j++) {
                  try { workers[j].postMessage(token); } catch (e) {}
                }
              } catch (e) {}
            };
            var handle = function () {
              quiet();
              tell(root);
            };
            try {
              if (typeof root.WebSocket === "function") {
                var NativeWS = root.WebSocket;
                var WS = function (url, protocols) {
                  var socket = arguments.length > 1 ? new NativeWS(url, protocols) : new NativeWS(url);
                  sockets.push(socket);
                  prune();
                  return socket;
                };
                maskConstructor(WS, "WebSocket", 1, NativeWS.prototype);
                try { Object.defineProperty(NativeWS.prototype, "constructor", { value: WS, writable: true, configurable: true }); } catch (e) {}
                var wsNames = ["CONNECTING", "OPEN", "CLOSING", "CLOSED"];
                for (var w = 0; w < wsNames.length; w++) {
                  try {
                    if (typeof NativeWS[wsNames[w]] === "number") {
                      Object.defineProperty(WS, wsNames[w], { value: NativeWS[wsNames[w]], enumerable: true, writable: false, configurable: false });
                    }
                  } catch (e) {}
                }
                root.WebSocket = WS;
              }
            } catch (e) {}
            try {
              if (typeof root.EventSource === "function") {
                var NativeES = root.EventSource;
                var ES = function (url, config) {
                  var source = arguments.length > 1 ? new NativeES(url, config) : new NativeES(url);
                  streams.push(source);
                  return source;
                };
                maskConstructor(ES, "EventSource", 1, NativeES.prototype);
                try { Object.defineProperty(NativeES.prototype, "constructor", { value: ES, writable: true, configurable: true }); } catch (e) {}
                root.EventSource = ES;
              }
            } catch (e) {}
            try {
              if (typeof root.fetch === "function") {
                var nativeFetch = root.fetch;
                var quietFetch = function (input, init) {
                  var controller = typeof AbortController === "function" ? new AbortController() : null;
                  if (!controller) { return nativeFetch.apply(root, arguments); }
                  var options = {};
                  if (init && typeof init === "object") {
                    for (var key in init) {
                      try { options[key] = init[key]; } catch (e) {}
                    }
                  }
                  var ownSignal = init && typeof init === "object" ? init.signal : undefined;
                  var carriedSignal = null;
                  try {
                    if (input && typeof input === "object" && input.signal && typeof input.signal.addEventListener === "function") {
                      carriedSignal = input.signal;
                    }
                  } catch (e) {}
                  var link = function (signal) {
                    if (!signal) { return; }
                    try {
                      if (signal.aborted) {
                        controller.abort(signal.reason);
                      } else if (typeof signal.addEventListener === "function") {
                        signal.addEventListener("abort", function () {
                          try { controller.abort(signal.reason); } catch (e) { try { controller.abort(); } catch (e2) {} }
                        });
                      }
                    } catch (e) {}
                  };
                  link(ownSignal);
                  link(carriedSignal);
                  options.signal = controller.signal;
                  try {
                    if (typeof WeakRef === "function") { controllers.push(new WeakRef(controller)); }
                    else { controllers.push(controller); }
                  } catch (e) { controllers.push(controller); }
                  prune();
                  return nativeFetch.call(root, input, options);
                };
                root.fetch = mask(quietFetch, "fetch", 1);
              }
            } catch (e) {}
            try {
              if (typeof root.XMLHttpRequest === "function" && root.XMLHttpRequest.prototype) {
                var proto = root.XMLHttpRequest.prototype;
                var nativeSend = proto.send;
                if (typeof nativeSend === "function") {
                  var quietSend = mask(function () {
                    var request = this;
                    try {
                      if (request && requests.indexOf(request) === -1) {
                        requests.push(request);
                        request.addEventListener("loadend", function () {
                          var at = requests.indexOf(request);
                          if (at !== -1) { requests.splice(at, 1); }
                        });
                      }
                    } catch (e) {}
                    return nativeSend.apply(this, arguments);
                  }, "send", nativeSend.length);
                  try { Object.defineProperty(proto, "send", { value: quietSend, writable: true, configurable: true, enumerable: true }); } catch (e) {}
                }
              }
            } catch (e) {}
            try {
              if (typeof root.Worker === "function") {
                var NativeWorker = root.Worker;
                var QW = function (url, options) {
                  var worker = arguments.length > 1 ? new NativeWorker(url, options) : new NativeWorker(url);
                  workers.push(worker);
                  return worker;
                };
                maskConstructor(QW, "Worker", 1, NativeWorker.prototype);
                try { Object.defineProperty(NativeWorker.prototype, "constructor", { value: QW, writable: true, configurable: true }); } catch (e) {}
                root.Worker = QW;
              }
            } catch (e) {}
            try {
              if (typeof root.SharedWorker === "function") {
                var NativeShared = root.SharedWorker;
                var QS = function (url, options) {
                  var shared = arguments.length > 1 ? new NativeShared(url, options) : new NativeShared(url);
                  workers.push(shared);
                  return shared;
                };
                maskConstructor(QS, "SharedWorker", 1, NativeShared.prototype);
                try { Object.defineProperty(NativeShared.prototype, "constructor", { value: QS, writable: true, configurable: true }); } catch (e) {}
                root.SharedWorker = QS;
              }
            } catch (e) {}
            try { root.addEventListener(token, handle, false); } catch (e) {}
            try {
              root.addEventListener("message", function (event) {
                try {
                  if (event && event.data === token) { handle(); }
                } catch (e) {}
              }, false);
            } catch (e) {}
          } catch (e) {}
        })();
        """
    }

    /// A Swift string as a JavaScript string literal: a script embedded in a
    /// script has to survive its own quotes, backslashes and line breaks.
    private static func jsString(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count + text.count / 4)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{2028}": out += "\\u2028"
            case "\u{2029}": out += "\\u2029"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    /// Joins the parts into one script: the helper function first, every part
    /// next, and the closing of that function last. No parts means no script, so
    /// a page that is not patched gets nothing of ours to read.
    private static func assemble(_ parts: [String]) -> String? {
        let body = parts.filter { !$0.isEmpty }.joined(separator: "\n")
        guard !body.isEmpty else { return nil }
        return header() + "\n" + body + "\n})();"
    }

    /// True when the persona a page is about to get is the phone's own, so the
    /// locale and time zone patches would only rewrite `Intl` to the values it
    /// already returns. This holds in device mode on the phone's own connection.
    /// Every other persona — an exit country's, or the fixed neutral one — is
    /// not the phone's, so the patches run (builds #104, #78).
    private static func reportsPhoneItself(_ silo: Silo) -> Bool {
        guard silo.timeZoneIdentifier == TimeZone.current.identifier else { return false }
        let phone = RegionMap.devicePersona
        return silo.localeIdentifier == phone.locale
            || silo.localeIdentifier == Locale.current.identifier
    }

    /// The iOS release the page is told this browser runs: the pool entry's when
    /// the agent is spoofed, this device's own when it is not. Capability answers
    /// are read from it, so the page never meets an API its claimed phone would
    /// not have, and never loses one it would.
    private static func claimedRelease(for silo: Silo) -> (major: Int, minor: Int) {
        if silo.reportsSpoofedUserAgent {
            return UserAgentPool.iosRelease(in: silo.userAgent)
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return (version.majorVersion, version.minorVersion)
    }

    // MARK: - Pieces

    /// Opens the one function every part of the script runs in, and installs the
    /// helpers that keep a patched function looking native: one that prints its
    /// own source is the easiest way to see that a browser was edited, so each
    /// replacement is registered as "[native code]", and the toString that
    /// reports it is registered too.
    ///
    /// The helpers are local. A page that lists the symbols and the properties
    /// of window finds nothing: no helper, no name. The assemble step closes
    /// this function after the last part.
    private static func header() -> String {
        """
        (function () {
          var fakes = new WeakMap();
          var nativeToString = Function.prototype.toString;
          // A native accessor or method is not a constructor: it has no own
          // prototype property, and a plain function does, so
          // hasOwnProperty("prototype") saw through every replacement. Each one
          // is rebuilt here as a method of a throwaway object, which carries no
          // prototype, is not constructable, and still receives the page's this.
          var shape = function (body) {
            return { call() { return body.apply(this, arguments); } }.call;
          };
          var mask = function (fn, name, length) {
            try {
              if (typeof fn !== "function") { return fn; }
              var shaped = shape(fn);
              fakes.set(shaped, "function " + (name || "anonymous") + "() { [native code] }");
              try { Object.defineProperty(shaped, "name", { value: name || "", configurable: true }); } catch (e) {}
              try {
                Object.defineProperty(shaped, "length",
                  { value: typeof length === "number" ? length : fn.length, configurable: true });
              } catch (e) {}
              return shaped;
            } catch (e) {}
            return fn;
          };
          var toString = function () {
            try {
              var fake = fakes.get(this);
              if (fake) { return fake; }
            } catch (e) {}
            var source = nativeToString.apply(this, arguments);
            // A clean iframe has its own copy of this wrapper and its own
            // fakes table, so a replacement made in this realm is not in that
            // table. The call still lands here with the real source of the
            // shaped method; the shape itself is enough to answer as native
            // code, and the function's name gives the native text (build #120).
            try {
              if (typeof this === "function"
                  && !Object.prototype.hasOwnProperty.call(this, "prototype")
                  && source.indexOf("return body.apply(this, arguments)") !== -1) {
                return "function " + (this.name || "anonymous") + "() { [native code] }";
              }
            } catch (e) {}
            return source;
          };
          toString = mask(toString, "toString");
          fakes.set(nativeToString, "function toString() { [native code] }");
          Function.prototype.toString = toString;
          // A real WebIDL getter refuses any receiver that is not that
          // interface; a getter that answers on {} is an edited browser.
          var brand = function (target, self) {
            try {
              if (self === target) { return true; }
              if (target && typeof target.isPrototypeOf === "function" && target.isPrototypeOf(self)) { return true; }
              if (typeof target === "function" && self instanceof target) { return true; }
            } catch (e) {}
            return false;
          };
          var define = function (target, name, value) {
            try {
              var getter = mask(function () {
                if (!brand(target, this)) { throw new TypeError("Type error"); }
                return value;
              }, "get " + name);
              Object.defineProperty(target, name, { get: getter, configurable: true, enumerable: true });
            } catch (e) {}
          };
          var replace = function (target, name, method) {
            try {
              var descriptor = Object.getOwnPropertyDescriptor(target, name);
              // The length is the native one: a page reads getImageData.length
              // as 4, and a replacement written without parameters answers 0.
              var length = descriptor && typeof descriptor.value === "function" ? descriptor.value.length : undefined;
              method = mask(method, name, length);
              if (descriptor && descriptor.get) {
                Object.defineProperty(target, name, { get: method, configurable: true, enumerable: descriptor.enumerable });
              } else {
                target[name] = method;
              }
            } catch (e) {}
            return method;
          };
          var assign = function (target, name, value) {
            try {
              var existing = Object.getOwnPropertyDescriptor(target, name);
              var length = existing && typeof existing.value === "function" ? existing.value.length : undefined;
              if (typeof value === "function") { value = mask(value, name, length); }
              Object.defineProperty(target, name, { value: value, writable: true, configurable: true, enumerable: true });
            } catch (e) {}
            return value;
          };
          var windowProto = function () {
            try { return Object.getPrototypeOf(window) || window; } catch (e) { return window; }
          };
          // A page has Navigator; a worker has WorkerNavigator. Both expose
          // navigator, so patch its own prototype instead of naming one that
          // may not exist in the worker (build #117).
          var navProto = function () {
            try {
              if (typeof Navigator === "function" && Navigator.prototype) { return Navigator.prototype; }
            } catch (e) {}
            try { return Object.getPrototypeOf(navigator); } catch (e) { return null; }
          };
          // A constructor has to stay one: a page runs new on it. It keeps the
          // native prototype, fixed and not writable, the way a built-in
          // constructor does.
          var keepConstructor = function (fn, name, proto) {
            try { Object.defineProperty(fn, "name", { value: name, configurable: true }); } catch (e) {}
            try {
              Object.defineProperty(fn, "prototype", { value: proto, writable: false, enumerable: false, configurable: false });
            } catch (e) {}
            return fn;
          };
          var tool = { mask: mask, define: define, replace: replace, assign: assign, windowProto: windowProto, navProto: navProto, keepConstructor: keepConstructor };
        """
    }

    /// A page cannot read the clipboard at all. The owner turned the reads off
    /// outright in 49.5: every read is refused with the error Safari raises when
    /// a read is not permitted, even when the page wrote that same text under a
    /// tap in this Cellu. Copy, cut and write are untouched, and text the user
    /// pastes with their own finger into a field still goes in — that is the
    /// user handing the text over, not a read by the app.
    private static func clipboardLock() -> String {
        """
        (function () {
          try {
            var deny = function () {
              return Promise.reject(new DOMException("Read permission denied.", "NotAllowedError"));
            };
            var readText = deny;
            var read = deny;
            if (window.Clipboard && Clipboard.prototype) {
              tool.replace(Clipboard.prototype, "read", read);
              tool.replace(Clipboard.prototype, "readText", readText);
            }
            // Asking for the read permission reports what a read reports, so a
            // feature test and a real read agree with each other.
            var permissions = navigator.permissions;
            if (permissions && permissions.query) {
              var query = permissions.query;
              var permissionsProto = (window.Permissions && Permissions.prototype && Permissions.prototype.query) ? Permissions.prototype : permissions;
              tool.replace(permissionsProto, "query", function (descriptor) {
                try {
                  if (descriptor && descriptor.name === "clipboard-read") {
                    // A real answer is a PermissionStatus: a plain object reads
                    // as [object Object] where Safari reads
                    // [object PermissionStatus]. The read is closed here, so the
                    // answer is always denied, and a feature test and a real
                    // read agree with each other.
                    var state = "denied";
                    var status = null;
                    try {
                      if (window.PermissionStatus && PermissionStatus.prototype) {
                        status = Object.create(PermissionStatus.prototype);
                      }
                    } catch (e) { status = null; }
                    if (!status) { status = {}; }
                    try { Object.defineProperty(status, "state", { value: state, enumerable: true, configurable: true }); }
                    catch (e) { status.state = state; }
                    try { Object.defineProperty(status, "name", { value: "clipboard-read", enumerable: true, configurable: true }); }
                    catch (e) { status.name = "clipboard-read"; }
                    try { Object.defineProperty(status, Symbol.toStringTag, { value: "PermissionStatus", configurable: true }); } catch (e) {}
                    if (!status.onchange) { try { status.onchange = null; } catch (e) {} }
                    if (!status.addEventListener) {
                      status.addEventListener = function () {};
                      status.removeEventListener = function () {};
                      status.dispatchEvent = function () { return true; };
                    }
                    return Promise.resolve(status);
                  }
                } catch (e) {}
                return query.apply(this, arguments);
              });
            }
            // The editing command is the other way to ask for a paste. It has no
            // text to hand back here, so it stays refused.
            if (window.Document && Document.prototype.execCommand) {
              var execCommand = Document.prototype.execCommand;
              tool.replace(Document.prototype, "execCommand", function (command) {
                try {
                  if (String(command).toLowerCase() === "paste") { return false; }
                } catch (e) {}
                return execCommand.apply(this, arguments);
              });
            }
          } catch (e) {}
        })();
        """
    }

    /// The plugin list and the PDF flag, made to agree. The list is a fixed
    /// table now: five PDF entries when the page can show a PDF inline, nothing
    /// when it cannot, and no Safari produces an empty list with the flag on. An
    /// app's web view can, so the flag is the one that moves, and only when the
    /// two already disagree: nothing is claimed about a browser that agrees
    /// with itself.
    private static func pluginPatch() -> String {
        """
        (function () {
          try {
            var plugins = navigator.plugins;
            if (plugins && plugins.length === 0 && navigator.pdfViewerEnabled === true) {
              tool.define(tool.navProto(), "pdfViewerEnabled", false);
            }
          } catch (e) {}
        })();
        """
    }

    private static func localePatch(_ locale: String) -> String {
        let tag = locale.replacingOccurrences(of: "_", with: "-")
        let language = tag.split(separator: "-").first.map(String.init) ?? "en"
        return """
        (function () {
          try {
            var tag = "\(tag)";
            // Safari reports a preferred list, so a locale with a region is
            // followed by its bare language, and a locale without one is alone.
            var languages = tag === "\(language)" ? [tag] : [tag, "\(language)"];
            // language is languages[0], as Safari reports it, and it matches
            // the Accept-Language header the silo sends.
            tool.define(tool.navProto(), "language", tag);
            // A fresh array per read, like the platform gives, so a page cannot
            // change this book's answer by pushing into the last one.
            Object.defineProperty(tool.navProto(), "languages", {
              get: tool.mask(function () { return languages.slice(); }, "get languages"),
              configurable: true, enumerable: true
            });
            // Every Intl constructor takes the book's locale when the page
            // names none, and reports it back from resolvedOptions (build 81).
            // Before this, Collator, PluralRules and the rest answered with
            // the phone's own locale on every Cellu: one shared value that
            // linked two books and disagreed with navigator.language.
            var wrap = function (name) {
              try {
                var I = window.Intl;
                var Native = I && I[name];
                if (typeof Native !== "function") { return; }
                var Wrapped = function (locales, options) {
                  if (arguments.length === 0 || locales === undefined || locales === null) {
                    return new Native(tag, options);
                  }
                  return new Native(locales, options);
                };
                tool.keepConstructor(Wrapped, name, Native.prototype);
                try { Object.defineProperty(Wrapped, "length", { value: 0, configurable: true }); } catch (e) {}
                try { Wrapped.supportedLocalesOf = Native.supportedLocalesOf; } catch (e) {}
                try {
                  Object.defineProperty(Native.prototype, "constructor",
                    { value: Wrapped, writable: true, configurable: true });
                } catch (e) {}
                try {
                  Object.defineProperty(I, name,
                    { value: Wrapped, writable: true, configurable: true, enumerable: false });
                } catch (e) {}
                if (Native.prototype && Native.prototype.resolvedOptions) {
                  var resolved = Native.prototype.resolvedOptions;
                  tool.replace(Native.prototype, "resolvedOptions", function () {
                    var options = resolved.apply(this, arguments);
                    try { options.locale = tag; } catch (e) {}
                    return options;
                  });
                }
              } catch (e) {}
            };
            var names = ["DateTimeFormat", "NumberFormat", "Collator", "PluralRules",
                         "RelativeTimeFormat", "ListFormat", "DisplayNames", "Segmenter"];
            for (var n = 0; n < names.length; n += 1) { wrap(names[n]); }
            // The locale methods take the book's language too when the page
            // names none (build 81): before this, Number, BigInt, Array and
            // String formatting read the phone's real locale.
            var localize = function (target, name) {
              try {
                var method = target && target[name];
                if (typeof method !== "function") { return; }
                tool.replace(target, name, function () {
                  var args = Array.prototype.slice.call(arguments);
                  if (args.length === 0) { args.push(tag); }
                  else if (args[0] === undefined || args[0] === null) { args[0] = tag; }
                  return method.apply(this, args);
                });
              } catch (e) {}
            };
            localize(window.String && String.prototype, "toLocaleLowerCase");
            localize(window.String && String.prototype, "toLocaleUpperCase");
            localize(window.Number && Number.prototype, "toLocaleString");
            localize(window.BigInt && BigInt.prototype, "toLocaleString");
            localize(window.Array && Array.prototype, "toLocaleString");
          } catch (e) {}
        })();
        """
    }

    /// The whole date surface, not just one number. WebKit answers the offset
    /// and the resolved options from the phone's zone, and it answers
    /// `toString`, `toTimeString`, the three locale methods and what a formatter
    /// prints from that same zone: leaving one of them on the device zone gives
    /// a browser whose clock disagrees with itself, which is a plainer tell than
    /// the wrong zone would have been. Every one of them is answered from the
    /// silo's zone here, so the clock a site reads is the clock of the country
    /// its proxy exits in.
    private static func timezonePatch(_ zone: String, _ locale: String) -> String {
        let tag = locale.replacingOccurrences(of: "_", with: "-")
        return """
        (function () {
          try {
            var zone = "\(zone)";
            var tag = "\(tag)";
            // A worker has no `window`: the global object is `self`. Everything
            // here that installs on the global goes through `scope`, so the
            // clock a worker reports is the same clock the page reports.
            var scope = (typeof window !== "undefined" && window) ? window
                      : (typeof self !== "undefined" && self) ? self : this;
            var nativeOffset = Date.prototype.getTimezoneOffset;
            function zoneOffset(date) {
              try {
                var formatter = new Intl.DateTimeFormat("en-US", {
                  timeZone: zone, hour12: false,
                  year: "numeric", month: "2-digit", day: "2-digit",
                  hour: "2-digit", minute: "2-digit", second: "2-digit"
                });
                var parts = {};
                formatter.formatToParts(date).forEach(function (part) { parts[part.type] = part.value; });
                var hour = parts.hour === "24" ? 0 : parseInt(parts.hour, 10);
                var asUTC = Date.UTC(parseInt(parts.year, 10), parseInt(parts.month, 10) - 1,
                                     parseInt(parts.day, 10), hour, parseInt(parts.minute, 10), parseInt(parts.second, 10));
                return -Math.round((asUTC - date.getTime()) / 60000);
              } catch (e) {
                return null;
              }
            }
            // An instant that, rendered by the phone's own rules, shows the wall
            // clock the silo's zone would show. The native formatters then do
            // the formatting, so the shape of the string stays Apple's.
            function wall(date) {
              var real = null;
              try { real = nativeOffset.call(date); } catch (e) {}
              var mine = zoneOffset(date);
              if (real === null || mine === null || real === mine) { return null; }
              return new Date(date.getTime() + (real - mine) * 60000);
            }
            function label(date) {
              try {
                var parts = new Intl.DateTimeFormat(tag, { timeZone: zone, timeZoneName: "long" }).formatToParts(date);
                for (var i = 0; i < parts.length; i++) {
                  if (parts[i].type === "timeZoneName") { return parts[i].value; }
                }
              } catch (e) {}
              return "";
            }
            // "GMT+0100 (CET)", spelled the way Date.toString spells it.
            function suffix(date) {
              var mine = zoneOffset(date);
              if (mine === null) { return null; }
              var sign = mine <= 0 ? "+" : "-";
              var abs = Math.abs(mine);
              var hours = Math.floor(abs / 60);
              var minutes = abs % 60;
              var stamp = "GMT" + sign + (hours < 10 ? "0" : "") + hours + (minutes < 10 ? "0" : "") + minutes;
              var name = label(date);
              return name ? stamp + " (" + name + ")" : stamp;
            }
            tool.replace(Date.prototype, "getTimezoneOffset", function () {
              var mine = zoneOffset(this);
              return mine === null ? nativeOffset.call(this) : mine;
            });
            // The local getters read the same instant in the phone's zone, so
            // they were the last way a page could ask what time it is here.
            // Each one answers from the shifted instant `wall` already makes,
            // so a page that asks the hour gets the hour `toString` shows.
            var getters = ["getHours", "getMinutes", "getSeconds", "getDay",
                           "getDate", "getMonth", "getFullYear", "getYear"];
            getters.forEach(function (name) {
              var nativeGet = Date.prototype[name];
              if (typeof nativeGet !== "function") { return; }
              tool.replace(Date.prototype, name, function () {
                var moved = wall(this) || this;
                return nativeGet.call(moved);
              });
            });
            var nativeToString = Date.prototype.toString;
            tool.replace(Date.prototype, "toString", function () {
              // Same offset as the device: the wall clock is already right and
              // only the zone name has to be corrected.
              var moved = wall(this) || this;
              var tail = suffix(this);
              if (!tail) { return nativeToString.apply(this, arguments); }
              try {
                return nativeToString.call(moved).replace(/GMT[+-]\\d{4}( \\([^)]*\\))?$/, tail);
              } catch (e) {
                return nativeToString.apply(this, arguments);
              }
            });
            var nativeTimeString = Date.prototype.toTimeString;
            if (nativeTimeString) {
              tool.replace(Date.prototype, "toTimeString", function () {
                var moved = wall(this) || this;
                var tail = suffix(this);
                if (!tail) { return nativeTimeString.apply(this, arguments); }
                try {
                  return nativeTimeString.call(moved).replace(/GMT[+-]\\d{4}( \\([^)]*\\))?$/, tail);
                } catch (e) {
                  return nativeTimeString.apply(this, arguments);
                }
              });
            }
            // The locale methods take the same zone unless the page names one.
            var shapes = {
              toLocaleString: { year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric", second: "numeric" },
              toLocaleDateString: { year: "numeric", month: "numeric", day: "numeric" },
              toLocaleTimeString: { hour: "numeric", minute: "numeric", second: "numeric" }
            };
            Object.keys(shapes).forEach(function (name) {
              var original = Date.prototype[name];
              if (!original) { return; }
              tool.replace(Date.prototype, name, function (locales, options) {
                try {
                  var shape = {};
                  var base = shapes[name];
                  for (var key in base) { shape[key] = base[key]; }
                  if (options) { for (var given in options) { shape[given] = options[given]; } }
                  if (!shape.timeZone) { shape.timeZone = zone; }
                  return new Intl.DateTimeFormat(locales, shape).format(this);
                } catch (e) {
                  return original.apply(this, arguments);
                }
              });
            });
            // A formatter asks the phone for its zone when the page does not name
            // one, so the default answer is the silo's zone too.
            if (typeof Intl !== "undefined" && Intl.DateTimeFormat) {
              var NativeFormat = Intl.DateTimeFormat;
              var ZonedFormat = function (locales, options) {
                var shape = {};
                try { if (options) { for (var key in options) { shape[key] = options[key]; } } } catch (e) {}
                if (!shape.timeZone) { shape.timeZone = zone; }
                return new NativeFormat(locales, shape);
              };
              // A formatter is a constructor, so it keeps one: the native
              // prototype, a length of 0 as Safari reports, and its own name.
              // The prototype points back at the wrapper, which is what a
              // native formatter does; a wrapper that adopts the prototype but
              // not the constructor is a shape a page can measure.
              tool.keepConstructor(ZonedFormat, "DateTimeFormat", NativeFormat.prototype);
              try { Object.defineProperty(ZonedFormat, "length", { value: 0, configurable: true }); } catch (e) {}
              try { ZonedFormat.supportedLocalesOf = NativeFormat.supportedLocalesOf; } catch (e) {}
              try {
                Object.defineProperty(NativeFormat.prototype, "constructor",
                  { value: ZonedFormat, writable: true, configurable: true });
              } catch (e) {}
              // A plain assignment keeps the property's own flags, so the
              // formatter is not suddenly enumerable on Intl.
              try { Intl.DateTimeFormat = ZonedFormat; } catch (e) {
                try {
                  Object.defineProperty(Intl, "DateTimeFormat",
                    { value: ZonedFormat, writable: true, configurable: true, enumerable: false });
                } catch (error) {}
              }
            }
            if (typeof Intl !== "undefined" && Intl.DateTimeFormat && Intl.DateTimeFormat.prototype.resolvedOptions) {
              var resolved = Intl.DateTimeFormat.prototype.resolvedOptions;
              tool.replace(Intl.DateTimeFormat.prototype, "resolvedOptions", function () {
                var options = resolved.apply(this, arguments);
                try { options.timeZone = zone; } catch (e) {}
                return options;
              });
            }
            // Two holes were left by the surface above. `Date()` with no `new`
            // formats the current time itself, and every string that names no
            // zone is read as the phone's wall clock. Both are answered from
            // the silo's zone here, and so is Temporal, which reads the zone
            // from the engine and is reached by nothing else in this patch.
            var NativeDate = Date;
            var nativeParse = NativeDate.parse;
            var shift = function (date) {
              var real = null;
              try { real = nativeOffset.call(date); } catch (e) {}
              var mine = zoneOffset(date);
              if (real === null || mine === null) { return 0; }
              return (real - mine) * 60000;
            };
            // A string that names no zone is the local wall clock, which is what
            // WebKit reads it as. A date alone is UTC by the language rule, and a
            // string that names a zone is already an instant.
            var isLocalText = function (text) {
              if (typeof text !== "string") { return false; }
              var trimmed = text.replace(/^\\s+|\\s+$/g, "");
              if (/^\\d{4}-\\d{2}-\\d{2}$/.test(trimmed)) { return false; }
              if (/(Z|GMT|UTC)$/i.test(trimmed)) { return false; }
              if (/[+-]\\d{2}:?\\d{2}$/.test(trimmed)) { return false; }
              if (/ [A-Z]{3,5}$/.test(trimmed)) { return false; }
              return true;
            };
            var personaParse = function (text) {
              var value = nativeParse.call(NativeDate, text);
              if (value !== value || !isLocalText(text)) { return value; }
              return value - shift(new NativeDate(value));
            };
            // `new Date(year, month, ...)` is a wall clock too, and moves the
            // same way: the persona's clock for that hour, not the phone's.
            var personaInstant = function (args) {
              var made = new NativeDate(args[0], args[1],
                args.length > 2 ? args[2] : 1,
                args.length > 3 ? args[3] : 0,
                args.length > 4 ? args[4] : 0,
                args.length > 5 ? args[5] : 0,
                args.length > 6 ? args[6] : 0);
              return made.getTime() - shift(made);
            };
            // A Proxy keeps the engine's own constructor behind it, so `new
            // Date`, `instanceof Date`, `Date.now` and `Date.UTC` are untouched
            // and the function still prints as native code; only the calls that
            // read the zone are answered differently.
            var DateProxy = new Proxy(NativeDate, {
              apply: function () {
                return String(new NativeDate());
              },
              construct: function (target, args, newTarget) {
                if (args.length === 1 && typeof args[0] === "string") {
                  return Reflect.construct(NativeDate, [personaParse(args[0])], newTarget);
                }
                if (args.length > 1) {
                  var moved = personaInstant(args);
                  if (moved === moved) { return Reflect.construct(NativeDate, [moved], newTarget); }
                }
                return Reflect.construct(NativeDate, args, newTarget);
              }
            });
            tool.replace(NativeDate, "parse", function (text) {
              return personaParse(text);
            });
            try {
              Object.defineProperty(NativeDate.prototype, "constructor",
                { value: DateProxy, writable: true, configurable: true });
            } catch (e) {}
            try { scope.Date = DateProxy; } catch (e) {
              try {
                Object.defineProperty(scope, "Date",
                  { value: DateProxy, writable: true, configurable: true });
              } catch (error) {}
            }
            try {
              if (typeof Temporal === "object" && Temporal && Temporal.Now) {
                tool.replace(Temporal.Now, "timeZoneId", function () { return zone; });
                ["zonedDateTimeISO", "plainDateTimeISO", "plainDateISO",
                 "plainTimeISO"].forEach(function (name) {
                  var nativeNow = Temporal.Now[name];
                  if (typeof nativeNow !== "function") { return; }
                  tool.replace(Temporal.Now, name, function (given) {
                    return nativeNow.call(Temporal.Now, given === undefined ? zone : given);
                  });
                });
              }
            } catch (e) {}
          } catch (e) {}
        })();
        """
    }

    private static func userAgentPatch(_ agent: String) -> String {
        """
        (function () {
          try {
            var agent = "\(agent)";
            tool.define(tool.navProto(), "userAgent", agent);
            tool.define(tool.navProto(), "appVersion", agent.replace("Mozilla/", ""));
            tool.define(tool.navProto(), "vendor", "Apple Computer, Inc.");
            tool.define(tool.navProto(), "platform", "iPhone");
            tool.define(tool.navProto(), "maxTouchPoints", 5);
          } catch (e) {}
        })();
        """
    }

    /// Canvas readback is where a phone's GPU shows through, and an image that
    /// changes between two reads is itself a fingerprint. The noise comes from a
    /// sequence seeded with this unit's own seed and restarted on every read, so
    /// the same page always gets the same image and two books get different ones.
    /// OffscreenCanvas is patched the same way: a page that hashes one and not
    /// the other would otherwise catch the difference.
    ///
    /// How much of the picture moves, and by how many steps, comes from the
    /// unit too: **4% to 16% of the pixels, one to three steps** (build #100).
    /// The batch before it moved 42% to 95% of the pixels by 7 to 24 steps,
    /// which was a haze no real panel produces; real iPhones differ in a few
    /// pixels and only by a step or two. Distinctness comes from the sequence,
    /// not from the strength: the xorshift and the per-variant seed below keep
    /// all 988 variants apart, and one changed pixel changes the hash.
    ///
    /// Two things make the distance real. The step moves **up or down** per
    /// pixel instead of only up: with an upward-only step every variant walked
    /// white to 254 and stopped, so all of them agreed on every bright pixel,
    /// while a signed step keeps one variant at 255 and takes the other to
    /// 255−n. And the sequence is a 32-bit xorshift, not the linear one it used
    /// to be — see the note in the literal. The three channels move on their
    /// own: green and blue pick **their own sign** and may add the unit's own
    /// tint (0 to 2 steps) to part of the moved pixels, so the picture differs
    /// in colour as well as in brightness, and no fixed rule such as
    /// dG − dR = tint holds on every moved pixel — the relation the previous
    /// patch left for a page to test (build #100).
    private static func canvasPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var seed = \(phone.canvasSeed) + 1;
            // The sequence used to be a linear congruential step on a double,
            // `state * 1103515245 + 12345`. That product is 2.4e18, past the
            // 9e15 a double holds exactly, so the low bits were rounded away and
            // every seed collapsed onto one short cycle: two variants produced
            // the same noise shifted by a pixel, which is why 400 distinct hashes
            // still looked like one device. This is a 32-bit xorshift, exact in
            // doubles, seeded through a mixing step so neighbouring seeds start
            // far apart on a cycle of 2^32 - 1.
            var mix = function (x) {
              x = (x ^ (x >>> 16)) >>> 0;
              x = Math.imul(x, 0x7feb352d) >>> 0;
              x = (x ^ (x >>> 15)) >>> 0;
              x = Math.imul(x, 0x846ca68b) >>> 0;
              return (x ^ (x >>> 16)) >>> 0;
            };
            var start = mix(seed) || 1;
            var state = start;
            var density = \(phone.canvasDensityHundredths) / 10000;
            var delta = \(phone.canvasStep);
            var tint = \(phone.canvasTint);
            var next = function () {
              state ^= state << 13;
              state >>>= 0;
              state ^= state >>> 17;
              state ^= state << 5;
              state >>>= 0;
              return state / 4294967296;
            };
            var move = function (value, sign, amount) {
              if (value >= 255) { return sign < 0 ? 255 - amount : 255; }
              if (value <= 0) { return sign > 0 ? amount : 0; }
              var moved = value + sign * amount;
              if (moved < 0) { return 0; }
              if (moved > 255) { return 255; }
              return moved;
            };
            var noise = function (image) {
              try {
                state = start;
                var data = image.data;
                for (var i = 0; i < data.length; i += 4) {
                  if (next() < density) {
                    var sign = next() < 0.5 ? -1 : 1;
                    data[i] = move(data[i], sign, delta);
                    var green = next() < 0.5 ? -1 : 1;
                    var blue = next() < 0.5 ? -1 : 1;
                    data[i + 1] = move(data[i + 1], green, delta + (next() < 0.5 ? 0 : tint));
                    data[i + 2] = move(data[i + 2], blue, delta + (next() < 0.5 ? 0 : tint));
                  }
                }
              } catch (e) {}
              return image;
            };
            // The same noise on a raw pixel buffer, for the readbacks that do
            // not hand back an ImageData.
            var noiseBytes = function (data, stride, channels) {
              try {
                state = start;
                for (var i = 0; i + channels <= data.length; i += stride) {
                  if (next() < density) {
                    for (var c = 0; c < channels; c += 1) {
                      var sign = next() < 0.5 ? -1 : 1;
                      data[i + c] = move(data[i + c], sign, delta + (next() < 0.5 ? 0 : tint));
                    }
                  }
                }
              } catch (e) {}
            };
            if (window.CanvasRenderingContext2D) {
              var getImageData = CanvasRenderingContext2D.prototype.getImageData;
              if (getImageData) {
                tool.replace(CanvasRenderingContext2D.prototype, "getImageData", function () {
                  return noise(getImageData.apply(this, arguments));
                });
              }
            }
            if (window.OffscreenCanvasRenderingContext2D) {
              var offscreen = OffscreenCanvasRenderingContext2D.prototype.getImageData;
              if (offscreen) {
                tool.replace(OffscreenCanvasRenderingContext2D.prototype, "getImageData", function () {
                  return noise(offscreen.apply(this, arguments));
                });
              }
            }
            if (window.HTMLCanvasElement) {
              var toDataURL = HTMLCanvasElement.prototype.toDataURL;
              if (toDataURL) {
                tool.replace(HTMLCanvasElement.prototype, "toDataURL", function () {
                  try {
                    var copy = document.createElement("canvas");
                    copy.width = this.width;
                    copy.height = this.height;
                    var context = copy.getContext("2d");
                    context.drawImage(this, 0, 0);
                    var image = getImageData.call(context, 0, 0, copy.width, copy.height);
                    noise(image);
                    context.putImageData(image, 0, 0);
                    return toDataURL.apply(copy, arguments);
                  } catch (e) {
                    return toDataURL.apply(this, arguments);
                  }
                });
              }
              var toBlob = HTMLCanvasElement.prototype.toBlob;
              if (toBlob) {
                tool.replace(HTMLCanvasElement.prototype, "toBlob", function (callback) {
                  try {
                    var copy = document.createElement("canvas");
                    copy.width = this.width;
                    copy.height = this.height;
                    var context = copy.getContext("2d");
                    context.drawImage(this, 0, 0);
                    var image = getImageData.call(context, 0, 0, copy.width, copy.height);
                    noise(image);
                    context.putImageData(image, 0, 0);
                    return toBlob.apply(copy, arguments);
                  } catch (e) {
                    return toBlob.apply(this, arguments);
                  }
                });
              }
            }
            // The other three readbacks return the same pixels by other routes,
            // so one left alone would hand a page the true image and a
            // contradiction with the noised one. readPixels is noised in place,
            // and the two that return a bitmap are drawn through a copy first.
            var gl = function (prototype) {
              if (!prototype || !prototype.readPixels) { return; }
              var readPixels = prototype.readPixels;
              tool.replace(prototype, "readPixels", function (x, y, width, height, format, type, pixels) {
                readPixels.apply(this, arguments);
                try {
                  if (pixels && pixels.BYTES_PER_ELEMENT === 1 && pixels.length) {
                    var channels = format === 6408 ? 4 : (format === 6407 ? 3 : 1);
                    noiseBytes(pixels, channels, Math.min(channels, 3));
                  }
                } catch (e) {}
              });
            };
            gl(window.WebGLRenderingContext && WebGLRenderingContext.prototype);
            gl(window.WebGL2RenderingContext && WebGL2RenderingContext.prototype);
            if (window.OffscreenCanvas && OffscreenCanvas.prototype.convertToBlob && offscreen) {
              var convertToBlob = OffscreenCanvas.prototype.convertToBlob;
              tool.replace(OffscreenCanvas.prototype, "convertToBlob", function () {
                try {
                  var copy = new OffscreenCanvas(this.width, this.height);
                  var context = copy.getContext("2d");
                  context.drawImage(this, 0, 0);
                  var image = offscreen.call(context, 0, 0, copy.width, copy.height);
                  noise(image);
                  context.putImageData(image, 0, 0);
                  return convertToBlob.apply(copy, arguments);
                } catch (e) {
                  return convertToBlob.apply(this, arguments);
                }
              });
            }
            if (window.createImageBitmap) {
              var nativeBitmap = window.createImageBitmap;
              tool.assign(window, "createImageBitmap", function (source) {
                try {
                  var width = source && source.width;
                  var height = source && source.height;
                  if (width > 0 && height > 0) {
                    var copy = document.createElement("canvas");
                    copy.width = width;
                    copy.height = height;
                    var context = copy.getContext("2d");
                    context.drawImage(source, 0, 0);
                    var image = getImageData.call(context, 0, 0, width, height);
                    noise(image);
                    context.putImageData(image, 0, 0);
                    var rest = Array.prototype.slice.call(arguments, 1);
                    return nativeBitmap.apply(window, [copy].concat(rest));
                  }
                } catch (e) {}
                return nativeBitmap.apply(window, arguments);
              });
            }
          } catch (e) {
            // Fail closed (build #114): a broken canvas patch must not leave the
            // real phone's pixels readable.
            try {
              var blocked = tool.mask(function () {
                throw new DOMException("Canvas is not available.", "SecurityError");
              }, "toDataURL");
              if (window.HTMLCanvasElement) {
                HTMLCanvasElement.prototype.toDataURL = blocked;
                HTMLCanvasElement.prototype.toBlob = blocked;
              }
              if (window.CanvasRenderingContext2D) {
                CanvasRenderingContext2D.prototype.getImageData = blocked;
              }
            } catch (e2) {}
          }
        })();
        """
    }

    /// Text metrics are a font fingerprint too: `measureText` returns the width
    /// and the ink box of a string, and two units on one iPhone would answer
    /// with the same numbers for every font. A real iPhone's panel and font
    /// rasteriser differ in the last digits, so this unit scales every metric
    /// by its own tiny factor — at most ±0.02% (build #100), which keeps line
    /// breaks unchanged and moves the numbers a detector hashes.
    ///
    /// The shift lives on `TextMetrics.prototype`, so every way a page reads a
    /// measurement — `measureText(...).width`, a stored `TextMetrics`, the
    /// bounding boxes — gets the same scaled number, and `Object.keys` on a
    /// result still finds nothing of ours. The getter prints as native code.
    private static func textPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var shift = \(phone.textShiftBillionths) / 1000000000;
            var proto = (typeof TextMetrics === "function" && TextMetrics.prototype) ? TextMetrics.prototype : null;
            if (!proto) { return; }
            var names = ["width", "actualBoundingBoxLeft", "actualBoundingBoxRight",
                         "actualBoundingBoxAscent", "actualBoundingBoxDescent",
                         "fontBoundingBoxAscent", "fontBoundingBoxDescent"];
            for (var i = 0; i < names.length; i += 1) {
              (function (name) {
                var descriptor = Object.getOwnPropertyDescriptor(proto, name);
                if (!descriptor || typeof descriptor.get !== "function") { return; }
                var get = descriptor.get;
                var wrapped = tool.mask(function () {
                  var value = get.call(this);
                  if (typeof value !== "number" || !isFinite(value)) { return value; }
                  return value * (1 + shift);
                }, "get " + name);
                Object.defineProperty(proto, name, {
                  get: wrapped,
                  configurable: true,
                  enumerable: descriptor.enumerable
                });
              })(names[i]);
            }
          } catch (e) {}
        })();
        """
    }

    /// Text in the page is measured by two routes: canvas `measureText`, which
    /// `textPatch` scales, and a span's box in the DOM, which a fingerprint
    /// agent hashes as its font preferences (build #113). The same tiny shift
    /// is put on a span's rectangle, so every variant answers that reading with
    /// its own numbers while the font list stays the phone's real one. Fingerprint
    /// scripts measure those spans inside a hidden same-origin iframe, so the
    /// frame's own window gets the same patch when the page reads it (build
    /// #113). Only spans are touched, so ordinary layout is left alone.
    private static func fontPreferencesPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var shift = \(phone.textShiftBillionths) / 1000000000;
            var marked = new WeakSet();
            var install = function (win) {
              try {
                if (!win || marked.has(win)) { return; }
                marked.add(win);
                var Span = win.HTMLSpanElement;
                var ElementProto = win.Element && win.Element.prototype;
                if (!Span || !ElementProto || typeof ElementProto.getBoundingClientRect !== "function") { return; }
                var currentRect = Object.getOwnPropertyDescriptor(Span.prototype, "getBoundingClientRect");
                if (currentRect && currentRect.value && currentRect.value !== ElementProto.getBoundingClientRect) { return; }
                var nativeRect = ElementProto.getBoundingClientRect;
                var Rect = win.DOMRect;
                var rect = tool.mask(function () {
                  var box = nativeRect.apply(this, arguments);
                  try {
                    var width = box.width * (1 + shift);
                    var height = box.height * (1 + shift);
                    if (typeof Rect === "function") {
                      return new Rect(box.x, box.y, width, height);
                    }
                    return { x: box.x, y: box.y, width: width, height: height,
                             top: box.top, left: box.left, right: box.left + width, bottom: box.top + height };
                  } catch (e) { return box; }
                }, "getBoundingClientRect");
                Object.defineProperty(Span.prototype, "getBoundingClientRect", {
                  value: rect, writable: true, enumerable: true, configurable: true
                });
              } catch (e) {}
            };
            install(window);
            var frameProto = (typeof HTMLIFrameElement === "function") ? HTMLIFrameElement.prototype : null;
            if (!frameProto) { return; }
            ["contentWindow", "contentDocument"].forEach(function (name) {
              var descriptor = null;
              var node = frameProto;
              while (node && !descriptor) {
                descriptor = Object.getOwnPropertyDescriptor(node, name);
                if (!descriptor) { node = Object.getPrototypeOf(node); }
              }
              if (!descriptor || typeof descriptor.get !== "function") { return; }
              var get = descriptor.get;
              var wrappedFrame = tool.mask(function () {
                var value = get.call(this);
                try {
                  install(name === "contentWindow" ? value : (value && value.defaultView));
                } catch (e) {}
                return value;
              }, "get " + name);
              Object.defineProperty(frameProto, name, {
                get: wrappedFrame,
                configurable: true,
                enumerable: descriptor.enumerable
              });
            });
          } catch (e) {}
        })();
        """
    }

    /// The audio buffer latency a page reads from `AudioContext.baseLatency`
    /// differs a few microseconds between phones, and a fingerprint agent hashes
    /// it. Every variant answers with its own value (build #113), so two Cellus
    /// stay apart even where canvas and audio readback are skipped.
    private static func audioBaseLatencyPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var proto = (typeof AudioContext === "function" && AudioContext.prototype) ? AudioContext.prototype : null;
            if (!proto) { return; }
            var descriptor = null;
            var node = proto;
            while (node && !descriptor) {
              descriptor = Object.getOwnPropertyDescriptor(node, "baseLatency");
              if (!descriptor) { node = Object.getPrototypeOf(node); }
            }
            if (!descriptor || typeof descriptor.get !== "function") { return; }
            var latency = \(phone.audioBaseLatencyMicroseconds) / 1000000;
            var getLatency = tool.mask(function () { return latency; }, "get baseLatency");
            Object.defineProperty(node, "baseLatency", {
              get: getLatency,
              configurable: true,
              enumerable: descriptor.enumerable
            });
          } catch (e) {}
        })();
        """
    }

    /// What WebKit reports about the GPU behind the phone the agent names. iOS
    /// answers the debug-renderer query with the same two constants on every
    /// iPhone — "Apple Inc." and "Apple GPU" — and keeps the extension that
    /// exposes them, so a different vendor or a hidden extension is what makes a
    /// spoofed iPhone look edited. The limits are the platform values for an
    /// Apple A-series GPU, the same ones a real iPhone returns.
    /// The GPU name of the phone, given only where the engine does not already
    /// answer it (build 92).
    ///
    /// An iPhone's own WebKit already reports the Apple GPU, the vendor and the
    /// limits below. Overwriting that with a table gave a spoofed browser the
    /// one mismatch a deep read can see: the name it reports against the
    /// hardware that actually draws its frames. So a value the engine gives is
    /// kept, and the table is only a fallback for an answer that is empty or
    /// generic.
    private static func gpuPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        let gpu = phone.gpu
        return """
        (function () {
          try {
            var keep = function (native, wanted) {
              if (typeof wanted === "string") {
                return (typeof native === "string" && native !== "" && native !== "WebKit WebGL") ? native : wanted;
              }
              return (typeof native === "number" && native > 0) ? native : wanted;
            };
            var limits = {
              3379: \(gpu.maxTextureSize),
              34024: \(gpu.maxRenderbufferSize),
              36347: \(gpu.vertexUniforms),
              36348: \(gpu.fragmentUniforms),
              34930: \(gpu.textureUnits),
              34076: \(gpu.cubeMapSize)
            };
            var patch = function (prototype) {
              if (!prototype || !prototype.getParameter) { return; }
              var getParameter = prototype.getParameter;
              var wrappedGpu = tool.replace(prototype, "getParameter", function (parameter) {
                if (parameter === 37445) { return keep(getParameter.call(this, parameter), "\(gpu.vendor)"); }
                if (parameter === 37446) { return keep(getParameter.call(this, parameter), "\(gpu.renderer)"); }
                if (parameter === 3386) {
                  var nativeViewport = getParameter.call(this, parameter);
                  if (nativeViewport && nativeViewport.length === 2 && nativeViewport[0] > 0) { return nativeViewport; }
                  return new Int32Array([\(gpu.maxViewport), \(gpu.maxViewport)]);
                }
                if (Object.prototype.hasOwnProperty.call(limits, parameter)) {
                  return keep(getParameter.call(this, parameter), limits[parameter]);
                }
                return getParameter.apply(this, arguments);
              });
            };
            patch(window.WebGLRenderingContext && WebGLRenderingContext.prototype);
            patch(window.WebGL2RenderingContext && WebGL2RenderingContext.prototype);
          } catch (e) {}
        })();
        """
    }

    /// The audio signature of the same phone. Two iPhones differ here only by the
    /// float noise each one's hardware adds, so the offset is a seeded sequence
    /// restarted on every read: stable for the book, different between books.
    ///
    /// The size of that offset is the unit's own, 5 to 44 millionths. The offset
    /// is spread over the array rather than laid on every 89th sample: a flat
    /// pattern of +1 and -1 on a fixed stride is a shape no microphone produces.
    ///
    /// The analyser is the small half of this. **The audio fingerprint every
    /// library actually takes is one `OfflineAudioContext` render, summed**, and
    /// until build #55 nothing touched it: every Cellu answered with WebKit's own
    /// render, so all of them shared one audio hash whatever their variant. That
    /// is the reading the check page has always shown, and it is what the owner
    /// saw. The render is now scaled by this unit's gain — a hundredth of a
    /// percent either way (build 92, was ±30%, a spread no real phone produces)
    /// — and shifted by the drift, so two variants never sum to the same value
    /// and the hash of that sum is nowhere near its neighbour's. The gain is
    /// applied to the buffer itself, once, so
    /// `oncomplete`, the `complete` event and the promise all hand the page the
    /// same shaped buffer, and a page that renders twice in one visit reads the
    /// same numbers both times.
    private static func audioPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var seed = \(phone.audioSeed);
            var drift = \(phone.audioDriftBillionths) / 1000000000;
            var gain = \(phone.audioGainBillionths) / 1000000000;
            // The same 32-bit xorshift the canvas patch uses, for the same
            // reason: a linear congruential step on a double rounds its low bits
            // away and drops every seed onto one short cycle. See canvasPatch.
            var mix = function (x) {
              x = (x ^ (x >>> 16)) >>> 0;
              x = Math.imul(x, 0x7feb352d) >>> 0;
              x = (x ^ (x >>> 15)) >>> 0;
              x = Math.imul(x, 0x846ca68b) >>> 0;
              return (x ^ (x >>> 16)) >>> 0;
            };
            var start = mix(seed) || 1;
            var state = start;
            var next = function () {
              state ^= state << 13;
              state >>>= 0;
              state ^= state >>> 17;
              state ^= state << 5;
              state >>>= 0;
              return state / 4294967296;
            };
            var analyser = window.AnalyserNode && AnalyserNode.prototype;
            if (analyser && analyser.getFloatFrequencyData) {
              var floats = analyser.getFloatFrequencyData;
              tool.replace(analyser, "getFloatFrequencyData", function (array) {
                floats.apply(this, arguments);
                try {
                  state = start;
                  for (var i = 0; i < array.length; i += 3) {
                    array[i] = array[i] + (next() - 0.5) * drift;
                  }
                } catch (e) {}
              });
            }
            if (analyser && analyser.getByteFrequencyData) {
              var bytes = analyser.getByteFrequencyData;
              tool.replace(analyser, "getByteFrequencyData", function (array) {
                bytes.apply(this, arguments);
                try {
                  state = start;
                  for (var i = 0; i < array.length; i += 3) {
                    var value = array[i];
                    array[i] = next() < 0.5 ? (value > 0 ? value - 1 : 0) : (value < 255 ? value + 1 : 255);
                  }
                } catch (e) {}
              });
            }
            var Ctx = window.OfflineAudioContext || window.webkitOfflineAudioContext;
            if (!Ctx || !Ctx.prototype) { return; }
            var proto = Ctx.prototype;
            // One book, one render: the buffer is shaped once however the page
            // waits for it. A WeakSet keeps the mark off the buffer itself, so a
            // page that lists its properties finds nothing of ours.
            var touched = null;
            try { touched = new WeakSet(); } catch (e) { touched = null; }
            var seen = [];
            var fresh = function (buffer) {
              if (!buffer) { return false; }
              if (touched) {
                if (touched.has(buffer)) { return false; }
                touched.add(buffer);
                return true;
              }
              for (var i = 0; i < seen.length; i += 1) {
                if (seen[i] === buffer) { return false; }
              }
              seen.push(buffer);
              return true;
            };
            var perturb = function (buffer) {
              try {
                if (!fresh(buffer)) { return buffer; }
                var channels = buffer.numberOfChannels;
                for (var c = 0; c < channels; c += 1) {
                  var data = buffer.getChannelData(c);
                  state = seed + c * 7919;
                  for (var i = 0; i < data.length; i += 1) {
                    data[i] = data[i] * (1 + gain) + (next() - 0.5) * drift;
                  }
                }
              } catch (e) {}
              return buffer;
            };
            var settle = function (event) {
              try { perturb(event && event.renderedBuffer); } catch (e) {}
            };
            var handlers = null;
            try { handlers = new WeakMap(); } catch (e) { handlers = null; }
            var wrap = function (handler) {
              if (typeof handler !== "function" || !handlers) { return handler; }
              var wrapped = function (event) {
                settle(event);
                return handler.apply(this, arguments);
              };
              try { handlers.set(wrapped, handler); } catch (e) {}
              return wrapped;
            };
            var unwrap = function (handler) {
              try { return (handlers && handlers.get(handler)) || handler; } catch (e) { return handler; }
            };
            var start = proto.startRendering;
            if (typeof start === "function") {
              tool.replace(proto, "startRendering", function () {
                var answer = start.apply(this, arguments);
                try {
                  if (answer && typeof answer.then === "function") {
                    return answer.then(function (buffer) { return perturb(buffer); });
                  }
                } catch (e) {}
                return answer;
              });
            }
            var descriptor = null;
            try {
              var node = proto;
              while (node && !descriptor) {
                descriptor = Object.getOwnPropertyDescriptor(node, "oncomplete");
                node = Object.getPrototypeOf(node);
              }
            } catch (e) { descriptor = null; }
            if (descriptor && descriptor.get && descriptor.set) {
              var getComplete = descriptor.get;
              var setComplete = descriptor.set;
              try {
                Object.defineProperty(proto, "oncomplete", {
                  configurable: true,
                  enumerable: descriptor.enumerable,
                  get: tool.mask(function () { return unwrap(getComplete.call(this)); }, "get oncomplete"),
                  set: tool.mask(function (handler) { setComplete.call(this, wrap(handler)); }, "set oncomplete")
                });
              } catch (e) {}
            }
            var listen = proto.addEventListener;
            if (typeof listen === "function") {
              tool.replace(proto, "addEventListener", function (type, handler, options) {
                if (type === "complete") { handler = wrap(handler); }
                return listen.call(this, type, handler, options);
              });
            }
            var unlisten = proto.removeEventListener;
            if (typeof unlisten === "function") {
              tool.replace(proto, "removeEventListener", function (type, handler, options) {
                if (type === "complete") { handler = unwrap(handler); }
                return unlisten.call(this, type, handler, options);
              });
            }
          } catch (e) {
            // Fail closed (build #114): no unshaped real render if the patch broke.
            try {
              var Ctx = window.OfflineAudioContext || window.webkitOfflineAudioContext;
              if (Ctx && Ctx.prototype) {
                tool.replace(Ctx.prototype, "startRendering", function () {
                  return Promise.reject(new DOMException("Audio is not available.", "SecurityError"));
                });
              }
            } catch (e2) {}
          }
        })();
        """
    }

    /// The space a page is told it may use.
    ///
    /// This was left as the engine reports it until build #23, because the real
    /// number follows free disk space and a fixed one would be a new tell. It is
    /// patched now for a reason that outweighs that: the number WebKit returns
    /// belongs to this app's share of the disk, not to a phone, so every book
    /// answered with the same figure and named the app on every visit. Two real
    /// phones differ here, by how full each one is.
    ///
    /// The answer still follows free space — this book's own share is taken off
    /// the real number — so it moves when the disk moves. That share is not a
    /// fixed figure either: it grows by 10 to 50 MB a day from the day the book
    /// was made, in six-hour steps, so a book that is a month old reports the
    /// space a phone a month fuller would have. A figure that never moved was
    /// the one thing left that a page could catch by reading it twice, weeks
    /// apart.
    ///
    /// Five rules keep it honest: never below what the page already holds plus
    /// 512 MB, never below 1 GB, the same answer within one six-hour step, growth
    /// capped at 90 GB, and nothing patched when the phone is not being spoofed.
    private static func storagePatch(_ phone: UserAgentPool.DeviceProfile, created: Date) -> String {
        let offset = UserAgentPool.storageOffsetBytes(phone, since: created)
        return """
        (function () {
          try {
            if (!window.StorageManager || !StorageManager.prototype.estimate) { return; }
            var offset = \(offset);
            var reserve = 536870912;
            var floor = 1073741824;
            var estimate = StorageManager.prototype.estimate;
            tool.replace(StorageManager.prototype, "estimate", function () {
              var result = estimate.apply(this, arguments);
              try {
                return result.then(function (value) {
                  try {
                    if (!value || typeof value.quota !== "number") { return value; }
                    var usage = typeof value.usage === "number" ? value.usage : 0;
                    var quota = Math.max(value.quota - offset, usage + reserve, floor);
                    var answer = { quota: quota, usage: usage };
                    if (value.details) { answer.details = value.details; }
                    return answer;
                  } catch (e) { return value; }
                });
              } catch (e) { return result; }
            });
          } catch (e) {
            // Fail closed (build #114): hide the app's own quota if patching broke.
            try {
              Object.defineProperty(StorageManager.prototype, "estimate", {
                value: function () { return Promise.resolve({ quota: 1073741824, usage: 0 }); },
                configurable: true, writable: true
              });
            } catch (e2) {}
          }
        })();
        """
    }

    /// The core count of the chip inside that phone. Safari has no
    /// deviceMemory, so defining one would expose a property no iPhone has.
    private static func hardwarePatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            tool.define(tool.navProto(), "hardwareConcurrency", \(phone.cores));
            // doNotTrack is left alone: Safari reports null unless the user
            // turned tracking protection on, and a "1" that no DNT header
            // backs up is a mismatch a browser check can see.
          } catch (e) {}
        })();
        """
    }

    /// WebRTC with the address discovery removed, and nothing else changed. The
    /// constructor and the configuration the page passed stay exactly as WebKit
    /// keeps them, because a page can read getConfiguration() back: an emptied
    /// iceServers list was a plainer tell than the address it hid.
    ///
    /// An address only reaches a page in a candidate, so the candidates are
    /// filtered instead. A connection keeps its mDNS host candidate - the .local
    /// name iOS gives every page - and its relay candidates, and loses the ones
    /// that carry a real address: server-reflexive and peer-reflexive
    /// candidates, and any host candidate that names a literal IP. A call still
    /// connects, the page reads its own settings back, and no address of this
    /// phone or of its real network comes out of ICE.
    private static func webRTCPatch() -> String {
        """
        (function () {
          try {
            var Native = window.RTCPeerConnection || window.webkitRTCPeerConnection;
            if (!Native || !Native.prototype) { return; }
            var keeps = function (candidate) {
              try {
                var text = String(candidate && candidate.candidate || "");
                if (!text || text.indexOf(" typ ") < 0) { return true; }
                if (text.indexOf(" typ relay") >= 0) { return true; }
                if (text.indexOf(" typ host") >= 0) { return text.indexOf(".local") >= 0; }
              } catch (e) {}
              return false;
            };
            var filter = function (event) {
              try {
                if (event && event.candidate && !keeps(event.candidate)) { return null; }
              } catch (e) {}
              return event;
            };
            var wrap = function (handler) {
              if (typeof handler !== "function") { return handler; }
              var wrapped = function (event) {
                var kept = filter(event);
                if (kept) { return handler.call(this, kept); }
              };
              return tool.mask(wrapped, handler.name || "handleEvent");
            };
            var add = Native.prototype.addEventListener;
            if (add) {
              tool.replace(Native.prototype, "addEventListener", function (type, handler, options) {
                if (type === "icecandidate") { return add.call(this, type, wrap(handler), options); }
                return add.apply(this, arguments);
              });
            }
            // A candidate reaches a page in the description as well as in an
            // event, so the description is filtered too; getStats reports the
            // same addresses, so those fields are cleared.
            var newline = String.fromCharCode(10);
            var scrub = function (description) {
              try {
                if (!description || !description.sdp) { return description; }
                var kept = [];
                var lines = description.sdp.split(newline);
                for (var i = 0; i < lines.length; i++) {
                  var line = lines[i];
                  if (line.indexOf("a=candidate:") === 0) {
                    var type = line.indexOf(" typ ") >= 0 ? line.split(" typ ")[1].split(" ")[0] : "";
                    if (type !== "relay" && !(type === "host" && line.indexOf(".local") >= 0)) { continue; }
                  }
                  kept.push(line);
                }
                var sdp = kept.join(newline);
                if (sdp === description.sdp) { return description; }
                if (window.RTCSessionDescription) {
                  return new RTCSessionDescription({ type: description.type, sdp: sdp });
                }
              } catch (e) {}
              return description;
            };
            var describe = function (name) {
              var descriptor = Object.getOwnPropertyDescriptor(Native.prototype, name);
              if (!descriptor || !descriptor.get) { return; }
              Object.defineProperty(Native.prototype, name, {
                get: tool.mask(function () { return scrub(descriptor.get.call(this)); }, "get " + name),
                configurable: true,
                enumerable: descriptor.enumerable
              });
            };
            describe("localDescription");
            describe("currentLocalDescription");
            var getStats = Native.prototype.getStats;
            if (getStats) {
              tool.replace(Native.prototype, "getStats", function () {
                var answer = getStats.apply(this, arguments);
                try {
                  if (answer && answer.then) {
                    return answer.then(function (report) {
                      try {
                        report.forEach(function (entry) {
                          try {
                            if (!entry || typeof entry !== "object") { return; }
                            ["address", "ip", "addressUrl"].forEach(function (key) {
                              if (entry[key]) { entry[key] = ""; }
                            });
                          } catch (e) {}
                        });
                      } catch (e) {}
                      return report;
                    });
                  }
                } catch (e) {}
                return answer;
              });
            }
            var descriptor = Object.getOwnPropertyDescriptor(Native.prototype, "onicecandidate");
            if (descriptor && descriptor.get && descriptor.set) {
              Object.defineProperty(Native.prototype, "onicecandidate", {
                get: tool.mask(function () { return descriptor.get.call(this); }, "get onicecandidate"),
                set: tool.mask(function (handler) {
                  if (typeof handler !== "function") { return descriptor.set.call(this, handler); }
                  return descriptor.set.call(this, wrap(handler));
                }, "set onicecandidate"),
                configurable: true,
                enumerable: descriptor.enumerable
              });
            }
          } catch (e) {
            // Fail closed (build #114): an unfiltered ICE candidate carries IP.
            try {
              var denyRTC = tool.mask(function () {
                throw new DOMException("WebRTC is not available.", "NotSupportedError");
              }, "RTCPeerConnection");
              try {
                Object.defineProperty(denyRTC, "prototype", { value: {}, writable: false, configurable: false });
              } catch (e2) {}
              if (window.RTCPeerConnection) { window.RTCPeerConnection = denyRTC; }
              if (window.webkitRTCPeerConnection) { window.webkitRTCPeerConnection = denyRTC; }
            } catch (e3) {}
          }
        })();
        """
    }

    /// WebGPU as the claimed release actually has it. Safari shipped WebGPU in
    /// 26.0 with it on by default; 17.4–18.7 had it behind a flag, which is off
    /// for every ordinary visitor, and earlier releases never had it. Masking
    /// the adapter to `null` described an iPhone with no GPU — something no
    /// iPhone of any release is, and on a claimed iOS 26 phone the plainest
    /// edited-browser signal there is for a fraud check that feature-tests.
    /// So the claim decides: on 26 and later the real adapter stays, exactly as
    /// the phone it names would answer, and before 26 the interface is absent,
    /// exactly as Safari there answers.
    private static func webGPUPatch(claimedIOS: Int) -> String {
        // On 26 and later the native surface is the truthful one.
        if claimedIOS >= 26 { return "" }
        return """
        (function () {
          try {
            try { var nav = tool.navProto(); if (nav) { delete nav.gpu; } } catch (e) {}
            try {
              if ("gpu" in navigator) {
                tool.define(tool.navProto(), "gpu", undefined);
              }
            } catch (e) {}
            // A build with the feature off does not expose its interfaces
            // either, so the constructors go with the accessor.
            ["GPU", "GPUAdapter", "GPUAdapterInfo", "GPUDevice", "GPUQueue", "GPUBuffer",
             "GPUCommandEncoder", "GPUComputePassEncoder", "GPUComputePipeline",
             "GPURenderPassEncoder", "GPURenderPipeline", "GPUSampler", "GPUShaderModule",
             "GPUTexture", "GPUBindGroup", "GPUBindGroupLayout", "GPUPipelineLayout",
             "GPUCanvasContext", "GPUError", "GPUOutOfMemoryError", "GPUValidationError",
             "GPUDeviceLostInfo", "GPUInternalError"].forEach(function (name) {
              try { delete window[name]; } catch (e) {}
              if (name in window) { try { window[name] = undefined; } catch (e) {} }
            });
          } catch (e) {}
        })();
        """
    }

    /// WebTransport arrived with Safari 26.4. A page told a release before that one
    /// loses the surface, because a real Safari then has no `WebTransport` at all —
    /// that is the honest hole, not a rejection. From 26.4 the surface WebKit built
    /// is left alone, so a session the page opens is served: a refusal is the one
    /// answer no real Safari gives.
    private static func webTransportPatch(claimedIOS: (major: Int, minor: Int)) -> String {
        if claimedIOS.major > 26 || (claimedIOS.major == 26 && claimedIOS.minor >= 4) { return "" }
        return """
        (function () {
          try {
            ["WebTransport", "WebTransportError", "WebTransportBidirectionalStream",
             "WebTransportDatagramDuplexStream", "WebTransportReceiveStream",
             "WebTransportSendStream"].forEach(function (name) {
              // A browser without the API has no property at all, so delete first
              // and only fall back to an undefined value if the delete sticks.
              try { delete window[name]; } catch (e) {}
              if (name in window) { try { window[name] = undefined; } catch (e) {} }
            });
          } catch (e) {}
        })();
        """
    }


    /// Apple Pay as a phone with no card in Wallet answers it. The hardware
    /// supports Apple Pay, so canMakePayments() is true - a false there told a
    /// page the phone had no wallet at all, which no iPhone says. What is false
    /// is the card question, and a session is refused the way a cardless phone
    /// refuses one, so nothing can be paid and nothing about the device is
    /// missing either.
    private static func applePayPatch() -> String {
        """
        (function () {
          try {
            var Native = window.ApplePaySession;
            if (!Native) { return; }
            tool.replace(Native, "canMakePayments", function () { return true; });
            if (Native.canMakePaymentsWithActiveCard) {
              tool.replace(Native, "canMakePaymentsWithActiveCard", function () { return Promise.resolve(false); });
            }
            // Constructing a session is not what a phone with no card in
            // Wallet refuses: the constructor succeeds and the payment does
            // not, so a page that runs `new ApplePaySession(...)` in a feature
            // test meets a phone instead of an edited browser (build #62).
            var Refused = function (version, request) {
              var session = null;
              try { session = Object.create(Native.prototype); } catch (e) { session = {}; }
              try {
                Object.defineProperty(session, "sessionVersion",
                  { value: version, writable: true, configurable: true, enumerable: false });
              } catch (e) {}
              session.begin = function () {
                throw new DOMException("Apple Pay is not available.", "NotSupportedError");
              };
              session.abort = function () {};
              session.completeMerchantValidation = function () {};
              session.completePayment = function () {};
              session.completePaymentMethodSelection = function () {};
              session.completeShippingContactSelection = function () {};
              session.completeShippingMethodSelection = function () {};
              session.onerror = null;
              session.oncancel = null;
              session.onpaymentauthorized = null;
              session.onshippingcontactselected = null;
              session.onshippingmethodselected = null;
              return session;
            };
            try { fakes.set(Refused, "function ApplePaySession() { [native code] }"); } catch (e) {}
            // A constructor keeps its prototype, fixed to the native one.
            tool.keepConstructor(Refused, "ApplePaySession", Native.prototype);
            // The version helpers stay where a page expects them, so a feature
            // test finds a whole ApplePaySession and only a payment is refused.
            Object.getOwnPropertyNames(Native).forEach(function (name) {
              if (name === "prototype" || name === "length" || name === "name" ||
                  name === "caller" || name === "arguments") { return; }
              try { Refused[name] = Native[name]; } catch (e) {}
            });
            try {
              Object.defineProperty(Native.prototype, "constructor",
                { value: Refused, writable: true, configurable: true });
            } catch (e) {}
            try {
              Object.defineProperty(window, "ApplePaySession",
                { value: Refused, writable: true, configurable: true, enumerable: true });
            } catch (e) {}
          } catch (e) {}
        })();
        """
    }

}
