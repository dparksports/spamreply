import Foundation

/// MIME body decoding: multipart recursion, transfer encodings, charsets,
/// and `message/rfc822` extraction (e.g. "Forward as attachment" from Apple Mail).
enum BodyDecoder {

    struct Decoded: Sendable {
        var text: String?
        var html: String?
        /// Raw RFC 822 content of an embedded message (forwarded spam).
        var innerRaw: String?
    }

    static func decode(headerPairs: [HeaderLine], body: String) -> Decoded {
        var out = Decoded()
        decodeInto(headerPairs, body, &out, depth: 0)
        return out
    }

    private static func decodeInto(_ headers: [HeaderLine], _ body: String, _ out: inout Decoded, depth: Int) {
        guard depth < 8 else { return }

        let contentType = headers.first { $0.name == "content-type" }?.value
        let cte = headers.first { $0.name == "content-transfer-encoding" }?.value
        let ctLower = contentType?.lowercased() ?? ""

        if ctLower.contains("multipart") {
            guard let boundary = HeaderParser.firstMatch(#"boundary="?([^"\s;]+)?"#, in: contentType ?? "") else { return }
            let parts = splitMultipart(body, boundary: boundary)
            for part in parts {
                let sub = splitPart(part)
                decodeInto(sub.headers, sub.body, &out, depth: depth + 1)
            }
            return
        }

        if ctLower.contains("message/rfc822") {
            out.innerRaw = decodeBodyString(body, cte: cte, charset: "us-ascii")
            return
        }

        let disposition = (headers.first { $0.name == "content-disposition" }?.value ?? "").lowercased()
        if disposition.contains("attachment") { return }

        let charset = HeaderParser.firstMatch(#"charset="?([^"\s;]+)?"#, in: contentType ?? "")
        let decoded = decodeBodyString(body, cte: cte, charset: charset)

        if ctLower.contains("text/html") {
            if out.html == nil { out.html = decoded }
        } else if ctLower.contains("text/plain") {
            if out.text == nil { out.text = decoded }
        } else {
            if out.text == nil { out.text = decoded }
        }
    }

    /// Split a multipart body into raw part strings.
    static func splitMultipart(_ body: String, boundary: String) -> [String] {
        let open = "--" + boundary
        let close = open + "--"
        var parts: [String] = []
        var current: [String] = []
        var started = false

        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces) // transport padding
            if trimmed == open {
                if started { parts.append(current.joined(separator: "\n")); current = [] }
                started = true
                current = []
                continue
            }
            if trimmed == close {
                if started { parts.append(current.joined(separator: "\n")) }
                return parts
            }
            if started { current.append(String(line)) }
        }
        if started { parts.append(current.joined(separator: "\n")) }
        return parts
    }

    /// Split one MIME part into its headers and body.
    static func splitPart(_ part: String) -> (headers: [HeaderLine], body: String) {
        let split = HeaderParser.split(part)
        return (split.headerLines, split.body)
    }

    /// Apply Content-Transfer-Encoding + charset to a raw body string.
    static func decodeBodyString(_ body: String, cte: String?, charset: String?) -> String {
        let encoding = cte?.trimmingCharacters(in: .whitespaces).lowercased() ?? "7bit"
        switch encoding {
        case "base64":
            if let data = HeaderParser.base64Decode(body) {
                return HeaderParser.string(from: data, charset: charset)
            }
            return body
        case "quoted-printable":
            // QP payloads are pure ASCII, so the round-trip through ASCII is lossless.
            let data = HeaderParser.decodeQuotedPrintable(Data(body.utf8))
            return HeaderParser.string(from: data, charset: charset)
        default:
            return body
        }
    }
}
