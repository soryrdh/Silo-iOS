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
              try { Object.defineProperty(window, 'webkit', { value: {}, configurable: true }); } catch (e) {}
              if (window.webkit && window.webkit.messageHandlers) {
                try { delete window.webkit.messageHandlers; } catch (e) {}
                if (window.webkit.messageHandlers) {
                  try {
                    Object.defineProperty(window.webkit, 'messageHandlers', {
                      get: function () { return undefined; }, configurable: true
                    });
                  } catch (e) {}
                }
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

            // A patched function still reads as native code, because a page
            // compares the text of every function it can reach.
            function mask(fn, name) {
              try { Object.defineProperty(fn, 'name', { value: name, configurable: true }); } catch (e) {}
              try {
                Object.defineProperty(fn, 'toString', {
                  value: function () { return 'function ' + name + '() { [native code] }'; },
                  configurable: true
                });
              } catch (e) {}
              return fn;
            }

            // A value that is the same on every read, and a value that is read
            // fresh each time, for the two kinds of number a page asks for.
            function fixed(target, name, value) {
              try {
                Object.defineProperty(target, name, {
                  get: function () { return value; }, configurable: true, enumerable: true
                });
              } catch (e) {}
            }
            function live(target, name, read) {
              try {
                Object.defineProperty(target, name, {
                  get: function () { return read(); }, configurable: true, enumerable: true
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
                  try { W[globals[i][0]] = mask(globals[i][1], globals[i][0]); } catch (e) {}
                }
              }
              // The questions a page asks before it builds a session: the
              // hardware supports Apple Pay and there is just no card.
              try {
                var wallet = W.ApplePaySession;
                if (wallet) {
                  if (typeof wallet.canMakePayments !== 'function') {
                    wallet.canMakePayments = mask(function () { return true; }, 'canMakePayments');
                  }
                  if (typeof wallet.canMakePaymentsWithActiveCard !== 'function') {
                    wallet.canMakePaymentsWithActiveCard = mask(function () {
                      return Promise.resolve(false);
                    }, 'canMakePaymentsWithActiveCard');
                  }
                  if (typeof wallet.supportsVersion !== 'function') {
                    wallet.supportsVersion = mask(function () { return true; }, 'supportsVersion');
                  }
                }
              } catch (e) {}
            }

            // A tab, not an installed app.
            if (!('standalone' in navigator)) { fixed(Navigator.prototype, 'standalone', false); }

            // A Safari tab answers the notification question with a refusal.
            try { fixed(Notification, 'permission', 'denied'); } catch (e) {}
            try {
              Notification.requestPermission = mask(function () {
                return Promise.resolve('denied');
              }, 'requestPermission');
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
            live(W, 'outerWidth', function () { return W.innerWidth; });
            live(W, 'outerHeight', function () { return W.innerHeight; });
            try { fixed(Screen.prototype, 'availWidth', W.screen.width); } catch (e) {}
            try { fixed(Screen.prototype, 'availHeight', W.screen.height); } catch (e) {}
            try { fixed(Screen.prototype, 'availTop', 0); } catch (e) {}
            try { fixed(Screen.prototype, 'availLeft', 0); } catch (e) {}

            // Five points: the touch screen of a phone.
            if (navigator.maxTouchPoints !== 5) {
              fixed(Navigator.prototype, 'maxTouchPoints', 5);
            }

            // The media queries a phone answers, and the habits of this Cellu.
            // A page reads these before it runs a single script of its own.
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
                  '(prefers-color-scheme: light)': !__DARK__,
                  '(prefers-reduced-motion: reduce)': false,
                  '(prefers-reduced-motion: no-preference)': true,
                  '(prefers-contrast: more)': false,
                  '(prefers-contrast: no-preference)': true,
                  '(prefers-reduced-transparency: reduce)': false,
                  '(inverted-colors: inverted)': false,
                  '(inverted-colors: none)': true,
                  '(forced-colors: active)': false,
                  '(forced-colors: none)': true,
                  '(color-gamut: p3)': true,
                  '(color-gamut: srgb)': true,
                  '(dynamic-range: high)': true,
                  '(monochrome)': false
                };
                W.matchMedia = mask(function (query) {
                  var list = native.call(W, query);
                  try {
                    var key = String(query).toLowerCase().replace(/\s+/g, ' ').trim();
                    var invert = false;
                    if (key.indexOf('not ') === 0) { invert = true; key = key.slice(4); }
                    if (Object.prototype.hasOwnProperty.call(answers, key)) {
                      var value = invert ? !answers[key] : answers[key];
                      Object.defineProperty(list, 'matches', {
                        get: function () { return value; }, configurable: true
                      });
                    }
                  } catch (e) {}
                  return list;
                }, 'matchMedia');
              }
            } catch (e) {}

            // The cameras an iPhone has before permission is asked: one
            // microphone, a front camera and a back one, and no labels yet.
            // A web view answers with a different list, or with none.
            try {
              var devices = navigator.mediaDevices;
              if (devices && typeof devices.enumerateDevices === 'function') {
                var nativeList = devices.enumerateDevices;
                devices.enumerateDevices = mask(function () {
                  return nativeList.call(devices).then(function (list) {
                    if (list && list.length) { return list; }
                    return [
                      { deviceId: '', groupId: '', kind: 'audioinput', label: '' },
                      { deviceId: '', groupId: '', kind: 'videoinput', label: '' },
                      { deviceId: '', groupId: '', kind: 'videoinput', label: '' }
                    ];
                  });
                }, 'enumerateDevices');
              }
            } catch (e) {}

            // WebGPU never names the chip it runs on: a page that asks for the
            // adapter is told what the phone's browser tells, and no more.
            try {
              var gpu = navigator.gpu;
              if (gpu && typeof gpu.requestAdapter === 'function') {
                var nativeAdapter = gpu.requestAdapter;
                gpu.requestAdapter = mask(function () {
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
                }, 'requestAdapter');
              }
            } catch (e) {}
          })();
        """#
        return script
            .replacingOccurrences(of: "__DARK__", with: dark)
            .replacingOccurrences(of: "__APPLEPAY__", with: applePay)
    }
}
