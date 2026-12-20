import Foundation

/// Append-mostly persistence for case files: one `cases.json` holding every
/// letter ever sent (full text) grouped by sender domain, plus spam-sighting
/// counts that power escalation and regulator complaints.
public actor CaseStore {

    private let file: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL? = nil) {
        let base: URL
        if let directory {
            base = directory
        } else {
            base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SpamReply", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        file = base.appendingPathComponent("cases.json")
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder = e
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        decoder = d
    }

    private func load() -> [CaseFile] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? decoder.decode([CaseFile].self, from: data)) ?? []
    }

    private func save(_ cases: [CaseFile]) {
        if let data = try? encoder.encode(cases) {
            try? data.write(to: file, options: .atomic)
        }
    }

    public func cases() -> [CaseFile] {
        load()
    }

    public func caseFor(senderAddress: String) -> CaseFile? {
        guard let domain = Classifier.domain(of: senderAddress) else { return nil }
        return load().first { $0.senderDomain == domain }
    }

    /// Archives a sent letter, creating the case file on first contact.
    @discardableResult
    public func recordLetter(_ record: LetterRecord, senderAddress: String) async -> CaseFile {
        let domain = Classifier.domain(of: senderAddress) ?? senderAddress.lowercased()
        var all = load()
        if let idx = all.firstIndex(where: { $0.senderDomain == domain }) {
            all[idx].letters.append(record)
        } else {
            all.append(CaseFile(
                senderDomain: domain,
                senderAddress: senderAddress,
                createdAt: record.sentAt,
                letters: [record]
            ))
        }
        save(all)
        return all.first { $0.senderDomain == domain }!
    }

    /// Logs that spam from this sender arrived again (only counts against
    /// existing cases — a case exists only once a letter was actually sent).
    public func recordSpamSighting(senderAddress: String, now: Date = Date()) {
        guard let domain = Classifier.domain(of: senderAddress) else { return }
        var all = load()
        guard let idx = all.firstIndex(where: { $0.senderDomain == domain }) else { return }
        all[idx].spamSeenCount += 1
        all[idx].lastSpamSeenAt = now
        save(all)
    }

    public func update(_ caseFile: CaseFile) {
        var all = load()
        if let idx = all.firstIndex(where: { $0.id == caseFile.id }) {
            all[idx] = caseFile
        }
        save(all)
    }
}
