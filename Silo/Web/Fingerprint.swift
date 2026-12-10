import Foundation

/// The anti-fingerprinting layer. Each silo gets a deterministic but unique
/// "device": the same numbers every launch for that silo, different numbers in
/// every other silo. Everything is wrapped in try/catch so a site that breaks
/// its own environment does not take the page down with it.
enum Fingerprint {

    static func script(for silo: Silo) -> String? {
        // Locale, language and time zone are how a silo stays separate from the
        // phone it runs on, so a silo behind a proxy reports its exit country's
        // values whatever its other settings are — while device mode, and any
        // Cellu with no proxy at all, reports the phone's own and is left
        // unpatched. Rewriting Intl to the values the phone already has adds
        // only a swapped function for a page to find, and nothing is gained.
        var parts: [String] = []
        parts.append(header())
        // Every silo, in every mode: a page never reads the clipboard, so iOS
        // never shows — or keeps — the app the text was copied from.
        parts.append(clipboardLock())
        // A Cellu in device mode reports this phone as it is, language and
        // clock included, so there is nothing here to rewrite either — and the
        // same is true of a Cellu with no proxy.
        if !silo.deviceMode && !reportsPhoneItself(silo) {
            parts.append(localePatch(silo.localeIdentifier))
            parts.append(timezonePatch(silo.timeZoneIdentifier, silo.localeIdentifier))
        }
        // With the user agent switch off the page keeps WebKit's own agent, so
        // there is nothing to patch. Compatibility mode drops it the same way.
        let reportsPhone = silo.reportsSpoofedUserAgent
        if reportsPhone {
            parts.append(userAgentPatch(silo.userAgent))
        }

        // WebRTC is the one entry here that describes the route rather than the
        // device: a page that opens a connection can read the address the phone
        // really has, behind any proxy, which is how a site learns its visitor is
        // tunnelled. It is applied in every presentation — the plain and agent
        // ones below included — because a check runs while the browser is being
        // verified, which is exactly when the real address is looked for. It
        // invents nothing about the browser, so compatibility mode keeps it too.
        if silo.disableWebRTC { parts.append(webRTCPatch()) }

        // Compatibility mode drops the patches a bot check treats as tampering.
        if silo.compatibilityMode {
            return parts.joined(separator: "\n")
        }

        // The agent, the screen, the canvas, the GPU, the audio and the core
        // count describe one phone, so they travel together: whenever a page
        // is told a phone's agent it is told that phone's hardware too. Every
        // value below comes from the profile of the entry the agent names.
        if reportsPhone {
            let phone = UserAgentPool.profile(at: silo.userAgentIndex, device: silo.deviceIdentity)
            parts.append(canvasPatch(phone))
            parts.append(gpuPatch(phone))
            parts.append(audioPatch(phone))
            parts.append(screenPatch(phone))
            parts.append(mediaPatch(phone))
            parts.append(hardwarePatch(phone))
        }

        // Hardening answers as the phone this page is told about answers. A
        // request is never made to return null, and never blocked, while that
        // phone's Safari would have served it: the surface stays exactly as
        // WebKit built it. Only a release that never had the API loses it, which
        // is what a real Safari of that release looks like — no null, no refusal.
        let claimed = claimedRelease(for: silo)
        if silo.disableWebGPU {
            parts.append(webGPUPatch(claimedIOS: claimed.major))
        }
        if silo.disableWebTransport {
            parts.append(webTransportPatch(claimedIOS: claimed))
        }
        if silo.disableApplePay { parts.append(applePayPatch()) }
        if silo.disableWebAuthn { parts.append(webAuthnPatch()) }

        return parts.joined(separator: "\n")
    }

    /// The script a plain web view gets while a site verifies the browser:
    /// locale and time zone only. Nothing about the browser is invented, so a
    /// check that compares the page with the request behind it finds them
    /// agreeing. Locale stays the silo's, which is what the Accept-Language
    /// header still says, so a proxy keeps matching its country. The agent is
    /// not touched here either: the web view is given this phone's own Safari
    /// agent (`BrowserModel.deviceAgent`), so the page and the request carry one
    /// agent that names Safari on this device instead of the app's web view.
    static func plainScript(for silo: Silo) -> String? {
        var parts = [header(), clipboardLock()]
        if !silo.deviceMode && !reportsPhoneItself(silo) {
            parts.append(localePatch(silo.localeIdentifier))
            parts.append(timezonePatch(silo.timeZoneIdentifier, silo.localeIdentifier))
        }
        // The real address behind the proxy is not part of what is being
        // verified, and it is the loudest VPN tell there is.
        if silo.disableWebRTC { parts.append(webRTCPatch()) }
        return parts.joined(separator: "\n")
    }

    /// The script a site's browser check is answered with: the phone this book
    /// chose, and nothing else invented. The agent arrives in the request and
    /// in the page as the same string, and the screen, the canvas, the GPU and
    /// the core count stay exactly as WebKit built them. A check that compares
    /// the page with the request behind it is therefore handed one coherent
    /// browser — the phone the user picked — instead of a real browser wearing
    /// a made-up phone's numbers, which is what it was catching out.
    ///
    /// Locale and time zone stay the book's own, matching the Accept-Language
    /// header, so a proxy still lines up with its country.
    ///
    /// The one thing added is subtraction: a surface this book restricts is taken
    /// away here too when the claimed release never had it. A check that reads
    /// `navigator.gpu` on a page told iOS 18 must find the hole a real iPhone 18
    /// has, not this engine's own hardware behind the agent.
    static func agentScript(for silo: Silo) -> String? {
        var parts = [header(), clipboardLock()]
        if silo.reportsSpoofedUserAgent {
            parts.append(userAgentPatch(silo.userAgent))
        }
        if !silo.deviceMode && !reportsPhoneItself(silo) {
            parts.append(localePatch(silo.localeIdentifier))
            parts.append(timezonePatch(silo.timeZoneIdentifier, silo.localeIdentifier))
        }
        // A browser check is where the address behind the proxy is most likely
        // to be read out of ICE, so the guard travels with it.
        if silo.disableWebRTC { parts.append(webRTCPatch()) }
        let claimed = claimedRelease(for: silo)
        if silo.disableWebGPU { parts.append(webGPUPatch(claimedIOS: claimed.major)) }
        if silo.disableWebTransport { parts.append(webTransportPatch(claimedIOS: claimed)) }
        return parts.joined(separator: "\n")
    }

    /// True when the persona a page is about to get is the phone's own, so the
    /// locale and time zone patches would only rewrite `Intl` to the values it
    /// already returns. A direct Cellu resolves to exactly this (see
    /// `Silo.matched(to:directRegion:)`), which is the connection Safari is on
    /// and so the one a VPN check has no reason to score.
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

    /// Installs the helpers every other piece uses to look native: a patched
    /// function that prints its own source (or a getter that prints its own
    /// getter) is the easiest way to see that a browser was edited, so each
    /// replacement is registered as "[native code]" and the toString that
    /// reports it is itself registered. Also marks the page, so a second
    /// document-start copy of the script does not patch anything twice.
    private static func header() -> String {
        """
        (function () {
          // The helper is kept on a symbol, not on a named global: a page that
          // asks what is unusual on `window` finds nothing, while the scripts
          // sharing this page still share one mask and one toString.
          var KEY = Symbol.for("silo.tool");
          if (window[KEY] && window[KEY].mask) { return; }
          var fakes = new WeakMap();
          var nativeToString = Function.prototype.toString;
          var mask = function (fn, name) {
            try {
              if (typeof fn !== "function") { return fn; }
              fakes.set(fn, "function " + (name || "anonymous") + "() { [native code] }");
              try { Object.defineProperty(fn, "name", { value: name || "", configurable: true }); } catch (e) {}
            } catch (e) {}
            return fn;
          };
          var toString = function () {
            try {
              var fake = fakes.get(this);
              if (fake) { return fake; }
            } catch (e) {}
            return nativeToString.apply(this, arguments);
          };
          mask(toString, "toString");
          fakes.set(nativeToString, "function toString() { [native code] }");
          Function.prototype.toString = toString;
          var define = function (target, name, value) {
            try {
              var getter = mask(function () { return value; }, "get " + name);
              Object.defineProperty(target, name, { get: getter, configurable: true, enumerable: true });
            } catch (e) {}
          };
          var replace = function (target, name, method) {
            try {
              mask(method, name);
              var descriptor = Object.getOwnPropertyDescriptor(target, name);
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
              if (typeof value === "function") { mask(value, name); }
              Object.defineProperty(target, name, { value: value, writable: true, configurable: true, enumerable: true });
            } catch (e) {}
            return value;
          };
          var windowProto = function () {
            try { return Object.getPrototypeOf(window) || window; } catch (e) { return window; }
          };
          try {
            Object.defineProperty(window, KEY, {
              value: { mask: mask, define: define, replace: replace, assign: assign, windowProto: windowProto },
              writable: false, configurable: false, enumerable: false
            });
          } catch (e) {}
        })();
        """
    }

    /// A page never reads the clipboard, in any silo and in any mode. The read
    /// is what makes iOS show its paste prompt and keep the name of the app the
    /// text was copied from, and it hands a site text the user copied somewhere
    /// else. Copying and cutting stay exactly as WebKit built them; only reading
    /// is refused, with the same NotAllowedError Safari raises when the read is
    /// not permitted, so a page cannot tell this apart from a denied read.
    private static func clipboardLock() -> String {
        """
        (function () {
          try {
            var tool = window[Symbol.for("silo.tool")];
            var deny = function () {
              return Promise.reject(new DOMException("Read permission denied.", "NotAllowedError"));
            };
            if (window.Clipboard && Clipboard.prototype) {
              tool.replace(Clipboard.prototype, "read", deny);
              tool.replace(Clipboard.prototype, "readText", deny);
            }
            var clipboard = navigator.clipboard;
            if (clipboard) {
              tool.replace(clipboard, "read", deny);
              tool.replace(clipboard, "readText", deny);
            }
            // Asking for the read permission reports what a refusal reports, so
            // a feature test and a real read agree with each other.
            var permissions = navigator.permissions;
            if (permissions && permissions.query) {
              var query = permissions.query;
              tool.replace(permissions, "query", function (descriptor) {
                try {
                  if (descriptor && descriptor.name === "clipboard-read") {
                    var status = { state: "denied", name: "clipboard-read", onchange: null };
                    status.addEventListener = function () {};
                    status.removeEventListener = function () {};
                    status.dispatchEvent = function () { return true; };
                    return Promise.resolve(status);
                  }
                } catch (e) {}
                return query.apply(this, arguments);
              });
            }
            // The editing command is the other way to ask for a paste, so it is
            // refused too; copy, cut and the rest are left alone.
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

    private static func localePatch(_ locale: String) -> String {
        let tag = locale.replacingOccurrences(of: "_", with: "-")
        let language = tag.split(separator: "-").first.map(String.init) ?? "en"
        return """
        (function () {
          try {
            var tool = window[Symbol.for("silo.tool")];
            var tag = "\(tag)";
            var languages = [tag, "\(language)"];
            // language is languages[0], as Safari reports it, and it matches
            // the Accept-Language header the silo sends.
            tool.define(Navigator.prototype, "language", tag);
            // A fresh array per read, like the platform gives, so a page cannot
            // change this book's answer by pushing into the last one.
            Object.defineProperty(Navigator.prototype, "languages", {
              get: tool.mask(function () { return languages.slice(); }, "get languages"),
              configurable: true, enumerable: true
            });
            if (window.Intl && Intl.DateTimeFormat && Intl.DateTimeFormat.prototype.resolvedOptions) {
              var resolved = Intl.DateTimeFormat.prototype.resolvedOptions;
              tool.replace(Intl.DateTimeFormat.prototype, "resolvedOptions", function () {
                var options = resolved.apply(this, arguments);
                try { options.locale = tag; } catch (e) {}
                return options;
              });
            }
            if (window.Intl && Intl.NumberFormat && Intl.NumberFormat.prototype.resolvedOptions) {
              var numberResolved = Intl.NumberFormat.prototype.resolvedOptions;
              tool.replace(Intl.NumberFormat.prototype, "resolvedOptions", function () {
                var options = numberResolved.apply(this, arguments);
                try { options.locale = tag; } catch (e) {}
                return options;
              });
            }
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
            var tool = window[Symbol.for("silo.tool")];
            var zone = "\(zone)";
            var tag = "\(tag)";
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
            if (window.Intl && Intl.DateTimeFormat) {
              var NativeFormat = Intl.DateTimeFormat;
              var ZonedFormat = function (locales, options) {
                var shape = {};
                try { if (options) { for (var key in options) { shape[key] = options[key]; } } } catch (e) {}
                if (!shape.timeZone) { shape.timeZone = zone; }
                return new NativeFormat(locales, shape);
              };
              ZonedFormat.prototype = NativeFormat.prototype;
              try { ZonedFormat.supportedLocalesOf = NativeFormat.supportedLocalesOf; } catch (e) {}
              // A plain assignment keeps the property's own flags, so the
              // formatter is not suddenly enumerable on `Intl`.
              var masked = tool.mask(ZonedFormat, "DateTimeFormat");
              try { Intl.DateTimeFormat = masked; } catch (e) { tool.assign(Intl, "DateTimeFormat", masked); }
            }
            if (window.Intl && Intl.DateTimeFormat && Intl.DateTimeFormat.prototype.resolvedOptions) {
              var resolved = Intl.DateTimeFormat.prototype.resolvedOptions;
              tool.replace(Intl.DateTimeFormat.prototype, "resolvedOptions", function () {
                var options = resolved.apply(this, arguments);
                try { options.timeZone = zone; } catch (e) {}
                return options;
              });
            }
          } catch (e) {}
        })();
        """
    }

    private static func userAgentPatch(_ agent: String) -> String {
        """
        (function () {
          try {
            var tool = window[Symbol.for("silo.tool")];
            var agent = "\(agent)";
            tool.define(Navigator.prototype, "userAgent", agent);
            tool.define(Navigator.prototype, "appVersion", agent.replace("Mozilla/", ""));
            tool.define(Navigator.prototype, "vendor", "Apple Computer, Inc.");
            tool.define(Navigator.prototype, "platform", "iPhone");
            tool.define(Navigator.prototype, "maxTouchPoints", 5);
          } catch (e) {}
        })();
        """
    }

    /// Canvas readback is where a phone's GPU shows through, and an image that
    /// changes between two reads is itself a fingerprint. The noise comes from a
    /// sequence seeded with this phone's own seed and restarted on every read, so
    /// the same page always gets the same image and two books reporting different
    /// phones get different ones. OffscreenCanvas is patched the same way: a page
    /// that hashes one and not the other would otherwise catch the difference.
    private static func canvasPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var tool = window[Symbol.for("silo.tool")];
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
                    var image = context.getImageData(0, 0, copy.width, copy.height);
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
                    var image = context.getImageData(0, 0, copy.width, copy.height);
                    context.putImageData(image, 0, 0);
                    return toBlob.apply(copy, arguments);
                  } catch (e) {
                    return toBlob.apply(this, arguments);
                  }
                });
              }
            }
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
            var tool = window[Symbol.for("silo.tool")];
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
              tool.replace(prototype, "getParameter", function (parameter) {
                if (parameter === 37445) { return "\(gpu.vendor)"; }
                if (parameter === 37446) { return "\(gpu.renderer)"; }
                if (parameter === 3386) { return new Int32Array([\(gpu.maxViewport), \(gpu.maxViewport)]); }
                if (Object.prototype.hasOwnProperty.call(limits, parameter)) { return limits[parameter]; }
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
    private static func audioPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var tool = window[Symbol.for("silo.tool")];
            var seed = \(phone.audioSeed) + 1;
            var state = seed;
            var next = function () {
              state = (state * 1103515245 + 12345) % 2147483648;
              return state / 2147483648;
            };
            if (!window.AnalyserNode || !AnalyserNode.prototype.getFloatFrequencyData) { return; }
            var getFloatFrequencyData = AnalyserNode.prototype.getFloatFrequencyData;
            tool.replace(AnalyserNode.prototype, "getFloatFrequencyData", function (array) {
              getFloatFrequencyData.apply(this, arguments);
              try {
                state = seed;
                for (var i = 0; i < array.length; i += 97) {
                  array[i] = array[i] + (next() - 0.5) * 0.00002;
                }
              } catch (e) {}
            });
            var getByteFrequencyData = AnalyserNode.prototype.getByteFrequencyData;
            if (getByteFrequencyData) {
              tool.replace(AnalyserNode.prototype, "getByteFrequencyData", function (array) {
                getByteFrequencyData.apply(this, arguments);
                try {
                  state = seed;
                  for (var i = 0; i < array.length; i += 89) {
                    array[i] = (array[i] + (next() < 0.5 ? 1 : 255)) % 256;
                  }
                } catch (e) {}
              });
            }
          } catch (e) {}
        })();
        """
    }

    /// The size and pixel ratio of the phone the agent names. iOS reports the
    /// whole screen as available — the toolbars sit over the page instead of
    /// taking screen space away, and only window.innerHeight shrinks — so
    /// availWidth and availHeight equal the screen here. The values go on the
    /// prototypes, where WebKit keeps them: a copy on the instance would show up
    /// in an own-property check.
    ///
    /// The viewport is not described here: it is the web view's own, and
    /// `viewportZoom` brings it inside this screen with the web view's page
    /// zoom, so a page laid out in a window wider than the claimed phone still
    /// reports a viewport the claimed phone could have.
    private static func screenPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var tool = window[Symbol.for("silo.tool")];
            // The screen is the phone's own, exactly as the agent names it.
            // Widening it to the window reported the window's size with the
            // phone's pixel ratio — a pair no iPhone ships, and exactly the
            // screen-against-agent cross-check a wall runs. The viewport is
            // not widened either: `viewportZoom` shrinks it with page zoom,
            // which is a real layout at the claimed width, not a letterbox.
            var width = \(phone.width);
            var height = \(phone.height);
            tool.define(Screen.prototype, "width", width);
            tool.define(Screen.prototype, "height", height);
            tool.define(Screen.prototype, "availWidth", width);
            tool.define(Screen.prototype, "availHeight", height);
            tool.define(tool.windowProto(), "devicePixelRatio", \(phone.scale));
          } catch (e) {}
        })();
        """
    }

    /// The page zoom that keeps the layout viewport inside the screen the agent
    /// names. `innerWidth`/`innerHeight` are the web view's own points, so a
    /// book claiming a 390-point screen inside a 430-point window reported a
    /// 430-point viewport — wider than the screen it had just claimed, which no
    /// iPhone does, and which a screen-against-viewport cross-check reads as a
    /// tampered browser.
    ///
    /// Page zoom is the one zoom that changes the CSS viewport: at 1.2 one CSS
    /// point takes 1.2 points of the window, so the layout viewport shrinks by
    /// that factor and the page is drawn larger to fill the same width. Zooming
    /// in until both axes fit inside the claimed screen leaves the page filling
    /// the window, with no letterbox and no horizontal scroll, at the size the
    /// claimed phone would lay it out. It never zooms out: a claim larger than
    /// the hardware is already consistent, and zooming below 1 would only make
    /// the page small for nothing.
    static func viewportZoom(width: Double, height: Double,
                             phone: UserAgentPool.DeviceProfile) -> Double {
        guard width > 0, height > 0, phone.width > 0, phone.height > 0 else { return 1 }
        let fit = max(width / Double(phone.width), height / Double(phone.height))
        // A claim two generations smaller than the phone would need more than
        // this; past 2× the page is unreadable and the number is no more
        // believable than the mismatch it replaces.
        return min(max(fit, 1), 2)
    }

    /// The media queries behind the screen. WebKit answers (device-width: ...),
    /// (device-height: ...), the resolution queries and the pixel-ratio queries
    /// from the real phone, so a page that asks the stylesheet instead of the
    /// screen would see the phone the browser really runs on. They are answered
    /// from the same profile here, and queries about the viewport keep the
    /// browser's own answer because the page really is laid out at that size —
    /// see `viewportZoom`.
    private static func mediaPatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var tool = window[Symbol.for("silo.tool")];
            if (!window.matchMedia || !window.MediaQueryList) { return; }
            var native = window.matchMedia;
            var descriptor = Object.getOwnPropertyDescriptor(MediaQueryList.prototype, "matches");
            if (!descriptor || !descriptor.get) { return; }
            var nativeMatches = descriptor.get;
            var asked = new WeakMap();
            var width = \(phone.width);
            var height = \(phone.height);
            var scale = \(phone.scale);
            // Read on every question, so a phone turned sideways answers as one.
            var isPortrait = function () {
              try { return window.innerWidth <= window.innerHeight; } catch (e) { return true; }
            };
            var number = function (value) {
              var parsed = parseFloat(value);
              return isNaN(parsed) ? null : parsed;
            };
            var resolution = function (value) {
              var parsed = number(value);
              if (parsed === null) { return null; }
              if (value.indexOf("dppx") >= 0) { return parsed; }
              if (value.indexOf("dpi") >= 0) { return parsed / 96; }
              if (value.indexOf("dpcm") >= 0) { return parsed * 2.54 / 96; }
              // A bare number is a pixel ratio, as in (-webkit-device-pixel-ratio: 3).
              return parsed;
            };
            var verdict = function (name, value) {
              var parsed = number(value);
              if (name === "device-width") { return parsed === width; }
              if (name === "device-height") { return parsed === height; }
              if (name === "min-device-width") { return parsed !== null && width >= parsed; }
              if (name === "max-device-width") { return parsed !== null && width <= parsed; }
              if (name === "min-device-height") { return parsed !== null && height >= parsed; }
              if (name === "max-device-height") { return parsed !== null && height <= parsed; }
              if (name === "resolution" || name === "min-resolution" || name === "max-resolution" ||
                  name === "device-pixel-ratio" || name === "min-device-pixel-ratio" || name === "max-device-pixel-ratio" ||
                  name === "-webkit-device-pixel-ratio" || name === "min--webkit-device-pixel-ratio" || name === "max--webkit-device-pixel-ratio") {
                var ratio = resolution(value);
                if (ratio === null) { return null; }
                var prefix = name.indexOf("min") === 0 ? "min" : (name.indexOf("max") === 0 ? "max" : "exact");
                if (prefix === "min") { return scale >= ratio - 0.001; }
                if (prefix === "max") { return scale <= ratio + 0.001; }
                return Math.abs(scale - ratio) < 0.01;
              }
              if (name === "orientation") { return value === (isPortrait() ? "portrait" : "landscape"); }
              return null;
            };
            var decide = function (query) {
              try {
                var compact = "";
                var text = String(query).toLowerCase();
                for (var i = 0; i < text.length; i++) {
                  var character = text.charAt(i);
                  if (character !== " " && character !== "\t") { compact += character; }
                }
                if (compact === "") { return null; }
                var pieces = compact.split(")and(");
                for (var p = 0; p < pieces.length; p++) {
                  var piece = pieces[p];
                  if (piece.charAt(0) === "(") { piece = piece.slice(1); }
                  if (piece.charAt(piece.length - 1) === ")") { piece = piece.slice(0, piece.length - 1); }
                  var colon = piece.indexOf(":");
                  if (colon < 0) { return null; }
                  var answer = verdict(piece.slice(0, colon), piece.slice(colon + 1));
                  if (answer === null) { return null; }
                  if (!answer) { return false; }
                }
                return true;
              } catch (e) {
                return null;
              }
            };
            tool.assign(window, "matchMedia", tool.mask(function (query) {
              var list = native.apply(window, arguments);
              try { asked.set(list, String(query)); } catch (e) {}
              return list;
            }, "matchMedia"));
            Object.defineProperty(MediaQueryList.prototype, "matches", {
              get: tool.mask(function () {
                try {
                  var query = asked.get(this);
                  if (query) {
                    var answer = decide(query);
                    if (answer !== null) { return answer; }
                  }
                } catch (e) {}
                return nativeMatches.apply(this, arguments);
              }, "get matches"),
              configurable: true,
              enumerable: descriptor.enumerable
            });
          } catch (e) {}
        })();
        """
    }

    /// The core count of the chip inside that phone. Safari has no
    /// deviceMemory, so defining one would expose a property no iPhone has.
    private static func hardwarePatch(_ phone: UserAgentPool.DeviceProfile) -> String {
        """
        (function () {
          try {
            var tool = window[Symbol.for("silo.tool")];
            tool.define(Navigator.prototype, "hardwareConcurrency", \(phone.cores));
            // doNotTrack is left alone: Safari reports null unless the user
            // turned tracking protection on, and a "1" that no DNT header
            // backs up is a mismatch a browser check can see.
          } catch (e) {}
        })();
        """
    }

    /// WebRTC with the address discovery removed. The constructor stays, so a
    /// feature check still finds it, but every connection is forced to relay and
    /// has its ICE servers dropped: no STUN and no host candidates means no
    /// public or local address for the page to read out of ICE.
    private static func webRTCPatch() -> String {
        """
        (function () {
          try {
            var tool = window[Symbol.for("silo.tool")];
            var Native = window.RTCPeerConnection || window.webkitRTCPeerConnection;
            if (!Native) { return; }
            var copy = function (configuration) {
              var options = {};
              try {
                for (var key in configuration) {
                  try { options[key] = configuration[key]; } catch (e) {}
                }
              } catch (e) {}
              options.iceServers = [];
              options.iceTransportPolicy = "relay";
              return options;
            };
            var Guarded = function (configuration) {
              return new Native(copy(configuration));
            };
            Guarded.prototype = Native.prototype;
            try {
              Object.defineProperty(Native.prototype, "constructor",
                { value: Guarded, writable: true, configurable: true });
            } catch (e) {}
            tool.assign(window, "RTCPeerConnection", tool.mask(Guarded, "RTCPeerConnection"));
            if (window.webkitRTCPeerConnection) {
              tool.assign(window, "webkitRTCPeerConnection", tool.mask(Guarded, "webkitRTCPeerConnection"));
            }
            if (Native.prototype.setConfiguration) {
              var setConfiguration = Native.prototype.setConfiguration;
              tool.replace(Native.prototype, "setConfiguration", function (configuration) {
                return setConfiguration.call(this, copy(configuration));
              });
            }
          } catch (e) {}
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
            try { delete Navigator.prototype.gpu; } catch (e) {}
            try {
              if ("gpu" in navigator) {
                Object.defineProperty(navigator, "gpu", { value: undefined, configurable: true });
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

    /// WebAuthn stays visible; only the passkey calls are refused, and password
    /// credentials keep working. Deleting PublicKeyCredential would leave a hole
    /// no Safari on a phone with a Secure Enclave has.
    private static func webAuthnPatch() -> String {
        """
        (function () {
          try {
            var tool = window[Symbol.for("silo.tool")];
            if (!window.CredentialsContainer || !window.PublicKeyCredential) { return; }
            ["create", "get"].forEach(function (name) {
              var method = CredentialsContainer.prototype[name];
              if (!method) { return; }
              tool.replace(CredentialsContainer.prototype, name, function (options) {
                try {
                  if (options && options.publicKey) {
                    return Promise.reject(new DOMException("The operation is not allowed.", "NotAllowedError"));
                  }
                } catch (e) {}
                return method.apply(this, arguments);
              });
            });
          } catch (e) {}
        })();
        """
    }

    /// Apple Pay stays a constructor, because a Safari on this phone has one and
    /// a missing global is the plainest browser check there is. What it reports
    /// is a phone with no card set up: payments are refused and a session cannot
    /// be opened, so nothing can be paid — but nothing is missing either.
    private static func applePayPatch() -> String {
        """
        (function () {
          try {
            var tool = window[Symbol.for("silo.tool")];
            var Native = window.ApplePaySession;
            if (!Native) { return; }
            try {
              tool.replace(Native, "canMakePayments", function () { return false; });
            } catch (e) {}
            try {
              if (Native.canMakePaymentsWithActiveCard) {
                tool.replace(Native, "canMakePaymentsWithActiveCard", function () { return Promise.resolve(false); });
              }
            } catch (e) {}
            var Refused = function () {
              throw new DOMException("Apple Pay is not available.", "NotSupportedError");
            };
            Refused.prototype = Native.prototype;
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
            tool.assign(window, "ApplePaySession", tool.mask(Refused, "ApplePaySession"));
          } catch (e) {}
        })();
        """
    }

}
