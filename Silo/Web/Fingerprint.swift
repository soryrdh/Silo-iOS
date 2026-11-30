import Foundation

/// The anti-fingerprinting layer. Each silo gets a deterministic but unique
/// "device": the same numbers every launch for that silo, different numbers in
/// every other silo. Everything is wrapped in try/catch so a site that breaks
/// its own environment does not take the page down with it.
enum Fingerprint {

    static func script(for silo: Silo) -> String? {
        // Compatibility mode: only the locale and time zone the persona needs.
        // Everything else is what bot checks use to spot a modified browser.
        if silo.compatibilityMode {
            var parts: [String] = [header(seed: silo.fingerprintSeed)]
            if silo.obfuscateLocale { parts.append(localePatch(silo.localeIdentifier)) }
            if silo.obfuscateTimezone { parts.append(timezonePatch(silo.timeZoneIdentifier)) }
            return parts.joined(separator: "\n")
        }

        guard silo.antiFingerprinting || silo.disableWebRTC || silo.disableWebGPU
            || silo.disableWebTransport || silo.disableApplePay || silo.disableWebAuthn else {
            return nil
        }

        var parts: [String] = []
        parts.append(header(seed: silo.fingerprintSeed))

        if silo.antiFingerprinting {
            if silo.obfuscateLocale { parts.append(localePatch(silo.localeIdentifier)) }
            if silo.obfuscateTimezone { parts.append(timezonePatch(silo.timeZoneIdentifier)) }
            if silo.obfuscateUserAgent { parts.append(userAgentPatch(Silo.frozenUserAgent, language: silo.acceptLanguage)) }
            if silo.randomizeCanvas { parts.append(canvasPatch) }
            if silo.obfuscateWebGL { parts.append(webglPatch) }
            if silo.obfuscateAudio { parts.append(audioPatch) }
            if silo.randomizeScreen { parts.append(screenPatch) }
            if silo.spoofHardware { parts.append(hardwarePatch) }
        }

        if silo.disableWebRTC { parts.append(removeGlobals(["RTCPeerConnection", "webkitRTCPeerConnection", "RTCSessionDescription", "RTCIceCandidate", "RTCDataChannel"])) }
        if silo.disableWebGPU { parts.append(removeGlobals(["GPU", "GPUAdapter", "GPUDevice"])) }
        if silo.disableWebTransport { parts.append(removeGlobals(["WebTransport"])) }
        if silo.disableApplePay { parts.append(removeGlobals(["ApplePaySession"])) }
        if silo.disableWebAuthn { parts.append(removeGlobals(["PublicKeyCredential", "AuthenticatorAssertionResponse", "AuthenticatorAttestationResponse"])) }

        return parts.joined(separator: "\n")
    }

    // MARK: - Pieces

    private static func header(seed: Int) -> String {
        """
        (function () {
          try {
            if (window.__silo) { return; }
            window.__silo = true;
            var state = \(seed) >>> 0;
            window.__siloRandom = function () {
              state = (state * 1664525 + 1013904223) >>> 0;
              return state / 4294967296;
            };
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
            var languages = [tag, "\(language)"];
            Object.defineProperty(Navigator.prototype, "language", { get: function () { return "\(language)"; }, configurable: true });
            Object.defineProperty(Navigator.prototype, "languages", { get: function () { return languages.slice(); }, configurable: true });
            if (window.Intl && Intl.DateTimeFormat) {
              var resolved = Intl.DateTimeFormat.prototype.resolvedOptions;
              Intl.DateTimeFormat.prototype.resolvedOptions = function () {
                var options = resolved.apply(this, arguments);
                try { options.locale = tag; } catch (e) {}
                return options;
              };
            }
            if (window.Intl && Intl.NumberFormat) {
              var numberResolved = Intl.NumberFormat.prototype.resolvedOptions;
              Intl.NumberFormat.prototype.resolvedOptions = function () {
                var options = numberResolved.apply(this, arguments);
                try { options.locale = tag; } catch (e) {}
                return options;
              };
            }
          } catch (e) {}
        })();
        """
    }

    private static func timezonePatch(_ zone: String) -> String {
        """
        (function () {
          try {
            var zone = "\(zone)";
            function offsetMinutes(date) {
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
                return date.getTimezoneOffset();
              }
            }
            Date.prototype.getTimezoneOffset = function () { return offsetMinutes(this); };
            if (window.Intl && Intl.DateTimeFormat) {
              var resolved = Intl.DateTimeFormat.prototype.resolvedOptions;
              Intl.DateTimeFormat.prototype.resolvedOptions = function () {
                var options = resolved.apply(this, arguments);
                try { options.timeZone = zone; } catch (e) {}
                return options;
              };
            }
          } catch (e) {}
        })();
        """
    }

    private static func userAgentPatch(_ agent: String, language: String) -> String {
        """
        (function () {
          try {
            var agent = "\(agent)";
            Object.defineProperty(Navigator.prototype, "userAgent", { get: function () { return agent; }, configurable: true });
            Object.defineProperty(Navigator.prototype, "appVersion", {
              get: function () { return agent.replace("Mozilla/", ""); }, configurable: true
            });
            Object.defineProperty(Navigator.prototype, "vendor", { get: function () { return "Apple Computer, Inc."; }, configurable: true });
            Object.defineProperty(Navigator.prototype, "platform", { get: function () { return "iPhone"; }, configurable: true });
            Object.defineProperty(Navigator.prototype, "maxTouchPoints", { get: function () { return 5; }, configurable: true });
          } catch (e) {}
        })();
        """
    }

    private static let canvasPatch = """
    (function () {
      try {
        var noise = function (image) {
          try {
            for (var i = 0; i < image.data.length; i += 4) {
              if (window.__siloRandom() < 0.02) {
                image.data[i] = (image.data[i] + 1) % 256;
              }
            }
          } catch (e) {}
          return image;
        };
        var getImageData = CanvasRenderingContext2D.prototype.getImageData;
        CanvasRenderingContext2D.prototype.getImageData = function () {
          return noise(getImageData.apply(this, arguments));
        };
        var toDataURL = HTMLCanvasElement.prototype.toDataURL;
        HTMLCanvasElement.prototype.toDataURL = function () {
          try {
            var copy = document.createElement("canvas");
            copy.width = this.width;
            copy.height = this.height;
            var context = copy.getContext("2d");
            context.drawImage(this, 0, 0);
            var image = noise(context.getImageData(0, 0, copy.width, copy.height));
            context.putImageData(image, 0, 0);
            return toDataURL.apply(copy, arguments);
          } catch (e) {
            return toDataURL.apply(this, arguments);
          }
        };
        var toBlob = HTMLCanvasElement.prototype.toBlob;
        HTMLCanvasElement.prototype.toBlob = function (callback) {
          try {
            var copy = document.createElement("canvas");
            copy.width = this.width;
            copy.height = this.height;
            var context = copy.getContext("2d");
            context.drawImage(this, 0, 0);
            var image = noise(context.getImageData(0, 0, copy.width, copy.height));
            context.putImageData(image, 0, 0);
            return toBlob.apply(copy, arguments);
          } catch (e) {
            return toBlob.apply(this, arguments);
          }
        };
      } catch (e) {}
    })();
    """

    private static let webglPatch = """
    (function () {
      try {
        var patch = function (prototype) {
          if (!prototype) { return; }
          var getParameter = prototype.getParameter;
          prototype.getParameter = function (parameter) {
            if (parameter === 37445) { return "Apple"; }
            if (parameter === 37446) { return "Apple GPU"; }
            return getParameter.apply(this, arguments);
          };
          var getSupportedExtensions = prototype.getSupportedExtensions;
          prototype.getSupportedExtensions = function () {
            var list = getSupportedExtensions.apply(this, arguments) || [];
            return list.filter(function (name) {
              return name !== "WEBGL_debug_renderer_info" && name !== "WEBGL_debug_shaders";
            });
          };
        };
        patch(window.WebGLRenderingContext && WebGLRenderingContext.prototype);
        patch(window.WebGL2RenderingContext && WebGL2RenderingContext.prototype);
      } catch (e) {}
    })();
    """

    private static let audioPatch = """
    (function () {
      try {
        var getFloatFrequencyData = AnalyserNode.prototype.getFloatFrequencyData;
        AnalyserNode.prototype.getFloatFrequencyData = function (array) {
          getFloatFrequencyData.apply(this, arguments);
          try {
            for (var i = 0; i < array.length; i += 37) {
              array[i] = array[i] + (window.__siloRandom() - 0.5);
            }
          } catch (e) {}
        };
        var getByteFrequencyData = AnalyserNode.prototype.getByteFrequencyData;
        AnalyserNode.prototype.getByteFrequencyData = function (array) {
          getByteFrequencyData.apply(this, arguments);
          try {
            for (var i = 0; i < array.length; i += 41) {
              array[i] = (array[i] + 1) % 256;
            }
          } catch (e) {}
        };
      } catch (e) {}
    })();
    """

    private static let screenPatch = """
    (function () {
      try {
        var pick = function (values) { return values[Math.floor(window.__siloRandom() * values.length)]; };
        var width = pick([390, 393, 402, 414, 428, 430]);
        var height = pick([844, 852, 874, 896, 926, 932]);
        var define = function (target, name, value) {
          try { Object.defineProperty(target, name, { get: function () { return value; }, configurable: true }); } catch (e) {}
        };
        define(Screen.prototype, "width", width);
        define(Screen.prototype, "height", height);
        define(Screen.prototype, "availWidth", width);
        define(Screen.prototype, "availHeight", height - 60);
        define(Screen.prototype, "colorDepth", 24);
        define(Screen.prototype, "pixelDepth", 24);
        if (window.screen) { define(window.screen, "width", width); define(window.screen, "height", height); }
        define(window, "devicePixelRatio", pick([3, 3, 2]));
      } catch (e) {}
    })();
    """

    private static let hardwarePatch = """
    (function () {
      try {
        var pick = function (values) { return values[Math.floor(window.__siloRandom() * values.length)]; };
        var define = function (target, name, value) {
          try { Object.defineProperty(target, name, { get: function () { return value; }, configurable: true }); } catch (e) {}
        };
        define(Navigator.prototype, "hardwareConcurrency", pick([4, 4, 6]));
        define(Navigator.prototype, "deviceMemory", pick([4, 8]));
        define(Navigator.prototype, "doNotTrack", "1");
      } catch (e) {}
    })();
    """

    private static func removeGlobals(_ names: [String]) -> String {
        let list = names.map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        (function () {
          try {
            [\(list)].forEach(function (name) {
              try {
                Object.defineProperty(window, name, { value: undefined, writable: false, configurable: false });
              } catch (e) {
                try { window[name] = undefined; } catch (inner) {}
              }
            });
            try {
              Object.defineProperty(Navigator.prototype, "gpu", { get: function () { return undefined; }, configurable: true });
              Object.defineProperty(Navigator.prototype, "credentials", { get: function () { return undefined; }, configurable: true });
            } catch (e) {}
          } catch (e) {}
        })();
        """
    }
}
