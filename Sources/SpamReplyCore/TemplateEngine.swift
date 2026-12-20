import Foundation

/// Generates the ready-to-send notices. Plain text, statute-cited, short enough
/// to survive any webmail compose box.
public enum TemplateEngine {

    // MARK: - CCPA opt-out (sale/sharing) + unsubscribe demand

    public static func ccpaOptOut(parsed: ParsedEmail, profile: Profile) -> (subject: String, body: String) {
        let subject = "Do Not Sell or Share My Personal Information — Opt-Out Request (CCPA)"
        let body = """
        \(greeting(parsed)),

        I am a California resident, and I received unsolicited marketing email at \(userIdentifier(profile)) from \(senderLine(parsed))\(receivedClause(parsed)).

        Under the California Consumer Privacy Act, Cal. Civ. Code §§ 1798.120 and 1798.135, I direct you to:

          1. Do not sell or share my personal information;
          2. Stop sending marketing email to this address;
          3. Delete my email address from your marketing and data-sale lists, to the extent provided by Cal. Civ. Code § 1798.105.

        Process this opt-out no later than fifteen (15) business days from receipt, as required by the CCPA regulations (11 C.C.R. § 7026), and confirm completion in a reply to this address. If you use service providers or third parties for advertising or data sales, notify them of this opt-out as required by Cal. Civ. Code § 1798.135(d).

        If opt-out requests are only honored through a designated mechanism (a web form or specific mailbox), reply with that channel and treat this notice as a request submitted to it.

        I may not be required to create an account to submit this request, and you may not discriminate against me for making it (Cal. Civ. Code §§ 1798.130(a)(5), 1798.125).

        Regards,
        \(signatureBlock(profile))
        """
        return (subject, body)
    }

    // MARK: - CCPA deletion request

    public static func ccpaDeletion(parsed: ParsedEmail, profile: Profile) -> (subject: String, body: String) {
        let subject = "Consumer Request to Delete Personal Information (Cal. Civ. Code § 1798.105)"
        let body = """
        \(greeting(parsed)),

        I am a California resident, and I received unsolicited email at \(userIdentifier(profile)) from \(senderLine(parsed))\(receivedClause(parsed)). This is a request to delete under Cal. Civ. Code § 1798.105.

        Please delete the personal information you maintain about me — at minimum, my email address and all identifiers and profiles associated with it — and direct any service providers and third parties to do the same, as required by § 1798.105(c).

        Respond without undue delay, and no later than forty-five (45) days from receipt, as provided by Cal. Civ. Code § 1798.130(a)(2). If you need more time, state the reason and the extension period (up to 45 additional days) in writing before the 45-day deadline.

        If your business does not meet the CCPA applicability thresholds, treat this notice as a standing demand to stop contacting this address and to remove it from all lists, and honor it within ten (10) business days under the CAN-SPAM Act, 16 C.F.R. § 316.4.

        Regards,
        \(signatureBlock(profile))
        """
        return (subject, body)
    }

    // MARK: - Plain CAN-SPAM removal demand (senders likely outside CCPA thresholds)

    public static func canSpamDemand(parsed: ParsedEmail, profile: Profile) -> (subject: String, body: String) {
        let subject = "Unsubscribe Request — Remove This Address From All Lists"
        let body = """
        \(greeting(parsed)),

        The address \(userIdentifier(profile)) received unsolicited commercial email from \(senderLine(parsed))\(receivedClause(parsed)).

        Remove this address from all mailing lists and suppress it from future sends within ten (10) business days, as required by the CAN-SPAM Act, 16 C.F.R. § 316.4. Do not sell, rent, or transfer this address to any other list or entity.

        If you are a “business” under the California Consumer Privacy Act, treat this message also as an opt-out of the sale and sharing of my personal information under Cal. Civ. Code §§ 1798.120 and 1798.135, to be completed within fifteen (15) business days per 11 C.C.R. § 7026.

        Regards,
        \(signatureBlock(profile))
        """
        return (subject, body)
    }

    // MARK: - Phishing report (forward — never reply)

    public static func phishingReport(parsed: ParsedEmail, profile: Profile) -> (subject: String, body: String) {
        let subject = "Fwd: \(parsed.subject.isEmpty ? "(no subject)" : parsed.subject)"
        var body = """
        Reporting suspected phishing received at \(userIdentifier(profile)). Headers and message text below — please do not auto-reply to the sender.

        """

        if parsed.hadFullHeaders {
            body += "---------- Message headers ----------\n"
            body += parsed.headerLines.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
            body += "\n\n"
        } else {
            body += "---------- Message ----------\n"
            body += "From: \(senderLine(parsed))\n\n"
        }
        let text = parsed.textBody.trimmingCharacters(in: .whitespacesAndNewlines)
        body += text.isEmpty ? "(no text content)" : text
        if let html = parsed.htmlBody, !html.isEmpty {
            // Lure URLs usually live only in the HTML source — include it for analysts.
            body += "\n\n---------- HTML body ----------\n"
            body += html
        }
        // Keep the report within process-environment limits for the Mail bridge.
        let cap = 64_000
        if body.utf8.count > cap {
            body = String(decoding: body.utf8.prefix(cap), as: UTF8.self)
            body += "\n\n[Truncated by SpamReply for safe handling]"
        }
        return (subject, body)
    }

    // MARK: - Helpers

    static func greeting(_ parsed: ParsedEmail) -> String {
        let name = parsed.fromName?.trimmingCharacters(in: .whitespaces) ?? ""
        if !name.isEmpty { return "To \(name)" }
        return "To the sender of this message"
    }

    static func senderLine(_ parsed: ParsedEmail) -> String {
        if let addr = parsed.fromAddress {
            let name = parsed.fromName?.trimmingCharacters(in: .whitespaces) ?? ""
            return name.isEmpty ? "<\(addr)>" : "\(name) <\(addr)>"
        }
        return "your sending address"
    }

    static func receivedClause(_ parsed: ParsedEmail) -> String {
        guard let date = parsed.date else { return "" }
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        return " (received \(df.string(from: date)))"
    }

    static func userIdentifier(_ profile: Profile) -> String {
        let email = profile.email.trimmingCharacters(in: .whitespacesAndNewlines)
        return email.isEmpty ? "[my email address]" : "<\(email)>"
    }

    static func signatureBlock(_ profile: Profile) -> String {
        let name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = profile.email.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = []
        if !name.isEmpty { lines.append(name) }
        if !email.isEmpty { lines.append(email) }
        if lines.isEmpty { lines.append("[your name]"); lines.append("[your email address]") }
        return lines.joined(separator: "\n")
    }
}
