import CFNetwork
import Darwin
import Foundation

/// A tunnel or proxy this iPhone puts its own traffic through.
///
/// A Cellu on a direct connection leaves from wherever the phone's traffic
/// leaves from. When the phone itself is on a VPN or a system proxy, that is
/// not the phone's own country: it is the tunnel's exit. Both are real
/// connections, so the persona follows the exit, which is what a page's own
/// address lookup is about to see — and the screens name the tunnel, so nobody
/// reads a foreign location as a fault in the detector.
///
/// No network and no permission is used: the tunnel interfaces and the system
/// proxy settings are the phone's own state, read locally.
struct PhoneTunnel: Equatable {
    /// The interfaces the phone's traffic is tunnelled over, e.g. `utun2`.
    var interfaces: [String] = []
    /// The host of a system HTTP, HTTPS or SOCKS proxy, or `nil`.
    var proxyHost: String? = nil
    /// A proxy setup (PAC) file is in use, which has no host to name.
    var proxyUsesSetupFile: Bool = false

    var isActive: Bool { !interfaces.isEmpty || proxyHost != nil || proxyUsesSetupFile }

    /// One string for the phone's tunnel state, saved beside the cached exit
    /// region. A saved region whose tunnel state no longer matches the phone is
    /// not trusted, so a VPN that came on while Cellu was not running is seen at
    /// the next launch instead of reusing the old country's clock (build #77).
    var signature: String {
        let proxy = proxyHost ?? ""
        return interfaces.joined(separator: ",") + "|" + proxy + "|" + (proxyUsesSetupFile ? "pac" : "")
    }

    /// One line for a screen, or `nil` when the phone is on its own
    /// connection.
    var summary: String? {
        if let proxyHost {
            return "A proxy is set on this phone (\(proxyHost))"
        }
        if proxyUsesSetupFile {
            return "A proxy setup file is in use on this phone"
        }
        guard let first = interfaces.first else { return nil }
        if interfaces.count == 1 {
            return "A VPN is on for this phone (\(first))"
        }
        return "A VPN is on for this phone (\(first) and \(interfaces.count - 1) more)"
    }

    /// Reads the phone's own connection.
    static func detect() -> PhoneTunnel {
        var tunnel = PhoneTunnel()
        tunnel.interfaces = tunnelInterfaces()
        let proxy = systemProxy()
        tunnel.proxyHost = proxy.host
        tunnel.proxyUsesSetupFile = proxy.usesSetupFile
        return tunnel
    }

    /// Interfaces a VPN brings up.
    ///
    /// Only one that carries a usable address counts. iOS keeps a
    /// link-local-only `utun0` for itself on a phone with no VPN at all, and a
    /// tunnel that is down is not carrying anything either.
    private static func tunnelInterfaces() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var names: [String] = []
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = pointer {
            let item = entry.pointee
            pointer = item.ifa_next
            guard let namePointer = item.ifa_name, let address = item.ifa_addr else { continue }
            let name = String(cString: namePointer)
            guard isTunnelName(name) else { continue }
            guard item.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            guard hasUsableAddress(address) else { continue }
            if !names.contains(name) { names.append(name) }
        }
        return names.sorted()
    }

    /// The names iOS gives a tunnel interface. `ppp` is a dial-up style link,
    /// which is how some VPN profiles arrive.
    private static func isTunnelName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        for prefix in ["utun", "ipsec", "ppp", "tun", "tap"] where lowered.hasPrefix(prefix) {
            return true
        }
        return false
    }

    /// An interface with no address is a tunnel that has not started.
    private static func hasUsableAddress(_ address: UnsafeMutablePointer<sockaddr>) -> Bool {
        switch Int32(address.pointee.sa_family) {
        case AF_INET:
            return true
        case AF_INET6:
            let address6 = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
            let bytes = withUnsafeBytes(of: address6) { Array($0) }
            // fe80::/10 is link-local, which is all a sleeping tunnel has.
            return !(bytes.count >= 2 && bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80)
        default:
            return false
        }
    }

    /// The system proxy settings: what the Wi-Fi network's proxy row, or a
    /// profile, put on this phone. iOS offers the HTTP pair here for the one
    /// setting that carries every protocol, so that pair is what is read; the
    /// HTTPS and SOCKS keys exist on macOS only. A VPN that works at the packet
    /// level does not appear here at all — its interface does, which is why both
    /// are read.
    private static func systemProxy() -> (host: String?, usesSetupFile: Bool) {
        guard let unmanaged = CFNetworkCopySystemProxySettings() else { return (nil, false) }
        let settings = unmanaged.takeRetainedValue() as NSDictionary
        if (settings[kCFNetworkProxiesProxyAutoConfigEnable as String] as? Int ?? 0) == 1 {
            return (nil, true)
        }
        guard (settings[kCFNetworkProxiesHTTPEnable as String] as? Int ?? 0) == 1,
              let host = settings[kCFNetworkProxiesHTTPProxy as String] as? String,
              !host.isEmpty else { return (nil, false) }
        return (host, false)
    }
}
