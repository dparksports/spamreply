import AppKit
import SpamReplyCore

// MARK: - Small UI helpers

@MainActor
protocol RefreshablePane: NSViewController {
    func refresh()
}

@MainActor
func makeLabel(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    return label
}

@MainActor
final class ClosureButton: NSButton {
    private let handler: () -> Void

    init(title: String, small: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .rounded
        controlSize = small ? .small : .regular
        target = self
        action = #selector(clicked)
    }

    @objc private func clicked() { handler() }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor
final class PillView: NSStackView {
    init(text: String, color: NSColor) {
        super.init(frame: .zero)
        orientation = .horizontal
        spacing = 0
        edgeInsets = NSEdgeInsets(top: 3, left: 10, bottom: 3, right: 10)
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = color
        addArrangedSubview(label)
        wantsLayer = true
        layer?.backgroundColor = color.withAlphaComponent(0.18).cgColor
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor
func makeTextView(font: NSFont, height: CGFloat) -> (DropScrollView, NSTextView) {
    let textView = NSTextView()
    textView.font = font
    textView.isRichText = false
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.textContainer?.widthTracksTextView = true
    textView.autoresizingMask = [.width]
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isContinuousSpellCheckingEnabled = false

    let scroll = DropScrollView()
    scroll.documentView = textView
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
    return (scroll, textView)
}

/// Scroll view that accepts dropped .eml files (or text).
@MainActor
final class DropScrollView: NSScrollView {
    var onDropText: ((String) -> Void)?

    init() {
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL, .string])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first,
           let text = try? String(contentsOf: url, encoding: .utf8) {
            onDropText?(text)
            return true
        }
        if let text = pb.string(forType: .string) {
            onDropText?(text)
            return true
        }
        return false
    }
}

/// Vertical scrolling pane helper: a pinned-width stack inside a scroll view.
@MainActor
class StackPane: NSViewController {
    let stack: NSStackView
    let paneScrollView: NSScrollView

    init(topSpacing: CGFloat = 20) {
        stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: topSpacing, left: 24, bottom: 24, right: 24)
        stack.detachesHiddenViews = true

        paneScrollView = NSScrollView()
        paneScrollView.documentView = stack
        paneScrollView.hasVerticalScroller = true
        paneScrollView.drawsBackground = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        paneScrollView.translatesAutoresizingMaskIntoConstraints = false

        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let container = NSView()
        container.addSubview(paneScrollView)
        NSLayoutConstraint.activate([
            paneScrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            paneScrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            paneScrollView.topAnchor.constraint(equalTo: container.topAnchor),
            paneScrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: paneScrollView.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: paneScrollView.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: paneScrollView.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: paneScrollView.contentView.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: paneScrollView.contentView.widthAnchor),
        ])
        view = container
    }

    /// Adds a subview stretched to the stack's content width.
    func addFullWidth(_ v: NSView) {
        stack.addArrangedSubview(v)
        v.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: stack.edgeInsets.left),
            v.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -stack.edgeInsets.right),
        ])
    }

    /// Pins a row to the full width of an inner (horizontal) stack.
    func pinRow(_ row: NSView, inside parent: NSStackView) {
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
        ])
    }

    /// Pins a stack to its NSBox content view edges.
    func pinToBox(_ inner: NSStackView, box: NSBox) {
        inner.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: box.contentView!.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: box.contentView!.trailingAnchor),
            inner.topAnchor.constraint(equalTo: box.contentView!.topAnchor),
            inner.bottomAnchor.constraint(equalTo: box.contentView!.bottomAnchor),
        ])
    }

    func hSpacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }
}

// MARK: - Draft pane

@MainActor
final class DraftPane: StackPane, RefreshablePane, NSTextViewDelegate {
    private let app: AppState
    var onShowProfile: (() -> Void)?

    private var inputScroll: DropScrollView!
    private var inputText: NSTextView!
    private var analyzeButton: NSButton!
    private var clearButton: NSButton!
    private var hintLabel: NSTextField!
    private var assessmentBox: NSBox!
    private var planBox: NSBox!

    private var segment: NSSegmentedControl!
    private var rationaleLabel: NSTextField!
    private var toField: NSTextField!
    private var subjectField: NSTextField!
    private var bodyText: NSTextView!
    private var oneClickButton: NSButton!
    private var outboxButton: NSButton!
    private var statusLabel: NSTextField!

    private var lastApplyVersion = -1

    init(app: AppState) {
        self.app = app
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        super.loadView()
        buildInputCard()
        buildAssessmentCard()
        buildPlanCard()
        buildStatus()
        refresh()
    }

    // MARK: Input card

    private func buildInputCard() {
        let box = NSBox()
        box.boxType = .primary
        box.title = "1 · Paste the spam email"

        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 8
        inner.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 8, right: 8)
        inner.detachesHiddenViews = true

        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 8
        hintLabel = makeLabel("Full headers, an .eml file, or just the rendered text — paste with ⌘V, the button, or drop a file.", size: 12, color: .secondaryLabelColor)
        hintLabel.lineBreakMode = .byWordWrapping
        header.addArrangedSubview(hintLabel)
        header.addArrangedSubview(hSpacer())
        header.addArrangedSubview(ClosureButton(title: "Profile…") { [weak self] in self?.onShowProfile?() })
        inner.addArrangedSubview(header)
        pinRow(header, inside: inner)

        let (scroll, tv) = makeTextView(font: .monospacedSystemFont(ofSize: 12, weight: .regular), height: 150)
        inputScroll = scroll
        inputText = tv
        inputText.delegate = self
        inputScroll.onDropText = { [weak self] text in
            self?.app.setInput(text)
        }
        inner.addArrangedSubview(scroll)
        pinRow(scroll, inside: inner)

        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        row.addArrangedSubview(ClosureButton(title: "Paste from Clipboard") { [weak self] in self?.app.pasteFromClipboard() })
        row.addArrangedSubview(ClosureButton(title: "Sample: Newsletter") { [weak self] in self?.app.loadSample(Samples.newsletter, name: "newsletter") })
        row.addArrangedSubview(ClosureButton(title: "Sample: Phishing") { [weak self] in self?.app.loadSample(Samples.phishing, name: "phishing") })
        row.addArrangedSubview(ClosureButton(title: "Sample: Cold Spam") { [weak self] in self?.app.loadSample(Samples.coldSpam, name: "cold spam") })
        row.addArrangedSubview(hSpacer())
        analyzeButton = ClosureButton(title: "Analyze", small: false) { [weak self] in self?.analyze() }
        clearButton = ClosureButton(title: "Clear") { [weak self] in self?.app.clearAll() }
        row.addArrangedSubview(analyzeButton)
        row.addArrangedSubview(clearButton)
        inner.addArrangedSubview(row)
        pinRow(row, inside: inner)

        box.contentView = inner
        addFullWidth(box)
    }

    /// NSTextViewDelegate: the editor is a live source of truth. A paste-sized
    /// insertion auto-analyzes; small edits just light up the buttons.
    nonisolated func textDidChange(_ notification: Notification) {
        guard let textView = notification.object as? NSTextView else { return }
        Task { @MainActor [weak self] in
            self?.inputTextChanged(to: textView.string)
        }
    }

    private func inputTextChanged(to text: String) {
        let previous = app.rawInput
        app.rawInput = text
        let delta = text.count - previous.count
        let becameEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        analyzeButton.isHidden = becameEmpty
        clearButton.isHidden = becameEmpty
        hintLabel.isHidden = !becameEmpty
        if !becameEmpty && delta >= 20 {
            app.parseAndPlan()
        }
    }

    private func analyze() {
        app.rawInput = inputText.string
        app.parseAndPlan()
    }

    // MARK: Assessment card

    private func buildAssessmentCard() {
        assessmentBox = NSBox()
        assessmentBox.boxType = .primary
        assessmentBox.title = "2 · Assessment"
        assessmentBox.isHidden = true
        addFullWidth(assessmentBox)
    }

    private func rebuildAssessment() {
        guard let a = app.assessment, let p = app.parsed else {
            assessmentBox.isHidden = true
            return
        }
        assessmentBox.isHidden = false

        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 8
        inner.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 8, right: 8)

        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 12
        header.addArrangedSubview(PillView(text: a.category.displayName, color: pillColor(a.category)))
        header.addArrangedSubview(hSpacer())
        header.addArrangedSubview(makeLabel("Spoof", size: 12, color: .secondaryLabelColor))
        header.addArrangedSubview(makeLabel("\(a.spoofScore)", size: 12, weight: .semibold, color: scoreColor(a.spoofScore)))
        header.addArrangedSubview(makeLabel("Phish", size: 12, color: .secondaryLabelColor))
        header.addArrangedSubview(makeLabel("\(a.phishingScore)", size: 12, weight: .semibold, color: scoreColor(a.phishingScore)))
        inner.addArrangedSubview(header)
        pinRow(header, inside: inner)

        var rows: [(String, String)] = []
        if let name = p.fromName, let addr = p.fromAddress {
            rows.append(("From", "\(name) <\(addr)>"))
        } else if let addr = p.fromAddress {
            rows.append(("From", addr))
        }
        if let recipient = p.recipientCandidates.first {
            rows.append(("Sent to", recipient))
        }
        if let reply = p.replyTo { rows.append(("Reply-To", reply)) }
        if let rp = p.returnPath { rows.append(("Return-Path", rp)) }
        if !p.subject.isEmpty { rows.append(("Subject", p.subject)) }
        if let unsub = p.unsubscribe {
            var parts: [String] = []
            if unsub.oneClickURL != nil { parts.append("RFC 8058 one-click ✓") }
            if !unsub.httpURLs.isEmpty { parts.append("\(unsub.httpURLs.count) link\(unsub.httpURLs.count == 1 ? "" : "s")") }
            if !unsub.mailtoAddresses.isEmpty { parts.append("mailto") }
            if unsub.fromHeader { parts.append("from headers") }
            rows.append(("Opt-outs", parts.joined(separator: " · ")))
        }
        if !p.hadFullHeaders {
            rows.append(("Note", "Pasted text had no headers — analysis is best-effort."))
        }
        for (key, value) in rows {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 10
            let keyLabel = makeLabel(key, size: 12, color: .secondaryLabelColor)
            keyLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            let keyWidth = keyLabel.widthAnchor.constraint(equalToConstant: 82)
            let value = makeLabel(value, size: 12)
            value.lineBreakMode = .byWordWrapping
            value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(keyLabel)
            row.addArrangedSubview(value)
            inner.addArrangedSubview(row)
            pinRow(row, inside: inner)
            keyLabel.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([keyWidth])
        }

        if !a.reasons.isEmpty {
            let title = makeLabel("\(a.reasons.count) signal\(a.reasons.count == 1 ? "" : "s")", size: 12, weight: .semibold, color: .secondaryLabelColor)
            inner.addArrangedSubview(title)
            for reason in a.reasons {
                let row = NSStackView()
                row.orientation = .horizontal
                row.spacing = 8
                row.alignment = .firstBaseline
                let dot = makeLabel("•", size: 10, color: .tertiaryLabelColor)
                let text = makeLabel(reason, size: 12, color: .secondaryLabelColor)
                text.lineBreakMode = .byWordWrapping
                text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                row.addArrangedSubview(dot)
                row.addArrangedSubview(text)
                inner.addArrangedSubview(row)
                pinRow(row, inside: inner)
            }
        }

        assessmentBox.contentView = inner
        pinToBox(inner, box: assessmentBox)
    }

    private func pillColor(_ category: EmailCategory) -> NSColor {
        switch category {
        case .legitimateMarketer: return .systemGreen
        case .coldSpam: return .systemOrange
        case .suspectedPhishing: return .systemRed
        case .insufficient: return .systemGray
        }
    }

    private func scoreColor(_ value: Int) -> NSColor {
        if value >= 55 { return .systemRed }
        if value >= 25 { return .systemOrange }
        return .systemGreen
    }

    // MARK: Plan card

    private func buildPlanCard() {
        planBox = NSBox()
        planBox.boxType = .primary
        planBox.title = "3 · Action"
        planBox.isHidden = true

        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 8
        inner.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 8, right: 8)
        inner.detachesHiddenViews = true

        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 10
        segment = NSSegmentedControl(labels: ["Recommended", "Alternative"], trackingMode: .selectOne, target: self, action: #selector(segmentChanged(_:)))
        segment.selectedSegment = 0
        header.addArrangedSubview(segment!)
        header.addArrangedSubview(hSpacer())
        inner.addArrangedSubview(header)
        pinRow(header, inside: inner)

        rationaleLabel = makeLabel("", size: 12, color: .secondaryLabelColor)
        rationaleLabel.lineBreakMode = .byWordWrapping
        inner.addArrangedSubview(rationaleLabel)
        pinRow(rationaleLabel, inside: inner)

        let toRow = NSStackView()
        toRow.orientation = .horizontal
        toRow.spacing = 8
        toRow.addArrangedSubview(widthPinned(makeLabel("To", size: 12, color: .secondaryLabelColor), width: 58, align: .right))
        toField = NSTextField()
        toField.font = .systemFont(ofSize: 13)
        toRow.addArrangedSubview(toField)
        inner.addArrangedSubview(toRow)
        pinRow(toRow, inside: inner)
        toField.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            toField.leadingAnchor.constraint(equalTo: toRow.leadingAnchor, constant: 66),
            toField.trailingAnchor.constraint(equalTo: toRow.trailingAnchor),
        ])

        let subjectRow = NSStackView()
        subjectRow.orientation = .horizontal
        subjectRow.spacing = 8
        subjectRow.addArrangedSubview(widthPinned(makeLabel("Subject", size: 12, color: .secondaryLabelColor), width: 58, align: .right))
        subjectField = NSTextField()
        subjectField.font = .systemFont(ofSize: 13)
        subjectRow.addArrangedSubview(subjectField)
        inner.addArrangedSubview(subjectRow)
        pinRow(subjectRow, inside: inner)
        subjectField.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            subjectField.leadingAnchor.constraint(equalTo: subjectRow.leadingAnchor, constant: 66),
            subjectField.trailingAnchor.constraint(equalTo: subjectRow.trailingAnchor),
        ])

        let bodyRow = NSStackView()
        bodyRow.orientation = .horizontal
        bodyRow.alignment = .top
        bodyRow.spacing = 8
        let bodyLabel = widthPinned(makeLabel("Body", size: 12, color: .secondaryLabelColor), width: 58, align: .left)
        bodyRow.addArrangedSubview(bodyLabel)
        let (bodyScroll, tv) = makeTextView(font: .monospacedSystemFont(ofSize: 12, weight: .regular), height: 250)
        bodyText = tv
        bodyRow.addArrangedSubview(bodyScroll)
        inner.addArrangedSubview(bodyRow)
        pinRow(bodyRow, inside: inner)

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.addArrangedSubview(ClosureButton(title: "Copy All") { [weak self] in self?.pushFields(); self?.app.copyAll() })
        buttons.addArrangedSubview(ClosureButton(title: "Copy Body") { [weak self] in self?.pushFields(); self?.app.copyBodyOnly() })
        buttons.addArrangedSubview(ClosureButton(title: "Open in Mail") { [weak self] in self?.pushFields(); self?.app.openMailCompose() })
        buttons.addArrangedSubview(ClosureButton(title: "Gmail Compose") { [weak self] in self?.pushFields(); self?.app.openGmailCompose() })
        oneClickButton = ClosureButton(title: "Unsubscribe Now (One-Click)") { [weak self] in self?.pushFields(); self?.app.runOneClickNow() }
        buttons.addArrangedSubview(oneClickButton)
        outboxButton = ClosureButton(title: "Add to Outbox") { [weak self] in self?.pushFields(); self?.app.enqueueCurrent() }
        buttons.addArrangedSubview(outboxButton)
        inner.addArrangedSubview(buttons)

        let footer = makeLabel("Outbox sends after a 10-minute undo window, through your Mail.app accounts, with daily rate limits.", size: 11, color: .tertiaryLabelColor)
        footer.lineBreakMode = .byWordWrapping
        inner.addArrangedSubview(footer)
        pinRow(footer, inside: inner)

        planBox.contentView = inner
        pinToBox(inner, box: planBox)
        addFullWidth(planBox)
    }

    private func widthPinned(_ label: NSTextField, width: CGFloat, align: NSTextAlignment) -> NSTextField {
        label.alignment = align
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: width).isActive = true
        return label
    }

    private func buildStatus() {
        statusLabel = makeLabel("", size: 12, color: .secondaryLabelColor)
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.isHidden = true
        addFullWidth(statusLabel)
    }

    @objc private func segmentChanged(_ sender: NSSegmentedControl) {
        app.setAlternative(sender.selectedSegment == 1)
    }

    private func pushFields() {
        app.syncEditedFields(to: toField.stringValue, subject: subjectField.stringValue, body: bodyText.string)
    }

    // MARK: Refresh

    func refresh() {
        if inputText.string != app.rawInput {
            inputText.string = app.rawInput
        }
        let hasInput = !inputText.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        analyzeButton.isHidden = !hasInput
        clearButton.isHidden = !hasInput
        hintLabel.isHidden = hasInput

        rebuildAssessment()
        planBox.isHidden = app.plan == nil

        if let plan = app.plan, !plan.secondary.isEmpty {
            segment.isHidden = false
        } else {
            segment.isHidden = true
        }

        if app.applyVersion != lastApplyVersion {
            lastApplyVersion = app.applyVersion
            toField.stringValue = app.editableTo
            subjectField.stringValue = app.editableSubject
            bodyText.string = app.editableBody
            segment.selectedSegment = app.showingAlternative ? 1 : 0
        }

        let active = app.activeAction
        rationaleLabel.stringValue = active?.rationale ?? ""
        oneClickButton.isHidden = active?.oneClickURL == nil
        outboxButton.isHidden = !(active?.kind == .emailReply || active?.kind == .phishingReport)

        statusLabel.stringValue = app.statusMessage ?? ""
        statusLabel.isHidden = (app.statusMessage?.isEmpty ?? true)
    }
}

// MARK: - Outbox pane

@MainActor
final class OutboxPane: StackPane, RefreshablePane {
    private let app: AppState
    private var rowsBox: NSBox!
    private var rowsStack: NSStackView!
    private var countdowns: [(NSTextField, Date)] = []
    private var ticker: Timer?

    init(app: AppState) {
        self.app = app
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        super.loadView()
        addFullWidth(makeLabel("Pending actions send when the undo window closes. Cancel any time before then.", size: 12, color: .secondaryLabelColor))

        rowsBox = NSBox()
        rowsBox.boxType = .primary
        rowsBox.title = "Queue"
        rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 8
        rowsStack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 10, right: 10)
        rowsBox.contentView = rowsStack
        addFullWidth(rowsBox)

        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tickCountdowns() }
        }
        refresh()
    }

    deinit {
        ticker?.invalidate()
    }

    private func tickCountdowns() {
        for (label, sendAt) in countdowns {
            let seconds = Int(sendAt.timeIntervalSinceNow)
            label.stringValue = seconds > 0
                ? "sends in \(seconds / 60):\(String(format: "%02d", max(0, seconds) % 60))"
                : "sending…"
            label.textColor = seconds > 0 ? .systemOrange : .systemGreen
        }
    }

    func refresh() {
        countdowns.removeAll()
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let pending = app.queue.filter { $0.status == .pending }
        let finished = app.queue.filter { $0.status != .pending }.reversed()

        if pending.isEmpty {
            rowsStack.addArrangedSubview(makeLabel("Nothing pending. Queued actions appear here with a 10-minute undo window.", size: 12, color: .secondaryLabelColor))
        }
        for item in pending {
            rowsStack.addArrangedSubview(row(item, pending: true))
        }
        if !finished.isEmpty {
            let header = makeLabel("Processed / cancelled", size: 12, weight: .semibold, color: .secondaryLabelColor)
            rowsStack.addArrangedSubview(header)
            for item in finished {
                rowsStack.addArrangedSubview(row(item, pending: false))
            }
        }
        pinToBox(rowsStack, box: rowsBox)
    }

    private func row(_ item: QueueItem, pending: Bool) -> NSView {
        let box = NSBox()
        box.boxType = .secondary

        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .top
        row.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)

        let info = NSStackView()
        info.orientation = .vertical
        info.alignment = .leading
        info.spacing = 3
        let title = makeLabel(item.senderAddress.isEmpty ? item.to : item.senderAddress, size: 13, weight: .semibold)
        let kindRow = NSStackView()
        kindRow.orientation = .horizontal
        kindRow.spacing = 8
        kindRow.addArrangedSubview(PillView(text: kindLabel(item.kind), color: .secondaryLabelColor))
        kindRow.addArrangedSubview(makeLabel(item.subject.isEmpty ? "(no subject)" : item.subject, size: 12, color: .secondaryLabelColor))
        info.addArrangedSubview(title)
        info.addArrangedSubview(kindRow)
        if let error = item.lastError, item.status == .failed {
            let err = makeLabel(error, size: 11, color: .systemRed)
            err.lineBreakMode = .byWordWrapping
            info.addArrangedSubview(err)
        }
        row.addArrangedSubview(info)

        let status = makeLabel(statusText(item), size: 12, weight: .medium, color: statusColor(item))
        row.addArrangedSubview(status)
        if item.status == .pending {
            countdowns.append((status, item.sendAt))
        }

        if item.status == .pending {
            row.addArrangedSubview(ClosureButton(title: "Cancel") { [weak self] in self?.app.cancel(item: item) })
        }
        if item.status == .failed {
            row.addArrangedSubview(ClosureButton(title: "Copy & Send Manually") { [weak self] in self?.app.copyItem(item) })
        }

        box.contentView = row
        return box
    }

    private func kindLabel(_ kind: QueueItem.Kind) -> String {
        switch kind {
        case .oneClickUnsubscribe: return "one-click"
        case .emailReply: return "reply"
        case .phishingReport: return "report"
        }
    }

    private func statusText(_ item: QueueItem) -> String {
        switch item.status {
        case .pending:
            let seconds = max(0, Int(item.sendAt.timeIntervalSinceNow))
            return seconds > 0 ? "sends in \(seconds / 60):\(String(format: "%02d", seconds % 60))" : "sending…"
        case .sent: return item.kind == .oneClickUnsubscribe ? "✓ unsubscribed" : "✓ sent"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        }
    }

    private func statusColor(_ item: QueueItem) -> NSColor {
        switch item.status {
        case .pending: return .systemOrange
        case .sent: return .systemGreen
        case .failed: return .systemRed
        case .cancelled: return .secondaryLabelColor
        }
    }
}

// MARK: - History pane

@MainActor
final class HistoryPane: StackPane, RefreshablePane {
    private let app: AppState
    private var rowsBox: NSBox!
    private var rowsStack: NSStackView!

    init(app: AppState) {
        self.app = app
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        super.loadView()
        rowsBox = NSBox()
        rowsBox.boxType = .primary
        rowsBox.title = "Action log"
        rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 10
        rowsStack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 10, right: 10)
        rowsBox.contentView = rowsStack
        addFullWidth(rowsBox)
        refresh()
    }

    func refresh() {
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        if app.history.isEmpty {
            rowsStack.addArrangedSubview(makeLabel("No actions yet. Everything you send or unsubscribe shows up here with the CCPA response clocks.", size: 12, color: .secondaryLabelColor))
        }
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short

        for entry in app.history {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .top

            let info = NSStackView()
            info.orientation = .vertical
            info.alignment = .leading
            info.spacing = 3
            let kindRow = NSStackView()
            kindRow.orientation = .horizontal
            kindRow.spacing = 8
            kindRow.addArrangedSubview(makeLabel(entry.senderAddress.isEmpty ? "—" : entry.senderAddress, size: 13, weight: .semibold))
            kindRow.addArrangedSubview(PillView(text: kindLabel(entry.kind), color: .secondaryLabelColor))
            info.addArrangedSubview(kindRow)
            if !entry.originalSubject.isEmpty {
                info.addArrangedSubview(makeLabel("Re: \(entry.originalSubject)", size: 12, color: .secondaryLabelColor))
            }
            if let detail = entry.detail, !detail.isEmpty {
                info.addArrangedSubview(makeLabel(detail, size: 11, color: .tertiaryLabelColor))
            }
            row.addArrangedSubview(info)

            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(spacer)

            let right = NSStackView()
            right.orientation = .vertical
            right.alignment = .trailing
            right.spacing = 4
            right.addArrangedSubview(makeLabel(df.string(from: entry.date), size: 11, color: .secondaryLabelColor))
            right.addArrangedSubview(followUpBadge(entry))
            row.addArrangedSubview(right)

            let box = NSBox()
            box.boxType = .secondary
            box.contentView = row
            rowsStack.addArrangedSubview(box)
            pinRow(box, inside: rowsStack)
        }
    }

    private func kindLabel(_ kind: QueueItem.Kind) -> String {
        switch kind {
        case .oneClickUnsubscribe: return "one-click"
        case .emailReply: return "CCPA reply"
        case .phishingReport: return "phish report"
        }
    }

    private func followUpBadge(_ entry: HistoryEntry) -> NSView {
        guard entry.outcome == "sent", entry.kind == .emailReply else {
            let color: NSColor = entry.outcome == "failed" ? .systemRed : .secondaryLabelColor
            return PillView(text: entry.outcome, color: color)
        }
        let days = Calendar.current.dateComponents([.day], from: entry.date, to: Date()).day ?? 0
        let label: String
        let color: NSColor
        if days >= 90 {
            label = "90-day extended window passed"
            color = .systemRed
        } else if days >= 45 {
            label = "45-day window passed — follow up"
            color = .systemOrange
        } else {
            label = "45-day window: \(45 - days)d left"
            color = .systemGreen
        }
        let pill = PillView(text: label, color: color)
        pill.toolTip = "Cal. Civ. Code § 1798.130(a)(2): businesses must respond within 45 days, extendable by 45 more."
        return pill
    }
}

// MARK: - Cases pane (evidence ledger & escalation)

@MainActor
final class CasesPane: StackPane, RefreshablePane {
    private let app: AppState
    private var listBox: NSBox!
    private var listStack: NSStackView!
    private var detailBox: NSBox!
    private var detailStack: NSStackView!
    private var selectedCaseID: UUID?
    private var notesEditor: NSTextView?
    private var notesCaseID: UUID?
    private let dateColumn = DateFormatter()

    init(app: AppState) {
        self.app = app
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        super.loadView()
        dateColumn.dateStyle = .medium
        dateColumn.timeStyle = .none

        addFullWidth(makeLabel("Case files archive every letter you've sent, grouped by sender domain. When a spammer keeps emailing, the log powers escalation letters, regulator complaints, and exports.", size: 12, color: .secondaryLabelColor))

        listBox = NSBox()
        listBox.boxType = .primary
        listBox.title = "Case files"
        listStack = NSStackView()
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 8
        listStack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 10, right: 10)
        listBox.contentView = listStack
        addFullWidth(listBox)

        detailBox = NSBox()
        detailBox.boxType = .primary
        detailBox.title = "Case detail"
        detailStack = NSStackView()
        detailStack.orientation = .vertical
        detailStack.alignment = .leading
        detailStack.spacing = 8
        detailStack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 10, right: 10)
        detailBox.contentView = detailStack
        detailBox.isHidden = true
        addFullWidth(detailBox)

        refresh()
    }

    func refresh() {
        rebuildList()
        rebuildDetail()
    }

    // MARK: List

    private func rebuildList() {
        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if app.cases.isEmpty {
            listStack.addArrangedSubview(makeLabel("No cases yet. After your first letter goes out, its sender gets a case file that tracks everything — and future spam from the same domain auto-escalates.", size: 12, color: .secondaryLabelColor))
        }
        for caseFile in app.cases {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 10
            row.addArrangedSubview(makeLabel(caseFile.senderDomain, size: 13, weight: .semibold))
            row.addArrangedSubview(makeLabel("\(caseFile.letters.count) letter\(caseFile.letters.count == 1 ? "" : "s") · \(caseFile.spamSeenCount) spam since", size: 12, color: .secondaryLabelColor))
            row.addArrangedSubview(hSpacer())
            row.addArrangedSubview(ClosureButton(title: "Open") { [weak self] in
                self?.selectedCaseID = caseFile.id
                self?.rebuildDetail()
            })
            let box = NSBox()
            box.boxType = .secondary
            box.contentView = row
            listStack.addArrangedSubview(box)
            pinRow(box, inside: listStack)
        }
        pinToBox(listStack, box: listBox)
    }

    // MARK: Detail

    private func rebuildDetail() {
        detailStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        guard let id = selectedCaseID,
              let caseFile = app.cases.first(where: { $0.id == id }) else {
            detailBox.isHidden = true
            return
        }
        detailBox.isHidden = false

        detailStack.addArrangedSubview(ClosureButton(title: "← All cases") { [weak self] in
            self?.selectedCaseID = nil
            self?.rebuildDetail()
        })

        detailStack.addArrangedSubview(makeLabel(caseFile.senderDomain, size: 16, weight: .semibold))
        detailStack.addArrangedSubview(makeLabel("Contact on file: \(caseFile.senderAddress) · opened \(dateColumn.string(from: caseFile.createdAt))", size: 12, color: .secondaryLabelColor))
        let spamLine = caseFile.spamSeenCount == 0
            ? "No spam logged since your first notice."
            : "\(caseFile.spamSeenCount) spam email\(caseFile.spamSeenCount == 1 ? "" : "s") logged since the first notice\(caseFile.lastSpamSeenAt.map { " — most recently \(dateColumn.string(from: $0))" } ?? "")."
        let spamInfo = makeLabel(spamLine, size: 12, color: caseFile.spamSeenCount > 0 ? .systemOrange : .secondaryLabelColor)
        spamInfo.lineBreakMode = .byWordWrapping
        detailStack.addArrangedSubview(spamInfo)

        let actions = NSStackView()
        actions.orientation = .horizontal
        actions.spacing = 8
        actions.addArrangedSubview(ClosureButton(title: "Draft Follow-up Letter") { [weak self] in self?.app.draftFollowUp(for: caseFile) })
        actions.addArrangedSubview(ClosureButton(title: "Copy CA AG Complaint") { [weak self] in self?.app.copyComplaint(for: caseFile, regulator: "California Attorney General") })
        actions.addArrangedSubview(ClosureButton(title: "Copy FTC Complaint") { [weak self] in self?.app.copyComplaint(for: caseFile, regulator: "Federal Trade Commission") })
        actions.addArrangedSubview(ClosureButton(title: "Export Markdown…") { [weak self] in self?.app.exportCaseMarkdown(caseFile) })
        detailStack.addArrangedSubview(actions)

        let timelineTitle = makeLabel("Timeline", size: 13, weight: .semibold)
        detailStack.addArrangedSubview(timelineTitle)
        let letters = caseFile.letters.sorted { $0.sentAt > $1.sentAt }
        if letters.isEmpty {
            detailStack.addArrangedSubview(makeLabel("(no letters yet)", size: 12, color: .tertiaryLabelColor))
        }
        for letter in letters {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 8
            row.alignment = .firstBaseline
            row.addArrangedSubview(makeLabel(dateColumn.string(from: letter.sentAt), size: 12, color: .secondaryLabelColor))
            row.addArrangedSubview(makeLabel(TemplateEngine.kindLabel(letter.kind), size: 12))
            detailStack.addArrangedSubview(row)
        }

        let notesTitle = makeLabel("Your notes", size: 13, weight: .semibold)
        detailStack.addArrangedSubview(notesTitle)
        if notesEditor == nil || notesCaseID != caseFile.id {
            let (editorScroll, editor) = makeTextView(font: .systemFont(ofSize: 12), height: 70)
            editor.string = caseFile.notes
            notesEditor = editor
            notesCaseID = caseFile.id
            detailStack.addArrangedSubview(editorScroll)
            pinRow(editorScroll, inside: detailStack)
        } else if let editor = notesEditor, let scroll = editor.enclosingScrollView {
            detailStack.addArrangedSubview(scroll)
            pinRow(scroll, inside: detailStack)
        }
        detailStack.addArrangedSubview(ClosureButton(title: "Save Notes") { [weak self] in
            guard let self, let editor = self.notesEditor else { return }
            self.app.saveCaseNotes(caseFile, notes: editor.string)
        })

        pinToBox(detailStack, box: detailBox)
    }

}

// MARK: - About pane

@MainActor
final class AboutPane: NSViewController {
    override func loadView() {
        let textView = NSTextView()
        textView.font = .systemFont(ofSize: 13)
        textView.isEditable = false
        textView.isRichText = false
        textView.isVerticallyResizable = true
        textView.textContainer?.widthTracksTextView = true
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 24, height: 20)
        textView.string = """
        How SpamReply works

        1. Paste any spam email — full headers, an .eml file, or just the rendered text. Nothing ever leaves this Mac; parsing is 100% local.

        2. The classifier scores sender-identity spoofing and phishing lures, then picks the safest effective action:

           • RFC 8058 one-click unsubscribe — for bulk mail that advertises it: instant, no reply, no confirmation risk
           • A statute-cited CCPA notice (Cal. Civ. Code §§ 1798.105 / 1798.120 / 1798.135) sent through your own Mail.app accounts
           • A phishing report to reportphishing@apwg.org — never a reply, because replying confirms your address is live

        3. Everything goes through a supervised Outbox with a 10-minute undo window, daily send limits (default 25) to protect your account from provider throttling, and a 7-day cooldown per sender.

        4. History tracks the CCPA response clocks: businesses must respond within 45 days (Cal. Civ. Code § 1798.130(a)(2)), extendable by 45 more. You get notifications at those marks.

        5. If the sender keeps emailing, Cases has your back: every letter is archived verbatim per sender domain, continued spam is counted, and the app drafts SECOND/THIRD/FINAL notices citing the whole log — plus ready-to-paste CA AG and FTC complaint packs and a Markdown export for records.

        Permissions
        • Sending asks macOS to let this app control Mail (one system prompt).
        • The first queued reply asks for notification permission (45/90-day follow-ups).

        Safety model
        • This app never reads your mailbox: no credentials, compose + send only.
        • Attachments are never extracted or opened; HTML is never rendered.
        • One-click POSTs go only to HTTPS public hosts, cookie-free, validated on every redirect.
        • Spam content is never written to disk.

        Honest limits
        • Plenty of spammers are not “businesses” under the CCPA, and some only honor requests through designated channels — the letters say so and ask for the channel. The one-click path is the legally sanctioned machine opt-out; the letters are the paper trail.
        """

        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        textView.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            textView.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            textView.bottomAnchor.constraint(equalTo: scroll.contentView.bottomAnchor),
            textView.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        view = container
    }
}

// MARK: - Profile sheet

@MainActor
final class ProfilePanel: NSViewController {
    private let app: AppState
    var onClose: (() -> Void)?
    private let emailField = NSTextField()
    private let nameField = NSTextField()

    init(app: AppState) {
        self.app = app
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 470, height: 230))
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            stack.topAnchor.constraint(equalTo: v.topAnchor),
            stack.bottomAnchor.constraint(equalTo: v.bottomAnchor),
        ])

        stack.addArrangedSubview(makeLabel("Your identity in the letters", size: 15, weight: .semibold))

        let intro = makeLabel("CCPA requests identify the consumer by the address the business contacted, so your email address is the key field. Everything stays in ~/Library/Application Support/SpamReply — nothing is sent anywhere except your own letters.", size: 12, color: .secondaryLabelColor)
        intro.lineBreakMode = .byWordWrapping
        stack.addArrangedSubview(intro)
        stack.setCustomSpacing(14, after: intro)

        emailField.placeholderString = "Your email address (required)"
        emailField.font = .systemFont(ofSize: 13)
        nameField.placeholderString = "Your name (optional)"
        nameField.font = .systemFont(ofSize: 13)
        for field in [emailField, nameField] {
            field.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(field)
            field.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        }

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        let cancel = ClosureButton(title: "Cancel") { [weak self] in self?.onClose?() }
        cancel.keyEquivalent = "\u{1b}"
        let save = ClosureButton(title: "Save", small: false) { [weak self] in self?.save() }
        save.keyEquivalent = "\r"
        buttons.addArrangedSubview(cancel)
        buttons.addArrangedSubview(hSpacerIn(buttons))
        buttons.addArrangedSubview(save)
        stack.addArrangedSubview(buttons)
        stack.setCustomSpacing(14, after: nameField)

        emailField.stringValue = app.profile.email
        nameField.stringValue = app.profile.name

        view = v
    }

    private func hSpacerIn(_ stack: NSStackView) -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return v
    }

    private func save() {
        let newProfile = Profile(
            email: emailField.stringValue.trimmingCharacters(in: .whitespaces),
            name: nameField.stringValue.trimmingCharacters(in: .whitespaces)
        )
        Task { @MainActor [app, onClose = self.onClose] in
            await app.saveProfile(newProfile)
            onClose?()
        }
    }
}
