import AppKit
import SpamReplyCore

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    let app = AppState()
    var window: NSWindow!

    private var splitVC: NSSplitViewController!
    private var detailContainer: NSView!
    private var navButtons: [AppState.Section: NSButton] = [:]
    private var panes: [AppState.Section: NSViewController] = [:]

    /// `@main` entry point. Plain `@main` on an NSApplicationDelegate subclass
    /// starts the AppKit event loop but never *installs* the delegate, so
    /// `applicationDidFinishLaunching` never fires and no window appears.
    /// Wire it up explicitly instead.
    static func main() {
        let nsApp = NSApplication.shared

        // Headless layout regression check (run by ci.sh): no window, no Dock icon.
        let arguments = CommandLine.arguments
        if arguments.contains("--layout-test") {
            nsApp.setActivationPolicy(.accessory)
            let renderDir = arguments.first(where: { $0.hasPrefix("--render-dir=") })
                .map { String($0.dropFirst("--render-dir=".count)) } ?? "/tmp/spamreply-layout"
            let code = LayoutTest.run(renderingTo: URL(fileURLWithPath: renderDir, isDirectory: true))
            exit(Int32(code))
        }

        nsApp.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        nsApp.delegate = delegate
        log("launching")
        nsApp.run()
    }

    nonisolated private static func log(_ message: String) {
        FileHandle.standardError.write(Data("SpamReply: \(message)\n".utf8))
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        Self.log("applicationDidFinishLaunching")
        buildMenus()
        buildWindow()
        app.onChange = { [weak self] in self?.refreshUI() }
        Task { @MainActor [app] in
            await app.bootstrap()
        }
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.app.processDue()
            }
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        Self.log("window visible=\(window.isVisible)")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: - Window & navigation

    private func buildWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SpamReply"
        window.isReleasedWhenClosed = false
        window.center()

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: makeSidebar())
        sidebarItem.minimumThickness = 190
        sidebarItem.maximumThickness = 280
        sidebarItem.canCollapse = false

        let containerVC = NSViewController(nibName: nil, bundle: nil)
        detailContainer = NSView()
        containerVC.view = detailContainer
        let detailItem = NSSplitViewItem(viewController: containerVC)
        detailItem.minimumThickness = 640

        splitVC = NSSplitViewController()
        splitVC.addSplitViewItem(sidebarItem)
        splitVC.addSplitViewItem(detailItem)
        splitVC.splitView.dividerStyle = .thin

        window.contentView = splitVC.view

        makePanes()
        refreshUI()
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func makeSidebar() -> NSViewController {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 16, bottom: 18, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false

        for section in AppState.Section.allCases {
            let button = NSButton(title: section.title, target: self, action: #selector(navClicked(_:)))
            button.isBordered = false
            button.setButtonType(.momentaryLight)
            button.controlSize = .regular
            button.identifier = NSUserInterfaceItemIdentifier(section.rawValue)
            stack.addArrangedSubview(button)
            navButtons[section] = button
        }

        let vc = NSViewController(nibName: nil, bundle: nil)
        vc.view = stack
        return vc
    }

    private func makePanes() {
        let draft = DraftPane(app: app)
        draft.onShowProfile = { [weak self] in self?.showProfileSheet() }
        panes[.draft] = draft
        panes[.outbox] = OutboxPane(app: app)
        panes[.history] = HistoryPane(app: app)
        panes[.cases] = CasesPane(app: app)
        panes[.about] = AboutPane()
    }

    @objc private func navClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let section = AppState.Section(rawValue: id) else { return }
        app.section = section
        app.notify()
    }

    private func refreshUI() {
        for (section, button) in navButtons {
            let selected = section == app.section
            button.attributedTitle = NSAttributedString(
                string: section.title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: selected ? .semibold : .regular),
                    .foregroundColor: selected ? NSColor.controlAccentColor : NSColor.labelColor,
                ]
            )
        }

        detailContainer.subviews.forEach { $0.removeFromSuperview() }
        guard let pane = panes[app.section] else { return }
        detailContainer.addSubview(pane.view)
        pane.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pane.view.leadingAnchor.constraint(equalTo: detailContainer.leadingAnchor),
            pane.view.trailingAnchor.constraint(equalTo: detailContainer.trailingAnchor),
            pane.view.topAnchor.constraint(equalTo: detailContainer.topAnchor),
            pane.view.bottomAnchor.constraint(equalTo: detailContainer.bottomAnchor),
        ])
        (pane as? RefreshablePane)?.refresh()
    }

    // MARK: - Profile sheet

    private func showProfileSheet() {
        let panel = ProfilePanel(app: app)
        // Sized from the panel's exact fitting size; a plain
        // NSWindow(contentViewController:) re-fits to a zero size when shown.
        let sheet = panel.makeWindow()
        panel.onClose = { [weak self, weak sheet] in
            guard let sheet, let self else { return }
            self.window.endSheet(sheet)
        }
        window.beginSheet(sheet, completionHandler: nil)
    }

    // MARK: - Menus

    private func buildMenus() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu(title: "SpamReply")
        appMenu.addItem(withTitle: "About SpamReply", action: #selector(showAboutPane(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit SpamReply", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let spamItem = NSMenuItem()
        main.addItem(spamItem)
        let spamMenu = NSMenu(title: "Spam")
        let paste = spamMenu.addItem(withTitle: "Paste Spam & Analyze", action: #selector(pasteSpam(_:)), keyEquivalent: "v")
        paste.keyEquivalentModifierMask = [.command, .shift]
        spamItem.submenu = spamMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        let undo = editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        _ = undo
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: Selector(("cut:")), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: Selector(("copy:")), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: Selector(("paste:")), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: Selector(("selectAll:")), keyEquivalent: "a")
        editItem.submenu = editMenu

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        NSApplication.shared.windowsMenu = windowMenu

        NSApplication.shared.mainMenu = main
    }

    @objc private func pasteSpam(_ sender: Any?) {
        app.pasteFromClipboard()
        app.section = .draft
        app.notify()
    }

    @objc private func showAboutPane(_ sender: Any?) {
        app.section = .about
        app.notify()
    }
}
