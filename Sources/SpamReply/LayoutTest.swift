import AppKit
import SpamReplyCore

/// Headless layout regression check: `SpamReply --layout-test`.
///
/// Shows every pane in an off-screen window with representative (deliberately
/// long) data and verifies the invariants that broke in the field:
///   • layout: nothing spills out of its parent, judged by alignment rects
///   • visual: what neighbouring views draw never runs into its neighbour —
///     a push button's bezel extends several points past its alignment rect
///   • text: no label is clipped, wrapping labels are tall enough for their text
///   • cards contain their content and start below their titles
///   • the Draft document is taller than the viewport: it scrolls rather than
///     being squeezed into it
/// Also renders each pane to PNG. Exit code 0 = clean.
@MainActor
enum LayoutTest {

    static let tolerance: CGFloat = 1.5
    /// Minimum clearance between what neighbouring views actually draw.
    static let minGap: CGFloat = 2
    private static var checkedViews = 0
    private static var detailRendered = false

    static func run(renderingTo outDir: URL) -> Int {
        var failures: [String] = []
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let app = AppState(dataDirectory: FileManager.default.temporaryDirectory
            .appendingPathComponent("SpamReplyLayout-\(UUID().uuidString)"))

        // Both appearances: colors are dynamic and metrics can differ slightly.
        let appearances: [(NSAppearance.Name, String)] = [(.darkAqua, ""), (.aqua, "-light")]
        let widths: [CGFloat] = [640, 820] // minimum detail width, and a roomy one
        for (appearance, suffix) in appearances {
        for width in widths {
            let tag = "\(Int(width))\(suffix)"

            // Each pane starts from a clean state: leftover case files would
            // (correctly) turn the sample into an escalation letter.
            app.queue = []
            app.history = []
            app.cases = []
            app.loadSample(Samples.newsletter, name: "newsletter")
            verify(DraftPane(app: app), named: "draft-\(tag)", width: width, appearance: appearance, requiresScrolling: true, failures: &failures, outDir: outDir)

            app.queue = sampleQueue
            verify(OutboxPane(app: app), named: "outbox-\(tag)", width: width, appearance: appearance, failures: &failures, outDir: outDir)

            app.history = sampleHistory
            verify(HistoryPane(app: app), named: "history-\(tag)", width: width, appearance: appearance, failures: &failures, outDir: outDir)

            // Sample data is generated fresh on each access, so keep one copy:
            // the selection has to reference the very IDs that are displayed.
            let caseFiles = sampleCases
            app.cases = caseFiles
            let cases = CasesPane(app: app)
            verify(cases, named: "cases-\(tag)", width: width, appearance: appearance, afterLoad: { cases.selectCase(caseFiles[0].id) }, failures: &failures, outDir: outDir)
        }

            // The Profile sheet is presented sized to its view, like the real sheet.
            verify(ProfilePanel(app: app), named: "profile\(suffix)", width: 470, appearance: appearance, fitToContent: true, failures: &failures, outDir: outDir)
        }

        // The selected case must actually have rendered its detail card.
        if !detailRendered {
            failures.append("cases: the case detail card never appeared — the detail layout was not checked")
        }

        if failures.isEmpty {
            print("layout: OK — \(checkedViews) views checked, no overlaps")
            print("renders: \(outDir.path)")
            return 0
        }
        for failure in failures { print("  ✗ \(failure)") }
        print("layout: \(failures.count) failure(s) across \(checkedViews) views")
        return 1
    }

    // MARK: - Harness

    private static func verify(
        _ pane: NSViewController,
        named name: String,
        width: CGFloat,
        appearance: NSAppearance.Name,
        afterLoad: () -> Void = {},
        requiresScrolling: Bool = false,
        fitToContent: Bool = false,
        failures: inout [String],
        outDir: URL
    ) {
        let window: NSWindow
        let host: NSView
        if fitToContent {
            // Created exactly as the real sheet is, via the panel's
            // makeWindow(): sized to the panel's exact fitting size, because a
            // re-fit against soft stack constraints collapses to zero once
            // the window is shown.
            guard let panel = pane as? ProfilePanel else {
                failures.append("\(name): fitToContent expects a ProfilePanel")
                return
            }
            window = panel.makeWindow()
            host = pane.view
        } else {
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: width, height: 720),
                styleMask: [.borderless], backing: .buffered, defer: false
            )
            let pinned = NSView()
            window.contentView = pinned
            host = pinned
            pane.view.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(pane.view)
            NSLayoutConstraint.activate([
                pane.view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                pane.view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                pane.view.topAnchor.constraint(equalTo: host.topAnchor),
                pane.view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
        }
        window.appearance = NSAppearance(named: appearance)
        window.isReleasedWhenClosed = false

        afterLoad()
        (pane as? RefreshablePane)?.refresh()

        // AppKit defers parts of control layout until a view is on screen, so a
        // never-shown window lays controls out wrongly. Show it off-screen and
        // give the run loop a turn, exactly as the real window gets.
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFrontRegardless()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        host.layoutSubtreeIfNeeded()
        window.layoutIfNeeded()
        (pane as? StackPane)?.stack.layoutSubtreeIfNeeded()

        // The bug this guards: the sheet must keep its size once shown, not
        // re-fit to the view's (zero) fitting size.
        if fitToContent, window.frame.width < ProfilePanel.width - 1 {
            failures.append("\(name): sheet collapsed to \(window.frame.size) once shown — sizing must come from the panel's own constraints")
        }
        if host.frame.width < width - 1 || (!fitToContent && host.frame.height < 719) {
            failures.append("\(name): host view never got its frame (\(host.frame)) — layout did not run")
        }

        check(pane.view, named: name, failures: &failures)

        if name.hasPrefix("cases") {
            let hasDetail = (pane as? StackPane)?.stack.arrangedSubviews
                .contains { view in
                    view.subviews.contains { ($0 as? CardChromeView)?.title == "Case detail" }
                } == true
            detailRendered = detailRendered || hasDetail
        }

        if let stackPane = pane as? StackPane {
            let documentHeight = stackPane.stack.frame.height
            let viewportHeight = stackPane.paneScrollView.contentView.bounds.height
            if requiresScrolling && documentHeight <= viewportHeight + 1 {
                failures.append("\(name): document (\(documentHeight)pt) was squeezed into the viewport (\(viewportHeight)pt) instead of scrolling")
            }
        }

        if ProcessInfo.processInfo.environment["SPAMREPLY_LAYOUT_DEBUG"] != nil {
            dumpChain(from: pane.view, buttonTitled: "Paste from Clipboard")
        }
        render((pane as? StackPane)?.stack ?? pane.view, named: name, appearance: appearance, to: outDir)
        window.orderOut(nil)
    }

    // MARK: - Checks

    private static func check(_ root: NSView, named name: String, failures: inout [String]) {
        func walk(_ view: NSView) {
            guard !view.isHidden else { return }
            checkedViews += 1
            if let stack = view as? NSStackView { check(stack, named: name, failures: &failures) }
            if let label = view as? NSTextField { checkText(label, named: name, failures: &failures) }
            if let chrome = view as? CardChromeView, !chrome.title.isEmpty {
                checkTitleClearance(chrome, named: name, failures: &failures)
            }
            if let button = view as? NSButton, !button.title.isEmpty,
               button.intrinsicContentSize.width > button.alignmentRect(forFrame: button.frame).width + 1 {
                failures.append("\(name): button title clipped — “\(button.title)”")
            }
            // Nothing spills out of its parent, by alignment rect. Controls lay
            // out their own insides; scroll views and text views legitimately
            // extend past their bounds.
            if !laysOutOwnInsides(view) {
                for sub in view.subviews where !sub.isHidden {
                    let rect = sub.alignmentRect(forFrame: sub.frame)
                    guard rect.height > 0.5, rect.width > 0.5 else { continue }
                    if !contains(view.bounds, rect) {
                        failures.append("\(name): \(describe(sub)) spills out of \(describe(view)) — parent \(view.bounds), rect \(rect)")
                    }
                }
            }
            view.subviews.forEach(walk)
        }
        walk(root)
    }

    private static func laysOutOwnInsides(_ view: NSView) -> Bool {
        view is NSControl || view is NSScrollView || view is NSClipView
            || String(describing: type(of: view)).contains("Text")
    }

    /// Siblings never overlap (by alignment rect) and nothing overflows the stack.
    private static func check(_ stack: NSStackView, named name: String, failures: inout [String]) {
        let visible = stack.arrangedSubviews.filter { !$0.isHidden }
        let area = NSRect(
            x: stack.edgeInsets.left,
            y: stack.edgeInsets.bottom,
            width: stack.bounds.width - stack.edgeInsets.left - stack.edgeInsets.right,
            height: stack.bounds.height - stack.edgeInsets.top - stack.edgeInsets.bottom
        )
        let rects = visible.map { $0.alignmentRect(forFrame: $0.frame) }

        for (view, rect) in zip(visible, rects) {
            guard rect.height > 0.5, rect.width > 0.5 else { continue }
            if !contains(area, rect) {
                failures.append("\(name): \(describe(view)) overflows its stack — content area \(area), rect \(rect)")
            }
        }

        for (a, b) in zip(visible, visible.dropFirst()) {
            let fa = a.alignmentRect(forFrame: a.frame)
            let fb = b.alignmentRect(forFrame: b.frame)
            func span(_ rect: NSRect) -> (CGFloat, CGFloat) {
                stack.orientation == .vertical ? (rect.minY, rect.maxY) : (rect.minX, rect.maxX)
            }
            let (a0, a1) = span(fa)
            let (b0, b1) = span(fb)
            guard a1 - a0 > 0.5, b1 - b0 > 0.5 else { continue }

            // Layout: alignment rects may touch but not overlap.
            if max(a0, b0) - min(a1, b1) < -tolerance {
                failures.append("\(name): neighbours overlap — \(describe(a)) \(fa) / \(describe(b)) \(fb)")
                continue
            }
            // Visual: what they actually draw needs breathing room.
            let (da0, da1) = span(drawnRect(of: a, in: stack))
            let (db0, db1) = span(drawnRect(of: b, in: stack))
            guard da1 - da0 > 0.5, db1 - db0 > 0.5 else { continue }
            let drawnGap = max(da0, db0) - min(da1, db1)
            if drawnGap < minGap - tolerance {
                failures.append("\(name): drawn content too close — \(describe(a)) / \(describe(b)): gap \(String(format: "%.1f", drawnGap))pt")
            }
        }
    }

    /// Everything `view` draws, in `coords`' coordinate space: its frame plus
    /// its subviews' — a push button's bezel reaches past its alignment rect.
    private static func drawnRect(of view: NSView, in coords: NSView) -> NSRect {
        var rect = view.convert(view.bounds, to: coords)
        if !laysOutOwnInsides(view) {
            for sub in view.subviews where !sub.isHidden {
                rect = rect.union(drawnRect(of: sub, in: coords))
            }
        }
        return rect
    }

    /// Tolerance-aware containment (NSRect.contains is exact about edges).
    private static func contains(_ outer: NSRect, _ inner: NSRect) -> Bool {
        outer.minX - tolerance <= inner.minX && inner.maxX <= outer.maxX + tolerance
            && outer.minY - tolerance <= inner.minY && inner.maxY <= outer.maxY + tolerance
    }

    /// Text must fit its label: wrapping labels tall enough, plain labels wide enough.
    private static func checkText(_ label: NSTextField, named name: String, failures: inout [String]) {
        guard let cell = label.cell, !label.stringValue.isEmpty, !label.isEditable else { return }
        if cell.wraps {
            let needed = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: max(label.bounds.width, 1), height: 10_000))
            if label.bounds.height < needed.height - 1 {
                failures.append("\(name): wrapping label too short for its text — has \(label.bounds.height)pt, needs \(needed.height)pt: “\(prefix(label.stringValue))”")
            }
        } else if label.lineBreakMode != .byTruncatingTail,
                  label.alignmentRect(forFrame: label.frame).width + 1 < label.intrinsicContentSize.width {
            failures.append("\(name): label clipped — “\(prefix(label.stringValue))”")
        }
    }

    /// Content starts below the title, and a titled card never collapses.
    private static func checkTitleClearance(_ chrome: CardChromeView, named name: String, failures: inout [String]) {
        let title = chrome.titleRect
        guard title.height > 0 else {
            failures.append("\(name): card “\(chrome.title)” has no measurable title")
            return
        }
        if chrome.bounds.height < 40 {
            failures.append("\(name): card “\(chrome.title)” collapsed to \(chrome.bounds.height)pt tall")
        }
        guard let card = chrome.superview else { return }
        for sibling in card.subviews where sibling !== chrome && !sibling.isHidden {
            let frame = sibling.convert(sibling.bounds, to: chrome)
            guard frame.height > 0.5 else { continue }
            if frame.maxY > title.minY + tolerance {
                failures.append("\(name): content overlaps the title of card “\(chrome.title)” — title \(title), content \(frame)")
            }
        }
    }

    private static func describe(_ view: NSView) -> String {
        if let label = view as? NSTextField, !label.stringValue.isEmpty { return "“\(prefix(label.stringValue))”" }
        if let chrome = view as? CardChromeView { return chrome.title.isEmpty ? "row card" : "card “\(chrome.title)”" }
        if let button = view as? NSButton { return "button “\(button.title)”" }
        if view is NSScrollView { return "text editor" }
        return String(describing: type(of: view))
    }

    private static func prefix(_ text: String) -> String {
        text.count <= 36 ? text : String(text.prefix(36)) + "…"
    }

    /// Diagnostics (SPAMREPLY_LAYOUT_DEBUG=1): frame chain for one control.
    private static func dumpChain(from root: NSView, buttonTitled title: String) {
        var target: NSView?
        func find(_ view: NSView) {
            if target == nil, let button = view as? NSButton, button.title == title { target = button }
            view.subviews.forEach(find)
        }
        find(root)
        guard target != nil else { return }
        print("── chain for “\(title)” ──")
        var cursor: NSView? = target
        var depth = 0
        while let view = cursor, depth < 5 {
            var line = "  \(type(of: view)) frame=\(view.frame)"
            if let control = view as? NSControl {
                line += " intrinsic=\(control.intrinsicContentSize) alignment=\(view.alignmentRect(forFrame: view.frame))"
            }
            print(line)
            cursor = view.superview
            depth += 1
        }
    }

    /// Renders a view (typically the whole scrolled document) to PNG through
    /// its vector drawing, which is independent of window position and layer
    /// compositing (an off-screen `cacheDisplay` garbles control text).
    private static func render(_ view: NSView, named name: String, appearance: NSAppearance.Name, to outDir: URL) {
        let bounds = view.bounds
        guard bounds.width > 1, bounds.height > 1, let drawing = NSImage(data: view.dataWithPDF(inside: bounds)) else {
            print("  (skipped render \(name): empty frame)")
            return
        }
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * scale), pixelsHigh: Int(bounds.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        rep.size = bounds.size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: bounds.size).fill()
            drawing.draw(in: NSRect(origin: .zero, size: bounds.size), from: .zero,
                         operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: outDir.appendingPathComponent("\(name).png"))
    }

    // MARK: - Sample data (long on purpose: long text is what overlapped)

    private static let longSender = "promotions@a-very-long-sender-domain-name-for-layout-testing.example.com"
    private static let longSubject = "Re: A rather long original subject line that has to truncate or wrap instead of overflowing its row"

    private static var sampleQueue: [QueueItem] {
        let now = Date()
        func item(
            _ kind: QueueItem.Kind, _ status: QueueItem.Status, to: String,
            subject: String, sendAt: Date, error: String? = nil
        ) -> QueueItem {
            QueueItem(
                id: UUID(), createdAt: now, sendAt: sendAt, kind: kind, to: to,
                subject: subject, body: "Body", oneClickURL: nil, senderAddress: longSender,
                originalSubject: longSubject, status: status, lastError: error
            )
        }
        return [
            item(.emailReply, .pending, to: "news@acmeoutdoor.com",
                 subject: "Do Not Sell or Share My Personal Information — Opt-Out Request (CCPA)",
                 sendAt: now.addingTimeInterval(599)),
            item(.oneClickUnsubscribe, .sent, to: "news@acmeoutdoor.com", subject: "One-click", sendAt: now),
            item(.emailReply, .failed, to: "x@y.example.com", subject: "Failed one", sendAt: now,
                 error: "Mail could not send the message: an unexpectedly long error description that has to wrap inside its row without covering the next row of text in the outbox list"),
            item(.phishingReport, .cancelled, to: "reportphishing@apwg.org", subject: "Fwd: Urgent", sendAt: now),
        ]
    }

    private static var sampleHistory: [HistoryEntry] {
        let day: TimeInterval = 86_400
        return [
            HistoryEntry(date: Date().addingTimeInterval(-50 * day), kind: .emailReply, senderAddress: longSender,
                         originalSubject: longSubject, outcome: "sent", detail: "To: \(longSender)"),
            HistoryEntry(date: Date().addingTimeInterval(-100 * day), kind: .emailReply, senderAddress: "x@y.example.com",
                         originalSubject: "Short", outcome: "sent", detail: "To: x@y.example.com"),
            HistoryEntry(date: Date(), kind: .oneClickUnsubscribe, senderAddress: "news@acmeoutdoor.com",
                         originalSubject: "Weekend deals", outcome: "unsubscribed", detail: "RFC 8058 POST → HTTP 200"),
            HistoryEntry(date: Date(), kind: .phishingReport, senderAddress: "service@paypa1-secure-login.ru",
                         originalSubject: "Urgent: Your account has been suspended - verify now", outcome: "failed",
                         detail: "Mail could not send the message: a long error description that must wrap inside its row"),
        ]
    }

    private static var sampleCases: [CaseFile] {
        let now = Date()
        let letters = [
            LetterRecord(sentAt: now.addingTimeInterval(-86_400 * 3), kind: .emailReply, to: longSender,
                         subject: "Do Not Sell or Share My Personal Information — Opt-Out Request (CCPA)",
                         body: "First letter", originalSubject: longSubject, spamMessageID: "<spam-1@example.com>"),
            LetterRecord(sentAt: now.addingTimeInterval(-86_400), kind: .oneClickUnsubscribe, to: "news@acmeoutdoor.com",
                         subject: "One-click", body: "POST", originalSubject: "Weekend deals"),
        ]
        return [
            CaseFile(senderDomain: "a-very-long-sender-domain-name-for-layout-testing.example.com",
                     senderAddress: "bohdanasofiayasnawij@gmail.com", createdAt: now, letters: letters,
                     spamSeenCount: 3, lastSpamSeenAt: now,
                     notes: "Called support on Dec 20; they promised removal. Not holding my breath."),
            CaseFile(senderDomain: "acmeoutdoor.com", senderAddress: "news@acmeoutdoor.com",
                     createdAt: now, letters: [letters[1]], spamSeenCount: 0),
        ]
    }
}
