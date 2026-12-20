import Foundation

/// Guardrails for the app's only outbound network action: RFC 8058
/// one-click unsubscribe POSTs. The endpoint comes from untrusted email
/// content, so it is validated before the request *and* before every redirect.
public enum NetworkSafety {

    public enum Issue: Error, Equatable, Sendable, CustomStringConvertible {
        case notHTTPS
        case missingHost
        case privateHost(String)
        case ipLiteral
        case embeddedCredentials

        public var description: String {
            switch self {
            case .notHTTPS: return "endpoint is not HTTPS"
            case .missingHost: return "endpoint has no host"
            case .privateHost(let host): return "endpoint points at a private host (\(host))"
            case .ipLiteral: return "endpoint uses a raw IP address"
            case .embeddedCredentials: return "endpoint embeds credentials"
            }
        }
    }

    /// Returns the first safety issue with the URL, or nil when safe to POST.
    public static func validate(_ url: URL?) -> Issue? {
        guard let url else { return .missingHost }
        guard url.scheme?.lowercased() == "https" else { return .notHTTPS }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return .missingHost }
        if url.user != nil || url.password != nil { return .embeddedCredentials }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") {
            return .privateHost(host)
        }
        if host.contains(":") {
            // IPv6 literal (URL.host strips the brackets). Reject link-local,
            // unique-local and loopback ranges; other IPv6 is still an IP literal.
            if host == "::1" || host == "::" || host.hasPrefix("fe80")
                || host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("0:") {
                return .privateHost(host)
            }
            return .ipLiteral
        }
        if isIPv4(host) { return .ipLiteral }
        return nil
    }

    static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isNumber) }
    }
}
