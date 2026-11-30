import Foundation

/// The anti-fingerprinting layer. Each silo gets a deterministic but unique
/// "device": the same numbers every launch for that silo, different numbers in
/// every other silo. Everything is wrapped in try/catch so a site that breaks
/// its own environment does not take the page down with it.
enum Fingerprint {

    static func script(for silo: Silo) -> String? {
        // Locale, language and time zone are not optional: they are how a silo
        // stays separate from the phone it runs on. Every silo reports its own
        // values, whatever its other settings are.
        var parts: [String] = []
        parts.append(header())
        parts.append(localePatch(silo.localeIdentifier))
        parts.append(timezonePatch(silo.timeZoneIdentifier))
        // With the user agent switch off the page keeps WebKit's own agent, so
        // there is nothing to patch. Compatibility mode drops it the same way.
        let reportsPhone = silo.reportsSpoofedUserAgent
        if reportsPhone {
            parts.append(userAgentPatch(silo.userAgent))
        }

        // Compatibility mode drops the patches a bot check treats as tampering.
        if silo.compatibilityMode {
            return parts.joined(separator: "\n")
        }

        // The agent, the screen, the canvas, the GPU, the audio and the core
        // count describe one phone, so they travel together: whenever a page
        // is told a phone's agent it is told that phone's hardware too. Every
        // value below comes from the profile of the entry the agent names.
        if reportsPhone {
            let phone = UserAgentPool.profile(at: silo.userAgentIndex)
            parts.append(canvasPatch(phone))
            parts.append(gpuPatch(phone))
            parts.append(audioPatch(phone))
            parts.append(screenPatch(phone))
            parts.append(hardwarePatch(phone))
        }

        if silo.disableWebRTC { parts.append(removeGlobals(["RTCPeerConnection", "webkitRTCPeerConnection", "RTCSessionDescription", "RTCIceCandidate", "RTCDataChannel"])) }
        if silo.disableWebGPU { parts.append(removeGlobals(["GPU", "GPUAdapter", "GPUDevice"])) }
        if silo.disableWebTransport { parts.append(removeGlobals(["WebTransport"])) }
        if silo.disableApplePay { parts.append(removeGlobals(["ApplePaySession"])) }
        if silo.disableWebAuthn { parts.append(removeGlobals(["PublicKeyCredential", "AuthenticatorAssertionResponse", "AuthenticatorAttestationResponse"])) }

        return parts.joined(separator: "\n")
    }

    // MARK: - Pieces

    /// Marked once per page so a second document-start copy of the script does
    /// not patch the same prototypes twice.
    private static func header() -> String {
        """
        (function () {
          try {
            if (window.__silo) { return; }
            window.__silo = true;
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

    private static func userAgentPatch(_ agent: String) -> String {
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

    /// Canvas readback is where a phone's GPU shows through, and an image that
    /// changes between two reads is itself a fingerprint. The noise comes from a
    /// sequence seeded with this phone's own seed and restarted on every read, so
    /// the same page always gets the same image and two books reporting different
    /// phones get different ones.
    private static func canvasPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var seed = \(phone.canvasSeed) + 1;
            var state = seed;
            var next = function () {
              state = (state * 1103515245 + 12345) % 2147483648;
              return state / 2147483648;
            };
            var noise = function (image) {
              try {
                state = seed;
                var data = image.data;
                for (var i = 0; i < data.length; i += 4) {
                  if (next() < 0.02) { data[i] = (data[i] + 1) % 256; }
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
    }

    /// What WebKit reports about the GPU behind the phone the agent names. iOS
    /// answers the debug-renderer query with the same two constants on every
    /// iPhone — "Apple Inc." and "Apple GPU" — and keeps the extension that
    /// exposes them, so a different vendor or a hidden extension is what makes a
    /// spoofed iPhone look edited. The limits are the platform values for an
    /// Apple A-series GPU, the same ones a real iPhone returns.
    private static func gpuPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        let gpu = phone.gpu
        return """
        (function () {
          try {
            var limits = {
              3379: \(gpu.maxTextureSize),
              34024: \(gpu.maxRenderbufferSize),
              36347: \(gpu.vertexUniforms),
              36348: \(gpu.fragmentUniforms),
              34930: \(gpu.textureUnits),
              34076: \(gpu.cubeMapSize)
            };
            var patch = function (prototype) {
              if (!prototype) { return; }
              var getParameter = prototype.getParameter;
              prototype.getParameter = function (parameter) {
                if (parameter === 37445) { return "\(gpu.vendor)"; }
                if (parameter === 37446) { return "\(gpu.renderer)"; }
                if (parameter === 3386) { return new Int32Array([\(gpu.maxViewport), \(gpu.maxViewport)]); }
                if (Object.prototype.hasOwnProperty.call(limits, parameter)) { return limits[parameter]; }
                return getParameter.apply(this, arguments);
              };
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
    private static func audioPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var seed = \(phone.audioSeed) + 1;
            var state = seed;
            var next = function () {
              state = (state * 1103515245 + 12345) % 2147483648;
              return state / 2147483648;
            };
            var getFloatFrequencyData = AnalyserNode.prototype.getFloatFrequencyData;
            AnalyserNode.prototype.getFloatFrequencyData = function (array) {
              getFloatFrequencyData.apply(this, arguments);
              try {
                state = seed;
                for (var i = 0; i < array.length; i += 97) {
                  array[i] = array[i] + (next() - 0.5) * 0.00002;
                }
              } catch (e) {}
            };
            var getByteFrequencyData = AnalyserNode.prototype.getByteFrequencyData;
            AnalyserNode.prototype.getByteFrequencyData = function (array) {
              getByteFrequencyData.apply(this, arguments);
              try {
                state = seed;
                for (var i = 0; i < array.length; i += 89) {
                  array[i] = (array[i] + (next() < 0.5 ? 1 : 255)) % 256;
                }
              } catch (e) {}
            };
          } catch (e) {}
        })();
        """
    }

    /// The size and pixel ratio of the phone the agent names. iOS reports the
    /// whole screen as available — the toolbars sit over the page instead of
    /// taking screen space away, and only `window.innerHeight` shrinks — so
    /// `availWidth` and `availHeight` equal the screen here.
    private static func screenPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var define = function (target, name, value) {
              try { Object.defineProperty(target, name, { get: function () { return value; }, configurable: true }); } catch (e) {}
            };
            define(Screen.prototype, "width", \(phone.width));
            define(Screen.prototype, "height", \(phone.height));
            define(Screen.prototype, "availWidth", \(phone.width));
            define(Screen.prototype, "availHeight", \(phone.height));
            define(Screen.prototype, "colorDepth", 24);
            define(Screen.prototype, "pixelDepth", 24);
            if (window.screen) {
              define(window.screen, "width", \(phone.width));
              define(window.screen, "height", \(phone.height));
            }
            define(window, "devicePixelRatio", \(phone.scale));
          } catch (e) {}
        })();
        """
    }

    /// The core count of the chip inside that phone. Safari has no
    /// `deviceMemory`, so defining one would expose a property no iPhone has.
    private static func hardwarePatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var define = function (target, name, value) {
              try { Object.defineProperty(target, name, { get: function () { return value; }, configurable: true }); } catch (e) {}
            };
            define(Navigator.prototype, "hardwareConcurrency", \(phone.cores));
            define(Navigator.prototype, "doNotTrack", "1");
          } catch (e) {}
        })();
        """
    }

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
