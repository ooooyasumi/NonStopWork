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
    private let powerSwitch = AwakeSwitch()
    private let powerProgress = NSProgressIndicator()
    private let lidSleepSwitch = AwakeSwitch()
    private let lidSleepTitle = NSTextField(labelWithString: tr("setting.sleepOnClose"))
    private let lidSleepDetail = NSTextField(labelWithString: tr("setting.sleepOnCloseDetail"))
    private let externalSwitch = AwakeSwitch()
    private let externalTitle = NSTextField(labelWithString: tr("setting.external"))
    private lazy var externalRow = row(symbol: "display", title: externalTitle, detail: nil, control: externalSwitch)
    private lazy var externalHeight = externalRow.heightAnchor.constraint(equalToConstant: 0)
    private var clockTimer: Timer?
    private var progressDelay: Task<Void, Never>?
    var onClose: (() -> Void)?
    private static let width: CGFloat = 392
    private static let baseHeight: CGFloat = 270
    private static let inset: CGFloat = 18
    private static let panelInset: CGFloat = 15
    private static let timerGap: CGFloat = 26
    private static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 26, weight: .medium)

    init(session: Session, screenTimer: ScreenOffTimer) {
        self.session = session
        self.screenTimer = screenTimer
        let size = NSSize(width: Self.width, height: Self.baseHeight)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = tr("app.name")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = SettingsPalette.canvas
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
        let header = brandHeader()
        let panel = TimerPanel()
        panel.setAccessibilityElement(false)
        clock.identifier = .init("elapsed")
        screenClock.identifier = .init("screenOffElapsed")
        awakeInterruption.identifier = .init("awakeInterruption")
        screenInterruption.identifier = .init("screenInterruption")
        for note in [awakeInterruption, screenInterruption] {
            note.font = .systemFont(ofSize: 11, weight: .medium)
            note.textColor = SettingsPalette.warning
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
        let upper = row(symbol: "bolt.fill", title: powerTitle, detail: nil, control: powerSwitch)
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
        let lower = row(symbol: "macbook", title: lidSleepTitle, detail: lidSleepDetail, control: lidSleepSwitch)
        let externalRule = NSBox()
        externalRule.boxType = .separator
        externalRule.translatesAutoresizingMaskIntoConstraints = false
        externalRow.addSubview(externalRule)
        powerSwitch.target = self
        powerSwitch.action = #selector(togglePower)
        powerSwitch.identifier = .init("keepAwake")
        powerSwitch.setAccessibilityLabel(tr("setting.awake"))
        powerSwitch.toolTip = tr("setting.awakeHelp")
        lidSleepSwitch.target = self
        lidSleepSwitch.action = #selector(toggleDisplaySleep)
        lidSleepSwitch.identifier = .init("dimOnClose")
        lidSleepSwitch.setAccessibilityLabel(tr("setting.sleepOnClose"))
        lidSleepSwitch.setAccessibilityHelp(tr("setting.sleepOnCloseDetail"))
        externalSwitch.target = self
        externalSwitch.action = #selector(toggleExternal)
        externalSwitch.identifier = .init("sleepExternalOnClose")
        externalSwitch.setAccessibilityLabel(tr("setting.external"))
        externalSwitch.setAccessibilityHelp(tr("setting.externalHelp"))
        externalSwitch.toolTip = tr("setting.externalHelp")
        retry.bezelStyle = .rounded
        retry.controlSize = .small
        retry.target = self
        retry.action = #selector(retryRecovery)
        status.font = .systemFont(ofSize: 12)
        status.maximumNumberOfLines = 0
        status.setAccessibilityRole(.staticText)

        for view in [header, panel, timers, awakeInterruption, screenInterruption, rule, upper, lower, externalRow, status, retry] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.inset),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.inset),
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 1),
            header.heightAnchor.constraint(equalToConstant: 45),
            panel.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            panel.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            panel.heightAnchor.constraint(equalToConstant: 84),
            timers.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: Self.panelInset),
            timers.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -Self.panelInset),
            timers.topAnchor.constraint(equalTo: panel.topAnchor, constant: 10),
            awakeInterruption.leadingAnchor.constraint(equalTo: clock.leadingAnchor),
            screenInterruption.leadingAnchor.constraint(equalTo: screenClock.leadingAnchor),
            awakeInterruption.topAnchor.constraint(equalTo: timers.bottomAnchor),
            screenInterruption.topAnchor.constraint(equalTo: timers.bottomAnchor),
            upper.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 4),
            upper.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -4),
            upper.topAnchor.constraint(equalTo: panel.bottomAnchor, constant: 10),
            upper.heightAnchor.constraint(equalToConstant: 45),
            rule.leadingAnchor.constraint(equalTo: upper.leadingAnchor, constant: 39),
            rule.trailingAnchor.constraint(equalTo: upper.trailingAnchor),
            rule.topAnchor.constraint(equalTo: upper.bottomAnchor, constant: 1),
            lower.leadingAnchor.constraint(equalTo: upper.leadingAnchor),
            lower.trailingAnchor.constraint(equalTo: upper.trailingAnchor),
            lower.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: 3),
            lower.heightAnchor.constraint(equalToConstant: 52),
            externalRow.leadingAnchor.constraint(equalTo: lower.leadingAnchor),
            externalRow.trailingAnchor.constraint(equalTo: lower.trailingAnchor),
            externalRow.topAnchor.constraint(equalTo: lower.bottomAnchor),
            externalHeight,
            externalRule.leadingAnchor.constraint(equalTo: rule.leadingAnchor),
            externalRule.trailingAnchor.constraint(equalTo: rule.trailingAnchor),
            externalRule.topAnchor.constraint(equalTo: externalRow.topAnchor),
            status.leadingAnchor.constraint(equalTo: upper.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: upper.trailingAnchor),
            status.topAnchor.constraint(equalTo: externalRow.bottomAnchor, constant: 8),
            retry.leadingAnchor.constraint(equalTo: status.leadingAnchor),
            retry.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 5)
        ])
        window?.initialFirstResponder = powerSwitch
    }

    private func brandHeader() -> NSView {
        let header = NSView()
        let icon = NSImageView()
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") {
            icon.image = NSImage(contentsOf: url)
        } else {
            icon.image = NSImage(systemSymbolName: "wifi", accessibilityDescription: nil)
            icon.contentTintColor = SettingsPalette.accent
        }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        let name = NSTextField(labelWithString: tr("app.name"))
        name.font = .systemFont(ofSize: 21, weight: .semibold)
        name.textColor = SettingsPalette.text
        let names = NSStackView(views: [name])
        names.orientation = .vertical
        names.alignment = .leading
        names.spacing = 0
        if name.stringValue != "NonStopWork" {
            let english = NSTextField(labelWithString: "NonStopWork")
            english.font = .systemFont(ofSize: 11, weight: .medium)
            english.textColor = SettingsPalette.secondary
            names.addArrangedSubview(english)
        }
        for view in [icon, names] {
            view.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: -3),
            icon.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 48),
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            names.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            names.centerYAnchor.constraint(equalTo: header.centerYAnchor)
        ])
        return header
    }

    private func timerColumn(caption: NSTextField, value: NSTextField, help: String) -> NSStackView {
        caption.font = .systemFont(ofSize: 12, weight: .medium)
        caption.textColor = SettingsPalette.secondary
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

    private func row(symbol: String, title: NSTextField, detail: NSTextField?, control: AwakeSwitch) -> NSView {
        let row = NSView()
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        icon.contentTintColor = SettingsPalette.accent
        icon.setAccessibilityElement(false)
        title.font = .systemFont(ofSize: 14, weight: .medium)
        title.textColor = SettingsPalette.text
        let labels = NSStackView()
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 3
        labels.addArrangedSubview(title)
        if let detail {
            detail.font = .systemFont(ofSize: 12)
            detail.textColor = SettingsPalette.secondary
            labels.addArrangedSubview(detail)
        }
        for view in [icon, labels, control] {
            view.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            icon.widthAnchor.constraint(equalToConstant: 27),
            icon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            labels.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: control.leadingAnchor, constant: -8),
            labels.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            control.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            control.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            control.widthAnchor.constraint(equalToConstant: AwakeSwitch.faceSize.width),
            control.heightAnchor.constraint(equalToConstant: AwakeSwitch.faceSize.height)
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
        if powerSwitch.isEnabled != session.canTogglePower { powerSwitch.isEnabled = session.canTogglePower }
        if lidSleepSwitch.isEnabled != session.canToggleDisplaySleep {
            lidSleepSwitch.isEnabled = session.canToggleDisplaySleep
            lidSleepTitle.textColor = lidSleepSwitch.isEnabled ? SettingsPalette.text : SettingsPalette.muted
            lidSleepDetail.textColor = lidSleepSwitch.isEnabled ? SettingsPalette.secondary : SettingsPalette.muted
        }
        powerSwitch.show(on: session.powerSwitchOn)
        lidSleepSwitch.show(on: session.powerSwitchOn && session.sleepOnClose)
        let rowHeight: CGFloat = session.displays.hasExternalDisplay ? 44 : 0
        let topologyChanged = externalHeight.constant != rowHeight
        externalRow.isHidden = !session.displays.hasExternalDisplay
        if topologyChanged { externalHeight.constant = rowHeight }
        externalSwitch.isEnabled = session.canToggleExternal
        externalTitle.textColor = externalSwitch.isEnabled ? SettingsPalette.text : SettingsPalette.muted
        externalSwitch.show(on: session.powerSwitchOn && session.sleepExternal)
        let help = session.displays.hasLid ? tr("setting.sleepOnCloseHelp") : tr("display.noLid")
        if lidSleepSwitch.toolTip != help { lidSleepSwitch.toolTip = help }
        showProgressIfNeeded(window?.isVisible == true && (phase == .starting || phase == .stopping))
        refreshTimers()

        let message = phase == .recovering ? tr("power.restoring") : session.issue ?? session.displays.issue
        let hideRetry = phase != .needsRecovery
        guard topologyChanged || status.stringValue != (message ?? "") || status.isHidden != (message == nil)
                || retry.isHidden != hideRetry else { return }
        status.stringValue = message ?? ""
        status.isHidden = message == nil
        status.textColor = phase == .recovering ? .secondaryLabelColor : .systemRed
        retry.isHidden = hideRetry
        resizeForMessage(message)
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
        var height = Self.baseHeight + externalHeight.constant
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
        let show = session.powerSwitchOn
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
                let space = (Self.width - 2 * (Self.inset + Self.panelInset) - Self.timerGap) / 2 - 4
                let natural = (text as NSString).size(withAttributes: [.font: Self.timeFont]).width
                let size = floor(Self.timeFont.pointSize * min(1, space / natural))
                field.font = .monospacedDigitSystemFont(ofSize: size, weight: .medium)
            }
            field.stringValue = text
            field.textColor = time == nil ? SettingsPalette.dimDigits : SettingsPalette.digits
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
        guard session.powerSwitchOn, window?.isVisible == true, session.lastEnabledAt != nil || screenTimer.isTiming else {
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
    @objc func toggleDisplaySleep(_ sender: Any?) {
        let enabled = (sender as? NSSwitch).map { $0.state == .on } ?? !session.sleepOnClose
        session.setSleepOnClose(enabled)
    }
    @objc func toggleExternal(_ sender: Any?) {
        let enabled = (sender as? NSSwitch).map { $0.state == .on } ?? !session.sleepExternal
        session.setSleepExternal(enabled)
    }
    @objc private func retryRecovery() { Task { await session.recover() } }
}
