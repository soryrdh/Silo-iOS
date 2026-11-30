import SwiftUI
import WebKit

struct WebContainer: UIViewRepresentable {
    @ObservedObject var model: BrowserModel

    func makeUIView(context: Context) -> WKWebView {
        let webView = model.webView
        // A web view with no opaque background shows the app's window through
        // every unpainted area, which looks like a blank black page.
        webView.isOpaque = true
        webView.backgroundColor = .white
        webView.scrollView.backgroundColor = .white
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    /// A `WKWebView` has no intrinsic size, so SwiftUI would lay it out at zero
    /// height inside a stack. Take the size offered and hand it to the view.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: WKWebView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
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
