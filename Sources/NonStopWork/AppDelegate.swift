import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let session: Session
    private let settings: SettingsWindow
    private var item: NSStatusItem?
    private var quitRequested = false
    private var preparingQuit = false
    private var systemAwaitingReply = false

    init(session: Session, screenTimer: ScreenOffTimer) {
        self.session = session
        settings = SettingsWindow(session: session, screenTimer: screenTimer)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item = statusItem
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        settings.onClose = { NSApp.setActivationPolicy(.accessory) }
        session.onChange = { [weak self] in self?.refresh() }
        NSApp.mainMenu = applicationMenu()
        refresh()
        settings.present()
        Task { await session.recover() }
    }

    private func refresh() {
        let image = session.isRunning ? StatusIcon.on : StatusIcon.off
        if let button = item?.button, button.image !== image {
            let description = tr(session.isRunning ? "status.on" : "status.off")
            button.image = image
            button.toolTip = description
            button.setAccessibilityLabel(description)
        }
        settings.refresh()
        resumeQuitIfReady()
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            let y = sender.isFlipped ? sender.bounds.maxY + 2 : sender.bounds.minY - 2
            contextMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: sender)
        } else {
            settings.present()
        }
    }

    func contextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let power = menu.addItem(withTitle: tr("setting.awake"), action: #selector(SettingsWindow.togglePower), keyEquivalent: "")
        power.target = settings
        power.state = session.powerSwitchOn ? .on : .off
        power.isEnabled = session.canTogglePower
        let lidSleep = menu.addItem(withTitle: tr("setting.sleepOnClose"), action: #selector(SettingsWindow.toggleDisplaySleep), keyEquivalent: "")
        lidSleep.target = settings
        lidSleep.state = session.powerSwitchOn && session.sleepOnClose ? .on : .off
        lidSleep.isEnabled = session.canToggleDisplaySleep
        if session.displays.hasExternalDisplay {
            let external = menu.addItem(withTitle: tr("setting.external"), action: #selector(SettingsWindow.toggleExternal), keyEquivalent: "")
            external.target = settings
            external.state = session.powerSwitchOn && session.sleepExternal ? .on : .off
            external.isEnabled = session.canToggleExternal
        }
        menu.addItem(.separator())
        addSettingsAndQuit(to: menu)
        return menu
    }

    private func addSettingsAndQuit(to menu: NSMenu) {
        menu.addItem(withTitle: tr("action.settings"), action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: tr("action.quit"), action: #selector(requestQuit), keyEquivalent: "q").target = self
    }

    private func applicationMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu(title: tr("app.name"))
        let appItem = NSMenuItem()
        main.addItem(appItem)
        appItem.submenu = app
        addSettingsAndQuit(to: app)
        let window = NSMenu(title: tr("menu.window"))
        let windowItem = NSMenuItem(title: tr("menu.window"), action: nil, keyEquivalent: "")
        main.addItem(windowItem)
        windowItem.submenu = window
        window.addItem(withTitle: tr("action.close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return main
    }

    @objc func showSettings() { settings.present() }

    @objc private func requestQuit() {
        quitRequested = true
        resumeQuitIfReady()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.present()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if session.phase == .off && !session.hasPendingPowerRequest &&
            !session.displays.hasPendingWork { return .terminateNow }
        systemAwaitingReply = true
        quitRequested = true
        resumeQuitIfReady()
        return .terminateLater
    }

    private func resumeQuitIfReady() {
        guard quitRequested, !preparingQuit, !session.hasPendingPowerRequest else { return }
        switch session.phase {
        case .off, .on, .needsRecovery: break
        case .starting, .stopping, .recovering: return
        }
        preparingQuit = true
        Task {
            let ready = await session.prepareToQuit()
            quitRequested = false
            preparingQuit = false
            if !ready { settings.present() }
            if systemAwaitingReply {
                systemAwaitingReply = false
                NSApp.reply(toApplicationShouldTerminate: ready)
            } else if ready {
                NSApp.terminate(nil)
            }
        }
    }
}
