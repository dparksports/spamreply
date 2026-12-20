import Foundation

// MARK: - Rate limits

public struct RateLimits: Sendable {
    /// Conservative default — consumer Gmail throttles around 500/day and suspends spammy accounts; we stay far below.
    public var emailsPerDay: Int
    public var oneClickPerDay: Int
    /// Don't re-message the same sender within N days.
    public var replyCooldownDays: Int

    public init(emailsPerDay: Int = 25, oneClickPerDay: Int = 100, replyCooldownDays: Int = 7) {
        self.emailsPerDay = emailsPerDay
        self.oneClickPerDay = oneClickPerDay
        self.replyCooldownDays = replyCooldownDays
    }
}

public enum RateDecision: Equatable, Sendable {
    case allowed
    case limitReached(String)
    case cooldown(String)
}

public enum RateLimiter {
    public static func evaluate(
        kind: QueueItem.Kind,
        countsToday: (email: Int, oneClick: Int),
        lastSent: Date?,
        limits: RateLimits,
        now: Date
    ) -> RateDecision {
        switch kind {
        case .oneClickUnsubscribe:
            if countsToday.oneClick >= limits.oneClickPerDay {
                return .limitReached("Daily one-click limit of \(limits.oneClickPerDay) reached. Try again tomorrow.")
            }
        case .emailReply, .phishingReport:
            if countsToday.email >= limits.emailsPerDay {
                return .limitReached("Daily send limit of \(limits.emailsPerDay) reached — this protects your account from provider throttling. Try again tomorrow.")
            }
            if kind == .emailReply, let last = lastSent {
                let days = Calendar.current.dateComponents([.day], from: last, to: now).day ?? 0
                if days < limits.replyCooldownDays {
                    let when = days == 0 ? "today" : "\(days)d ago"
                    return .cooldown("You already messaged this sender \(when). Cooling down for \(limits.replyCooldownDays) days — re-arguing with spammers rarely helps.")
                }
            }
        }
        return .allowed
    }
}

// MARK: - Store

/// JSON-file persistence in Application Support. Every read hits disk, so the
/// queue survives app restarts (pending items send on next launch).
public actor Store {

    private let directory: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let historyLimit = 500

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.directory = base.appendingPathComponent("SpamReply", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = e
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        self.decoder = d
    }

    // MARK: Files

    private func file(_ name: String) -> URL {
        directory.appendingPathComponent(name)
    }

    private func load<T: Decodable>(_ type: T.Type, from name: String, default fallback: T) -> T {
        guard let data = try? Data(contentsOf: file(name)) else { return fallback }
        return (try? decoder.decode(T.self, from: data)) ?? fallback
    }

    private func save<T: Encodable>(_ value: T, to name: String) {
        if let data = try? encoder.encode(value) {
            try? data.write(to: file(name), options: .atomic)
        }
    }

    // MARK: Profile

    public func profile() -> Profile {
        load(Profile.self, from: "profile.json", default: Profile())
    }

    public func setProfile(_ profile: Profile) {
        save(profile, to: "profile.json")
    }

    // MARK: History

    public func history() -> [HistoryEntry] {
        load([HistoryEntry].self, from: "history.json", default: [])
    }

    public func appendHistory(_ entry: HistoryEntry) {
        var entries = history()
        entries.insert(entry, at: 0) // most recent first
        if entries.count > historyLimit {
            entries = Array(entries.prefix(historyLimit))
        }
        save(entries, to: "history.json")
    }

    // MARK: Queue

    public func queue() -> [QueueItem] {
        load([QueueItem].self, from: "queue.json", default: [])
    }

    public func enqueue(_ item: QueueItem) {
        var items = queue()
        items.append(item)
        save(items, to: "queue.json")
    }

    public func update(_ item: QueueItem) {
        var items = queue()
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx] = item
        }
        save(items, to: "queue.json")
    }

    public func cancel(id: UUID) {
        var items = queue()
        if let idx = items.firstIndex(where: { $0.id == id && $0.status == .pending }) {
            items[idx].status = .cancelled
            items[idx].lastError = "Cancelled before the undo window closed."
        }
        save(items, to: "queue.json")
    }

    public func dueItems(now: Date) -> [QueueItem] {
        queue().filter { $0.status == .pending && $0.sendAt <= now }
    }

    // MARK: Rate-limit lookups

    public func sentCountsToday(now: Date) -> (email: Int, oneClick: Int) {
        let startOfDay = Calendar.current.startOfDay(for: now)
        var email = 0
        var oneClick = 0
        for entry in history() where entry.date >= startOfDay {
            let successful = entry.outcome == "sent" || entry.outcome == "unsubscribed"
            guard successful else { continue }
            switch entry.kind {
            case .emailReply, .phishingReport: email += 1
            case .oneClickUnsubscribe: oneClick += 1
            }
        }
        return (email, oneClick)
    }

    public func lastSentTo(sender: String) -> Date? {
        history().first {
            $0.senderAddress.lowercased() == sender.lowercased()
                && ($0.outcome == "sent" || $0.outcome == "unsubscribed")
        }?.date
    }
}
