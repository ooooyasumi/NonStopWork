import AppKit

@MainActor
final class SettingsWindow: NSWindowController, NSWindowDelegate {
    private let session: Session
    private let screenTimer: ScreenOffTimer
    private let clock = NSTextField(labelWithString: "")
    private let screenCaption = NSTextField(labelWithString: tr("timer.lastScreenOff"))
    private let screenClock = NSTextField(labelWithString: "")
    private let awakeInterruption = NSTextField(labelWithString: tr("timer.sleepInterruption"))
    private let screenInterruption = NSTextField(labelWithString: tr("timer.sleepInterruption"))
    private let status = NSTextField(wrappingLabelWithString: "")
    private let retry = NSButton(title: tr("action.retry"), target: nil, action: nil)
    private let powerSwitch = NSSwitch()
    private let powerProgress = NSProgressIndicator()
    private let dimSwitch = NSSwitch()
    private let dimTitle = NSTextField(labelWithString: tr("setting.dim"))
    private let dimDetail = NSTextField(labelWithString: tr("setting.dimDetail"))
    private var clockTimer: Timer?
    private var progressDelay: Task<Void, Never>?
    var onClose: (() -> Void)?
    private static let width: CGFloat = 364
    private static let baseHeight: CGFloat = 200
    private static let inset: CGFloat = 22
    private static let timerGap: CGFloat = 16
    private static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 26, weight: .medium)
    private var showsDurations: Bool { session.powerSwitchOn || session.autoDim }

    init(session: Session, screenTimer: ScreenOffTimer) {
        self.session = session
        self.screenTimer = screenTimer
        let size = NSSize(width: Self.width, height: Self.baseHeight)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = tr("app.name")
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.fullScreenNone]
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.delegate = self
        window.tabbingMode = .disallowed
        buildContent()
        screenTimer.onChange = { [weak self] in self?.refreshTimers() }
        window.center()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func buildContent() {
        guard let root = window?.contentView else { return }
        clock.identifier = .init("elapsed")
        screenClock.identifier = .init("screenOffElapsed")
        awakeInterruption.identifier = .init("awakeInterruption")
        screenInterruption.identifier = .init("screenInterruption")
        for note in [awakeInterruption, screenInterruption] {
            note.font = .systemFont(ofSize: 11, weight: .medium)
            note.textColor = .secondaryLabelColor
            note.isHidden = true
            note.setAccessibilityElement(false)
        }
        let sinceEnabled = NSTextField(labelWithString: tr("timer.sinceEnabled"))
        let timers = NSStackView(views: [
            timerColumn(caption: sinceEnabled, value: clock, help: tr("timer.enableHelp")),
            timerColumn(caption: screenCaption, value: screenClock, help: tr("timer.screenHelp"))
        ])
        timers.orientation = .horizontal
        timers.alignment = .top
        timers.distribution = .fillEqually
        timers.spacing = Self.timerGap
        let rule = NSBox()
        rule.boxType = .separator

        let powerTitle = NSTextField(labelWithString: tr("setting.awake"))
        let upper = row(symbol: "power", title: powerTitle, detail: nil, control: powerSwitch)
        powerProgress.style = .spinning
        powerProgress.controlSize = .small
        powerProgress.isDisplayedWhenStopped = false
        powerProgress.setAccessibilityLabel(tr("power.updating"))
        powerProgress.translatesAutoresizingMaskIntoConstraints = false
        upper.addSubview(powerProgress)
        NSLayoutConstraint.activate([
            powerProgress.trailingAnchor.constraint(equalTo: powerSwitch.leadingAnchor, constant: -9),
            powerProgress.centerYAnchor.constraint(equalTo: powerSwitch.centerYAnchor)
        ])
        let lower = row(symbol: "macbook", title: dimTitle, detail: dimDetail, control: dimSwitch)
        powerSwitch.target = self
        powerSwitch.action = #selector(togglePower)
        powerSwitch.identifier = .init("keepAwake")
        powerSwitch.setAccessibilityLabel(tr("setting.awake"))
        powerSwitch.toolTip = tr("setting.awakeHelp")
        dimSwitch.target = self
        dimSwitch.action = #selector(toggleDimming)
        dimSwitch.identifier = .init("dimOnClose")
        dimSwitch.setAccessibilityLabel(tr("setting.dim"))
        dimSwitch.setAccessibilityHelp(tr("setting.dimDetail"))
        retry.bezelStyle = .rounded
        retry.controlSize = .small
        retry.target = self
        retry.action = #selector(retryRecovery)
        status.font = .systemFont(ofSize: 12)
        status.maximumNumberOfLines = 0
        status.setAccessibilityRole(.staticText)

        for view in [timers, awakeInterruption, screenInterruption, rule, upper, lower, status, retry] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            timers.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.inset),
            timers.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.inset),
            timers.topAnchor.constraint(equalTo: root.topAnchor, constant: 15),
            awakeInterruption.leadingAnchor.constraint(equalTo: clock.leadingAnchor),
            screenInterruption.leadingAnchor.constraint(equalTo: screenClock.leadingAnchor),
            awakeInterruption.topAnchor.constraint(equalTo: timers.bottomAnchor),
            screenInterruption.topAnchor.constraint(equalTo: timers.bottomAnchor),
            rule.leadingAnchor.constraint(equalTo: timers.leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: timers.trailingAnchor),
            rule.topAnchor.constraint(equalTo: timers.bottomAnchor, constant: 18),
            upper.leadingAnchor.constraint(equalTo: rule.leadingAnchor),
            upper.trailingAnchor.constraint(equalTo: rule.trailingAnchor),
            upper.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: 6),
            upper.heightAnchor.constraint(equalToConstant: 43),
            lower.leadingAnchor.constraint(equalTo: upper.leadingAnchor),
            lower.trailingAnchor.constraint(equalTo: upper.trailingAnchor),
            lower.topAnchor.constraint(equalTo: upper.bottomAnchor),
            lower.heightAnchor.constraint(equalToConstant: 48),
            status.leadingAnchor.constraint(equalTo: upper.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: upper.trailingAnchor),
            status.topAnchor.constraint(equalTo: lower.bottomAnchor, constant: 8),
            retry.leadingAnchor.constraint(equalTo: status.leadingAnchor),
            retry.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 5)
        ])
        window?.initialFirstResponder = powerSwitch
    }

    private func timerColumn(caption: NSTextField, value: NSTextField, help: String) -> NSStackView {
        caption.font = .systemFont(ofSize: 12, weight: .medium)
        caption.textColor = .secondaryLabelColor
        value.font = Self.timeFont
        value.setAccessibilityLabel(caption.stringValue)
        value.setAccessibilityHelp(help)
        value.toolTip = help
        let column = NSStackView(views: [caption, value])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 4
        return column
    }

    private func row(symbol: String, title: NSTextField, detail: NSTextField?, control: NSSwitch) -> NSView {
        let row = NSView()
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        icon.setAccessibilityElement(false)
        title.font = .systemFont(ofSize: 14, weight: .medium)
        let labels = NSStackView()
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 3
        labels.addArrangedSubview(title)
        if let detail {
            detail.font = .systemFont(ofSize: 12)
            detail.textColor = .secondaryLabelColor
            labels.addArrangedSubview(detail)
        }
        for view in [icon, labels, control] {
            view.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            labels.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: control.leadingAnchor, constant: -8),
            labels.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            control.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            control.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ])
        return row
    }

    func present() {
        screenTimer.refreshSleepHistory()
        NSApp.setActivationPolicy(.regular)
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        refresh()
    }

    func windowWillClose(_ notification: Notification) {
        clockTimer?.invalidate()
        clockTimer = nil
        showProgressIfNeeded(false)
        onClose?()
    }

    func refresh() {
        let phase = session.phase
        setPosition(of: powerSwitch, on: session.powerSwitchOn)
        setPosition(of: dimSwitch, on: session.autoDim)
        if powerSwitch.isEnabled != session.canTogglePower { powerSwitch.isEnabled = session.canTogglePower }
        if dimSwitch.isEnabled != session.canToggleDim {
            dimSwitch.isEnabled = session.canToggleDim
            dimTitle.textColor = dimSwitch.isEnabled ? .labelColor : .secondaryLabelColor
        }
        let help = session.dimming.hasLid ? tr("setting.dimHelp") : tr("brightness.noLid")
        if dimSwitch.toolTip != help { dimSwitch.toolTip = help }
        showProgressIfNeeded(window?.isVisible == true && (phase == .starting || phase == .stopping))
        refreshTimers()

        let message = phase == .recovering ? tr("power.restoring") : session.issue ?? session.dimming.issue
        let hideRetry = phase != .needsRecovery
        guard status.stringValue != (message ?? "") || status.isHidden != (message == nil)
                || retry.isHidden != hideRetry else { return }
        status.stringValue = message ?? ""
        status.isHidden = message == nil
        status.textColor = phase == .needsRecovery || session.issue != nil || session.dimming.issue != nil
            ? .systemRed : .secondaryLabelColor
        retry.isHidden = hideRetry
        resizeForMessage(message)
    }

    private func setPosition(of control: NSSwitch, on: Bool) {
        let position: NSControl.StateValue = on ? .on : .off
        // A clicked NSSwitch is already animating to its new state.
        guard control.state != position else { return }
        if window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            control.animator().state = position
        } else {
            control.state = position
        }
    }

    private func showProgressIfNeeded(_ busy: Bool) {
        if busy && progressDelay == nil {
            progressDelay = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
                self?.powerProgress.startAnimation(nil)
            }
        } else if !busy, let delay = progressDelay {
            delay.cancel()
            progressDelay = nil
            powerProgress.stopAnimation(nil)
        }
    }

    private func resizeForMessage(_ message: String?) {
        guard let window else { return }
        var height = Self.baseHeight
        if let message {
            let bounds = (message as NSString).boundingRect(
                with: NSSize(width: Self.width - 2 * Self.inset, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: status.font!])
            height += ceil(bounds.height) + 10
        }
        if !retry.isHidden { height += 28 }
        guard abs((window.contentView?.frame.height ?? 0) - height) > 0.5 else { return }
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.width, height: height))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true)
    }

    private func updateClocks() {
        let show = showsDurations
        let readings = [
            (clock, awakeInterruption, session.secondsSinceEnabled, screenTimer.interrupted(since: session.lastEnabledAt)),
            (screenClock, screenInterruption, screenTimer.seconds, screenTimer.interrupted)
        ]
        for (field, note, seconds, hadSleep) in readings {
            let time = show ? seconds.map(Session.formatted) : nil
            let hideNote = time == nil || !hadSleep
            let text = time ?? "--:--:--"
            let spoken = time.map { hideNote ? $0 : "\($0), \(note.stringValue)" }
                ?? tr(show ? "timer.noRecord" : "status.off")
            guard field.stringValue != text || note.isHidden != hideNote
                || (time == nil && field.accessibilityValueDescription() != spoken) else { continue }
            if field.stringValue.count != text.count {
                // Keep every hour digit visible even after a year between enable clicks.
                let space = (Self.width - 2 * Self.inset - Self.timerGap) / 2 - 5
                let natural = (text as NSString).size(withAttributes: [.font: Self.timeFont]).width
                let size = floor(Self.timeFont.pointSize * min(1, space / natural))
                field.font = .monospacedDigitSystemFont(ofSize: size, weight: .medium)
            }
            field.stringValue = text
            field.textColor = time == nil ? .secondaryLabelColor : .labelColor
            note.isHidden = hideNote
            field.setAccessibilityValueDescription(spoken)
        }
    }

    private func refreshTimers() {
        let caption = tr(screenTimer.isTiming ? "timer.currentScreenOff" : "timer.lastScreenOff")
        if screenCaption.stringValue != caption {
            screenCaption.stringValue = caption
            screenClock.setAccessibilityLabel(caption)
        }
        updateClocks()
        guard showsDurations, window?.isVisible == true, session.lastEnabledAt != nil || screenTimer.isTiming else {
            clockTimer?.invalidate()
            clockTimer = nil
            return
        }
        guard clockTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateClocks() }
        }
        timer.tolerance = 0.08
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    @objc func togglePower(_ sender: Any?) {
        let enabled = (sender as? NSSwitch).map { $0.state == .on } ?? !session.powerSwitchOn
        session.requestPower(enabled)
    }
    @objc func toggleDimming(_ sender: Any?) {
        let enabled = (sender as? NSSwitch).map { $0.state == .on } ?? !session.autoDim
        session.setAutoDim(enabled)
    }
    @objc private func retryRecovery() { Task { await session.recover() } }
}
