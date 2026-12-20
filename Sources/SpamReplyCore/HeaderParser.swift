import Foundation

/// RFC 5322 header block handling: splitting, unfolding, addressing,
/// RFC 2047 encoded words, quoted-printable and base64 transfer decoding.
public enum HeaderParser {

    // MARK: - Splitting

    public struct SplitResult: Sendable {
        public let headerLines: [HeaderLine]
        /// Unfolded header block, useful for forwarding reports.
        public let rawHeaderBlock: String
        public let body: String
        public let hadHeaders: Bool
    }

    public static func split(_ input: String) -> SplitResult {
        let normalized = input
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var headerBlock = normalized
        var body = ""
        if let range = normalized.range(of: "\n\n") {
            headerBlock = String(normalized[..<range.lowerBound])
            body = String(normalized[range.upperBound...])
        }

        guard looksLikeHeaders(headerBlock) else {
            // Rendered text paste (no headers) — caller handles as loose mode.
            return SplitResult(headerLines: [], rawHeaderBlock: "", body: normalized, hadHeaders: false)
        }

        let rawLines = headerBlock.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let unfolded = unfold(rawLines)
        let pairs = unfolded.compactMap(parseHeaderLine)
        return SplitResult(headerLines: pairs, rawHeaderBlock: unfolded.joined(separator: "\n"), body: body, hadHeaders: true)
    }

    static func looksLikeHeaders(_ block: String) -> Bool {
        for line in block.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.isEmpty { continue }
            return matches(String(line), pattern: #"^[A-Za-z][A-Za-z0-9\-]{0,60}:\s?.*"#)
        }
        return false
    }

    /// RFC 5322 §2.2.3 unfolding: continuation lines start with WSP.
    static func unfold(_ lines: [String]) -> [String] {
        var result: [String] = []
        for line in lines {
            if let first = line.first, first == " " || first == "\t", !result.isEmpty {
                let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
                result[result.count - 1] += " " + trimmed
            } else {
                result.append(line)
            }
        }
        return result
    }

    static func parseHeaderLine(_ line: String) -> HeaderLine? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let name = String(line[..<colon])
        guard matches(name, pattern: #"^[A-Za-z][A-Za-z0-9\-]{0,60}$"#) else { return nil }
        let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        return HeaderLine(name: name, value: value)
    }

    // MARK: - Addressing

    /// Returns (display name, address) from a From/Reply-To style value.
    public static func parseAddress(_ raw: String) -> (name: String?, address: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, nil) }

        if let lt = trimmed.firstIndex(of: "<") {
            let afterLt = trimmed.index(after: lt)
            if let gt = trimmed[afterLt...].firstIndex(of: ">") {
                let addr = String(trimmed[afterLt..<gt]).trimmingCharacters(in: .whitespaces)
                let nameRaw = String(trimmed[..<lt]).trimmingCharacters(in: .whitespaces)
                let name = nameRaw.isEmpty ? nil : decodeEncodedWords(unquote(nameRaw))
                return (name?.isEmpty == true ? nil : name, addr.isEmpty ? nil : addr)
            }
        }

        // Bare or "Name local@domain" form.
        if let email = firstMatch(#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, in: trimmed) {
            let leftovers = trimmed
                .replacingOccurrences(of: email, with: "")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            let name = leftovers.isEmpty ? nil : decodeEncodedWords(leftovers)
            return (name?.isEmpty == true ? nil : name, email)
        }
        return (nil, nil)
    }

    static func unquote(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("\"") && t.hasSuffix("\"") && t.count >= 2 {
            t.removeFirst()
            t.removeLast()
            t = t.replacingOccurrences(of: "\\\"", with: "\"")
        }
        return t
    }

    // MARK: - RFC 2047 encoded words

    public static func decodeEncodedWords(_ input: String) -> String {
        guard input.contains("=?") else { return input }

        // Collapse whitespace between adjacent encoded words (RFC 2047 §6.2).
        var joined = input
        for _ in 0..<10 {
            let replaced = joined
                .replacingOccurrences(of: "?= =?", with: "?==?")
                .replacingOccurrences(of: "?=\t=?", with: "?==?")
                .replacingOccurrences(of: "?=\n=?", with: "?==?")
                .replacingOccurrences(of: "?=\r=?", with: "?==?")
            if replaced == joined { break }
            joined = replaced
        }

        guard let regex = try? NSRegularExpression(pattern: #"=\?([^?]+)\?([BbQq])\?([^?]*)\?="#) else { return input }
        let ns = joined as NSString
        var output = ""
        var cursor = NSRange(location: 0, length: ns.length)
        var matchedAny = false
        while cursor.location < ns.length, cursor.length > 0 {
            guard let m = regex.firstMatch(in: joined, options: [], range: cursor) else {
                output += ns.substring(with: cursor)
                break
            }
            matchedAny = true
            if m.range.location > cursor.location {
                output += ns.substring(with: NSRange(location: cursor.location, length: m.range.location - cursor.location))
            }
            let charset = ns.substring(with: m.range(at: 1))
            let encoding = ns.substring(with: m.range(at: 2)).uppercased()
            let payload = ns.substring(with: m.range(at: 3))
            let bytes: Data?
            switch encoding {
            case "B":
                bytes = base64Decode(payload)
            case "Q":
                let q = payload.replacingOccurrences(of: "_", with: " ")
                bytes = decodeQuotedPrintable(Data(q.utf8))
            default:
                bytes = nil
            }
            if let bytes {
                output += string(from: bytes, charset: charset)
            } else {
                output += ns.substring(with: m.range)
            }
            cursor = NSRange(location: NSMaxRange(m.range), length: ns.length - NSMaxRange(m.range))
        }
        return matchedAny ? output : input
    }

    // MARK: - Transfer encodings & charsets

    public static func decodeQuotedPrintable(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count)
        var i = 0
        func hexVal(_ b: UInt8) -> UInt8? {
            switch b {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): return b - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): return b - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): return b - UInt8(ascii: "A") + 10
            default: return nil
            }
        }
        while i < bytes.count {
            let b = bytes[i]
            if b == UInt8(ascii: "=") {
                if i + 1 < bytes.count, bytes[i + 1] == UInt8(ascii: "\n") {
                    i += 2 // soft line break
                    continue
                }
                if i + 2 < bytes.count, bytes[i + 1] == UInt8(ascii: "\r"), bytes[i + 2] == UInt8(ascii: "\n") {
                    i += 3
                    continue
                }
                if i + 2 < bytes.count, let h1 = hexVal(bytes[i + 1]), let h2 = hexVal(bytes[i + 2]) {
                    out.append(h1 << 4 | h2)
                    i += 3
                    continue
                }
            }
            out.append(b)
            i += 1
        }
        return Data(out)
    }

    public static func base64Decode(_ input: String) -> Data? {
        let filtered = input
            .filter { !$0.isWhitespace && $0 != "\n" && $0 != "\r" }
        guard !filtered.isEmpty else { return nil }
        var s = filtered
        let remainder = s.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { s.append(String(repeating: "=", count: 4 - remainder)) }
        return Data(base64Encoded: s)
    }

    /// Decode bytes using a MIME charset name, falling back to UTF-8 lossy.
    public static func string(from data: Data, charset: String?) -> String {
        guard let cs = charset?.lowercased().trimmingCharacters(in: .whitespaces) else {
            return String(decoding: data, as: UTF8.self)
        }
        let encoding: String.Encoding
        switch cs {
        case "utf-8", "utf8": encoding = .utf8
        case "iso-8859-1", "iso8859-1", "latin-1", "latin1": encoding = .isoLatin1
        case "windows-1252", "cp1252": encoding = .windowsCP1252
        case "us-ascii", "ascii": encoding = .ascii
        default:
            return String(decoding: data, as: UTF8.self)
        }
        return String(data: data, encoding: encoding) ?? String(decoding: data, as: UTF8.self)
    }

    // MARK: - Dates

    public static func parseDate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let formats = [
            "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm Z",
            "d MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss z",
        ]
        let locale = Locale(identifier: "en_US_POSIX")
        for format in formats {
            let df = DateFormatter()
            df.locale = locale
            df.timeZone = TimeZone(identifier: "UTC") // interpreted, then normalized
            df.dateFormat = format
            if let date = df.date(from: value) {
                return date
            }
        }
        return nil
    }

    // MARK: - Email discovery

    public static let emailPattern = "[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}"

    public static func extractEmails(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: emailPattern) else { return [] }
        let ns = text as NSString
        var out: [String] = []
        regex.enumerateMatches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            out.append(ns.substring(with: m.range).lowercased())
        }
        return out
    }

    /// Canonical form for mailbox comparison: lowercased, `+tag` stripped,
    /// Gmail dots stripped (`U.sEr+news@Gmail.com` == `user@gmail.com`).
    public static func normalize(_ email: String) -> String {
        let trimmed = email.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let at = trimmed.lastIndex(of: "@") else { return trimmed }
        var local = String(trimmed[trimmed.startIndex..<at])
        let domain = String(trimmed[at...])
        if let plus = local.firstIndex(of: "+") {
            local = String(local[local.startIndex..<plus])
        }
        if domain == "@gmail.com" || domain == "@googlemail.com" {
            local = local.replacingOccurrences(of: ".", with: "")
        }
        return local + domain
    }

    // MARK: - Regex helpers

    public static func firstMatch(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 0 else { return nil }
        let groupIndex = m.numberOfRanges > 1 ? 1 : 0
        let r = m.range(at: groupIndex)
        guard r.location != NSNotFound else { return nil }
        return ns.substring(with: r)
    }

    static func matches(_ text: String, pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = text as NSString
        return regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) != nil
    }
}
