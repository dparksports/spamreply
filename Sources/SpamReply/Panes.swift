import AppKit
import SpamReplyCore

// MARK: - Layout primitives
//
// Every pane is a scrolling column of cards. Four rules keep text from
// overlapping (each learned from a shipped bug):
//   • the scrolled document is never pinned to the viewport — it takes its
//     height from its content and scrolls
//   • a card is a plain view: self-drawn chrome pinned to it, and a content
//     column constrained by our own rules so the card always hugs its content
//     (NSStackView's edge constraints are only soft, and NSBox pins its own
//     height — neither can be trusted to size the card)
//   • push buttons draw a bezel several points past the rect Auto Layout gives
//     them, so rows give buttons extra room (`buttonSpacing`)
//   • long text either wraps (full-width row) or truncates (inside a
//     horizontal row) — nothing is left to overflow
//
// `SpamReply --layout-test` renders every pane and asserts all of this.

@MainActor
protocol RefreshablePane: NSViewController {
    func refresh()
}

extension NSEdgeInsets {
    static var zero: NSEdgeInsets { NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) }
}

@MainActor
func makeLabel(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    return label
}

/// Multi-line label that wraps to whatever width Auto Layout gives it.
@MainActor
func makeWrappingLabel(_ text: String, size: CGFloat = 12, weight: NSFont.Weight = .regular, color: NSColor = .secondaryLabelColor) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    // Gives up width first, so it wraps instead of pushing neighbours around.
    label.setContentCompressionResistancePriority(.init(249), for: .horizontal)
    label.setContentHuggingPriority(.init(249), for: .horizontal)
    return label
}

/// Single-line label that truncates (…) instead of overflowing its row.
@MainActor
func makeTruncatingLabel(_ text: String, size: CGFloat = 12, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
    let label = makeLabel(text, size: size, weight: weight, color: color)
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.init(249), for: .horizontal)
    label.setContentHuggingPriority(.init(249), for: .horizontal)
    return label
}

@MainActor
func makeColumn(spacing: CGFloat, insets: NSEdgeInsets = .zero) -> NSStackView {
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = spacing
    stack.edgeInsets = insets
    stack.detachesHiddenViews = true
    return stack
}

@MainActor
func makeRow(spacing: CGFloat, insets: NSEdgeInsets = .zero) -> NSStackView {
    let stack = NSStackView()
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = spacing
    stack.edgeInsets = insets
    stack.detachesHiddenViews = true
    return stack
}

/// Flexible filler for horizontal rows; never goes negative.
@MainActor
func hSpacer() -> NSView {
    let view = NSView()
    view.setContentHuggingPriority(.init(1), for: .horizontal)
    view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    view.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
    return view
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

/// A small colored badge. Its label is pinned with required constraints so the
/// pill is always tall enough for its text (an NSStackView with edge insets let
/// the text poke out above and below).
@MainActor
final class PillView: NSView {
    private let color: NSColor

    init(text: String, color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = color
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        color.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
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

/// Card and row chrome: a rounded border, optionally a small title set into
/// the top edge and a subtle fill.
///
/// Drawn by us rather than with NSBox: the stock box pins its own height to a
/// frame-managed content view, which dragged every card down to a fraction of
/// its content (the overlapping-rows bug).
@MainActor
final class CardChromeView: NSView {
    var title = "" { didSet { needsDisplay = true } }
    var fillColor: NSColor = .clear { didSet { needsDisplay = true } }

    static let titleFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
    static let titleInsetX: CGFloat = 10
    /// Gap between the title's bottom edge and where content may start.
    static let titleGap: CGFloat = 8

    override var isOpaque: Bool { false }
    override func isAccessibilityElement() -> Bool { !title.isEmpty }
    override func accessibilityLabel() -> String? { title }

    private var textAttributes: [NSAttributedString.Key: Any] {
        // The text background knocks out the border behind the title.
        [.font: Self.titleFont, .foregroundColor: NSColor.secondaryLabelColor, .backgroundColor: NSColor.windowBackgroundColor]
    }

    /// The title text's rect in our coordinates (it straddles the top border).
    var titleRect: NSRect {
        guard !title.isEmpty else { return .zero }
        let size = (title as NSString).size(withAttributes: textAttributes)
        return NSRect(x: Self.titleInsetX, y: bounds.maxY - size.height / 2, width: size.width, height: size.height)
    }

    /// Distance from the top edge to where content may start.
    static func contentInset(for title: String) -> CGFloat {
        guard !title.isEmpty else { return 0 }
        let height = (title as NSString).size(withAttributes: [.font: titleFont]).height
        return height / 2 + titleGap
    }

    override func draw(_ dirtyRect: NSRect) {
        if fillColor != .clear {
            let fill = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
            fillColor.setFill()
            fill.fill()
        }
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        border.lineWidth = 1
        NSColor.separatorColor.setStroke()
        border.stroke()
        if !title.isEmpty {
            (title as NSString).draw(at: titleRect.origin, withAttributes: textAttributes)
        }
    }
}

/// A titled card: chrome around a content column that *we* lay out, so the
/// card's height always follows its content.
@MainActor
final class HostBox {
    /// The view to add to the document stack.
    let view = NSView()
    let chrome = CardChromeView()
    private var content: NSView?
    private var constraints: [NSLayoutConstraint] = []

    private static let insets = NSEdgeInsets(top: 0, left: 10, bottom: 10, right: 10)

    init(title: String) {
        chrome.title = title
        view.addSubview(chrome)
        chrome.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            chrome.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            chrome.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            chrome.topAnchor.constraint(equalTo: view.topAnchor),
            chrome.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    var isHidden: Bool {
        get { view.isHidden }
        set { view.isHidden = newValue }
    }

    func set(_ newContent: NSView) {
        constraints.forEach { $0.isActive = false }
        content?.removeFromSuperview()
        content = newContent
        view.addSubview(newContent)
        newContent.translatesAutoresizingMaskIntoConstraints = false
        let top = CardChromeView.contentInset(for: chrome.title)
        constraints = [
            newContent.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Self.insets.left),
            newContent.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Self.insets.right),
            newContent.topAnchor.constraint(equalTo: view.topAnchor, constant: top),
            newContent.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Self.insets.bottom),
        ]
        NSLayoutConstraint.activate(constraints)
    }
}

/// A bordered container for list rows.
@MainActor
func makeRowCard(_ content: NSView) -> NSView {
    let card = NSView()
    let chrome = CardChromeView()
    chrome.fillColor = NSColor.white.withAlphaComponent(0.06)
    card.addSubview(chrome)
    card.addSubview(content)
    chrome.translatesAutoresizingMaskIntoConstraints = false
    content.translatesAutoresizingMaskIntoConstraints = false
    // A push button's bezel draws several points above and below the rect Auto
    // Layout gives it, so a row with a button needs room for the bezel.
    if containsButton(content) {
        content.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
    }
    NSLayoutConstraint.activate([
        chrome.leadingAnchor.constraint(equalTo: card.leadingAnchor),
        chrome.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        chrome.topAnchor.constraint(equalTo: card.topAnchor),
        chrome.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
        content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
        content.topAnchor.constraint(equalTo: card.topAnchor, constant: 7),
        content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -7),
    ])
    return card
}

private func containsButton(_ view: NSView) -> Bool {
    view is NSButton || view.subviews.contains(where: containsButton)
}

/// Spacing for rows that hold push buttons: a button's bezel draws ~6pt past
/// each side of the rect Auto Layout gives it, so neighbours need that room.
private let buttonSpacing: CGFloat = 16

/// A scrolling column of cards: the document stack takes its height from its
/// content, so anything taller than the viewport scrolls.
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
            // No bottom constraint on purpose: pinning the document to the
            // clip view squeezed every card into the viewport and made rows
            // overlap. Its height comes from its content.
            stack.leadingAnchor.constraint(equalTo: paneScrollView.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: paneScrollView.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: paneScrollView.contentView.topAnchor),
            stack.widthAnchor.constraint(equalTo: paneScrollView.contentView.widthAnchor),
        ])
        view = container
    }

    /// Adds a card (or any view) stretched to the document's full width.
    func addFullWidth(_ view: NSView) {
        stack.addArrangedSubview(view)
        pinRow(view, inside: stack)
    }

    /// Adds a row to one of a card's inner columns, stretched to its full width.
    func addRow(_ view: NSView, to column: NSStackView) {
        column.addArrangedSubview(view)
        pinRow(view, inside: column)
    }

    /// Stretches `view` across `column`, honouring the column's edge insets.
    func pinRow(_ view: NSView, inside column: NSStackView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: column.edgeInsets.left),
            view.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -column.edgeInsets.right),
        ])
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

    private var assessmentCard: HostBox!
    private var planCard: HostBox!
    private var planHeader: NSStackView!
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
        let card = HostBox(title: "1 · Paste the spam email")
        let inner = makeColumn(spacing: 8)

        let header = makeRow(spacing: 8)
        hintLabel = makeWrappingLabel("Full headers, an .eml file, or just the rendered text — paste with ⌘V, the button, or drop a file.")
        header.addArrangedSubview(hintLabel)
        header.addArrangedSubview(hSpacer())
        header.addArrangedSubview(ClosureButton(title: "Profile…") { [weak self] in self?.onShowProfile?() })
        addRow(header, to: inner)
        inner.setCustomSpacing(12, after: header)

        let (scroll, tv) = makeTextView(font: .monospacedSystemFont(ofSize: 12, weight: .regular), height: 150)
        inputScroll = scroll
        inputText = tv
        inputText.delegate = self
        inputScroll.onDropText = { [weak self] text in
            self?.app.setInput(text)
        }
        addRow(scroll, to: inner)

        let actions = makeRow(spacing: buttonSpacing)
        actions.addArrangedSubview(ClosureButton(title: "Paste from Clipboard") { [weak self] in self?.app.pasteFromClipboard() })
        actions.addArrangedSubview(hSpacer())
        analyzeButton = ClosureButton(title: "Analyze", small: false) { [weak self] in self?.analyze() }
        clearButton = ClosureButton(title: "Clear") { [weak self] in self?.app.clearAll() }
        actions.addArrangedSubview(analyzeButton)
        actions.addArrangedSubview(clearButton)
        addRow(actions, to: inner)
        inner.setCustomSpacing(14, after: actions)

        let samples = makeRow(spacing: buttonSpacing)
        samples.addArrangedSubview(ClosureButton(title: "Sample: Newsletter") { [weak self] in self?.app.loadSample(Samples.newsletter, name: "newsletter") })
        samples.addArrangedSubview(ClosureButton(title: "Sample: Phishing") { [weak self] in self?.app.loadSample(Samples.phishing, name: "phishing") })
        samples.addArrangedSubview(ClosureButton(title: "Sample: Cold Spam") { [weak self] in self?.app.loadSample(Samples.coldSpam, name: "cold spam") })
        samples.addArrangedSubview(hSpacer())
        addRow(samples, to: inner)

        card.set(inner)
        addFullWidth(card.view)
    }

    /// NSTextViewDelegate: the editor is a live source of truth. A paste-sized
    /// insertion auto-analyzes; smaller edits just enable the buttons.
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
        let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        analyzeButton.isEnabled = !isEmpty
        clearButton.isEnabled = !isEmpty
        hintLabel.isHidden = !isEmpty
        if !isEmpty && delta >= 20 {
            app.parseAndPlan()
        }
    }

    private func analyze() {
        app.rawInput = inputText.string
        app.parseAndPlan()
    }

    // MARK: Assessment card

    private func buildAssessmentCard() {
        assessmentCard = HostBox(title: "2 · Assessment")
        assessmentCard.isHidden = true
        addFullWidth(assessmentCard.view)
    }

    private func rebuildAssessment() {
        guard let a = app.assessment, let p = app.parsed else {
            assessmentCard.isHidden = true
            return
        }

        let inner = makeColumn(spacing: 8)

        let header = makeRow(spacing: 12)
        header.addArrangedSubview(PillView(text: a.category.displayName, color: pillColor(a.category)))
        header.addArrangedSubview(hSpacer())
        header.addArrangedSubview(makeLabel("Spoof", size: 12, color: .secondaryLabelColor))
        header.addArrangedSubview(makeLabel("\(a.spoofScore)", size: 12, weight: .semibold, color: scoreColor(a.spoofScore)))
        header.addArrangedSubview(makeLabel("Phish", size: 12, color: .secondaryLabelColor))
        header.addArrangedSubview(makeLabel("\(a.phishingScore)", size: 12, weight: .semibold, color: scoreColor(a.phishingScore)))
        addRow(header, to: inner)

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
            addRow(keyValueRow(key, value), to: inner)
        }

        if !a.reasons.isEmpty {
            inner.addArrangedSubview(makeLabel("\(a.reasons.count) signal\(a.reasons.count == 1 ? "" : "s")", size: 12, weight: .semibold, color: .secondaryLabelColor))
            for reason in a.reasons {
                let row = makeRow(spacing: 8)
                row.alignment = .firstBaseline
                row.addArrangedSubview(makeLabel("•", size: 10, color: .tertiaryLabelColor))
                row.addArrangedSubview(makeWrappingLabel(reason))
                addRow(row, to: inner)
            }
        }

        assessmentCard.set(inner)
        assessmentCard.isHidden = false
    }

    /// `key … value` row; the value wraps onto further lines when long.
    private func keyValueRow(_ key: String, _ value: String) -> NSStackView {
        let row = makeRow(spacing: 10)
        row.alignment = .firstBaseline
        let keyLabel = makeLabel(key, size: 12, color: .secondaryLabelColor)
        keyLabel.alignment = .right
        keyLabel.translatesAutoresizingMaskIntoConstraints = false
        keyLabel.widthAnchor.constraint(equalToConstant: 82).isActive = true
        let valueLabel = makeWrappingLabel(value, color: .labelColor)
        valueLabel.isSelectable = true
        row.addArrangedSubview(keyLabel)
        row.addArrangedSubview(valueLabel)
        return row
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
        planCard = HostBox(title: "3 · Action")
        planCard.isHidden = true
        let inner = makeColumn(spacing: 8)

        planHeader = makeRow(spacing: 10)
        segment = NSSegmentedControl(labels: ["Recommended", "Alternative"], trackingMode: .selectOne, target: self, action: #selector(segmentChanged(_:)))
        segment.selectedSegment = 0
        planHeader.addArrangedSubview(segment)
        planHeader.addArrangedSubview(hSpacer())
        addRow(planHeader, to: inner)

        rationaleLabel = makeWrappingLabel("")
        addRow(rationaleLabel, to: inner)

        let toRow = makeRow(spacing: 8)
        toRow.addArrangedSubview(fieldLabel("To"))
        toField = NSTextField()
        toField.font = .systemFont(ofSize: 13)
        toField.placeholderString = "recipient"
        toRow.addArrangedSubview(toField)
        addRow(toRow, to: inner)

        let subjectRow = makeRow(spacing: 8)
        subjectRow.addArrangedSubview(fieldLabel("Subject"))
        subjectField = NSTextField()
        subjectField.font = .systemFont(ofSize: 13)
        subjectField.placeholderString = "subject"
        subjectRow.addArrangedSubview(subjectField)
        addRow(subjectRow, to: inner)

        let bodyRow = makeRow(spacing: 8)
        bodyRow.alignment = .top
        bodyRow.addArrangedSubview(fieldLabel("Body", align: .left))
        let (bodyScroll, tv) = makeTextView(font: .monospacedSystemFont(ofSize: 12, weight: .regular), height: 250)
        bodyText = tv
        bodyRow.addArrangedSubview(bodyScroll)
        addRow(bodyRow, to: inner)

        let compose = makeRow(spacing: buttonSpacing)
        compose.addArrangedSubview(ClosureButton(title: "Copy All") { [weak self] in self?.pushFields(); self?.app.copyAll() })
        compose.addArrangedSubview(ClosureButton(title: "Copy Body") { [weak self] in self?.pushFields(); self?.app.copyBodyOnly() })
        compose.addArrangedSubview(ClosureButton(title: "Open in Mail") { [weak self] in self?.pushFields(); self?.app.openMailCompose() })
        compose.addArrangedSubview(ClosureButton(title: "Gmail Compose") { [weak self] in self?.pushFields(); self?.app.openGmailCompose() })
        compose.addArrangedSubview(hSpacer())
        addRow(compose, to: inner)
        inner.setCustomSpacing(14, after: compose)

        let send = makeRow(spacing: buttonSpacing)
        oneClickButton = ClosureButton(title: "Unsubscribe Now (One-Click)") { [weak self] in self?.pushFields(); self?.app.runOneClickNow() }
        outboxButton = ClosureButton(title: "Add to Outbox") { [weak self] in self?.pushFields(); self?.app.enqueueCurrent() }
        send.addArrangedSubview(oneClickButton)
        send.addArrangedSubview(outboxButton)
        send.addArrangedSubview(hSpacer())
        addRow(send, to: inner)

        addRow(makeWrappingLabel("Outbox sends after a 10-minute undo window, through your Mail.app accounts, with daily rate limits.", size: 11, color: .tertiaryLabelColor), to: inner)

        planCard.set(inner)
        addFullWidth(planCard.view)
    }

    private func fieldLabel(_ key: String, align: NSTextAlignment = .right) -> NSTextField {
        let label = makeLabel(key, size: 12, color: .secondaryLabelColor)
        label.alignment = align
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 58).isActive = true
        return label
    }

    private func buildStatus() {
        statusLabel = makeWrappingLabel("")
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
        analyzeButton.isEnabled = hasInput
        clearButton.isEnabled = hasInput
        hintLabel.isHidden = hasInput

        rebuildAssessment()
        planCard.isHidden = app.plan == nil

        if let plan = app.plan {
            planHeader.isHidden = plan.secondary.isEmpty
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
        statusLabel.isHidden = (app.statusMessage ?? "").isEmpty
    }
}

// MARK: - Outbox pane

@MainActor
final class OutboxPane: StackPane, RefreshablePane {
    private let app: AppState
    private var listCard: HostBox!
    private var countdowns: [(NSTextField, Date)] = []
    private var ticker: Timer?

    init(app: AppState) {
        self.app = app
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        super.loadView()
        addFullWidth(makeWrappingLabel("Pending actions send when the undo window closes. Cancel any time before then."))
        listCard = HostBox(title: "Queue")
        addFullWidth(listCard.view)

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
            label.stringValue = Self.countdownText(until: sendAt)
            label.textColor = sendAt > Date() ? .systemOrange : .systemGreen
        }
    }

    static func countdownText(until sendAt: Date) -> String {
        let seconds = max(0, Int(sendAt.timeIntervalSinceNow.rounded(.up)))
        return seconds > 0 ? "sends in \(seconds / 60):\(String(format: "%02d", seconds % 60))" : "sending…"
    }

    func refresh() {
        countdowns.removeAll()
        let column = makeColumn(spacing: 8)

        let pending = app.queue.filter { $0.status == .pending }
        let finished = app.queue.filter { $0.status != .pending }.reversed()

        if pending.isEmpty {
            addRow(makeWrappingLabel("Nothing pending. Queued actions appear here with a 10-minute undo window."), to: column)
        }
        for item in pending {
            addRow(row(item), to: column)
        }
        if !finished.isEmpty {
            column.addArrangedSubview(makeLabel("Processed / cancelled", size: 12, weight: .semibold, color: .secondaryLabelColor))
            for item in finished {
                addRow(row(item), to: column)
            }
        }
        listCard.set(column)
        tickCountdowns()
    }

    private func row(_ item: QueueItem) -> NSView {
        let row = makeRow(spacing: 12)

        let info = makeColumn(spacing: 3)
        info.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        info.setContentHuggingPriority(.init(249), for: .horizontal)
        addRow(makeTruncatingLabel(item.senderAddress.isEmpty ? item.to : item.senderAddress, size: 13, weight: .semibold), to: info)

        let kindRow = makeRow(spacing: 8)
        kindRow.addArrangedSubview(PillView(text: kindLabel(item.kind), color: .secondaryLabelColor))
        kindRow.addArrangedSubview(makeTruncatingLabel(item.subject.isEmpty ? "(no subject)" : item.subject, color: .secondaryLabelColor))
        addRow(kindRow, to: info)

        if let error = item.lastError, item.status == .failed {
            addRow(makeWrappingLabel(error, size: 11, color: .systemRed), to: info)
        }
        row.addArrangedSubview(info)

        let status = makeLabel(statusText(item), size: 12, weight: .medium, color: statusColor(item))
        row.addArrangedSubview(status)
        if item.status == .pending {
            countdowns.append((status, item.sendAt))
            row.addArrangedSubview(ClosureButton(title: "Cancel") { [weak self] in self?.app.cancel(item: item) })
        }
        if item.status == .failed {
            row.addArrangedSubview(ClosureButton(title: "Copy & Send Manually") { [weak self] in self?.app.copyItem(item) })
        }

        return makeRowCard(row)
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
        case .pending: return Self.countdownText(until: item.sendAt)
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
    private var listCard: HostBox!
    private let dateColumn = DateFormatter()

    init(app: AppState) {
        self.app = app
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        super.loadView()
        dateColumn.dateStyle = .medium
        dateColumn.timeStyle = .short
        listCard = HostBox(title: "Action log")
        addFullWidth(listCard.view)
        refresh()
    }

    func refresh() {
        let column = makeColumn(spacing: 10)

        if app.history.isEmpty {
            addRow(makeWrappingLabel("No actions yet. Everything you send or unsubscribe shows up here with the CCPA response clocks."), to: column)
        }
        for entry in app.history {
            addRow(row(entry), to: column)
        }
        listCard.set(column)
    }

    private func row(_ entry: HistoryEntry) -> NSView {
        let row = makeRow(spacing: 12)

        let info = makeColumn(spacing: 3)
        info.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        info.setContentHuggingPriority(.init(249), for: .horizontal)

        let kindRow = makeRow(spacing: 8)
        kindRow.addArrangedSubview(makeTruncatingLabel(entry.senderAddress.isEmpty ? "—" : entry.senderAddress, size: 13, weight: .semibold))
        kindRow.addArrangedSubview(PillView(text: kindLabel(entry.kind), color: .secondaryLabelColor))
        addRow(kindRow, to: info)

        if !entry.originalSubject.isEmpty {
            addRow(makeTruncatingLabel("Re: \(entry.originalSubject)"), to: info)
        }
        if let detail = entry.detail, !detail.isEmpty {
            addRow(makeWrappingLabel(detail, size: 11, color: .tertiaryLabelColor), to: info)
        }
        row.addArrangedSubview(info)
        row.addArrangedSubview(hSpacer())

        let trailing = makeColumn(spacing: 4)
        trailing.alignment = .trailing
        trailing.addArrangedSubview(makeLabel(dateColumn.string(from: entry.date), size: 11, color: .secondaryLabelColor))
        trailing.addArrangedSubview(followUpBadge(entry))
        row.addArrangedSubview(trailing)

        return makeRowCard(row)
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
    private var listCard: HostBox!
    private var detailCard: HostBox!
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

        addFullWidth(makeWrappingLabel("Case files archive every letter you've sent, grouped by sender domain. When a spammer keeps emailing, the log powers escalation letters, regulator complaints, and exports."))
        listCard = HostBox(title: "Case files")
        addFullWidth(listCard.view)
        detailCard = HostBox(title: "Case detail")
        detailCard.isHidden = true
        addFullWidth(detailCard.view)
        refresh()
    }

    func refresh() {
        rebuildList()
        rebuildDetail()
    }

    func selectCase(_ id: UUID) {
        selectedCaseID = id
        if isViewLoaded {
            rebuildDetail()
        }
    }

    // MARK: List

    private func rebuildList() {
        let column = makeColumn(spacing: 8)

        if app.cases.isEmpty {
            addRow(makeWrappingLabel("No cases yet. After your first letter goes out, its sender gets a case file that tracks everything — and future spam from the same domain auto-escalates."), to: column)
        }
        for caseFile in app.cases {
            let row = makeRow(spacing: 12)
            row.addArrangedSubview(makeTruncatingLabel(caseFile.senderDomain, size: 13, weight: .semibold))
            // The summary keeps its width; a long domain yields first.
            let summary = makeLabel("\(caseFile.letters.count) letter\(caseFile.letters.count == 1 ? "" : "s") · \(caseFile.spamSeenCount) spam since", size: 12, color: .secondaryLabelColor)
            summary.lineBreakMode = .byTruncatingTail
            row.addArrangedSubview(summary)
            row.addArrangedSubview(hSpacer())
            row.addArrangedSubview(ClosureButton(title: "Open") { [weak self] in
                self?.selectCase(caseFile.id)
            })
            addRow(makeRowCard(row), to: column)
        }
        listCard.set(column)
    }

    // MARK: Detail

    private func rebuildDetail() {
        guard let id = selectedCaseID,
              let caseFile = app.cases.first(where: { $0.id == id }) else {
            detailCard.isHidden = true
            return
        }
        detailCard.isHidden = false

        let column = makeColumn(spacing: 8)
        let backButton = ClosureButton(title: "← All cases") { [weak self] in
            self?.selectedCaseID = nil
            self?.rebuildDetail()
        }
        column.addArrangedSubview(backButton)
        column.setCustomSpacing(12, after: backButton)
        addRow(makeTruncatingLabel(caseFile.senderDomain, size: 16, weight: .semibold), to: column)
        addRow(makeWrappingLabel("Contact on file: \(caseFile.senderAddress) · opened \(dateColumn.string(from: caseFile.createdAt))"), to: column)

        let spamLine = caseFile.spamSeenCount == 0
            ? "No spam logged since your first notice."
            : "\(caseFile.spamSeenCount) spam email\(caseFile.spamSeenCount == 1 ? "" : "s") logged since the first notice\(caseFile.lastSpamSeenAt.map { " — most recently \(dateColumn.string(from: $0))" } ?? "")."
        addRow(makeWrappingLabel(spamLine, color: caseFile.spamSeenCount > 0 ? .systemOrange : .secondaryLabelColor), to: column)

        let primary = makeRow(spacing: buttonSpacing)
        primary.addArrangedSubview(ClosureButton(title: "Draft Follow-up Letter") { [weak self] in self?.app.draftFollowUp(for: caseFile) })
        primary.addArrangedSubview(ClosureButton(title: "Export Markdown…") { [weak self] in self?.app.exportCaseMarkdown(caseFile) })
        primary.addArrangedSubview(hSpacer())
        addRow(primary, to: column)
        column.setCustomSpacing(14, after: primary)

        let complaints = makeRow(spacing: buttonSpacing)
        complaints.addArrangedSubview(ClosureButton(title: "Copy CA AG Complaint") { [weak self] in self?.app.copyComplaint(for: caseFile, regulator: "California Attorney General") })
        complaints.addArrangedSubview(ClosureButton(title: "Copy FTC Complaint") { [weak self] in self?.app.copyComplaint(for: caseFile, regulator: "Federal Trade Commission") })
        complaints.addArrangedSubview(hSpacer())
        addRow(complaints, to: column)

        column.addArrangedSubview(makeLabel("Timeline", size: 13, weight: .semibold))
        let letters = caseFile.letters.sorted { $0.sentAt > $1.sentAt }
        if letters.isEmpty {
            column.addArrangedSubview(makeLabel("(no letters yet)", size: 12, color: .tertiaryLabelColor))
        }
        for letter in letters {
            let row = makeRow(spacing: 8)
            row.alignment = .firstBaseline
            let date = makeLabel(dateColumn.string(from: letter.sentAt), size: 12, color: .secondaryLabelColor)
            date.translatesAutoresizingMaskIntoConstraints = false
            date.widthAnchor.constraint(equalToConstant: 96).isActive = true
            row.addArrangedSubview(date)
            row.addArrangedSubview(makeLabel(TemplateEngine.kindLabel(letter.kind)))
            column.addArrangedSubview(row)
        }

        column.addArrangedSubview(makeLabel("Your notes", size: 13, weight: .semibold))
        if notesEditor == nil || notesCaseID != caseFile.id {
            let (editorScroll, editor) = makeTextView(font: .systemFont(ofSize: 12), height: 70)
            editor.string = caseFile.notes
            notesEditor = editor
            notesCaseID = caseFile.id
            addRow(editorScroll, to: column)
        } else if let editor = notesEditor, let scroll = editor.enclosingScrollView {
            addRow(scroll, to: column)
        }
        column.addArrangedSubview(ClosureButton(title: "Save Notes") { [weak self] in
            guard let self, let editor = self.notesEditor else { return }
            self.app.saveCaseNotes(caseFile, notes: editor.string)
        })

        detailCard.set(column)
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
            // As with the card panes: the document scrolls, it is not squeezed.
            textView.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            textView.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            textView.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        view = container
    }
}

// MARK: - Profile sheet

@MainActor
final class ProfilePanel: NSViewController {
    /// The panel is laid out with required constraints, so its fitting size is
    /// exact. With only a stack's soft constraints the fitting size was zero,
    /// and a sheet created from this panel collapsed to nothing when shown.
    static let width: CGFloat = 470
    private static let inset: CGFloat = 20
    private static let textWidth = width - 2 * inset
    private static let introText = "CCPA requests identify the consumer by the address the business contacted, so your email address is the key field. Everything stays in ~/Library/Application Support/SpamReply — nothing is sent anywhere except your own letters."

    private let app: AppState
    var onClose: (() -> Void)?
    private let emailField = NSTextField()
    private let nameField = NSTextField()

    init(app: AppState) {
        self.app = app
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The sheet for this panel, sized to the panel's exact fitting size.
    func makeWindow() -> NSWindow {
        _ = view // lazy-load: builds the constraint-driven layout
        let panel = view
        let size = panel.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Profile"
        window.contentView = panel
        return window
    }

    override func loadView() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 100)) // height follows the constraints
        let inset = Self.inset

        let title = makeLabel("Your identity in the letters", size: 15, weight: .semibold)
        let intro = makeWrappingLabel(Self.introText)
        // A known wrap width makes the intro's height known before any layout.
        intro.preferredMaxLayoutWidth = Self.textWidth

        emailField.placeholderString = "Your email address (required)"
        emailField.font = .systemFont(ofSize: 13)
        nameField.placeholderString = "Your name (optional)"
        nameField.font = .systemFont(ofSize: 13)

        let cancel = ClosureButton(title: "Cancel") { [weak self] in self?.onClose?() }
        cancel.keyEquivalent = "\u{1b}"
        let save = ClosureButton(title: "Save", small: false) { [weak self] in self?.save() }
        save.keyEquivalent = "\r"
        let buttons = makeRow(spacing: buttonSpacing)
        buttons.addArrangedSubview(cancel)
        buttons.addArrangedSubview(hSpacer())
        buttons.addArrangedSubview(save)

        let elements = [title, intro, emailField, nameField, buttons]
        for element in elements {
            element.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(element)
        }
        // Every element keeps its natural height, so the fitting size is exact.
        for element in [title, intro, emailField, nameField, cancel, save] {
            element.setContentCompressionResistancePriority(.required, for: .vertical)
            element.setContentHuggingPriority(.required, for: .vertical)
        }
        emailField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        NSLayoutConstraint.activate([
            // The width is part of the design; without it the fitting size
            // follows the intro's natural wrap width instead.
            content.widthAnchor.constraint(equalToConstant: Self.width),
            title.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: inset),
            intro.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
            intro.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
            intro.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 10),
            emailField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
            emailField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
            emailField.topAnchor.constraint(equalTo: intro.bottomAnchor, constant: 14),
            nameField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
            nameField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
            nameField.topAnchor.constraint(equalTo: emailField.bottomAnchor, constant: 10),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
            buttons.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 14),
            // Extra room for the Save button's bezel below its alignment rect.
            content.bottomAnchor.constraint(equalTo: buttons.bottomAnchor, constant: inset + 6),
        ])

        emailField.stringValue = app.profile.email
        nameField.stringValue = app.profile.name

        view = content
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
