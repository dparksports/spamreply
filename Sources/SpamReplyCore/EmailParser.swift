import Foundation

/// Top-level entry: raw pasted text (full headers, .eml content, or rendered text) → ParsedEmail.
public enum EmailParser {

    public static func parse(_ raw: String) -> ParsedEmail? {
        let split = HeaderParser.split(raw)
        guard split.hadHeaders else { return looseParse(raw) }
        return fullParse(split)
    }

    // MARK: - Full header mode

    static func fullParse(_ split: HeaderParser.SplitResult) -> ParsedEmail {
        let pairs = split.headerLines

        func h(_ name: String) -> String? {
            pairs.first { $0.name == name.lowercased() }?.value
        }

        let fromParsed = HeaderParser.parseAddress(h("from") ?? "")
        let replyParsed = HeaderParser.parseAddress(h("reply-to") ?? "")
        let returnParsed = HeaderParser.parseAddress(h("return-path") ?? "")

        let body = BodyDecoder.decode(headerPairs: pairs, body: split.body)

        // An embedded message/rfc822 (forward-as-attachment) carries the real identity.
        var inner: ParsedEmail?
        if let innerRaw = body.innerRaw, !innerRaw.isEmpty {
            inner = parse(innerRaw)
        }

        let subject = HeaderParser.decodeEncodedWords(h("subject") ?? inner?.subject ?? "")
        let html = body.html ?? inner?.htmlBody
        let text = body.text
            ?? (html.flatMap { $0.isEmpty ? nil : LinkExtractor.stripTags($0) })
            ?? inner?.textBody
            ?? split.body

        var links = LinkExtractor.anchors(in: html ?? "") + LinkExtractor.urls(in: text)
        if let innerLinks = inner?.links { links += innerLinks }
        links = dedupe(links)

        let unsub = UnsubscribeFinder.find(
            headerValue: h("list-unsubscribe") ?? inner?.header("list-unsubscribe"),
            headerPost: h("list-unsubscribe-post") ?? inner?.header("list-unsubscribe-post"),
            links: links
        ) ?? inner?.unsubscribe

        // Forward-as-attachment: the embedded message carries the real identity.
        let resolvedSubject: String
        if let inner, !inner.subject.isEmpty { resolvedSubject = inner.subject } else { resolvedSubject = subject }
        let resolvedFromName = inner?.fromName ?? fromParsed.name
        let resolvedFromAddress = inner?.fromAddress ?? fromParsed.address
        let resolvedReplyTo = inner?.replyTo ?? replyParsed.address
        let resolvedDate = inner?.date ?? HeaderParser.parseDate(h("date"))

        return ParsedEmail(
            headerLines: pairs,
            fromName: resolvedFromName,
            fromAddress: resolvedFromAddress,
            replyTo: resolvedReplyTo,
            returnPath: returnParsed.address,
            subject: resolvedSubject,
            date: resolvedDate,
            textBody: text,
            htmlBody: html,
            links: links,
            unsubscribe: unsub,
            hadFullHeaders: true,
            messageID: h("message-id") ?? inner?.messageID
        )
    }

    // MARK: - Loose mode (rendered text only)

    static func looseParse(_ raw: String) -> ParsedEmail? {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let address = HeaderParser.firstMatch(
            #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#,
            in: raw
        )
        let parsed = HeaderParser.parseAddress(address ?? "")
        let links = dedupe(LinkExtractor.urls(in: raw))
        let unsub = UnsubscribeFinder.find(headerValue: nil, headerPost: nil, links: links)

        return ParsedEmail(
            headerLines: [],
            fromName: parsed.name,
            fromAddress: parsed.address,
            replyTo: nil,
            returnPath: nil,
            subject: "",
            date: nil,
            textBody: raw,
            htmlBody: nil,
            links: links,
            unsubscribe: unsub,
            hadFullHeaders: false,
            messageID: nil
        )
    }

    static func dedupe(_ links: [ExtractedLink]) -> [ExtractedLink] {
        var seen = Set<ExtractedLink>()
        var out: [ExtractedLink] = []
        for link in links where !seen.contains(link) {
            seen.insert(link)
            out.append(link)
        }
        return out
    }
}
