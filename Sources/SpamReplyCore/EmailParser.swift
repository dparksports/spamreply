import Foundation

/// Top-level entry: raw pasted text (full headers, .eml content, or rendered text) → ParsedEmail.
public enum EmailParser {

    /// Refuses to churn on spam-bomb inputs: parsing proceeds on at most this
    /// many UTF-8 bytes (headers — the analysis-critical part — are at the top).
    public static let maxInputBytes = 2_000_000

    public static func parse(_ raw: String) -> ParsedEmail? {
        var input = raw
        if input.utf8.count > maxInputBytes {
            input = String(decoding: input.utf8.prefix(maxInputBytes), as: UTF8.self)
        }
        let split = HeaderParser.split(input)
        guard split.hadHeaders else { return looseParse(input) }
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

        // MARK: Who received this mail? Ranked sources, most reliable first.
        var recipients: [String] = []

        // 1. Envelope/transport headers — name the real mailbox, can't be forged by From.
        for name in ["delivered-to", "x-original-to", "envelope-to", "x-rcptto"] {
            if let value = h(name) {
                recipients += HeaderParser.extractEmails(in: value)
            }
        }

        // 2. The delivery hop's Received: … for <addr> (last such hop wins).
        let receivedValues = pairs.filter { $0.name == "received" }.map(\.value)
        for match in receivedValues.compactMap({ HeaderParser.firstMatch(#"for\s+<\s*([^>\s]+)\s*>"#, in: $0) }).reversed() {
            recipients.append(match)
        }

        // 3. To:/Cc: headers — plausible but forgeable.
        for name in ["to", "cc"] {
            if let value = h(name) {
                recipients += HeaderParser.extractEmails(in: value)
            }
        }

        // 4. Body phrasing: "This email was sent to …"
        if let sentTo = HeaderParser.firstMatch(
            #"(?i)(?:sent|delivered)\s+to\s*:?\s*[^@\n]{0,40}?([A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,})"#,
            in: text
        ) {
            recipients.append(sentTo)
        }

        // 5. ESPs track the recipient inside links (often percent-encoded) —
        //    weakest source, so every link is scanned, ranked last.
        for url in links.map(\.url) {
            if let decoded = url.absoluteString.removingPercentEncoding,
               let found = HeaderParser.extractEmails(in: decoded).first {
                recipients.append(found)
            }
        }

        let resolvedFromAddress = inner?.fromAddress ?? fromParsed.address
        let resolvedReplyTo = inner?.replyTo ?? replyParsed.address
        let recipientCandidates = cleanRecipients(
            recipients,
            senders: [fromParsed.address, resolvedReplyTo, returnParsed.address]
        )

        // Forward-as-attachment: the embedded message carries the real identity.
        let resolvedSubject: String
        if let inner, !inner.subject.isEmpty { resolvedSubject = inner.subject } else { resolvedSubject = subject }
        let resolvedFromName = inner?.fromName ?? fromParsed.name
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
            messageID: h("message-id") ?? inner?.messageID,
            recipientCandidates: recipientCandidates
        )
    }

    // MARK: - Loose mode (rendered text only)

    static func looseParse(_ raw: String) -> ParsedEmail? {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        // Role-aware guesses: label-adjacent addresses beat arbitrary first-match.
        let labeledFrom = HeaderParser.firstMatch(
            #"(?i)\b(?:from|by)\s*[:\-]?\s*[^@\n]{0,30}?([A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,})"#,
            in: raw
        )
        let labeledTo = HeaderParser.firstMatch(
            #"(?i)(?:sent|delivered)\s+to\s*:?\s*[^@\n]{0,40}?([A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,})"#,
            in: raw
        )

        let all = HeaderParser.extractEmails(in: raw)
        var sender = labeledFrom
        if sender == nil, let labeledTo {
            sender = all.first { HeaderParser.normalize($0) != HeaderParser.normalize(labeledTo) }
        }
        if sender == nil { sender = all.first }

        let parsed = HeaderParser.parseAddress(sender ?? "")
        let links = dedupe(LinkExtractor.urls(in: raw))
        let unsub = UnsubscribeFinder.find(headerValue: nil, headerPost: nil, links: links)

        // Precision over recall: only claim a recipient from explicit phrasing.
        let recipientCandidates = cleanRecipients(labeledTo.map { [$0] } ?? [], senders: [sender])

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
            messageID: nil,
            recipientCandidates: recipientCandidates
        )
    }

    // MARK: - Recipient cleanup

    /// Dedupes candidates by normalized mailbox and drops the sender's own
    /// addresses and role mailboxes (abuse@, noreply@, unsubscribe@ …).
    static func cleanRecipients(_ candidates: [String], senders: [String?]) -> [String] {
        let senderNorms = Set(senders.compactMap { $0.map(HeaderParser.normalize) })
        var seen = Set<String>()
        return candidates.filter { candidate in
            let norm = HeaderParser.normalize(candidate)
            guard !seen.contains(norm),
                  !senderNorms.contains(norm),
                  !isRoleAddress(candidate) else { return false }
            seen.insert(norm)
            return true
        }
    }

    static let roleLocalParts: Set<String> = [
        "abuse", "postmaster", "privacy", "unsubscribe", "unsubscribed", "remove",
        "removal", "optout", "opt-out", "opt_out", "noreply", "no-reply",
        "donotreply", "do-not-reply", "bounce", "bounces", "dmarc", "webmaster",
        "mailer-daemon", "maildaemon", "feedback", "compliance", "legal", "list",
    ]

    static func isRoleAddress(_ email: String) -> Bool {
        guard let at = email.lastIndex(of: "@") else { return true }
        let local = String(email[email.startIndex..<at]).lowercased()
        return roleLocalParts.contains(local)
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
