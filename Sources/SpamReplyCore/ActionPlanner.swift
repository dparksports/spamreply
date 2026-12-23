import Foundation

/// Decides the pipeline: parse → RFC 8058 POST where available →
/// verified-recipient CCPA reply → phishing report (never reply to phish).
public enum ActionPlanner {

    public static func plan(
        parsed: ParsedEmail,
        assessment: Assessment,
        profile: Profile,
        caseFile: CaseFile? = nil
    ) -> PlannedAction {
        switch assessment.category {
        case .insufficient:
            return PlannedAction(
                kind: .manualOnly,
                to: "",
                subject: "",
                body: "",
                oneClickURL: nil,
                secondary: [],
                rationale: "Not enough structure to act automatically. Paste the full message with headers, or forward as attachment from Apple Mail, then try again. You can still draft a letter manually."
            )

        case .suspectedPhishing:
            let report = TemplateEngine.phishingReport(parsed: parsed, profile: profile)
            return PlannedAction(
                kind: .phishingReport,
                to: "reportphishing@apwg.org, spam@uce.gov",
                subject: report.subject,
                body: report.body,
                oneClickURL: nil,
                secondary: [],
                rationale: "Do not reply to suspected phishing — a reply confirms your address is live. Forward the report instead. You can also file complaints with the FTC (reportfraud.ftc.gov) and the California Attorney General (oag.ca.gov/report)."
            )

        case .legitimateMarketer:
            let letter = TemplateEngine.ccpaOptOut(parsed: parsed, profile: profile)
            let target = replyTarget(parsed)
            if let oneClick = parsed.unsubscribe?.oneClickURL {
                let paperTrail = PlannedAction(
                    kind: .emailReply,
                    to: target,
                    subject: letter.subject,
                    body: letter.body,
                    oneClickURL: nil,
                    secondary: [],
                    rationale: "Optional paper trail: a formal CCPA notice sent to the sender's address."
                )
                let base = PlannedAction(
                    kind: .oneClickUnsubscribe,
                    to: target,
                    subject: letter.subject,
                    body: letter.body,
                    oneClickURL: oneClick,
                    secondary: [paperTrail],
                    rationale: "This mailing advertises RFC 8058 one-click unsubscribe: the machine-readable opt-out bulk senders must honor. POSTing to it is instant, and replying is unnecessary — no address-confirmation risk."
                )
                return escalatedIfNeeded(base, parsed: parsed, profile: profile, caseFile: caseFile)
            }
            let base = PlannedAction(
                kind: .emailReply,
                to: target,
                subject: letter.subject,
                body: letter.body,
                oneClickURL: nil,
                secondary: [PlannedAction(
                    kind: .emailReply,
                    to: target,
                    subject: TemplateEngine.ccpaDeletion(parsed: parsed, profile: profile).subject,
                    body: TemplateEngine.ccpaDeletion(parsed: parsed, profile: profile).body,
                    oneClickURL: nil,
                    secondary: [],
                    rationale: "Stronger variant: a deletion request under § 1798.105 with the 45-day response clock."
                )],
                rationale: "List-managed sender without one-click support. A formal CCPA opt-out notice to the sender's address is the right paper trail."
            )
            return escalatedIfNeeded(base, parsed: parsed, profile: profile, caseFile: caseFile)

        case .coldSpam:
            let letter = TemplateEngine.canSpamDemand(parsed: parsed, profile: profile)
            var rationale = "No list-management headers — likely outside CCPA coverage. A firm removal demand (CAN-SPAM, with CCPA opt-out language as backup) is the honest tool."
            // Freemail→freemail personal outreach: the provider's own spam
            // filter is a co-equal lever, and replying to a personal mailbox
            // carries more confirmation risk than list-managed senders.
            if let fromDomain = Classifier.domain(of: parsed.fromAddress ?? ""),
               Classifier.freemailDomains.contains(fromDomain),
               let recipient = parsed.recipientCandidates.first,
               let recipientDomain = Classifier.domain(of: recipient),
               Classifier.freemailDomains.contains(recipientDomain) {
                rationale += " Freemail-to-freemail outreach like this is also exactly what your provider's “Report spam” button is for — report it there too; it trains the same filter for everyone."
            }
            let base = PlannedAction(
                kind: .emailReply,
                to: replyTarget(parsed),
                subject: letter.subject,
                body: letter.body,
                oneClickURL: nil,
                secondary: [PlannedAction(
                    kind: .emailReply,
                    to: replyTarget(parsed),
                    subject: TemplateEngine.ccpaDeletion(parsed: parsed, profile: profile).subject,
                    body: TemplateEngine.ccpaDeletion(parsed: parsed, profile: profile).body,
                    oneClickURL: nil,
                    secondary: [],
                    rationale: "Escalation: full deletion request under § 1798.105."
                )],
                rationale: rationale
            )
            return escalatedIfNeeded(base, parsed: parsed, profile: profile, caseFile: caseFile)
        }
    }

    /// If this sender already has letters on file, escalate: the follow-up
    /// notice becomes the primary action (prior letter kept as an alternative),
    /// because continued email after notice is exactly the violation pattern.
    static func escalatedIfNeeded(
        _ base: PlannedAction,
        parsed: ParsedEmail,
        profile: Profile,
        caseFile: CaseFile?
    ) -> PlannedAction {
        guard let caseFile, !caseFile.letters.isEmpty else { return base }
        let letter = TemplateEngine.followUpNotice(caseFile: caseFile, latestSpam: parsed, profile: profile)
        let first = caseFile.letters.map(\.sentAt).min() ?? Date()
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        return PlannedAction(
            kind: .emailReply,
            to: replyTarget(parsed),
            subject: letter.subject,
            body: letter.body,
            oneClickURL: nil,
            secondary: [base] + base.secondary,
            rationale: "Escalation: \(caseFile.letters.count) prior notice\(caseFile.letters.count == 1 ? "" : "s") on file for \(caseFile.senderDomain) (first sent \(df.string(from: first))), plus \(caseFile.spamSeenCount) spam sighting\(caseFile.spamSeenCount == 1 ? "" : "s") since. Continued email violates the CAN-SPAM 10-business-day rule and CCPA opt-out deadlines — this draft cites the full log and warns of AG/FTC complaints."
        )
    }

    static func replyTarget(_ parsed: ParsedEmail) -> String {
        let target = parsed.replyTo ?? parsed.fromAddress ?? ""
        return target.trimmingCharacters(in: .whitespaces)
    }
}
