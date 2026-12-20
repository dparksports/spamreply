import Foundation

/// Extract hyperlinks from HTML bodies and URLs from plain text.
public enum LinkExtractor {

    public static func anchors(in html: String) -> [ExtractedLink] {
        guard let regex = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))[^>]*>(.*?)</a\s*>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return [] }

        let ns = html as NSString
        var links: [ExtractedLink] = []
        let range = NSRange(location: 0, length: ns.length)
        regex.enumerateMatches(in: html, options: [], range: range) { m, _, _ in
            guard let m else { return }
            var href: String?
            for idx in 2...4 where idx < m.numberOfRanges {
                let r = m.range(at: idx)
                if r.location != NSNotFound {
                    href = ns.substring(with: r)
                    break
                }
            }
            guard let href,
                  let url = URL(string: href.trimmingCharacters(in: .whitespaces)),
                  url.scheme == "http" || url.scheme == "https" else { return }
            let inner = m.range(at: 5).location != NSNotFound ? ns.substring(with: m.range(at: 5)) : ""
            links.append(ExtractedLink(url: url, text: stripTags(inner), source: .htmlAnchor))
        }
        return links
    }

    public static func urls(in text: String) -> [ExtractedLink] {
        guard let regex = try? NSRegularExpression(
            pattern: #"\bhttps?://[^\s<>"'()\[\]{}]+"#,
            options: [.caseInsensitive]
        ) else { return [] }

        let ns = text as NSString
        var links: [ExtractedLink] = []
        let range = NSRange(location: 0, length: ns.length)
        regex.enumerateMatches(in: text, options: [], range: range) { m, _, _ in
            guard let m else { return }
            let raw = ns.substring(with: m.range)
            if let url = URL(string: raw) {
                links.append(ExtractedLink(url: url, text: "", source: .plainText))
            }
        }
        return links
    }

    public static func stripTags(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let entities = [
            ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "),
        ]
        for (entity, replacement) in entities {
            s = s.replacingOccurrences(of: entity, with: replacement)
        }
        // Collapse whitespace.
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespaces)
    }
}
