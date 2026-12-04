import AppKit
import Combine
import Foundation
import Testing
@testable import NonStopWork

@MainActor
private final class TestPower: PowerSettings {
    var disabled = false
    var writes = [Bool]()
    var refuse = false
    var failAfterWrite = false
    var willWrite: ((Bool) -> Void)?
    var pause = false
    var waiting: CheckedContinuation<Void, Never>?
    func sleepDisabled() async throws -> Bool { disabled }
    func setSleepDisabled(_ value: Bool) async throws {
        willWrite?(value)
        writes.append(value)
        if pause { await withCheckedContinuation { waiting = $0 } }
        if refuse { throw PowerError.authorizationCancelled }
        disabled = value
        if failAfterWrite { throw PowerError.unreadable }
    }
}

@MainActor
private final class TestAssertion: IdleAssertion {
    var onUnexpectedExit: (() -> Void)?
    var running = false
    var cannotStart = false
    func start() throws {
        if cannotStart { throw PowerError.helperStopped }
        running = true
    }
    func stop() { running = false }
}

@MainActor
final class TestLid: LidSensing {
    let changes = PassthroughSubject<Void, Never>()
    var isClosed: Bool? = false {
        didSet { changes.send(()) }
    }
}

private final class TestPanel: PanelBrightness {
    var level: Float? = 0.625
    var writable = true
    var writes = [Float]()
    var willWrite: ((Float) -> Void)?
    func read() -> Float? { level }
    func write(_ value: Float) -> Bool {
        willWrite?(value)
        guard writable else { return false }
        writes.append(value)
        level = value
        return true
    }
}

@MainActor
private final class TestExternalDisplays: ExternalDisplayControl {
    private let events = PassthroughSubject<Void, Never>()
    var connectedIDs: Set<CGDirectDisplayID>? = [] { didSet { events.send(()) } }
    var changes: AnyPublisher<Void, Never> { events.eraseToAnyPublisher() }
    var holding = false
    var sleepCount = 0
    var wakeCount = 0
    var nextResult = DisplaySleepResult.requested
    var pause = false
    var waiting: CheckedContinuation<Void, Never>?
    func preventIdleDisplaySleep(_ prevent: Bool) { holding = prevent }
    func sleepDisplays() async -> DisplaySleepResult {
        #expect(!holding)
        sleepCount += 1
        if pause { await withCheckedContinuation { waiting = $0 } }
        return nextResult
    }
    func wakeDisplays() { wakeCount += 1 }
}

@MainActor
private final class Rig {
    let domain = "NonStopWork.Tests." + UUID().uuidString
    let defaults: UserDefaults
    let power = TestPower()
    let assertion = TestAssertion()
    let lid = TestLid()
    let panel = TestPanel()
    let monitors = TestExternalDisplays()
    var now: TimeInterval = 100
    lazy var dimming = LidDimming(lid: lid, panel: panel, defaults: defaults)
    lazy var external = ExternalDisplaySleep(lid: lid, hardware: monitors, settleDelay: .zero)
    lazy var session = Session(power: power, assertion: assertion, dimming: dimming, external: external, defaults: defaults,
                               now: { [unowned self] in Date(timeIntervalSinceReferenceDate: self.now) })
    init() { defaults = UserDefaults(suiteName: domain)! }
    deinit { defaults.removePersistentDomain(forName: domain) }
}

@Suite @MainActor
struct SessionTests {
    @Test func externalDisplayLidBehaviorForEverySwitchCombination() async {
        for awake in [false, true] {
            for dim in [false, true] {
                for external in [false, true] {
                    let r = Rig()
                    r.monitors.connectedIDs = [7]
                    r.defaults.set(dim, forKey: "autoDimOnClose")
                    r.defaults.set(external, forKey: "sleepExternalOnClose")
                    let session = r.session
                    if awake { await session.start() }
                    r.lid.isClosed = true
                    r.lid.changes.send(())
                    await r.dimming.waitUntilSettled()
                    await r.external.waitUntilSettled()
                    let sleep = awake && dim && external
                    #expect(r.monitors.sleepCount == (sleep ? 1 : 0))
                    #expect(r.monitors.holding == (awake && !sleep))
                    #expect(r.panel.level == (awake && dim ? 0 : 0.625))
                    #expect(r.power.disabled == awake && r.assertion.running == awake)
                    r.lid.isClosed = false
                    await r.dimming.waitUntilSettled()
                    #expect(r.monitors.wakeCount == (sleep ? 1 : 0) && r.panel.level == 0.625)
                    #expect(await session.prepareToQuit())
                    #expect(!r.monitors.holding)
                }
            }
        }
    }

    @Test func hotPlugShowsOneSettingAndKeepsTheChoiceAcrossRelaunch() async throws {
        _ = NSApplication.shared
        let r = Rig()
        let screen = ScreenOffTimer(lid: r.lid, defaults: r.defaults, notifications: NotificationCenter(),
                                    screenIsAsleep: { false }, lastSystemSleep: { nil })
        let settings = SettingsWindow(session: r.session, screenTimer: screen)
        let delegate = AppDelegate(session: r.session, screenTimer: screen)
        r.session.onChange = { [weak settings] in settings?.refresh() }
        let window = try #require(settings.window)
        func controls(_ view: NSView) -> [NSSwitch] {
            ([view as? NSSwitch].compactMap { $0 }) + view.subviews.flatMap(controls)
        }
        let switches = controls(try #require(window.contentView))
        let external = try #require(switches.first { $0.identifier?.rawValue == "sleepExternalOnClose" })
        let dim = try #require(switches.first { $0.identifier?.rawValue == "dimOnClose" })
        let title = tr("setting.external"), height = window.frame.height
        #expect(external.isHiddenOrHasHiddenAncestor && delegate.contextMenu().item(withTitle: title) == nil)
        r.monitors.connectedIDs = [7]
        #expect(!external.isHiddenOrHasHiddenAncestor && window.frame.height > height)
        #expect(!external.isEnabled && external.state == .off && !external.accessibilityPerformPress())
        #expect(delegate.contextMenu().item(withTitle: title)?.isEnabled == false)
        await r.session.start()
        #expect(!r.session.sleepExternal && external.isEnabled && external.state == .off)
        #expect(dim.accessibilityPerformPress() && external.accessibilityPerformPress())
        #expect(delegate.contextMenu().item(withTitle: title)?.state == .on)
        r.monitors.connectedIDs = []
        r.session.setSleepExternal(false)
        #expect(external.isHiddenOrHasHiddenAncestor && window.frame.height == height && r.session.sleepExternal)
        r.monitors.connectedIDs = [9]
        #expect(external.isEnabled && external.state == .on)
        #expect(await r.session.stop())
        #expect(dim.state == .off && external.state == .off && !dim.isEnabled && !external.isEnabled)
        let next = Session(power: r.power, assertion: r.assertion, dimming: r.dimming, external: r.external, defaults: r.defaults)
        #expect(next.autoDim && next.sleepExternal && !next.canToggleExternal)
        await next.start()
        #expect(next.canToggleExternal && next.sleepExternal)
    }

    @Test func monitorChangesWhileClosedOnlySleepNewlyConnectedDisplays() async {
        let r = Rig()
        r.monitors.connectedIDs = [7]
        await r.session.start()
        r.session.setAutoDim(true)
        r.session.setSleepExternal(true)
        r.monitors.connectedIDs = []
        r.lid.isClosed = true
        await r.external.waitUntilSettled()
        #expect(r.monitors.sleepCount == 0)
        r.monitors.connectedIDs = [9]
        await r.external.waitUntilSettled()
        r.monitors.connectedIDs = nil
        r.monitors.connectedIDs = [9]
        r.lid.isClosed = nil
        r.lid.isClosed = true
        await r.external.waitUntilSettled()
        #expect(r.monitors.sleepCount == 1 && r.monitors.wakeCount == 0)
        r.monitors.connectedIDs = [9, 10]
        await r.external.waitUntilSettled()
        r.monitors.connectedIDs = [10]
        await r.external.waitUntilSettled()
        #expect(r.monitors.sleepCount == 2)
        r.monitors.connectedIDs = []
        r.lid.isClosed = false
        #expect(r.monitors.wakeCount == 0)
    }

    @Test func externalSleepFinishesInOrderAndOnlyWakesAnOwnedSleep() async {
        let r = Rig()
        r.monitors.connectedIDs = [7]
        await r.session.start()
        r.session.setAutoDim(true)
        r.session.setSleepExternal(true)
        r.monitors.pause = true
        r.lid.isClosed = true
        while r.monitors.waiting == nil { await Task.yield() }
        r.lid.isClosed = false
        r.monitors.pause = false
        r.monitors.waiting?.resume()
        await r.external.waitUntilSettled()
        #expect(r.monitors.sleepCount == 1 && r.monitors.wakeCount == 1)
        for result in [DisplaySleepResult.alreadyAsleep, .failed] {
            r.monitors.nextResult = result
            r.lid.isClosed = true
            await r.external.waitUntilSettled()
            #expect((r.external.issue != nil) == (result == .failed))
            r.lid.isClosed = false
            #expect(r.external.issue == nil && r.monitors.wakeCount == 1)
        }
        r.monitors.nextResult = .requested
        r.lid.isClosed = true
        await r.external.waitUntilSettled()
        #expect(await r.session.stop())
        r.lid.isClosed = false
        #expect(r.monitors.wakeCount == 1 && !r.monitors.holding && r.session.sleepExternal)
    }

    @Test func rapidReopenOrDisarmCancelsAnUnsentExternalSleep() async {
        let r = Rig()
        r.monitors.connectedIDs = [7]
        await r.session.start()
        r.session.setAutoDim(true)
        r.session.setSleepExternal(true)
        r.lid.isClosed = true
        r.lid.isClosed = false
        await r.external.waitUntilSettled()
        #expect(r.monitors.sleepCount == 0 && r.monitors.wakeCount == 0)
        r.lid.isClosed = true
        r.session.setAutoDim(false)
        await r.external.waitUntilSettled()
        #expect(r.monitors.sleepCount == 0 && r.monitors.holding && r.session.sleepExternal)
        r.session.setAutoDim(true)
        await r.external.waitUntilSettled()
        r.session.setSleepExternal(false)
        #expect(r.monitors.sleepCount == 1 && r.monitors.wakeCount == 1 && r.monitors.holding)
    }

    @Test func readsSystemOverrideAndFactoryDefault() throws {
        #expect(try MacPowerSettings.parseSleepDisabled("System-wide power settings:\n SleepDisabled\t\t1"))
        #expect(try !MacPowerSettings.parseSleepDisabled(" SleepDisabled  0\nCurrently in use:"))
        #expect(try !MacPowerSettings.parseSleepDisabled("Currently in use:\n sleep 1"))
        #expect(throws: PowerError.self) { try MacPowerSettings.parseSleepDisabled("SleepDisabled ?") }
        #expect(throws: PowerError.self) { try MacPowerSettings.parseSleepDisabled("unavailable") }
    }

    @Test func elapsedSinceLastEnableContinuesWhenOffAndAcrossRelaunch() async {
        let r = Rig()
        r.defaults.set(795, forKey: "lastDuration") // Older builds stored only the length of a finished session.
        #expect(r.session.secondsSinceEnabled == nil)
        await r.session.start()
        #expect(r.session.isRunning && r.assertion.running && r.power.disabled)
        r.now += 101 * 3600 + 62
        #expect(r.session.secondsSinceEnabled.map(Session.formatted) == "101:01:02")
        #expect(await r.session.stop())
        r.now += 100
        #expect(r.session.secondsSinceEnabled == 101 * 3600 + 162)
        #expect(!r.assertion.running && !r.power.disabled)
        #expect(r.power.writes == [true, false])
        let next = Session(power: r.power, assertion: r.assertion, dimming: r.dimming, external: r.external, defaults: r.defaults,
                           now: { Date(timeIntervalSinceReferenceDate: r.now) })
        #expect(!next.isRunning && next.secondsSinceEnabled == r.session.secondsSinceEnabled)
        r.power.refuse = true
        await next.start()
        #expect(next.secondsSinceEnabled == 101 * 3600 + 162)
        r.power.refuse = false
        await next.start()
        #expect(next.secondsSinceEnabled == 0)
    }

    @Test func quitAndExplicitOffRestoreOnlyTheOwnedPowerSetting() async {
        let r = Rig()
        r.power.disabled = true
        await r.session.start()
        #expect(await r.session.prepareToQuit())
        #expect(r.power.disabled && r.power.writes.isEmpty && !r.assertion.running)
        await r.session.start()
        #expect(await r.session.stop())
        #expect(r.power.disabled && r.power.writes.isEmpty)
        r.power.disabled = false
        await r.session.start()
        #expect(await r.session.stop())
        #expect(r.power.writes == [true, false])
        #expect(await r.session.prepareToQuit())
        #expect(!r.power.disabled)
    }

    @Test func cancelledStartAndHelperFailureLeaveNoOwnedSettings() async {
        let r = Rig()
        r.assertion.cannotStart = true
        await r.session.start()
        #expect(r.session.phase == .off && r.power.writes.isEmpty)
        r.assertion.cannotStart = false
        r.power.refuse = true
        await r.session.start()
        #expect(r.session.phase == .off && !r.assertion.running && !r.power.disabled)
        #expect(r.session.issue != nil)
        #expect(r.defaults.object(forKey: "sleepSettingToRestore") == nil)
    }

    @Test func stopRecognizesAWriteThatSucceededBeforeAnError() async {
        let r = Rig()
        await r.session.start()
        r.power.failAfterWrite = true
        #expect(await r.session.stop())
        #expect(!r.power.disabled && !r.assertion.running && r.session.phase == .off)
    }

    @Test func quitRespectsExternalChangesToAPreexistingOverride() async {
        let r = Rig()
        r.power.disabled = true
        await r.session.start()
        r.power.disabled = false
        #expect(await r.session.prepareToQuit())
        #expect(!r.power.disabled && r.power.writes.isEmpty)
    }

    @Test func cancelledStopKeepsSessionAndAssertionUntilRetry() async {
        let r = Rig()
        await r.session.start()
        r.session.setAutoDim(true)
        r.lid.isClosed = true
        await r.dimming.waitUntilSettled()
        r.power.refuse = true
        #expect(await !r.session.prepareToQuit())
        await r.dimming.waitUntilSettled()
        #expect(r.session.phase == .on && r.assertion.running && r.panel.level == 0)
        r.power.refuse = false
        #expect(await r.session.prepareToQuit())
        #expect(r.panel.level == 0.625 && !r.power.disabled && !r.assertion.running)
    }

    @Test func interruptedPersistentWriteCanBeRecoveredOnNextLaunch() async {
        let r = Rig()
        r.power.failAfterWrite = true
        await r.session.start()
        #expect(r.session.phase == .needsRecovery && r.power.disabled && !r.assertion.running)
        let next = Session(power: r.power, assertion: r.assertion, dimming: r.dimming, external: r.external, defaults: r.defaults)
        r.power.failAfterWrite = false
        await next.recover()
        #expect(next.phase == .off && !r.power.disabled)
        #expect(r.defaults.object(forKey: "sleepSettingToRestore") == nil)
    }

    @Test func duplicateClicksDuringAuthorizationDoNotStartAnotherSession() async {
        let r = Rig()
        r.power.pause = true
        let start = Task { await r.session.start() }
        while r.power.waiting == nil { await Task.yield() }
        r.now += 31
        await r.session.start()
        #expect(await !r.session.stop())
        #expect(r.power.writes == [true] && r.session.phase == .starting)
        r.power.waiting?.resume()
        await start.value
        #expect(r.session.phase == .on && r.session.secondsSinceEnabled == 31)
    }

    @Test func replacesUnexpectedlyLostCaffeinate() async {
        let r = Rig()
        await r.session.start()
        r.assertion.running = false
        r.assertion.onUnexpectedExit?()
        #expect(r.assertion.running && r.session.phase == .on)
    }

    @Test func quickPowerClicksKeepTheRequestedPositionAndSerializeWrites() async {
        let r = Rig()
        r.power.pause = true
        r.session.requestPower(true)
        #expect(r.session.powerSwitchOn)
        while r.power.waiting == nil { await Task.yield() }
        r.session.requestPower(false)
        r.session.requestPower(true)
        r.session.requestPower(false)
        #expect(!r.session.powerSwitchOn && r.session.canTogglePower && r.session.phase == .starting)
        r.power.pause = false
        r.power.waiting?.resume()
        await r.session.waitForPowerChange()
        #expect(r.session.phase == .off && r.power.writes == [true, false] && !r.assertion.running)

        await r.session.start()
        r.power.pause = true
        r.power.waiting = nil
        r.session.requestPower(false)
        while r.power.waiting == nil { await Task.yield() }
        r.now += 15
        r.session.requestPower(true)
        #expect(r.session.powerSwitchOn && r.session.phase == .stopping)
        r.now += 4
        r.power.pause = false
        r.power.waiting?.resume()
        await r.session.waitForPowerChange()
        #expect(r.session.phase == .on && r.session.secondsSinceEnabled == 4)
        #expect(r.power.writes == [true, false, true, false, true] && r.assertion.running)
    }

    @Test func nativeSwitchKeepsItsPositionAndWindowHeightDuringWrites() async throws {
        _ = NSApplication.shared
        let r = Rig()
        let screen = ScreenOffTimer(lid: r.lid, defaults: r.defaults, notifications: NotificationCenter(),
                                    screenIsAsleep: { false })
        let settings = SettingsWindow(session: r.session, screenTimer: screen)
        let window = try #require(settings.window)
        let control = try #require(window.initialFirstResponder as? NSSwitch)
        r.session.onChange = { [weak settings] in settings?.refresh() }
        let height = window.frame.height
        for enabled in [true, false] {
            r.power.pause = true
            r.power.waiting = nil
            control.performClick(nil)
            while r.session.hasPendingPowerRequest && r.power.waiting == nil { await Task.yield() }
            let write = try #require(r.power.waiting)
            #expect(control.state == (enabled ? .on : .off) && control.isEnabled)
            #expect(window.frame.height == height)
            write.resume()
            await r.session.waitForPowerChange()
            #expect(r.session.isRunning == enabled && window.frame.height == height)
        }
    }

    @Test func cancelledToggleReturnsToConfirmedPositionWithoutRetrying() async {
        let r = Rig()
        r.power.refuse = true
        r.session.requestPower(true)
        await r.session.waitForPowerChange()
        #expect(!r.session.powerSwitchOn && r.power.writes == [true] && r.session.issue != nil)
        r.power.refuse = false
        await r.session.start()
        r.power.refuse = true
        r.session.requestPower(false)
        await r.session.waitForPowerChange()
        #expect(r.session.powerSwitchOn && r.power.writes == [true, true, false] && r.session.issue != nil)
    }

    @Test func accessibleSwitchPressTogglesTheSessionExactlyOnce() async throws {
        _ = NSApplication.shared
        let r = Rig()
        let screen = ScreenOffTimer(lid: r.lid, defaults: r.defaults, notifications: NotificationCenter(),
                                    screenIsAsleep: { false }, lastSystemSleep: { nil })
        let settings = SettingsWindow(session: r.session, screenTimer: screen)
        let power = try #require(settings.window?.initialFirstResponder as? NSSwitch)
        r.session.onChange = { [weak settings] in settings?.refresh() }
        #expect(power.accessibilityPerformPress())
        await r.session.waitForPowerChange()
        #expect(r.session.isRunning && power.state == .on)
        #expect(power.accessibilityPerformPress())
        await r.session.waitForPowerChange()
        #expect(!r.session.isRunning && power.state == .off && r.power.writes == [true, false])
        power.isEnabled = false
        #expect(!power.accessibilityPerformPress())
        #expect(!r.session.hasPendingPowerRequest)
    }

    @Test func keepAwakeControlsBothTimerReadoutsAndInterruptionNotes() async throws {
        _ = NSApplication.shared
        let r = Rig()
        r.defaults.set(Date(timeIntervalSinceReferenceDate: 90), forKey: "lastEnabledAt")
        r.defaults.set(52, forKey: "lastScreenOffSeconds")
        r.defaults.set(true, forKey: "autoDimOnClose")
        var instant = ContinuousClock.now
        let events = NotificationCenter()
        let screen = ScreenOffTimer(lid: r.lid, defaults: r.defaults, notifications: events,
                                    screenIsAsleep: { false }, now: { instant },
                                    wallNow: { Date(timeIntervalSinceReferenceDate: r.now) },
                                    lastSystemSleep: { nil })
        let settings = SettingsWindow(session: r.session, screenTimer: screen)
        r.session.onChange = { [weak settings] in settings?.refresh() }
        let root = try #require(settings.window?.contentView)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let fields = descendants(root).compactMap { $0 as? NSTextField }
        func field(_ id: String) throws -> NSTextField {
            try #require(fields.first { $0.identifier?.rawValue == id })
        }
        let elapsed = try field("elapsed"), dark = try field("screenOffElapsed")
        let awakeNote = try field("awakeInterruption"), darkNote = try field("screenInterruption")
        #expect(!r.session.powerSwitchOn && r.session.autoDim)
        #expect(elapsed.stringValue == "--:--:--" && dark.stringValue == "--:--:--")
        #expect(awakeNote.isHidden && darkNote.isHidden)
        await r.session.start()
        #expect(elapsed.stringValue == "00:00:00" && dark.stringValue == "00:00:52")
        #expect(awakeNote.isHidden && darkNote.isHidden)
        r.now += 3
        events.post(name: NSWorkspace.willSleepNotification, object: nil)
        instant = instant.advanced(by: .seconds(2))
        r.now += 2
        events.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(elapsed.stringValue == "00:00:05" && dark.stringValue == "00:00:02")
        #expect(!awakeNote.isHidden && !darkNote.isHidden)
        #expect(elapsed.accessibilityValueDescription()?.contains(awakeNote.stringValue) == true)

        r.session.setAutoDim(false)
        settings.window?.performClose(nil)
        await r.session.stop()
        settings.refresh()
        #expect(elapsed.stringValue == "--:--:--" && dark.stringValue == "--:--:--")
        #expect(awakeNote.isHidden && darkNote.isHidden && screen.seconds == 2 && screen.interrupted)
        r.now += 1
        await r.session.start()
        #expect(elapsed.stringValue == "00:00:00" && awakeNote.isHidden)
        #expect(dark.stringValue == "00:00:02" && !darkNote.isHidden)
        r.session.setAutoDim(true)
        #expect(!darkNote.isHidden)
        let power = try #require(settings.window?.initialFirstResponder as? NSSwitch)
        #expect(power.accessibilityPerformPress())
        #expect(!r.session.powerSwitchOn && r.session.autoDim)
        #expect(elapsed.stringValue == "--:--:--" && dark.stringValue == "--:--:--")
        #expect(awakeNote.isHidden && darkNote.isHidden)
        await r.session.waitForPowerChange()
        #expect(r.session.phase == .off && r.session.autoDim)
        #expect(elapsed.stringValue == "--:--:--" && dark.stringValue == "--:--:--")
        #expect(elapsed.accessibilityValueDescription() == tr("status.off"))
        #expect(dark.accessibilityValueDescription() == tr("status.off"))
        #expect(screen.seconds == 2 && screen.interrupted)
    }

    @Test func lidEdgesRestoreTheMostRecentOpenLevelOnlyOnce() async {
        let r = Rig()
        r.session.setAutoDim(true)
        #expect(!r.session.autoDim)
        await r.session.start()
        r.session.setAutoDim(true)
        await r.dimming.waitUntilSettled()
        r.panel.level = 0.37
        r.dimming.reconcile()
        await r.dimming.waitUntilSettled()
        r.panel.level = 0 // The OS blanked the panel before delivering the close edge.
        r.lid.isClosed = true
        r.dimming.reconcile()
        await r.dimming.waitUntilSettled()
        r.lid.isClosed = nil
        await r.dimming.waitUntilSettled()
        #expect(r.panel.writes == [0] && r.dimming.hasPendingRestore)
        r.lid.isClosed = false
        await r.dimming.waitUntilSettled()
        #expect(r.panel.writes == [0, 0.37] && !r.dimming.hasPendingRestore)
        r.panel.level = 0.81
        r.lid.isClosed = true
        await r.dimming.waitUntilSettled()
        r.session.setAutoDim(false)
        await r.dimming.waitUntilSettled()
        #expect(r.panel.writes == [0, 0.37, 0, 0.81])
    }

    @Test func failedRestoreIsRetriedEvenWithAutomaticDimmingOff() async {
        let r = Rig()
        await r.session.start()
        r.session.setAutoDim(true)
        r.lid.isClosed = true
        await r.dimming.waitUntilSettled()
        r.panel.writable = false
        r.session.setAutoDim(false)
        await r.dimming.waitUntilSettled()
        #expect(r.dimming.hasPendingRestore && r.dimming.issue != nil)
        #expect(await !r.session.prepareToQuit())
        r.panel.writable = true
        r.lid.isClosed = false
        await r.dimming.waitUntilSettled()
        #expect(r.panel.level == 0.625 && !r.dimming.hasPendingRestore)
        #expect(await r.session.prepareToQuit())
    }

    @Test func savedBrightnessSurvivesRelaunchIncludingAZeroLevel() async {
        let r = Rig()
        r.panel.level = 0
        r.dimming.setEnabled(true)
        r.lid.isClosed = true
        await r.dimming.waitUntilSettled()
        #expect(r.dimming.hasPendingRestore)
        let next = LidDimming(lid: TestLid(), panel: r.panel, defaults: r.defaults)
        next.setEnabled(false)
        await next.waitUntilSettled()
        #expect(!next.hasPendingRestore && r.panel.level == 0)
    }

    @Test func noLidOrUnreadableBrightnessNeverCausesABlindWrite() async {
        let r = Rig()
        r.lid.isClosed = nil
        await r.session.start()
        r.session.setAutoDim(true)
        #expect(!r.session.autoDim && r.panel.writes.isEmpty)
        r.lid.isClosed = false
        r.panel.level = nil
        r.session.setAutoDim(true)
        r.lid.isClosed = true
        await r.dimming.waitUntilSettled()
        #expect(r.dimming.issue != nil && r.panel.writes.isEmpty)
    }

    @Test func pendingBrightnessWriteAllowsInputAndRestoresBeforeSystemSleep() async {
        let r = Rig()
        await r.session.start()
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        r.panel.willWrite = { value in
            guard value == 0 else { return }
            #expect(!Thread.isMainThread)
            entered.signal()
            #expect(release.wait(timeout: .now() + 2) == .success)
        }
        r.power.willWrite = { [panel = r.panel] disabled in
            if !disabled { #expect(panel.writes == [0, 0.625]) }
        }
        r.session.setAutoDim(true)
        r.lid.isClosed = true
        let writing = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: entered.wait(timeout: .now() + 2) == .success)
            }
        }
        #expect(writing)
        r.session.setAutoDim(false)
        r.session.setAutoDim(true)
        r.session.setAutoDim(false)
        r.session.requestPower(false)
        while r.session.phase == .on && r.session.hasPendingPowerRequest { await Task.yield() }
        #expect(r.session.phase == .stopping && !r.session.autoDim && !r.session.powerSwitchOn)
        #expect(r.power.writes == [true])
        release.signal()
        await r.session.waitForPowerChange()
        #expect(r.session.phase == .off && r.panel.level == 0.625 && !r.dimming.hasPendingRestore)
    }
}
