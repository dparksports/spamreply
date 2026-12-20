import Foundation
import SpamReplyCore

func runClassifierTests() async {
    suite("Classifier & Planner")

    let profile = Profile(email: "jamie@example.com", name: "Jamie Example")

    // MARK: Newsletter → legitimate marketer with one-click

    let newsletter = EmailParser.parse(Samples.newsletter)!
    let newsletterAssessment = Classifier.assess(newsletter)
    checkEqual(newsletterAssessment.category, EmailCategory.legitimateMarketer, "newsletter category")
    check(newsletterAssessment.spoofScore < 65, "newsletter spoof low")
    check(newsletterAssessment.phishingScore < 55, "newsletter phish low")

    let newsletterPlan = ActionPlanner.plan(parsed: newsletter, assessment: newsletterAssessment, profile: profile)
    checkEqual(newsletterPlan.kind, ActionKind.oneClickUnsubscribe, "newsletter plan kind")
    check(newsletterPlan.oneClickURL != nil, "newsletter one-click URL set")
    checkEqual(newsletterPlan.secondary.count, 1, "paper trail offered")
    check(newsletterPlan.rationale.contains("one-click"), "newsletter rationale mentions one-click")

    // MARK: Phishing → report, never reply

    let phish = EmailParser.parse(Samples.phishing)!
    let phishAssessment = Classifier.assess(phish)
    checkEqual(phishAssessment.category, EmailCategory.suspectedPhishing, "phishing category")
    check(phishAssessment.reasons.contains { $0.contains("unrelated domain") }, "brand mismatch reason")
    check(phishAssessment.reasons.contains { $0.contains("Reply-To domain") }, "reply-to mismatch reason")
    check(phishAssessment.reasons.contains { $0.contains("URL shortener") }, "shortener reason")

    let phishPlan = ActionPlanner.plan(parsed: phish, assessment: phishAssessment, profile: profile)
    checkEqual(phishPlan.kind, ActionKind.phishingReport, "phishing plan kind")
    check(phishPlan.to.contains("reportphishing@apwg.org"), "report recipient")
    check(phishPlan.subject.hasPrefix("Fwd:"), "report subject prefix")
    check(phishPlan.secondary.isEmpty, "never offer a reply for phishing")
    check(phishPlan.rationale.contains("Do not reply"), "phishing rationale warns")

    // MARK: Cold spam → CAN-SPAM demand

    let cold = EmailParser.parse(Samples.coldSpam)!
    let coldAssessment = Classifier.assess(cold)
    checkEqual(coldAssessment.category, EmailCategory.coldSpam, "cold spam category")

    let coldPlan = ActionPlanner.plan(parsed: cold, assessment: coldAssessment, profile: profile)
    checkEqual(coldPlan.kind, ActionKind.emailReply, "cold spam plan kind")
    checkEqual(coldPlan.to, "mike.growthhacks@gmail.com", "cold spam reply target")
    check(coldPlan.body.contains("CAN-SPAM"), "cold spam cites CAN-SPAM")
    check(coldPlan.body.contains("ten (10) business days"), "cold spam cites 10 business days")
    checkEqual(coldPlan.secondary.count, 1, "deletion escalation offered")
    check(coldPlan.secondary[0].body.contains("1798.105"), "escalation cites deletion statute")

    // MARK: Marketer without one-click → email reply

    let marketerRaw = """
    From: "Some Shop" <deals@someshop.com>
    Reply-To: deals@someshop.com
    Subject: Weekly deals
    Message-ID: <abc@someshop.com>
    Content-Type: text/plain; charset=utf-8
    List-Unsubscribe: <https://someshop.com/unsub>

    Deals inside. https://someshop.com/unsub to stop.
    """
    let marketer = EmailParser.parse(marketerRaw)!
    let marketerAssessment = Classifier.assess(marketer)
    checkEqual(marketerAssessment.category, EmailCategory.legitimateMarketer, "marketer w/o one-click category")
    check(marketer.unsubscribe?.oneClickURL == nil, "no one-click URL")

    let marketerPlan = ActionPlanner.plan(parsed: marketer, assessment: marketerAssessment, profile: profile)
    checkEqual(marketerPlan.kind, ActionKind.emailReply, "marketer plan kind")
    check(marketerPlan.subject.contains("Do Not Sell or Share"), "opt-out subject")
    check(marketerPlan.body.contains("1798.120"), "opt-out cites 1798.120")
    check(marketerPlan.body.contains("1798.135"), "opt-out cites 1798.135")

    // MARK: Brand mismatch + punycode

    let punyRaw = """
    From: "Apple ID" <no-reply@xn--pple-43d.com>
    Subject: Your Apple ID was used to sign in
    Message-ID: <x@xn--pple-43d.com>
    Content-Type: text/plain; charset=utf-8

    Please verify your account details immediately.
    """
    let puny = EmailParser.parse(punyRaw)!
    let punyAssessment = Classifier.assess(puny)
    checkEqual(punyAssessment.category, EmailCategory.suspectedPhishing, "punycode spoof category")
    check(punyAssessment.reasons.contains { $0.contains("punycode") }, "punycode reason")
    check(punyAssessment.reasons.contains { $0.contains("unrelated domain") }, "apple brand mismatch reason")

    // MARK: Insufficient input

    let junk = EmailParser.parse("hello there, just some words")!
    let junkAssessment = Classifier.assess(junk)
    checkEqual(junkAssessment.category, EmailCategory.insufficient, "insufficient category")
    let junkPlan = ActionPlanner.plan(parsed: junk, assessment: junkAssessment, profile: profile)
    checkEqual(junkPlan.kind, ActionKind.manualOnly, "manual only plan")
}
