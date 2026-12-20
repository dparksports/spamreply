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
