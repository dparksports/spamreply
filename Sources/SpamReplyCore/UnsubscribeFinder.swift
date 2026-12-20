import Foundation

/// Finds opt-out channels: RFC 8058 one-click endpoints from List-Unsubscribe headers,
/// plus body-link fallbacks for sloppy senders.
public enum UnsubscribeFinder {

    public static func find(headerValue: String?, headerPost: String?, links: [ExtractedLink]) -> UnsubscribeInfo? {
        var httpURLs: [URL] = []
        var mailtoAddresses: [String] = []
        var headerProvided = false

        if let hv = headerValue, !hv.isEmpty {
            if let regex = try? NSRegularExpression(pattern: #"<([^>]+)>"#) {
                let ns = hv as NSString
                let range = NSRange(location: 0, length: ns.length)
                regex.enumerateMatches(in: hv, options: [], range: range) { m, _, _ in
                    guard let m, m.numberOfRanges > 1 else { return }
                    let item = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                    if item.lowercased().hasPrefix("mailto:") {
                        let addr = String(item.dropFirst("mailto:".count))
                        if !addr.isEmpty { mailtoAddresses.append(addr) }
                    } else if let url = URL(string: item), url.scheme == "http" || url.scheme == "https" {
                        if !httpURLs.contains(url) { httpURLs.append(url) }
                    }
                }
            }
            headerProvided = !httpURLs.isEmpty || !mailtoAddresses.isEmpty
        }

        var oneClickURL: URL?
        if headerProvided, let hp = headerPost, hp.lowercased().contains("one-click") {
            oneClickURL = httpURLs.first
        }

        // Fallback: unsub-style links in the body (senders that omit the header).
        if !headerProvided {
            for link in links {
                let haystack = (link.url.absoluteString + " " + link.text).lowercased()
                let isUnsub = haystack.contains("unsub")
                    || haystack.contains("opt-out")
                    || haystack.contains("optout")
                    || haystack.contains("opt_out")
                    || haystack.contains("preferences") && haystack.contains("remove")
                if isUnsub, link.url.scheme == "http" || link.url.scheme == "https" {
                    if !httpURLs.contains(link.url) { httpURLs.append(link.url) }
                }
            }
        }

        guard !httpURLs.isEmpty || !mailtoAddresses.isEmpty else { return nil }
        return UnsubscribeInfo(
            httpURLs: httpURLs,
            mailtoAddresses: mailtoAddresses,
            oneClickURL: oneClickURL,
            fromHeader: headerProvided
        )
    }
}
