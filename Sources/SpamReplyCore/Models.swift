import Foundation

// MARK: - Parsed email

public enum EmailCategory: String, Codable, Sendable {
    case legitimateMarketer
    case coldSpam
    case suspectedPhishing
    case insufficient

    public var displayName: String {
        switch self {
        case .legitimateMarketer: return "Legitimate marketer (list-managed)"
        case .coldSpam: return "Cold spam (no list headers)"
        case .suspectedPhishing: return "Suspected phishing — do not reply"
        case .insufficient: return "Not enough structure to analyze"
        }
    }
}

public struct HeaderLine: Sendable, Equatable {
    public let name: String   // lowercased
    public let value: String

    public init(name: String, value: String) {
        self.name = name.lowercased()
        self.value = value
    }
}

public struct ExtractedLink: Sendable, Hashable {
    public enum Source: String, Sendable {
        case htmlAnchor
        case plainText
    }

    public let url: URL
    public let text: String
    public let source: Source

    public init(url: URL, text: String, source: Source) {
        self.url = url
        self.text = text
        self.source = source
    }
}

public struct UnsubscribeInfo: Sendable {
    public let httpURLs: [URL]
    public let mailtoAddresses: [String]
    /// RFC 8058 one-click endpoint (only present when `List-Unsubscribe-Post: List-Unsubscribe=One-Click` exists).
    public let oneClickURL: URL?
    /// True when the List-Unsubscribe *header* was present (strongest signal of a list-managed, CAN-SPAM-compliant sender).
    public let fromHeader: Bool

    public init(httpURLs: [URL], mailtoAddresses: [String], oneClickURL: URL?, fromHeader: Bool) {
        self.httpURLs = httpURLs
        self.mailtoAddresses = mailtoAddresses
        self.oneClickURL = oneClickURL
        self.fromHeader = fromHeader
    }

    public var hasAny: Bool {
        !httpURLs.isEmpty || !mailtoAddresses.isEmpty || oneClickURL != nil
    }
}

public struct ParsedEmail: Sendable {
    public let headerLines: [HeaderLine]
    public let fromName: String?
    public let fromAddress: String?
    public let replyTo: String?
    public let returnPath: String?
    public let subject: String
    public let date: Date?
    public let textBody: String
    public let htmlBody: String?
    public let links: [ExtractedLink]
    public let unsubscribe: UnsubscribeInfo?
    /// True when real RFC 5322 headers were found (vs. a loose, rendered-text-only paste).
    public let hadFullHeaders: Bool
    public let messageID: String?
    /// Best-first guesses at the recipient's own address (the consumer
    /// identifier for CCPA letters), after sender/role filtering.
    public let recipientCandidates: [String]

    public init(
        headerLines: [HeaderLine],
        fromName: String?,
        fromAddress: String?,
        replyTo: String?,
        returnPath: String?,
        subject: String,
        date: Date?,
        textBody: String,
        htmlBody: String?,
        links: [ExtractedLink],
        unsubscribe: UnsubscribeInfo?,
        hadFullHeaders: Bool,
        messageID: String?,
        recipientCandidates: [String] = []
    ) {
        self.headerLines = headerLines
        self.fromName = fromName
        self.fromAddress = fromAddress
        self.replyTo = replyTo
        self.returnPath = returnPath
        self.subject = subject
        self.date = date
        self.textBody = textBody
        self.htmlBody = htmlBody
        self.links = links
        self.unsubscribe = unsubscribe
        self.hadFullHeaders = hadFullHeaders
        self.messageID = messageID
        self.recipientCandidates = recipientCandidates
    }

    public func header(_ name: String) -> String? {
        let key = name.lowercased()
        return headerLines.first { $0.name == key }?.value
    }
}

// MARK: - Assessment

public struct Assessment: Sendable {
    public let category: EmailCategory
    /// 0–100, higher = more signs the sender identity is faked.
    public let spoofScore: Int
    /// 0–100, higher = more signs of credential-harvesting intent.
    public let phishingScore: Int
    /// Human-readable explanations for every signal that fired.
    public let reasons: [String]

    public init(category: EmailCategory, spoofScore: Int, phishingScore: Int, reasons: [String]) {
        self.category = category
        self.spoofScore = spoofScore
        self.phishingScore = phishingScore
        self.reasons = reasons
    }

    public var displayName: String {
        switch category {
        case .legitimateMarketer: return "Legitimate marketer (list-managed)"
        case .coldSpam: return "Cold spam (no list headers)"
        case .suspectedPhishing: return "Suspected phishing — do not reply"
        case .insufficient: return "Not enough structure to analyze"
        }
    }
}

// MARK: - Planned action

public enum ActionKind: String, Codable, Sendable {
    case oneClickUnsubscribe
    case emailReply
    case phishingReport
    case manualOnly
}

public struct PlannedAction: Sendable {
    public let kind: ActionKind
    public let to: String
    public let subject: String
    public let body: String
    public let oneClickURL: URL?
    /// 0 or 1 alternative actions (array boxes the recursion), e.g. the formal
    /// CCPA letter offered alongside a one-click unsubscribe.
    public let secondary: [PlannedAction]
    public let rationale: String

    public init(
        kind: ActionKind,
        to: String,
        subject: String,
        body: String,
        oneClickURL: URL?,
        secondary: [PlannedAction],
        rationale: String
    ) {
        self.kind = kind
        self.to = to
        self.subject = subject
        self.body = body
        self.oneClickURL = oneClickURL
        self.secondary = secondary
        self.rationale = rationale
    }
}

// MARK: - Persistence models

public struct Profile: Codable, Sendable, Equatable {
    public var email: String
    public var name: String

    public init(email: String = "", name: String = "") {
        self.email = email
        self.name = name
    }
}

public struct QueueItem: Codable, Sendable, Identifiable, Equatable {
    public enum Status: String, Codable, Sendable {
        case pending
        case sent
        case failed
        case cancelled
    }

    public enum Kind: String, Codable, Sendable {
        case oneClickUnsubscribe
        case emailReply
        case phishingReport
    }

    public let id: UUID
    public let createdAt: Date
    /// When this item becomes eligible to send (undo window expiry).
    public var sendAt: Date
    public let kind: Kind
    public let to: String
    public let subject: String
    public let body: String
    public let oneClickURL: URL?
    public let senderAddress: String
    public let originalSubject: String
    public var status: Status
    public var lastError: String?
    /// Evidence tie-back: the original spam's Message-ID and date.
    public let spamMessageID: String?
    public let spamDate: Date?

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, sendAt, kind, to, subject, body, oneClickURL
        case senderAddress, originalSubject, status, lastError
        case spamMessageID, spamDate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        sendAt = try c.decode(Date.self, forKey: .sendAt)
        kind = try c.decode(Kind.self, forKey: .kind)
        to = try c.decode(String.self, forKey: .to)
        subject = try c.decode(String.self, forKey: .subject)
        body = try c.decode(String.self, forKey: .body)
        oneClickURL = try c.decodeIfPresent(URL.self, forKey: .oneClickURL)
        senderAddress = try c.decode(String.self, forKey: .senderAddress)
        originalSubject = try c.decode(String.self, forKey: .originalSubject)
        status = try c.decode(Status.self, forKey: .status)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        spamMessageID = try c.decodeIfPresent(String.self, forKey: .spamMessageID)
        spamDate = try c.decodeIfPresent(Date.self, forKey: .spamDate)
    }

    public init(
        id: UUID,
        createdAt: Date,
        sendAt: Date,
        kind: Kind,
        to: String,
        subject: String,
        body: String,
        oneClickURL: URL?,
        senderAddress: String,
        originalSubject: String,
        status: Status,
        lastError: String? = nil,
        spamMessageID: String? = nil,
        spamDate: Date? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.sendAt = sendAt
        self.kind = kind
        self.to = to
        self.subject = subject
        self.body = body
        self.oneClickURL = oneClickURL
        self.senderAddress = senderAddress
        self.originalSubject = originalSubject
        self.status = status
        self.lastError = lastError
        self.spamMessageID = spamMessageID
        self.spamDate = spamDate
    }
}

public struct HistoryEntry: Codable, Sendable, Identifiable {
    public let id: UUID
    public let date: Date
    public let kind: QueueItem.Kind
    public let senderAddress: String
    public let originalSubject: String
    /// "sent", "unsubscribed", "failed", "cancelled"
    public let outcome: String
    public let detail: String?

    public init(
        id: UUID = UUID(),
        date: Date,
        kind: QueueItem.Kind,
        senderAddress: String,
        originalSubject: String,
        outcome: String,
        detail: String? = nil
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.senderAddress = senderAddress
        self.originalSubject = originalSubject
        self.outcome = outcome
        self.detail = detail
    }
}

// MARK: - Case files (evidence ledger for escalation)

/// One immutable archived letter exactly as it was sent.
public struct LetterRecord: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let sentAt: Date
    public let kind: QueueItem.Kind
    public let to: String
    public let subject: String
    public let body: String
    public let originalSubject: String
    /// Message-ID of the spam that triggered this letter (evidence tie-back).
    public let spamMessageID: String?

    public init(
        id: UUID = UUID(),
        sentAt: Date,
        kind: QueueItem.Kind,
        to: String,
        subject: String,
        body: String,
        originalSubject: String,
        spamMessageID: String? = nil
    ) {
        self.id = id
        self.sentAt = sentAt
        self.kind = kind
        self.to = to
        self.subject = subject
        self.body = body
        self.originalSubject = originalSubject
        self.spamMessageID = spamMessageID
    }
}

/// Per-sender-domain evidence file: every letter sent, plus counts of spam
/// seen since opt-out. Powers escalation letters and regulator complaints.
public struct CaseFile: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public var senderDomain: String
    public var senderAddress: String
    public var createdAt: Date
    public var letters: [LetterRecord]
    public var spamSeenCount: Int
    public var lastSpamSeenAt: Date?
    public var notes: String

    public init(
        id: UUID = UUID(),
        senderDomain: String,
        senderAddress: String,
        createdAt: Date,
        letters: [LetterRecord] = [],
        spamSeenCount: Int = 0,
        lastSpamSeenAt: Date? = nil,
        notes: String = ""
    ) {
        self.id = id
        self.senderDomain = senderDomain
        self.senderAddress = senderAddress
        self.createdAt = createdAt
        self.letters = letters
        self.spamSeenCount = spamSeenCount
        self.lastSpamSeenAt = lastSpamSeenAt
        self.notes = notes
    }
}
