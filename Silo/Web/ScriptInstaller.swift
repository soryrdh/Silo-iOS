import Foundation
import WebKit

/// Installs every security layer into a web view (build #114).
///
/// The persona is no longer one big script with one outer `try/catch`: it is
/// injected as independent layer scripts (`Fingerprint.scriptLayers`), each
/// with its own helper closure. One broken layer cannot stop the next one.
/// After the layers, a separate seal script checks the scalar identity and
/// closes the page to `about:blank` if it still disagrees with the Cellu.
/// The quiet hook travels with every installation.
enum ScriptInstaller {
    static func install(on controller: WKUserContentController, for silo: Silo, plain: Bool = false) {
        let layers = plain ? Fingerprint.plainLayers(for: silo) : Fingerprint.scriptLayers(for: silo)
        for layer in layers {
            controller.addUserScript(WKUserScript(source: layer,
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false))
        }
        if let early = Fingerprint.sealScript(for: silo, plain: plain, watch: true) {
            controller.addUserScript(WKUserScript(source: early,
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false))
        }
        if let late = Fingerprint.sealScript(for: silo, plain: plain, watch: false) {
            controller.addUserScript(WKUserScript(source: late,
                                                  injectionTime: .atDocumentEnd,
                                                  forMainFrameOnly: false))
        }
        controller.addUserScript(WKUserScript(source: Fingerprint.quietScript(for: silo),
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
    }
}
