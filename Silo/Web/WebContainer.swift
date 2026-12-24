import SwiftUI
import WebKit

struct WebContainer: UIViewRepresentable {
    @ObservedObject var model: BrowserModel

    func makeUIView(context: Context) -> WebViewHost {
        let host = WebViewHost()
        // The page's viewport is the host's own size, so the host reports it
        // and the book's claimed screen is kept in step with it.
        host.onLayout = { [model] size in model.applyViewportSize(size) }
        host.attach(model.webView)
        return host
    }

    func updateUIView(_ host: WebViewHost, context: Context) {
        // A book's web view outlives its screen, so a view that closes and
        // reopens must take the same web view back. Attaching also pulls it
        // out of any other host that briefly held it.
        host.onLayout = { [model] size in model.applyViewportSize(size) }
        // A frozen Cellu stays out of the window: that is what lets WebKit
        // suspend it fully. Thawing tells this view to attach it again.
        if model.isFrozen { return }
        if host.webView !== model.webView || model.webView.superview !== host {
            host.attach(model.webView)
        }
    }

    /// A `WKWebView` has no intrinsic size, so SwiftUI would lay it out at zero
    /// height inside a stack. Take the size offered and hand it to the host.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: WebViewHost, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }
}

/// Holds one book's web view. A container of its own is what makes the web
/// view movable between screens without losing it.
final class WebViewHost: UIView {
    private(set) var webView: WKWebView?
    /// Called with the size the page is laid out at, so its viewport can be
    /// brought inside the screen the book claims.
    var onLayout: ((CGSize) -> Void)?

    func attach(_ webView: WKWebView) {
        self.webView = webView
        // A web view with no opaque background shows the app's window through
        // every unpainted area, which looks like a blank black page.
        webView.isOpaque = true
        webView.backgroundColor = .white
        webView.scrollView.backgroundColor = .white
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(webView)
        webView.frame = bounds
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        webView?.frame = bounds
        if bounds.width > 0, bounds.height > 0 {
            onLayout?(bounds.size)
        }
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let red: Double
        let green: Double
        let blue: Double
        if cleaned.count == 6 {
            red = Double((value & 0xFF0000) >> 16) / 255
            green = Double((value & 0x00FF00) >> 8) / 255
            blue = Double(value & 0x0000FF) / 255
        } else {
            red = 0.0
            green = 0.57
            blue = 1.0
        }
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }
}
