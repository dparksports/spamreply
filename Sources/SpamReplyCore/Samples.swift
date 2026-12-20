import Foundation

/// Demo samples so the app is usable the second it launches.
public enum Samples {

    public static let newsletter = """
    Return-Path: <bounce-771234@em912.mailchimp.net>
    Delivered-To: jamie@example.com
    From: "Acme Outdoor Co." <news@acmeoutdoor.com>
    Reply-To: news@acmeoutdoor.com
    To: Jamie Example <jamie@example.com>
    Subject: =?UTF-8?Q?Your_weekend_deals_are_here_=F0=9F=8F=95=EF=B8=8F?=
    Date: Thu, 18 Dec 2025 09:12:00 -0800
    Message-ID: <CAM.20251218.0912.b7@acmeoutdoor.com>
    MIME-Version: 1.0
    Content-Type: multipart/alternative; boundary="ALT-BND-991"
    List-Unsubscribe: <https://acmeoutdoor.com/u/abc123>, <mailto:unsub@em912.mailchimp.net>
    List-Unsubscribe-Post: List-Unsubscribe=One-Click

    --ALT-BND-991
    Content-Type: text/plain; charset=UTF-8
    Content-Transfer-Encoding: quoted-printable

    Weekend deals are here=21 Save 30% site-wide and free shipping on
    orders over =2475.

    Unsubscribe: https://acmeoutdoor.com/u/abc123

    --ALT-BND-991
    Content-Type: text/html; charset=UTF-8
    Content-Transfer-Encoding: 8bit

    <html><body><p>Weekend deals are here! Save 30% site-wide.</p>
    <p><a href="https://acmeoutdoor.com/deals">Shop the sale</a> or
    <a href="https://acmeoutdoor.com/u/abc123">unsubscribe</a> anytime.</p></body></html>

    --ALT-BND-991--
    """

    public static let phishing = """
    From: "PayPal Service" <service@paypa1-secure-login.ru>
    Reply-To: support@randommail.tk
    Return-Path: <bounce@mailer-xyz.top>
    To: jamie@example.com
    Subject: Urgent: Your account has been suspended - verify now
    Date: Fri, 19 Dec 2025 07:41:12 +0000
    Message-ID: <report.20251219@mailer-xyz.top>
    Content-Type: text/html; charset=utf-8

    <html><body>
    <p>Dear customer,</p>
    <p>Your account will be <b>permanently suspended</b> within 24 hours unless you
    confirm your identity immediately.</p>
    <p><a href="https://bit.ly/ppxverify">Click here to Verify Identity Now</a></p>
    <p>PayPal Security Team</p>
    </body></html>
    """

    public static let coldSpam = """
    From: "Growth Hacker Mike" <mike.growthhacks@gmail.com>
    Reply-To: mike.growthhacks@gmail.com
    To: jamie@example.com
    Subject: Quick one about example.com
    Date: Thu, 18 Dec 2025 14:02:11 -0500
    Message-ID: <1789231.mail.gmail.com>

    Hi,

    I run a small fund buying niche websites. Would you consider selling
    example.com? Reasonable offers, fast close.

    Reply YES and I will send a number today. If this is not relevant,
    reply STOP and I will never email again.

    Mike
    """
}
