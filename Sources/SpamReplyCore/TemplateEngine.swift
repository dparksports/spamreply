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

    // MARK: - Escalation (case-file driven)

    /// Escalation letter citing the full prior-correspondence log. The Nth
    /// re-contact drafts a SECOND / THIRD / FINAL notice.
    public static func followUpNotice(
        caseFile: CaseFile,
        latestSpam: ParsedEmail?,
        profile: Profile
    ) -> (subject: String, body: String) {
        let letters = caseFile.letters.sorted { $0.sentAt < $1.sentAt }
        let ordinal: String
        switch letters.count {
        case 1: ordinal = "SECOND NOTICE"
        case 2: ordinal = "THIRD NOTICE"
        default: ordinal = "FINAL NOTICE"
        }

        let subject = "\(ordinal) — Stop Emailing This Address / Opt-Out Violations (CCPA & CAN-SPAM)"
        var body = """
        \(greeting(latestSpam)),

        This is my \(ordinal.lowercased()) regarding the marketing email your organization continues to send to \(userIdentifier(profile)). For the record, my prior notices to you:

        """
        for letter in letters {
            body += "  • \(kindLabel(letter.kind)) sent \(shortDate(letter.sentAt)) to \(letter.to) — subject: \"\(letter.subject)\"\n"
        }
        if caseFile.spamSeenCount > 0 {
            body += "\nMy records show \(caseFile.spamSeenCount) further email\(caseFile.spamSeenCount == 1 ? "" : "s") from this sender logged since the first notice\(caseFile.lastSpamSeenAt.map { ", most recently on \(shortDate($0))" } ?? "").\n"
        } else if let spam = latestSpam, let date = spam.date {
            body += "\nThe most recent marketing email arrived \(shortDate(date)) — after every deadline above.\n"
        }

        body += """

        Honoring an opt-out within ten (10) business days is mandatory under the CAN-SPAM Act, 16 C.F.R. § 316.4. Under the California Consumer Privacy Act, opt-outs must be completed within fifteen (15) business days (11 C.C.R. § 7026), and continued sale or sharing of my personal information after a direct opt-out violates Cal. Civ. Code § 1798.135. Each marketing email sent after those deadlines is a separate violation.

        Cease all email to this address immediately. If the violations continue, I will file complaints with the California Attorney General (oag.ca.gov) and the Federal Trade Commission (reportfraud.ftc.gov), attaching this correspondence log. Copies of my prior notices follow below.

        Regards,
        \(signatureBlock(profile))


        ---------- PRIOR CORRESPONDENCE ----------

        """
        for letter in letters {
            body += "--- \(shortDate(letter.sentAt)) — \(letter.subject) ---\n"
            body += String(letter.body.prefix(8_000))
            body += "\n\n"
        }
        return (subject, body)
    }

    /// Ready-to-paste complaint text for a regulator web form (CA AG / FTC).
    public static func regulatorComplaint(
        caseFile: CaseFile,
        profile: Profile,
        regulator: String
    ) -> (subject: String, body: String) {
        let letters = caseFile.letters.sorted { $0.sentAt < $1.sentAt }
        let subject = "Consumer complaint: \(caseFile.senderDomain) — continued opt-out violations (CCPA / CAN-SPAM)"
        let body = """
        Complaint against: \(caseFile.senderDomain) (contact on file: \(caseFile.senderAddress))
        Submitted to: \(regulator)
        Complainant: \(profile.email.isEmpty ? "[my email address]" : profile.email)\(profile.name.isEmpty ? "" : " (\(profile.name))")

        Summary
        I am a California resident. I sent \(letters.count) opt-out notice\(letters.count == 1 ? "" : "s") to this sender, in writing, citing the applicable statutes. The sender has continued to email me: my log records \(caseFile.spamSeenCount) further message\(caseFile.spamSeenCount == 1 ? "" : "s") after the first notice. Each marketing email after the statutory opt-out deadlines is a separate violation.

        Chronology
        \(chronology(caseFile))

        Statutes implicated
        • CAN-SPAM Act, 16 C.F.R. § 316.4 — opt-out requests must be honored within ten (10) business days.
        • California Consumer Privacy Act, Cal. Civ. Code §§ 1798.120, 1798.135 — opt-out of sale/sharing; process within fifteen (15) business days per 11 C.C.R. § 7026; service-provider notification per § 1798.135(d).
        • Cal. Civ. Code § 1798.130(a)(2) — response deadlines for consumer requests.
        • Continued violations after notice support civil penalties and injunctive relief.

        Requested action
        Investigate this sender's opt-out handling and unsubscribe mechanism, and take enforcement action as appropriate. A full correspondence log (all notices verbatim, with dates) is available and was generated with the accompanying case-file export.

        Respectfully,
        \(signatureBlock(profile))
        """
        return (subject, body)
    }

    /// Full case file as Markdown — timeline plus verbatim letters.
    public static func caseMarkdown(caseFile: CaseFile, profile: Profile) -> String {
        let letters = caseFile.letters.sorted { $0.sentAt < $1.sentAt }
        var md = """
        # SpamReply case file — \(caseFile.senderDomain)

        - Complainant: \(profile.email.isEmpty ? "[my email address]" : profile.email)\(profile.name.isEmpty ? "" : " (\(profile.name))")
        - Sender contact on file: \(caseFile.senderAddress)
        - Case opened: \(shortDate(caseFile.createdAt))
        - Letters sent: \(letters.count)
        - Spam seen since first notice: \(caseFile.spamSeenCount)\(caseFile.lastSpamSeenAt.map { " (last \(shortDate($0)))" } ?? "")
        \(caseFile.notes.isEmpty ? "" : "\n## Notes\n\n\(caseFile.notes)\n")

        ## Chronology

        \(chronology(caseFile))

        ## Letters (verbatim)

        """
        for letter in letters {
            md += "### \(shortDate(letter.sentAt)) — \(kindLabel(letter.kind)) — to: \(letter.to)\n\n"
            md += "**Subject:** \(letter.subject)\n\n"
            if let mid = letter.spamMessageID {
                md += "*Triggered by spam Message-ID: \(mid)*\n\n"
            }
            md += "```\n\(letter.body)\n```\n\n"
        }
        return md
    }

    /// One line per letter, then one line summarizing post-notice spam.
    static func chronology(_ caseFile: CaseFile) -> String {
        let letters = caseFile.letters.sorted { $0.sentAt < $1.sentAt }
        var lines = letters.map {
            "• \(shortDate($0.sentAt)) — \(kindLabel($0.kind)) sent to \($0.to): \"\($0.subject)\""
        }
        if caseFile.spamSeenCount > 0 {
            lines.append("• \(caseFile.spamSeenCount) further marketing email\(caseFile.spamSeenCount == 1 ? "" : "s") received after the first notice\(caseFile.lastSpamSeenAt.map { ", most recently \(shortDate($0))" } ?? "") — each a separate CAN-SPAM/CCPA violation")
        }
        return lines.isEmpty ? "(no correspondence recorded)" : lines.joined(separator: "\n")
    }

    public static func kindLabel(_ kind: QueueItem.Kind) -> String {
        switch kind {
        case .oneClickUnsubscribe: return "RFC 8058 one-click unsubscribe"
        case .emailReply: return "CCPA opt-out letter"
        case .phishingReport: return "phishing report"
        }
    }

    static func shortDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        return df.string(from: date)
    }

    // MARK: - Helpers

    static func greeting(_ parsed: ParsedEmail?) -> String {
        guard let parsed else { return "To the sender of this message" }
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
