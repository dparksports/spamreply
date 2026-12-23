import Foundation
import SpamReplyCore

func runParserTests() async {
    suite("Parser")

    // MARK: Newsletter sample end-to-end

    let parsed = EmailParser.parse(Samples.newsletter)
    check(parsed != nil, "newsletter parses")
    checkEqual(parsed?.fromName ?? "", "Acme Outdoor Co.", "newsletter fromName")
    checkEqual(parsed?.fromAddress ?? "", "news@acmeoutdoor.com", "newsletter fromAddress")
    checkEqual(parsed?.replyTo ?? "", "news@acmeoutdoor.com", "newsletter replyTo")
    check(parsed!.subject.contains("weekend deals"), "newsletter subject decoded")
    check(parsed!.hadFullHeaders, "newsletter had headers")
    check(parsed!.date != nil, "newsletter date parsed")
    check(parsed!.textBody.contains("Weekend deals are here!"), "QP text decoded (=21 → !)")
    check(parsed!.textBody.contains("$75"), "QP text decoded (=24 → $)")
    checkEqual(parsed?.unsubscribe?.oneClickURL?.absoluteString ?? "", "https://acmeoutdoor.com/u/abc123", "one-click URL found")
    checkEqual(parsed?.unsubscribe?.mailtoAddresses ?? [], ["unsub@em912.mailchimp.net"], "mailto unsub found")
    check(parsed!.unsubscribe?.fromHeader == true, "unsub from header")
    check(parsed!.links.contains { $0.text.contains("Shop the sale") }, "html anchors extracted")

    // MARK: RFC 2047

    let decoded = HeaderParser.decodeEncodedWords("=?UTF-8?Q?Your_weekend_deals_are_here_=F0=9F=8F=95=EF=B8=8F?=")
    checkEqual(decoded, "Your weekend deals are here 🏕️", "RFC2047 Q decodes with emoji")

    // MARK: Folded headers

    let folded = EmailParser.parse("""
    From: news@acmeoutdoor.com
    Subject: This subject is quite long and therefore
     wrapped across two physical lines
    List-Unsubscribe: <https://a.example.com/one>,
     <mailto:two@example.com>

    body here
    """)
    checkEqual(folded?.subject ?? "", "This subject is quite long and therefore wrapped across two physical lines", "folded subject unfolds")
    checkEqual(folded?.unsubscribe?.httpURLs.map(\.absoluteString) ?? [], ["https://a.example.com/one"], "folded unsub http")
    checkEqual(folded?.unsubscribe?.mailtoAddresses ?? [], ["two@example.com"], "folded unsub mailto")

    // MARK: Transfer encodings

    let qp = HeaderParser.decodeQuotedPrintable(Data("A=2EB=3D1\nC=\nD".utf8))
    checkEqual(String(decoding: qp, as: UTF8.self), "A.B=1\nCD", "quoted-printable decode")
    checkEqual(String(decoding: HeaderParser.base64Decode("SGVsbG8=") ?? Data(), as: UTF8.self), "Hello", "base64 padded")
    checkEqual(String(decoding: HeaderParser.base64Decode("SGVsbG8") ?? Data(), as: UTF8.self), "Hello", "base64 unpadded")
    check(HeaderParser.base64Decode("!!!") == nil, "base64 rejects garbage")

    // MARK: Address parsing

    let quoted = HeaderParser.parseAddress(#""PayPal, Inc." <bill@paypal.com>"#)
    checkEqual(quoted.name ?? "", "PayPal, Inc.", "quoted display name")
    checkEqual(quoted.address ?? "", "bill@paypal.com", "angle address")

    let plain = HeaderParser.parseAddress("News Team <news@acme.com>")
    checkEqual(plain.name ?? "", "News Team", "plain display name")
    checkEqual(plain.address ?? "", "news@acme.com", "plain address")

    let bare = HeaderParser.parseAddress("some message from news@acme.com today")
    checkEqual(bare.address ?? "", "news@acme.com", "bare address found")

    let encodedName = HeaderParser.parseAddress("=?UTF-8?Q?Kundenservice?= <help@shop.de>")
    checkEqual(encodedName.name ?? "", "Kundenservice", "encoded display name")
    checkEqual(encodedName.address ?? "", "help@shop.de", "encoded name address")

    // MARK: Dates

    let date = HeaderParser.parseDate("Thu, 18 Dec 2025 09:12:00 -0800")
    check(date != nil, "date parses")
    if let date {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        df.timeZone = TimeZone(secondsFromGMT: 0)
        checkEqual(df.string(from: date), "2025-12-18 17:12", "date normalizes to UTC")
    }

    // MARK: Loose mode

    let loose = EmailParser.parse("""
    Big sale today from sales@cheapstuff.biz
    Go to http://cheapstuff.biz/deal
    Unsubscribe: http://cheapstuff.biz/unsub
    """)
    checkEqual(loose?.fromAddress ?? "", "sales@cheapstuff.biz", "loose from found")
    check(loose?.hadFullHeaders == false, "loose has no headers")
    check(loose?.unsubscribe != nil, "loose unsub from body")
    checkEqual(loose?.unsubscribe?.httpURLs.map(\.absoluteString) ?? [], ["http://cheapstuff.biz/unsub"], "loose unsub URL")

    // MARK: Forwarded message/rfc822

    let inner = EmailParser.parse("""
    From: Jamie Example <jamie@example.com>
    Subject: Fwd: check this out
    MIME-Version: 1.0
    Content-Type: multipart/mixed; boundary="OUTER-BND"

    --OUTER-BND
    Content-Type: message/rfc822

    From: "Big Retail" <promo@bigretail.com>
    Reply-To: promo@bigretail.com
    Subject: =?UTF-8?Q?Mega_Sale_ends_soon?=
    To: jamie@example.com
    Message-ID: <inner-1@bigretail.com>
    Content-Type: text/plain; charset=utf-8
    List-Unsubscribe: <https://bigretail.com/u/x9>
    List-Unsubscribe-Post: List-Unsubscribe=One-Click

    Shop now, save big. Unsubscribe any time.

    --OUTER-BND--
    """)
    checkEqual(inner?.fromAddress ?? "", "promo@bigretail.com", "inner identity preferred (from)")
    checkEqual(inner?.fromName ?? "", "Big Retail", "inner identity preferred (name)")
    checkEqual(inner?.subject ?? "", "Mega Sale ends soon", "inner subject preferred")
    checkEqual(inner?.unsubscribe?.oneClickURL?.absoluteString ?? "", "https://bigretail.com/u/x9", "inner one-click found")
    check(inner!.textBody.contains("Shop now"), "inner body extracted")

    // MARK: Empty input

    check(EmailParser.parse("   \n  ") == nil, "empty input returns nil")
}

func runRecipientExtractionTests() async {
    suite("Recipient auto-extract")

    // Newsletter: Delivered-To outranks To: and the body unsubscribe link.
    let newsletter = EmailParser.parse(Samples.newsletter)!
    checkEqual(newsletter.recipientCandidates.first ?? "", "jamie@example.com", "newsletter recipient from Delivered-To")

    // Phishing: from the To: header, never the spammer's addresses.
    let phish = EmailParser.parse(Samples.phishing)!
    checkEqual(phish.recipientCandidates.first ?? "", "jamie@example.com", "phishing recipient from To header")
    check(!phish.recipientCandidates.contains { $0.contains("paypa1") || $0.contains("randommail") || $0.contains("mailer-xyz") },
          "spammer addresses excluded from recipients")

    // Received: … for <addr> delivery hop, with no To: header present.
    let receivedFor = EmailParser.parse("""
    Received: from mail.spamco.net (mail.spamco.net [203.0.113.9])
     by mx1.example.com with ESMTPS id a1b2c3
     for <inbox@example.com>;
    Thu, 18 Dec 2025 09:12:05 -0800 (PST)
    From: "Deals" <deals@spamco.net>
    Reply-To: deals@spamco.net
    Subject: Weekend offer
    Message-ID: <w1@spamco.net>
    Content-Type: text/plain; charset=utf-8

    Big sale today.
    """)!
    checkEqual(receivedFor.recipientCandidates.first ?? "", "inbox@example.com", "Received-for recipient")

    // Role mailboxes (abuse@) never become the consumer identifier.
    let roleMail = EmailParser.parse("""
    From: X <promo@shop.io>
    To: abuse@shop.io
    Subject: hi
    Message-ID: <r@shop.io>
    Content-Type: text/plain; charset=utf-8

    text
    """)!
    check(roleMail.recipientCandidates.isEmpty, "role mailbox filtered out")

    // Percent-encoded recipient inside a tracked unsubscribe link.
    let encoded = EmailParser.parse("""
    From: blast@shop.io
    Subject: Offer
    Message-ID: <x@shop.io>
    Content-Type: text/plain; charset=utf-8

    Buy now! Unsubscribe: https://go.esp.net/u?e=user%40me.net&c=1
    """)!
    check(encoded.recipientCandidates.contains("user@me.net"), "encoded unsub recipient extracted")

    // Loose mode: explicit "sent to … by …" phrasing.
    let loose = EmailParser.parse("""
    Hello, this email was sent to me@you.com by promo@spam.com. Reply STOP to opt out.
    """)!
    checkEqual(loose.fromAddress ?? "", "promo@spam.com", "loose sender via 'by'")
    checkEqual(loose.recipientCandidates.first ?? "", "me@you.com", "loose recipient via 'sent to'")

    // Normalization: Gmail dots, plus-tags, case.
    checkEqual(HeaderParser.normalize("U.sEr+news@Gmail.com"), HeaderParser.normalize("user@gmail.com"), "gmail normalize")
    checkEqual(HeaderParser.normalize("Me+Tag@Example.COM"), "me@example.com", "+tag normalize")

    // ProfileAutoFill: no-op when it's already the same mailbox, suggest when different.
    check(ProfileAutoFill.suggestedRecipient(parsed: phish, current: "Jamie+news@Example.com") == nil,
          "no suggestion when normalized mailboxes match")
    checkEqual(ProfileAutoFill.suggestedRecipient(parsed: phish, current: "someone@else.org") ?? "",
               "jamie@example.com", "suggests recipient when different")
    checkEqual(ProfileAutoFill.suggestedRecipient(parsed: phish, current: "") ?? "",
               "jamie@example.com", "suggests recipient when profile empty")
}

func runUserReportedSpamTests() async {
    suite("User-reported spam")

    // Gmail-to-gmail personal outreach spam (reported 2026-12-22): freemail
    // sender, no List-Unsubscribe, quoted reply below a QP body. Must parse,
    // classify as cold spam, draft the removal demand to the sender, and
    // detect the recipient from Received-for + To:.
    let raw = """
    Delivered-To: dpark1@gmail.com
    Received: by 2002:a05:6674:1381 with SMTP id qw1csp660216pxc; Tue, 22 Dec 2026 08:13:24 -0800 (PST)
    Return-Path: <bohdanasofiayasnawij@gmail.com>
    Received: from mail-sor-f65.google.com (mail-sor-f65.google.com. [209.85.220.65]) by mx.google.com with SMTPS id 5614622812f47 for <dpark1@gmail.com> (Google Transport Security); Tue, 22 Dec 2026 08:13:23 -0800 (PST)
    MIME-Version: 1.0
    From: Bohdana Sofia Yasna <bohdanasofiayasnawij@gmail.com>
    Date: Tue, 22 Dec 2026 10:13:11 -0600
    Message-ID: <CAN7NS_5y3u9rwyYCO3Zjr-gVLXKW_V3nOfb+aKYCiggXB7CWDQ@mail.gmail.com>
    Subject: Re: A Question About Neighborhood Associations in Melbourne
    To: dpark1@gmail.com
    Content-Type: multipart/alternative; boundary="BND-1"

    --BND-1
    Content-Type: text/plain; charset="UTF-8"
    Content-Transfer-Encoding: quoted-printable

    Hi, I just wanted to follow up on one of my previous text messages, in
    case it got buried in your inbox. Have a great day! =F0=9F=98=8A

    --BND-1--
    """
    let parsed = EmailParser.parse(raw)
    check(parsed != nil, "user spam parses")
    checkEqual(parsed?.fromAddress ?? "", "bohdanasofiayasnawij@gmail.com", "sender extracted")
    checkEqual(parsed?.recipientCandidates.first ?? "", "dpark1@gmail.com", "recipient extracted (Received-for + To)")
    check(parsed!.textBody.contains("follow up on one of my previous text messages"), "QP body decoded")
    check(parsed!.textBody.contains("😊"), "QP emoji decoded")

    let profile = Profile(email: "dpark1@gmail.com", name: "David")
    let assessment = Classifier.assess(parsed!)
    checkEqual(assessment.category, EmailCategory.coldSpam, "freemail outreach → cold spam")
    check(assessment.reasons.contains { $0.contains("free mailbox") }, "freemail signal fired")

    let plan = ActionPlanner.plan(parsed: parsed!, assessment: assessment, profile: profile)
    checkEqual(plan.kind, ActionKind.emailReply, "removal demand drafted")
    checkEqual(plan.to, "bohdanasofiayasnawij@gmail.com", "letter addressed to the sender")
    check(plan.body.contains("CAN-SPAM"), "CAN-SPAM demand present")
    check(plan.body.contains("<dpark1@gmail.com>"), "user identifier in letter")
    check(plan.rationale.contains("Report spam"), "freemail-to-freemail lever surfaced")
}

func runMalwareHardeningTests() async {
    suite("Malware hardening")

    // MARK: One-click endpoint validation (SSRF / redirect guards)

    func issue(_ urlString: String) -> String? {
        NetworkSafety.validate(URL(string: urlString)).map(\.description)
    }
    check(NetworkSafety.validate(URL(string: "https://acmeoutdoor.com/u/1")) == nil, "https public endpoint allowed")
    check(issue("http://acmeoutdoor.com/u/1") != nil, "http rejected")
    check(issue("http://localhost:8080/admin") != nil, "localhost rejected")
    check(issue("http://127.0.0.1/admin") != nil, "IPv4 loopback rejected")
    check(issue("https://192.168.1.4/u") != nil, "RFC1918 192.168 rejected")
    check(issue("https://10.9.8.7/u") != nil, "RFC1918 10.x rejected")
    check(issue("https://172.16.5.5/u") != nil, "RFC1918 172.16 rejected")
    check(issue("https://169.254.1.2/u") != nil, "link-local rejected")
    check(issue("https://8.8.8.8/u") != nil, "public IP literal rejected")
    check(issue("https://[::1]/u") != nil, "IPv6 loopback rejected")
    check(issue("https://user:pass@acme.com/u") != nil, "embedded credentials rejected")
    check(NetworkSafety.validate(nil) != nil, "nil URL rejected")

    // Unsafe one-click endpoints are blocked before any network call.
    let poster = OneClickUnsubscriber()
    do {
        _ = try await poster.post(oneClick: URL(string: "http://localhost:9/u")!, recipient: nil)
        failureList.append("[Malware hardening] unsafe one-click endpoint was not blocked")
    } catch let error as OneClickError {
        if case .unsafeEndpoint = error {
            passedCount += 1
        } else {
            failureList.append("[Malware hardening] wrong one-click error: \(error)")
        }
    } catch {
        failureList.append("[Malware hardening] unexpected one-click error: \(error)")
    }

    // MARK: Attachments are never extracted or opened

    let withAttachment = EmailParser.parse("""
    From: trick@evil.example
    Subject: Invoice
    Message-ID: <a@evil.example>
    MIME-Version: 1.0
    Content-Type: multipart/mixed; boundary="MIX"

    --MIX
    Content-Type: text/html; charset=utf-8

    <p>Please see the attached invoice.</p>

    --MIX
    Content-Type: application/octet-stream; name="invoice.exe"
    Content-Disposition: attachment; filename="invoice.exe"

    X-MALWARE-PAYLOAD-CONTENT

    --MIX--
    """)!
    check(withAttachment.htmlBody?.contains("Please see the attached") == true, "real text part still decoded")
    check(!withAttachment.textBody.contains("X-MALWARE-PAYLOAD"), "attachment payload never surfaces in text")
    check(!(withAttachment.htmlBody ?? "").contains("X-MALWARE-PAYLOAD"), "attachment payload never surfaces in html")
    check(!withAttachment.links.contains { $0.url.absoluteString.contains("X-MALWARE") }, "no links from attachments")

    // MARK: Oversized inputs and reports are capped

    let huge = "From: a@bc.de\nSubject: t\nMessage-ID: <h@bc.de>\n\n" + String(repeating: "x", count: 3_000_000)
    let hugeParsed = EmailParser.parse(huge)
    check(hugeParsed != nil, "oversized input parses via truncation")
    checkEqual(hugeParsed?.fromAddress ?? "", "a@bc.de", "headers still analyzed in oversized input")

    let big = ParsedEmail(
        headerLines: [], fromName: nil, fromAddress: "x@y.z", replyTo: nil, returnPath: nil,
        subject: "s", date: nil, textBody: String(repeating: "A", count: 200_000),
        htmlBody: nil, links: [], unsubscribe: nil, hadFullHeaders: false, messageID: nil
    )
    let report = TemplateEngine.phishingReport(parsed: big, profile: Profile())
    check(report.body.utf8.count <= 64_200, "phishing report capped near 64 KB")
    check(report.body.hasSuffix("[Truncated by SpamReply for safe handling]"), "truncation note present")
}
