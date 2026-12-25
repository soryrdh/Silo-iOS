import Foundation

/// The web view's own tells (build #51).
///
/// A WKWebView is not Safari, and a page can tell them apart without reading a
/// single value that describes the phone: the bridge the app talks to the page
/// with, the APIs the web view adds, and the ones it never has. Those tells name
/// the app, and one app is one visitor, whatever canvas a Cellu draws.
///
/// So this layer is almost all subtraction: it gives back the surface an iPhone
/// Safari tab has. Nothing here invents a device, and nothing here blocks a
/// request: a page that Safari would serve is served.
///
/// Three things are additions rather than removals, and each one is what Safari
/// itself answers on this phone: five touch points, the two cameras an iPhone
/// has before permission is asked, and the media queries a phone answers. A
/// missing one of those is the tell in the first place.
enum Surface {

    /// The bridge. Every page in the app carries `window.webkit.messageHandlers`,
    /// which no Safari tab has, so the app names itself to every site it visits.
    /// The app's own check page is loaded from a file and keeps the bridge,
    /// because that page is the app talking to itself.
    static func bridge() -> String {
        return #"""
          // The bridge belongs to the app, not to Safari. The app's own check
          // page runs from a file and keeps it; a site never sees it.
          try {
            if (window.webkit && window.webkit.messageHandlers && location.protocol !== 'file:') {
              // The whole object goes, not only the handlers: a Safari tab has no
              // `window.webkit` at all, and an empty one is a shape of its own
              // (build 92).
              try { delete window.webkit; } catch (e) {}
              if ('webkit' in window) {
                try {
                  Object.defineProperty(window, 'webkit', {
                    get: function () { return undefined; }, configurable: true, enumerable: false
                  });
                } catch (e) {}
              }
              // Fail closed (build #114): never leave the app bridge readable.
              if (window.webkit !== undefined) {
                try { window.stop(); } catch (e2) {}
              }
            }
          } catch (e) {}
        """#
    }

    /// The rest of the surface. `darkScheme` is this Cellu's own habit, taken from
    /// its variant so the answer never changes between visits; `applePay` is
    /// false when the book is set to hide Apple Pay, because then the page must
    /// not find it.
    static func tells(darkScheme: Bool, applePay: Bool) -> String {
        let dark = darkScheme ? "true" : "false"
        let pay = applePay ? "true" : "false"
        return raw(dark: dark, applePay: pay)
    }

    private static func raw(dark: String, applePay: String) -> String {
        let script = #"""
          (function () {
            var W = window;

            // Every replacement here must look like the native code it stands
            // for. It is built the same way as the main layer: a method of a
            // throwaway object has no own prototype, its name and length are
            // the native ones, and a local Function.prototype.toString answers
            // the native text for it. An own toString property on a function,
            // or a plain function as a getter, is a tamper tell (build #120).
            var shape = function (body) {
              return { call() { return body.apply(this, arguments); } }.call;
            };
            var fakes = new WeakMap();
            var nativeToString = Function.prototype.toString;
            function mask(fn, name) {
              try {
                if (typeof fn !== 'function') { return fn; }
                var shaped = shape(fn);
                fakes.set(shaped, 'function ' + name + '() { [native code] }');
                try { Object.defineProperty(shaped, 'name', { value: name, configurable: true }); } catch (e) {}
                try { Object.defineProperty(shaped, 'length', { value: fn.length, configurable: true }); } catch (e) {}
                return shaped;
              } catch (e) { return fn; }
            }
            var toString = mask(function () {
              try {
                var fake = fakes.get(this);
                if (fake) { return fake; }
              } catch (e) {}
              var source = nativeToString.apply(this, arguments);
              try {
                if (typeof this === 'function'
                    && !Object.prototype.hasOwnProperty.call(this, 'prototype')
                    && source.indexOf('return body.apply(this, arguments)') !== -1) {
                  return 'function ' + (this.name || 'anonymous') + '() { [native code] }';
                }
              } catch (e) {}
              return source;
            }, 'toString');
            try { fakes.set(nativeToString, 'function toString() { [native code] }'); } catch (e) {}
            try { Function.prototype.toString = toString; } catch (e) {}
            // Only the Apple Pay globals are constructors; they stay functions
            // so a page can still run new on them, and only their printed text
            // and name are set.
            function maskCtor(fn, name) {
              try {
                fakes.set(fn, 'function ' + name + '() { [native code] }');
                try { Object.defineProperty(fn, 'name', { value: name, configurable: true }); } catch (e) {}
              } catch (e) {}
              return fn;
            }
            // The object that owns the native property, so a replacement never
            // shadows a prototype member on the one instance a page reads.
            function holder(target, name) {
              try {
                var node = target;
                while (node) {
                  if (Object.getOwnPropertyDescriptor(node, name)) { return node; }
                  node = Object.getPrototypeOf(node);
                }
              } catch (e) {}
              return target;
            }
            function replaceOn(target, name, fn) {
              try {
                if (!target) { return; }
                var descriptor = Object.getOwnPropertyDescriptor(target, name);
                Object.defineProperty(target, name, {
                  value: mask(fn, name), writable: true, configurable: true,
                  enumerable: descriptor ? descriptor.enumerable : true
                });
              } catch (e) {}
            }
            // A value that is the same on every read, and a value that is read
            // fresh each time, for the two kinds of number a page asks for.
            function brand(target, self) {
              try {
                if (self === target) { return true; }
                if (target && typeof target.isPrototypeOf === 'function' && target.isPrototypeOf(self)) { return true; }
                if (typeof target === 'function' && self instanceof target) { return true; }
              } catch (e) {}
              return false;
            }
            function fixed(target, name, value) {
              try {
                Object.defineProperty(target, name, {
                  get: mask(function () {
                    if (!brand(target, this)) { throw new TypeError('Type error'); }
                    return value;
                  }, 'get ' + name),
                  configurable: true, enumerable: true
                });
              } catch (e) {}
            }
            function live(target, name, read) {
              try {
                Object.defineProperty(target, name, {
                  get: mask(function () {
                    if (!brand(target, this)) { throw new TypeError('Type error'); }
                    return read();
                  }, 'get ' + name),
                  configurable: true, enumerable: true
                });
              } catch (e) {}
            }
            function absent(target, name) {
              try { delete target[name]; } catch (e) {}
              try { delete target.prototype[name]; } catch (e) {}
              if (name in target || (target.prototype && name in target.prototype)) {
                fixed(target, name, undefined);
                if (target.prototype) { fixed(target.prototype, name, undefined); }
              }
            }

            // Globals an iPhone Safari has and a web view does not. A page reads
            // the presence, and the bundled FingerprintJS agent decides a browser
            // is Safari from exactly these names.
            if (__APPLEPAY__) {
              // A cardless iPhone still builds a session: the constructor
              // succeeds and the payment is what is refused, so a feature test
              // that runs `new ApplePaySession(...)` meets a phone instead of
              // an edited browser (build #62).
              var applePaySession = function ApplePaySession(version, request) {
                try {
                  Object.defineProperty(this, 'sessionVersion',
                    { value: version, writable: true, configurable: true, enumerable: false });
                  this.onerror = null;
                  this.oncancel = null;
                  this.onpaymentauthorized = null;
                  this.onshippingcontactselected = null;
                  this.onshippingmethodselected = null;
                  this.begin = mask(function () {
                    throw new DOMException('Apple Pay is not available.', 'NotSupportedError');
                  }, 'begin');
                  this.abort = mask(function () {}, 'abort');
                  this.completeMerchantValidation = mask(function () {}, 'completeMerchantValidation');
                  this.completePayment = mask(function () {}, 'completePayment');
                  this.completePaymentMethodSelection = mask(function () {}, 'completePaymentMethodSelection');
                  this.completeShippingContactSelection = mask(function () {}, 'completeShippingContactSelection');
                  this.completeShippingMethodSelection = mask(function () {}, 'completeShippingMethodSelection');
                } catch (e) {}
              };
              var globals = [
                ['ApplePaySession', applePaySession],
                ['ApplePayError', function ApplePayError() {}],
                ['CSSPrimitiveValue', function CSSPrimitiveValue() {}],
                ['Counter', function Counter() {}],
                ['RGBColor', function RGBColor() {}],
                ['WebKitMediaKeys', function WebKitMediaKeys() {}]
              ];
              for (var i = 0; i < globals.length; i += 1) {
                if (!(globals[i][0] in W)) {
                  try { W[globals[i][0]] = maskCtor(globals[i][1], globals[i][0]); } catch (e) {}
                }
              }
              // The questions a page asks before it builds a session: the
              // hardware supports Apple Pay and there is just no card.
              try {
                var wallet = W.ApplePaySession;
                if (wallet) {
                  if (typeof wallet.canMakePayments !== 'function') {
                    replaceOn(wallet, 'canMakePayments', function () { return true; });
                  }
                  if (typeof wallet.canMakePaymentsWithActiveCard !== 'function') {
                    replaceOn(wallet, 'canMakePaymentsWithActiveCard', function () {
                      return Promise.resolve(false);
                    });
                  }
                  if (typeof wallet.supportsVersion !== 'function') {
                    replaceOn(wallet, 'supportsVersion', function () { return true; });
                  }
                }
              } catch (e) {}
            }

            // A tab, not an installed app.
            if (!('standalone' in navigator)) { fixed(Navigator.prototype, 'standalone', false); }

            // A Safari tab answers the notification question with a refusal.
            try { fixed(Notification, 'permission', 'denied'); } catch (e) {}
            try {
              replaceOn(Notification, 'requestPermission', function () {
                return Promise.resolve('denied');
              });
            } catch (e) {}

            // A tab has no push registration.
            absent(W, 'PushManager');
            absent(navigator, 'push');

            // APIs a web view adds and Safari never had. Their presence alone
            // says the page is running inside an app.
            var extra = ['usb', 'bluetooth', 'serial', 'hid', 'xr', 'keyboard',
                         'mediaCapabilities', 'getBattery', 'connection', 'deviceMemory',
                         'userAgentData'];
            for (var j = 0; j < extra.length; j += 1) {
              if (extra[j] in navigator) { absent(navigator, extra[j]); }
            }
            if ('chrome' in W) { absent(W, 'chrome'); }
            fixed(Navigator.prototype, 'webdriver', false);

            // Geometry: an iPhone Safari tab fills the screen it is drawn in, so
            // the window has no border to report and the screen has no toolbar
            // to take away. Both are read live, because a rotation moves them.
            live(holder(W, 'outerWidth'), 'outerWidth', function () { return W.innerWidth; });
            live(holder(W, 'outerHeight'), 'outerHeight', function () { return W.innerHeight; });
            try { fixed(holder(Screen.prototype, 'availWidth'), 'availWidth', W.screen.width); } catch (e) {}
            try { fixed(holder(Screen.prototype, 'availHeight'), 'availHeight', W.screen.height); } catch (e) {}
            try { fixed(holder(Screen.prototype, 'availTop'), 'availTop', 0); } catch (e) {}
            try { fixed(holder(Screen.prototype, 'availLeft'), 'availLeft', 0); } catch (e) {}

            // Five points: the touch screen of a phone.
            if (navigator.maxTouchPoints !== 5) {
              fixed(Navigator.prototype, 'maxTouchPoints', 5);
            }

            // The media queries a phone answers, and the habits of this Cellu.
            // A page reads these before it runs a single script of its own.
            // Only the answers WebKit gives differently in a web view than in
            // Safari are set here. A setting the phone's owner chose — reduced
            // motion, higher contrast, reduced transparency, inverted or forced
            // colours — is left to the engine: the page's CSS already answers
            // it from the real phone, and a fixed answer here disagreed with
            // the same page's own stylesheet (build 92).
            try {
              var native = W.matchMedia;
              if (typeof native === 'function') {
                var answers = {
                  '(pointer: coarse)': true,
                  '(hover: none)': true,
                  '(any-pointer: coarse)': true,
                  '(any-hover: none)': true,
                  '(pointer: fine)': false,
                  '(hover: hover)': false,
                  '(display-mode: browser)': true,
                  '(display-mode: standalone)': false,
                  '(display-mode: fullscreen)': false,
                  '(display-mode: minimal-ui)': false,
                  '(prefers-color-scheme: dark)': __DARK__,
                  '(prefers-color-scheme: light)': !__DARK__
                };
                replaceOn(holder(W, 'matchMedia'), 'matchMedia', function (query) {
                  var list = native.call(W, query);
                  try {
                    var key = String(query).toLowerCase().replace(/\s+/g, ' ').trim();
                    var invert = false;
                    if (key.indexOf('not ') === 0) { invert = true; key = key.slice(4); }
                    if (Object.prototype.hasOwnProperty.call(answers, key)) {
                      var value = invert ? !answers[key] : answers[key];
                      Object.defineProperty(list, 'matches', {
                        get: mask(function () { return value; }, 'get matches'), configurable: true
                      });
                    }
                  } catch (e) {}
                  return list;
                });
              }
            } catch (e) {}

            // The cameras an iPhone has before permission is asked: one
            // microphone, a front camera and a back one, and no labels yet.
            // A web view answers with a different list, or with none.
            try {
              var devices = navigator.mediaDevices;
              if (devices && typeof devices.enumerateDevices === 'function') {
                var nativeList = devices.enumerateDevices;
                replaceOn(holder(devices, 'enumerateDevices'), 'enumerateDevices', function () {
                  return nativeList.call(devices).then(function (list) {
                    if (list && list.length) { return list; }
                    return [
                      { deviceId: '', groupId: '', kind: 'audioinput', label: '' },
                      { deviceId: '', groupId: '', kind: 'videoinput', label: '' },
                      { deviceId: '', groupId: '', kind: 'videoinput', label: '' }
                    ];
                  });
                });
              }
            } catch (e) {}

            // WebGPU never names the chip it runs on: a page that asks for the
            // adapter is told what the phone's browser tells, and no more.
            try {
              var gpu = navigator.gpu;
              if (gpu && typeof gpu.requestAdapter === 'function') {
                var nativeAdapter = gpu.requestAdapter;
                replaceOn(holder(gpu, 'requestAdapter'), 'requestAdapter', function () {
                  return nativeAdapter.apply(gpu, arguments).then(function (adapter) {
                    try {
                      if (adapter && adapter.info) {
                        var fields = ['vendor', 'architecture', 'device', 'description'];
                        for (var k = 0; k < fields.length; k += 1) {
                          Object.defineProperty(adapter.info, fields[k], {
                            value: '', configurable: true
                          });
                        }
                      }
                    } catch (e) {}
                    return adapter;
                  });
                });
              }
            } catch (e) {}
          })();
        """#
        return script
            .replacingOccurrences(of: "__DARK__", with: dark)
            .replacingOccurrences(of: "__APPLEPAY__", with: applePay)
    }
}
