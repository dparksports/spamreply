import Foundation

/// Scores sender-identity trust (spoof) and credential-lure intent (phishing),
/// then buckets the message into a category that drives the action plan.
public enum Classifier {

    // Brands heavily abused in phishing.
    static let phishedBrands: Set<String> = [
        "paypal", "apple", "icloud", "amazon", "microsoft", "office365", "netflix",
        "chase", "wells fargo", "wellsfargo", "bank of america", "bankofamerica",
        "citibank", "american express", "amex", "capital one", "capitalone",
        "usps", "ups", "fedex", "dhl", "irs", "dropbox", "google", "gmail",
        "facebook", "instagram", "linkedin", "coinbase", "binance", "steam",
        "walmart", "target", "best buy", "bestbuy", "ebay", "venmo", "zelle",
        "disney", "hulu", "spotify", "adobe", "yahoo", "outlook", "aol", "hsbc",
        "santander", "lloyds", "halifax", "xfinity", "comcast", "verizon", "at&t",
    ]

    static let freemailDomains: Set<String> = [
        "gmail.com", "yahoo.com", "hotmail.com", "outlook.com", "aol.com",
        "icloud.com", "me.com", "mail.com", "proton.me", "protonmail.com",
        "gmx.com", "gmx.net", "yandex.com", "yandex.ru", "mail.ru", "zoho.com",
    ]

    static let shortenerDomains: Set<String> = [
        "bit.ly", "tinyurl.com", "t.co", "goo.gl", "ow.ly", "is.gd", "buff.ly",
        "rebrand.ly", "cutt.ly", "rb.gy", "shorturl.at", "tiny.cc", "bit.do",
        "cutt.li", "s.id", "urlz.fr", "shor.by", "tiny.ie", "snip.ly",
    ]

    /// ESP / shared infrastructure domains — link mismatch here is normal for legit campaigns.
    static let espDomains: Set<String> = [
        "sendgrid.net", "mailchimp.com", "mailchimp.net", "mcsv.net", "mcdlv.net", "list-manage.com",
        "campaign-archive.com", "constantcontact.com", "exacttarget.com",
        "salesforce.com", "sparkpostmail.com", "sparkpost.com", "mailgun.net",
        "mandrillapp.com", "postmarkapp.com", "sendinblue.com", "brevo.com",
        "klaviyo.com", "marketo.com", "hubspot.com", "getresponse.com",
        "aweber.com", "mailerlite.com", "icontact.com", "emarsys.net",
        "act-on.com", "pardot.com", "cmail20.com", "cmail19.com", "acemsv.com",
    ]

    static let lureWords: [String] = [
        "verify", "suspended", "locked", "unusual activity", "action required",
        "urgent", "confirm your identity", "security alert", "account will be",
        "permanently", "within 24 hours", "click here", "final warning",
        "payment failed", "unauthorized", "restore access", "validate your",
    ]

    public static func assess(_ email: ParsedEmail) -> Assessment {
        guard let fromAddress = email.fromAddress?.lowercased(), !fromAddress.isEmpty,
              let fromDomain = domain(of: fromAddress), !fromDomain.isEmpty else {
            return Assessment(
                category: .insufficient,
                spoofScore: 0,
                phishingScore: 0,
                reasons: ["No sender address could be identified. Paste the full headers for a better analysis (Apple Mail: View → Message → All Headers, or Message → Forward as Attachment)."]
            )
        }

        var spoof = 0
        var phish = 0
        var reasons: [String] = []

        // Reply-To vs From mismatch — common in phishing, plausible in campaigns.
        if let replyTo = email.replyTo?.lowercased(),
           let replyDomain = domain(of: replyTo),
           replyDomain != fromDomain {
            spoof += 15
            phish += 15
            reasons.append("Reply-To domain (\(replyDomain)) differs from the From domain (\(fromDomain)).")
        }

        // Return-Path mismatch — weak (legit ESPs bounce on their own domain), so low weight.
        if let returnPath = email.returnPath?.lowercased(),
           let returnDomain = domain(of: returnPath),
           returnDomain != fromDomain,
           !isESPDomain(returnDomain) {
            spoof += 8
            phish += 8
            reasons.append("Return-Path domain (\(returnDomain)) does not match the From domain.")
        }

        // Brand named outside the sender's domain — the classic spoof.
        let displayName = (email.fromName ?? "").lowercased()
        let subjectLower = email.subject.lowercased()
        for brand in phishedBrands where displayName.contains(brand) || subjectLower.contains(brand) {
            if !fromDomain.contains(brand) {
                spoof += 40
                phish += 30
                reasons.append("The message references “\(brand)” but was sent from an unrelated domain (\(fromDomain)).")
                break
            }
        }

        // Punycode / raw-IP sender domains.
        if fromDomain.contains("xn--") {
            spoof += 35
            phish += 20
            reasons.append("Sender domain uses punycode (internationalized characters can imitate familiar domains).")
        }
        if fromDomain.hasPrefix("[") {
            spoof += 30
            reasons.append("From domain is a raw IP address.")
        }
        if freemailDomains.contains(fromDomain) {
            spoof += 10
            reasons.append("Bulk/business mail sent from a free mailbox (\(fromDomain)).")
        }

        // Structural header health.
        if email.hadFullHeaders {
            if email.messageID == nil || email.messageID?.isEmpty == true {
                spoof += 10
                reasons.append("No Message-ID header present.")
            }
        }

        // Link analysis.
        let bodyLower = email.textBody.lowercased()
        var punycodeLink = false
        var shortenerLink: String?
        var foreignLink = false

        for link in email.links {
            guard let host = normalizedHost(link.url) else { continue }
            if host.contains("xn--") { punycodeLink = true }
            if shortenerDomains.contains(host) && shortenerLink == nil { shortenerLink = host }
            if link.url.scheme == "http" || link.url.scheme == "https" {
                let aligned = host == fromDomain || host.hasSuffix("." + fromDomain)
                if !aligned && !isESPDomain(host) { foreignLink = true }
            }
        }
        if punycodeLink {
            phish += 25
            reasons.append("A link points to a punycode domain.")
        }
        if let shortenerLink {
            phish += 20
            reasons.append("A link uses a URL shortener (\(shortenerLink)), hiding its destination.")
        }
        if foreignLink && !email.links.isEmpty {
            phish += 25
            reasons.append("Links point to domains unrelated to the sender.")
        }

        // Lure language in subject or body.
        var lureHits = 0
        for word in lureWords where subjectLower.contains(word) || bodyLower.contains(word) {
            lureHits += 1
        }
        if lureHits > 0 {
            phish += min(lureHits * 10, 30)
            reasons.append("Urgency/credential language typical of phishing (\(lureHits) signal\(lureHits == 1 ? "" : "s")).")
        }

        spoof = min(100, spoof)
        phish = min(100, phish)

        let category: EmailCategory
        if phish >= 55 || spoof >= 65 {
            category = .suspectedPhishing
        } else if email.unsubscribe?.fromHeader == true {
            category = .legitimateMarketer
        } else {
            category = .coldSpam
        }

        return Assessment(category: category, spoofScore: spoof, phishingScore: phish, reasons: reasons)
    }

    // MARK: - Helpers

    public static func domain(of address: String) -> String? {
        guard let at = address.lastIndex(of: "@"), address.index(after: at) < address.endIndex else { return nil }
        return String(address[address.index(after: at)...]).lowercased()
    }

    static func normalizedHost(_ url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { return String(host.dropFirst(4)) }
        return host
    }

    static func isESPDomain(_ host: String) -> Bool {
        espDomains.contains(host) || espDomains.contains { host.hasSuffix("." + $0) }
    }
}
