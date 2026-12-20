import Foundation

public enum QueueError: LocalizedError, Sendable {
    case nothingToSend
    case rateLimited(RateDecision)

    public var errorDescription: String? {
        switch self {
        case .nothingToSend:
            return "There is nothing to send for this plan."
        case .rateLimited(.limitReached(let message)), .rateLimited(.cooldown(let message)):
            return message
        case .rateLimited(.allowed):
            return "Not allowed."
        }
    }
}

/// The supervised queue: enqueue (rate-limited, 10-minute undo window) and
/// process due items through the one-click poster or the Mail bridge.
public struct QueueProcessor: Sendable {

    public let store: Store
    public let caseStore: CaseStore?
    public let mailer: MailSending
    public let poster: OneClickPosting
    public var limits: RateLimits
    /// Undo window before queued items actually go out.
    public var undoWindow: TimeInterval

    public init(
        store: Store,
        mailer: MailSending,
        poster: OneClickPosting,
        caseStore: CaseStore? = nil,
        limits: RateLimits = RateLimits(),
        undoWindow: TimeInterval = 600
    ) {
        self.store = store
        self.caseStore = caseStore
        self.mailer = mailer
        self.poster = poster
        self.limits = limits
        self.undoWindow = undoWindow
    }

    // MARK: - Enqueue

    @discardableResult
    public func enqueue(
        action: PlannedAction,
        senderAddress: String,
        originalSubject: String,
        sendAt: Date? = nil,
        spamMessageID: String? = nil,
        spamDate: Date? = nil,
        now: Date = Date()
    ) async throws -> QueueItem {
        let kind: QueueItem.Kind
        switch action.kind {
        case .oneClickUnsubscribe: kind = .oneClickUnsubscribe
        case .emailReply: kind = .emailReply
        case .phishingReport: kind = .phishingReport
        case .manualOnly: throw QueueError.nothingToSend
        }

        let counts = await store.sentCountsToday(now: now)
        let last = await store.lastSentTo(sender: senderAddress)
        let decision = RateLimiter.evaluate(
            kind: kind,
            countsToday: counts,
            lastSent: last,
            limits: limits,
            now: now
        )
        guard case .allowed = decision else {
            throw QueueError.rateLimited(decision)
        }

        let item = QueueItem(
            id: UUID(),
            createdAt: now,
            sendAt: sendAt ?? now.addingTimeInterval(undoWindow),
            kind: kind,
            to: action.to,
            subject: action.subject,
            body: action.body,
            oneClickURL: action.oneClickURL,
            senderAddress: senderAddress,
            originalSubject: originalSubject,
            status: .pending,
            spamMessageID: spamMessageID,
            spamDate: spamDate
        )
        await store.enqueue(item)
        return item
    }

    // MARK: - Processing

    /// Sends every due pending item. Returns the processed items.
    @discardableResult
    public func processDue(now: Date = Date()) async -> [QueueItem] {
        let due = await store.dueItems(now: now)
        var processed: [QueueItem] = []

        for var item in due {
            let counts = await store.sentCountsToday(now: now)
            let last = await store.lastSentTo(sender: item.senderAddress)
            let decision = RateLimiter.evaluate(
                kind: item.kind,
                countsToday: counts,
                lastSent: last,
                limits: limits,
                now: now
            )

            if case .limitReached(let message) = decision {
                item.sendAt = now.addingTimeInterval(3600) // retry in an hour
                await store.update(item)
                continue
            }
            if case .cooldown(let message) = decision {
                item.status = .cancelled
                item.lastError = message
                await store.update(item)
                await store.appendHistory(HistoryEntry(
                    date: now,
                    kind: item.kind,
                    senderAddress: item.senderAddress,
                    originalSubject: item.originalSubject,
                    outcome: "cancelled",
                    detail: message
                ))
                processed.append(item)
                continue
            }

            do {
                switch item.kind {
                case .oneClickUnsubscribe:
                    guard let url = item.oneClickURL else { throw QueueError.nothingToSend }
                    let status = try await poster.post(oneClick: url, recipient: nil)
                    item.status = .sent
                    await store.appendHistory(HistoryEntry(
                        date: now,
                        kind: item.kind,
                        senderAddress: item.senderAddress,
                        originalSubject: item.originalSubject,
                        outcome: "unsubscribed",
                        detail: "RFC 8058 POST → HTTP \(status)"
                    ))
                case .emailReply, .phishingReport:
                    try await mailer.send(to: item.to, subject: item.subject, body: item.body)
                    item.status = .sent
                    await store.appendHistory(HistoryEntry(
                        date: now,
                        kind: item.kind,
                        senderAddress: item.senderAddress,
                        originalSubject: item.originalSubject,
                        outcome: "sent",
                        detail: "To: \(item.to)"
                    ))
                }
            } catch {
                item.status = .failed
                item.lastError = error.localizedDescription
                await store.appendHistory(HistoryEntry(
                    date: now,
                    kind: item.kind,
                    senderAddress: item.senderAddress,
                    originalSubject: item.originalSubject,
                    outcome: "failed",
                    detail: error.localizedDescription
                ))
            }

            // Archive every successful send into the sender's case file.
            if item.status == .sent, let caseStore {
                let record = LetterRecord(
                    sentAt: now,
                    kind: item.kind,
                    to: item.to,
                    subject: item.subject,
                    body: item.body,
                    originalSubject: item.originalSubject,
                    spamMessageID: item.spamMessageID
                )
                _ = await caseStore.recordLetter(record, senderAddress: item.senderAddress)
            }

            await store.update(item)
            processed.append(item)
        }
        return processed
    }
}
