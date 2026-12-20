import AppKit
import UserNotifications
import SpamReplyCore

/// App state + all actions. Plain observable class driven by AppKit; the UI
/// re-renders via `onChange`.
@MainActor
final class AppState {

    enum Section: String, CaseIterable {
        case draft, outbox, history, about
        var title: String {
            switch self {
            case .draft: return "Draft"
            case .outbox: return "Outbox"
            case .history: return "History"
            case .about: return "About"
            }
        }
    }

    // MARK: - State

    var section: Section = .draft
    var rawInput: String = ""
    var parsed: ParsedEmail?
    var assessment: Assessment?
    var plan: PlannedAction?
    var showingAlternative = false
    var editableTo = ""
    var editableSubject = ""
    var editableBody = ""
    var profile: Profile = Profile()
    var queue: [QueueItem] = []
    var history: [HistoryEntry] = []
    var statusMessage: String?
    var sentToday = (email: 0, oneClick: 0)

    /// Called on the main actor after any state change the UI cares about.
    var onChange: (@MainActor () -> Void)?

    func notify() {
        onChange?()
    }

    // MARK: - Engine

    let store = Store()
    let mailer: MailSending = MailBridge()
    let poster: OneClickPosting = OneClickUnsubscriber()
    private(set) var processor: QueueProcessor!

    init() {
        processor = QueueProcessor(store: store, mailer: mailer, poster: poster)
    }

    private var remindedItemIDs = Set<UUID>()

    func bootstrap() async {
        profile = await store.profile()
        await processDue()
        await refresh()
        notify()
    }

    func refresh() async {
        queue = await store.queue()
        history = await store.history()
        sentToday = await store.sentCountsToday(now: Date())
    }

    func processDue() async {
        let processed = await processor.processDue()
        reportReminders(for: processed)
        await refresh()
        if !processed.isEmpty {
            statusMessage = "Outbox: \(processed.count) item\(processed.count == 1 ? "" : "s") processed."
        }
        notify()
    }

    // MARK: - Draft flow

    func pasteFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            statusMessage = "The clipboard doesn't contain text."
            notify()
            return
        }
        rawInput = text
        parseAndPlan()
    }

    func loadSample(_ sample: String, name: String) {
        rawInput = sample
        parseAndPlan()
        statusMessage = "Loaded \(name) sample."
        notify()
    }

    func setInput(_ text: String) {
        rawInput = text
        parseAndPlan()
    }

    func clearAll() {
        rawInput = ""
        parsed = nil
        assessment = nil
        plan = nil
        showingAlternative = false
        editableTo = ""
        editableSubject = ""
        editableBody = ""
        statusMessage = nil
        notify()
    }

    func parseAndPlan() {
        guard !rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            clearAll()
            return
        }
        guard let p = EmailParser.parse(rawInput) else {
            statusMessage = "Nothing recognizable in the pasted text."
            notify()
            return
        }
        parsed = p
        let a = Classifier.assess(p)
        assessment = a

        // Auto-fill the consumer identifier from this message's recipient.
        var note: String?
        if let suggestion = ProfileAutoFill.suggestedRecipient(parsed: p, current: profile.email) {
            let hadPrevious = !profile.email.trimmingCharacters(in: .whitespaces).isEmpty
            profile.email = suggestion
            note = hadPrevious
                ? "Your address was updated to \(suggestion) — detected as this message's recipient (change any time under Profile…)."
                : "Auto-filled your address from this message: \(suggestion)."
            Task { await store.setProfile(profile) }
        }

        plan = ActionPlanner.plan(parsed: p, assessment: a, profile: profile)
        showingAlternative = false
        if let action = plan {
            apply(action)
        }
        statusMessage = note
        notify()
    }

    /// Increments whenever the plan's letter text is (re)applied, so the UI can
    /// sync fields without clobbering user edits.
    private(set) var applyVersion = 0

    func apply(_ action: PlannedAction) {
        editableTo = action.to
        editableSubject = action.subject
        editableBody = action.body
        applyVersion += 1
    }

    var activeAction: PlannedAction? {
        guard let plan else { return nil }
        if showingAlternative, let alternative = plan.secondary.first {
            return alternative
        }
        return plan
    }

    func setAlternative(_ useAlternative: Bool) {
        showingAlternative = useAlternative
        if let action = activeAction {
            apply(action)
        }
        notify()
    }

    func saveProfile(_ newProfile: Profile) async {
        profile = newProfile
        await store.setProfile(profile)
        if parsed != nil, let a = assessment {
            plan = ActionPlanner.plan(parsed: parsed!, assessment: a, profile: profile)
            if !showingAlternative, let action = plan {
                apply(action)
            }
        }
        statusMessage = "Profile saved."
        notify()
    }

    // MARK: - Copy / open actions

    var copyAllText: String {
        "To: \(editableTo)\nSubject: \(editableSubject)\n\n\(editableBody)"
    }

    func copyAll() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(copyAllText, forType: .string)
        statusMessage = "Copied To/Subject/Body — paste into any mail client."
        notify()
    }

    func copyBodyOnly() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(editableBody, forType: .string)
        statusMessage = "Copied message body."
        notify()
    }

    func copyItem(_ item: QueueItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("To: \(item.to)\nSubject: \(item.subject)\n\n\(item.body)", forType: .string)
        statusMessage = "Copied message — send it manually from your mail client."
        notify()
    }

    func openMailCompose() {
        guard let url = mailtoURL(to: editableTo, subject: editableSubject, body: editableBody) else {
            statusMessage = "Could not build a mailto link."
            notify()
            return
        }
        NSWorkspace.shared.open(url)
        statusMessage = "Opened your default mail app — press Send."
        notify()
    }

    func openGmailCompose() {
        var body = editableBody
        var note = ""
        if body.utf8.count > 1500 {
            body = String(body.prefix(1500))
            note = "\n\n[Body truncated for the web compose window — the full text is on your clipboard.]"
            copyBodyOnly()
        }
        guard var comps = URLComponents(string: "https://mail.google.com/mail/") else { return }
        comps.queryItems = [
            URLQueryItem(name: "view", value: "cm"),
            URLQueryItem(name: "fs", value: "1"),
            URLQueryItem(name: "to", value: editableTo),
            URLQueryItem(name: "su", value: editableSubject + note),
            URLQueryItem(name: "body", value: body),
        ]
        if let url = comps.url {
            NSWorkspace.shared.open(url)
            statusMessage = "Opened Gmail compose — press Send."
        }
        notify()
    }

    func mailtoURL(to: String, subject: String, body: String) -> URL? {
        var comps = URLComponents()
        comps.scheme = "mailto"
        comps.path = to.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ",")
        comps.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body),
        ]
        return comps.url
    }

    // MARK: - Queue actions

    /// The UI calls this after the user edited To/Subject/Body fields, so the
    /// edited text is what gets queued/copied.
    func syncEditedFields(to: String, subject: String, body: String) {
        editableTo = to
        editableSubject = subject
        editableBody = body
    }

    func enqueueCurrent(sendAt: Date? = nil) {
        guard let base = activeAction, base.kind != .manualOnly else {
            statusMessage = "Nothing to queue yet — paste an email first."
            notify()
            return
        }
        let action = PlannedAction(
            kind: base.kind,
            to: editableTo,
            subject: editableSubject,
            body: editableBody,
            oneClickURL: base.oneClickURL,
            secondary: [],
            rationale: base.rationale
        )
        Task {
            do {
                let item = try await processor.enqueue(
                    action: action,
                    senderAddress: parsed?.fromAddress ?? editableTo,
                    originalSubject: parsed?.subject ?? "",
                    sendAt: sendAt
                )
                let minutes = max(0, Int(item.sendAt.timeIntervalSinceNow / 60))
                statusMessage = item.kind == .oneClickUnsubscribe
                    ? "Queued one-click unsubscribe — executes in ~\(minutes) min. Undo from the Outbox."
                    : "Queued — sends in ~\(minutes) min. Undo from the Outbox."
                await refresh()
            } catch {
                statusMessage = "Could not queue: \(error.localizedDescription)"
            }
            notify()
        }
    }

    func runOneClickNow() {
        guard let base = activeAction, let url = base.oneClickURL else { return }
        let action = PlannedAction(
            kind: .oneClickUnsubscribe,
            to: editableTo,
            subject: editableSubject,
            body: editableBody,
            oneClickURL: url,
            secondary: [],
            rationale: ""
        )
        Task {
            do {
                _ = try await processor.enqueue(
                    action: action,
                    senderAddress: parsed?.fromAddress ?? "",
                    originalSubject: parsed?.subject ?? "",
                    sendAt: Date()
                )
                let processed = await processor.processDue()
                reportReminders(for: processed)
                await refresh()
                if let item = processed.first {
                    statusMessage = item.status == .sent
                        ? "Unsubscribed via RFC 8058 one-click ✓"
                        : "One-click failed: \(item.lastError ?? "unknown error")"
                } else {
                    statusMessage = "One-click queued (rate-limited retry in an hour)."
                }
            } catch {
                statusMessage = "Could not run one-click: \(error.localizedDescription)"
            }
            notify()
        }
    }

    func cancel(item: QueueItem) {
        Task {
            await store.cancel(id: item.id)
            await refresh()
            statusMessage = "Cancelled — nothing was sent."
            notify()
        }
    }

    // MARK: - Reminders

    private func reportReminders(for processed: [QueueItem]) {
        for item in processed where item.status == .sent && item.kind == .emailReply && !remindedItemIDs.contains(item.id) {
            remindedItemIDs.insert(item.id)
            ReminderScheduler.scheduleFollowUps(sender: item.senderAddress)
        }
    }
}

// MARK: - 45/90-day follow-up notifications

enum ReminderScheduler {
    static func scheduleFollowUps(sender: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let day: TimeInterval = 86_400

            let fortyFive = UNMutableNotificationContent()
            fortyFive.title = "CCPA 45-day window closing"
            fortyFive.body = "Check whether \(sender) honored your opt-out request. Follow up from SpamReply → History."
            fortyFive.sound = .default
            let trigger45 = UNTimeIntervalNotificationTrigger(timeInterval: 45 * day, repeats: false)
            center.add(UNNotificationRequest(identifier: "followup45-\(sender)", content: fortyFive, trigger: trigger45))

            let ninety = UNMutableNotificationContent()
            ninety.title = "CCPA extended window passed"
            ninety.body = "90 days since your request to \(sender). You can complain to the California AG (oag.ca.gov)."
            ninety.sound = .default
            let trigger90 = UNTimeIntervalNotificationTrigger(timeInterval: 90 * day, repeats: false)
            center.add(UNNotificationRequest(identifier: "followup90-\(sender)", content: ninety, trigger: trigger90))
        }
    }
}
