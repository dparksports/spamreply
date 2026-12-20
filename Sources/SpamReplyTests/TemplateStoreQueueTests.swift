import Foundation
import SpamReplyCore

// MARK: - Mocks

actor MockMailer: MailSending {
    let fail: Bool
    private(set) var sent: [String] = []
    init(fail: Bool = false) { self.fail = fail }

    func send(to: String, subject: String, body: String) async throws {
        if fail { throw MailBridgeError.osascriptFailed("no active account") }
        sent.append("\(to)|\(subject)")
    }

    func sentCount() -> Int { sent.count }
}

actor MockPoster: OneClickPosting {
    let fail: Bool
    private(set) var posted: [URL] = []
    init(fail: Bool = false) { self.fail = fail }

    func post(oneClick url: URL, recipient: String?) async throws -> Int {
        if fail { throw OneClickError.badStatus(500) }
        posted.append(url)
        return 200
    }

    func postedCount() -> Int { posted.count }
}

func makeStore() -> Store {
    Store(directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("SRTests-\(UUID().uuidString)"))
}

func replyAction() -> PlannedAction {
    PlannedAction(
        kind: .emailReply, to: "promo@shop.com", subject: "Opt out", body: "Please stop.",
        oneClickURL: nil, secondary: [], rationale: "test"
    )
}

func runTemplateStoreQueueTests() async {
    await runTemplateTests()
    await runStoreTests()
    do {
        try await runQueueTests()
        try await runCaseFileTests()
    } catch {
        failureList.append("[Queue processor] harness error: \(error)")
    }
}

// MARK: - Templates

@MainActor
func runTemplateTests() {
    suite("Templates")
    let profile = Profile(email: "jamie@example.com", name: "Jamie Example")

    let newsletter = EmailParser.parse(Samples.newsletter)!
    let optOut = TemplateEngine.ccpaOptOut(parsed: newsletter, profile: profile)
    check(optOut.subject.contains("Do Not Sell or Share"), "opt-out subject")
    check(optOut.body.contains("1798.120"), "opt-out cites 1798.120")
    check(optOut.body.contains("1798.135"), "opt-out cites 1798.135")
    check(optOut.body.contains("1798.105"), "opt-out cites 1798.105")
    check(optOut.body.contains("fifteen (15) business days"), "opt-out cites 15 business days")
    check(optOut.body.contains("<jamie@example.com>"), "opt-out includes user email")
    check(optOut.body.contains("Jamie Example"), "opt-out includes user name")
    check(optOut.body.contains("news@acmeoutdoor.com"), "opt-out includes sender")

    let deletion = TemplateEngine.ccpaDeletion(parsed: newsletter, profile: profile)
    check(deletion.body.contains("1798.105"), "deletion cites 1798.105")
    check(deletion.body.contains("forty-five (45) days"), "deletion cites 45 days")
    check(deletion.body.contains("1798.130(a)(2)"), "deletion cites response window")

    let cold = EmailParser.parse(Samples.coldSpam)!
    let canSpam = TemplateEngine.canSpamDemand(parsed: cold, profile: profile)
    check(canSpam.body.contains("16 C.F.R. § 316.4"), "CAN-SPAM citation")
    check(canSpam.body.contains("1798.120"), "CAN-SPAM letter carries CCPA opt-out")

    let phish = EmailParser.parse(Samples.phishing)!
    let report = TemplateEngine.phishingReport(parsed: phish, profile: profile)
    check(report.body.contains("paypa1-secure-login.ru"), "report includes headers")
    check(report.body.contains("bit.ly"), "report includes lure link")
    check(report.subject.hasPrefix("Fwd:"), "report subject")

    let anonymous = TemplateEngine.ccpaOptOut(parsed: newsletter, profile: Profile())
    check(anonymous.body.contains("[my email address]"), "placeholder email")
    check(anonymous.body.contains("[your name]"), "placeholder name")
}

// MARK: - Store & rate limits

@MainActor
func runStoreTests() async {
    suite("Store & rate limits")
    let profile = Profile(email: "jamie@example.com", name: "Jamie Example")

    // Profile round trip
    let store = makeStore()
    await store.setProfile(profile)
    let loaded = await store.profile()
    checkEqual(loaded, profile, "profile round trip")

    // Queue round trip & cancel
    let item = QueueItem(
        id: UUID(), createdAt: Date(), sendAt: Date().addingTimeInterval(600),
        kind: .emailReply, to: "a@b.c", subject: "S", body: "B",
        oneClickURL: nil, senderAddress: "spam@x.y", originalSubject: "orig", status: .pending
    )
    await store.enqueue(item)
    let queue = await store.queue()
    checkEqual(queue.count, 1, "queue count")
    let dueBefore = await store.dueItems(now: Date())
    check(dueBefore.isEmpty, "undo window not expired")
    await store.cancel(id: item.id)
    let cancelled = await store.queue()
    checkEqual(cancelled[0].status, QueueItem.Status.cancelled, "cancel status")

    // Sent counts only include successful outcomes
    let now = Date()
    let limits = RateLimits()
    for _ in 0..<limits.emailsPerDay {
        await store.appendHistory(HistoryEntry(
            date: now, kind: .emailReply, senderAddress: "s@x.y",
            originalSubject: "o", outcome: "sent", detail: nil
        ))
    }
    await store.appendHistory(HistoryEntry(
        date: now, kind: .emailReply, senderAddress: "s@x.y",
        originalSubject: "o", outcome: "failed", detail: nil
    ))
    let counts = await store.sentCountsToday(now: now)
    checkEqual(counts.email, limits.emailsPerDay, "counts exclude failures")
    checkEqual(counts.oneClick, 0, "one-click count")

    // lastSentTo lookup
    let last = await store.lastSentTo(sender: "s@x.y")
    check(last != nil, "lastSentTo found")
    let none = await store.lastSentTo(sender: "other@x.y")
    check(none == nil, "lastSentTo miss")
}

// MARK: - Queue processor

func runQueueTests() async throws {
    suite("Queue processor")

    // Sends a due email reply
    do {
        let store = await makeStore()
        let mailer = MockMailer()
        let processor = await MainActor.run { QueueProcessor(store: store, mailer: mailer, poster: MockPoster()) }
        let item = try await processor.enqueue(
            action: replyAction(),
            senderAddress: "promo@shop.com",
            originalSubject: "Deals",
            sendAt: Date().addingTimeInterval(-10)
        )
        let processed = await processor.processDue()
        checkEqual(processed.count, 1, "one item processed")
        checkEqual(processed[0].id, item.id, "processed item id")
        checkEqual(processed[0].status, QueueItem.Status.sent, "reply sent status")
        checkEqual(await mailer.sentCount(), 1, "mailer called once")
        let history = await store.history()
        checkEqual(history.first?.outcome ?? "", "sent", "history outcome sent")
    }

    // One-click posts instead of emailing
    do {
        let store = await makeStore()
        let poster = MockPoster()
        let processor = await MainActor.run { QueueProcessor(store: store, mailer: MockMailer(), poster: poster) }
        let action = PlannedAction(
            kind: .oneClickUnsubscribe, to: "news@shop.com", subject: "s", body: "b",
            oneClickURL: URL(string: "https://shop.com/u/1")!, secondary: [], rationale: ""
        )
        _ = try await processor.enqueue(
            action: action, senderAddress: "news@shop.com",
            originalSubject: "s", sendAt: Date().addingTimeInterval(-10)
        )
        let processed = await processor.processDue()
        checkEqual(processed[0].status, QueueItem.Status.sent, "one-click sent status")
        checkEqual(await poster.postedCount(), 1, "poster called once")
        let history = await store.history()
        checkEqual(history.first?.outcome ?? "", "unsubscribed", "history outcome unsubscribed")
    }

    // Failed sends are recorded, not silently dropped
    do {
        let store = await makeStore()
        let processor = await MainActor.run { QueueProcessor(store: store, mailer: MockMailer(fail: true), poster: MockPoster()) }
        _ = try await processor.enqueue(
            action: replyAction(), senderAddress: "promo@shop.com",
            originalSubject: "Deals", sendAt: Date().addingTimeInterval(-10)
        )
        let processed = await processor.processDue()
        checkEqual(processed[0].status, QueueItem.Status.failed, "failed status")
        check(processed[0].lastError != nil, "error captured")
        let history = await store.history()
        checkEqual(history.first?.outcome ?? "", "failed", "history outcome failed")
    }

    // Default enqueue respects the undo window
    do {
        let store = await makeStore()
        let processor = await MainActor.run { QueueProcessor(store: store, mailer: MockMailer(), poster: MockPoster()) }
        let item = try await processor.enqueue(
            action: replyAction(), senderAddress: "promo@shop.com", originalSubject: "Deals"
        )
        check(item.sendAt > Date().addingTimeInterval(300), "undo window default > 5 min")
        let due = await store.dueItems(now: Date())
        check(due.isEmpty, "nothing due during undo window")
    }

    // Rate limiter decisions
    do {
        let limits = RateLimits()
        let now = Date()
        let blocked = RateLimiter.evaluate(
            kind: .emailReply,
            countsToday: (email: limits.emailsPerDay, oneClick: 0),
            lastSent: nil, limits: limits, now: now
        )
        if case .limitReached = blocked { passedCount += 1 } else { failureList.append("[Queue processor] expected limitReached") }

        let cooled = RateLimiter.evaluate(
            kind: .emailReply,
            countsToday: (email: 0, oneClick: 0),
            lastSent: now.addingTimeInterval(-86_400),
            limits: limits, now: now
        )
        if case .cooldown = cooled { passedCount += 1 } else { failureList.append("[Queue processor] expected cooldown for recent sender") }

        let allowed = RateLimiter.evaluate(
            kind: .emailReply,
            countsToday: (email: 0, oneClick: 0),
            lastSent: now.addingTimeInterval(-86_400 * 8),
            limits: limits, now: now
        )
        checkEqual(allowed, RateDecision.allowed, "old sender allowed")
    }

    // Cooldown blocks repeat replies to the same sender
    do {
        let store = await makeStore()
        await store.appendHistory(HistoryEntry(
            date: Date().addingTimeInterval(-3600), kind: .emailReply,
            senderAddress: "promo@shop.com", originalSubject: "s", outcome: "sent"
        ))
        let processor = await MainActor.run { QueueProcessor(store: store, mailer: MockMailer(), poster: MockPoster()) }
        do {
            _ = try await processor.enqueue(
                action: replyAction(), senderAddress: "promo@shop.com", originalSubject: "Deals"
            )
            failureList.append("[Queue processor] expected rateLimited throw")
        } catch let error as QueueError {
            if case .rateLimited(.cooldown) = error {
                passedCount += 1
            } else {
                failureList.append("[Queue processor] expected cooldown error, got \(error)")
            }
        } catch {
            failureList.append("[Queue processor] unexpected error type: \(error)")
        }
    }

    // One-click is not affected by the email cooldown
    do {
        let store = await makeStore()
        await store.appendHistory(HistoryEntry(
            date: Date().addingTimeInterval(-3600), kind: .emailReply,
            senderAddress: "news@shop.com", originalSubject: "s", outcome: "sent"
        ))
        let processor = await MainActor.run { QueueProcessor(store: store, mailer: MockMailer(), poster: MockPoster()) }
        let action = PlannedAction(
            kind: .oneClickUnsubscribe, to: "news@shop.com", subject: "s", body: "b",
            oneClickURL: URL(string: "https://shop.com/u/1")!, secondary: [], rationale: ""
        )
        let item = try await processor.enqueue(
            action: action, senderAddress: "news@shop.com", originalSubject: "s"
        )
        checkEqual(item.status, QueueItem.Status.pending, "one-click unaffected by email cooldown")
    }
}

// MARK: - Case files & escalation

func makeCaseStore() -> CaseStore {
    CaseStore(directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("SRCases-\(UUID().uuidString)"))
}

func runCaseFileTests() async throws {
    suite("Case files & escalation")
    let profile = Profile(email: "jamie@example.com", name: "Jamie Example")

    // Store: letters archived, matched at domain level
    let caseStore = makeCaseStore()
    let first = LetterRecord(
        sentAt: Date(timeIntervalSinceNow: -86_400 * 3),
        kind: .emailReply,
        to: "promo@shop.com",
        subject: "Do Not Sell or Share — Opt-Out Request (CCPA)",
        body: "FIRST LETTER BODY",
        originalSubject: "Deals",
        spamMessageID: "<spam-1@shop.com>"
    )
    _ = await caseStore.recordLetter(first, senderAddress: "promo@shop.com")
    await caseStore.recordSpamSighting(senderAddress: "news@shop.com", now: Date(timeIntervalSinceNow: -3600))

    let file = await caseStore.caseFor(senderAddress: "other@shop.com")
    check(file != nil, "case matched across addresses by domain")
    checkEqual(file?.letters.count ?? 0, 1, "one letter on file")
    checkEqual(file?.spamSeenCount ?? 0, 1, "spam sighting counted")
    checkEqual(file?.letters.first?.spamMessageID ?? "", "<spam-1@shop.com>", "evidence tie-back stored")

    // Sightings never create cases out of thin air
    await caseStore.recordSpamSighting(senderAddress: "brand-new@nowhere.io")
    let nowhere = await caseStore.caseFor(senderAddress: "brand-new@nowhere.io")
    check(nowhere == nil, "sightings don't create cases")

    // Follow-up template: SECOND NOTICE with citations + prior letters
    let followUp = TemplateEngine.followUpNotice(caseFile: file!, latestSpam: nil, profile: profile)
    check(followUp.subject.hasPrefix("SECOND NOTICE"), "second notice ordinal")
    check(followUp.body.contains("FIRST LETTER BODY"), "prior correspondence verbatim")
    check(followUp.body.contains("16 C.F.R. § 316.4"), "CAN-SPAM citation")
    check(followUp.body.contains("7026"), "15-business-day citation")
    check(followUp.body.contains("1798.135"), "CCPA citation")
    check(followUp.body.contains("1 further email"), "sighting count cited")

    // Second letter on file → THIRD NOTICE
    _ = await caseStore.recordLetter(
        LetterRecord(sentAt: Date(), kind: .emailReply, to: "promo@shop.com", subject: "Second notice", body: "SECOND LETTER", originalSubject: "Deals"),
        senderAddress: "promo@shop.com"
    )
    let updated = await caseStore.caseFor(senderAddress: "x@shop.com")
    checkEqual(updated?.letters.count ?? 0, 2, "two letters on file")
    let third = TemplateEngine.followUpNotice(caseFile: updated!, latestSpam: nil, profile: profile)
    check(third.subject.hasPrefix("THIRD NOTICE"), "third notice ordinal")

    // Planner escalation: repeat offender → follow-up primary, one-click demoted
    let marketer = EmailParser.parse(Samples.newsletter)!
    let assessment = Classifier.assess(marketer)
    let escalated = ActionPlanner.plan(parsed: marketer, assessment: assessment, profile: profile, caseFile: updated)
    checkEqual(escalated.kind, ActionKind.emailReply, "escalation replaces one-click primary")
    check(escalated.subject.hasPrefix("THIRD NOTICE"), "escalated subject")
    check(escalated.secondary.contains { $0.kind == .oneClickUnsubscribe }, "one-click kept as alternative")
    check(escalated.rationale.contains("prior notice"), "escalation rationale")
    check(escalated.body.contains("SECOND LETTER"), "escalation cites latest letter")

    // No case file → original plan untouched
    let plain = ActionPlanner.plan(parsed: marketer, assessment: assessment, profile: profile)
    checkEqual(plain.kind, ActionKind.oneClickUnsubscribe, "no case → original primary kept")
    check(!plain.subject.hasPrefix("THIRD"), "no escalation without case")

    // Regulator complaint pack
    let complaint = TemplateEngine.regulatorComplaint(caseFile: updated!, profile: profile, regulator: "California Attorney General")
    check(complaint.body.contains("shop.com"), "complaint names the domain")
    check(complaint.body.contains("California Attorney General"), "regulator named")
    check(complaint.body.contains("2 opt-out notices"), "chronology letter count")
    check(complaint.body.contains("1798.135"), "CCPA statute cited")
    check(complaint.body.contains("1 further marketing email"), "post-notice violations counted")

    // Queue processor archives successful sends into the case store
    let store = makeStore()
    let archivingStore = makeCaseStore()
    let processor = QueueProcessor(store: store, mailer: MockMailer(), poster: MockPoster(), caseStore: archivingStore)
    _ = try await processor.enqueue(
        action: replyAction(), senderAddress: "fresh@vendor.io",
        originalSubject: "s", sendAt: Date().addingTimeInterval(-10),
        spamMessageID: "<orig@vendor.io>"
    )
    _ = await processor.processDue()
    let archived = await caseStoreQuiet(archivingStore, sender: "fresh@vendor.io")
    checkEqual(archived?.letters.count ?? 0, 1, "sent letter archived automatically")
    checkEqual(archived?.letters.first?.body ?? "", "Please stop.", "archived body matches sent letter")
    checkEqual(archived?.letters.first?.spamMessageID ?? "", "<orig@vendor.io>", "archived evidence tie-back")

    // Markdown export
    let md = TemplateEngine.caseMarkdown(caseFile: updated!, profile: profile)
    check(md.contains("# SpamReply case file — shop.com"), "markdown header")
    check(md.contains("SECOND LETTER"), "verbatim letters exported")
    check(md.contains("Spam seen since first notice: 1"), "sighting count in export")
}

/// CaseStore is an actor — small await wrapper for the assertions above.
func caseStoreQuiet(_ store: CaseStore, sender: String) async -> CaseFile? {
    await store.caseFor(senderAddress: sender)
}
