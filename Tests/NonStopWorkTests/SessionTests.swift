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

@MainActor
private final class TestDisplays: DisplayPowerControl {
    private let events = PassthroughSubject<Void, Never>()
    var connectedIDs: Set<CGDirectDisplayID>? = [] { didSet { events.send(()) } }
    var inventory: DisplayInventory? { connectedIDs.map { DisplayInventory(hasExternalDisplay: !$0.isEmpty, hasAwakeDisplay: true) } }
    var changes: AnyPublisher<Void, Never> { events.eraseToAnyPublisher() }
    func notify() { events.send(()) }
    var holding = false
    var sleepCount = 0
    var wakeCount = 0
    var nextResult = DisplaySleepResult.requested
    var pause = false
    var waiting: CheckedContinuation<Void, Never>?
    func preventIdleDisplaySleep(_ prevent: Bool) { holding = prevent }
    func sleepDisplays(includingExternal: Bool) async -> DisplaySleepResult {
        #expect(includingExternal || connectedIDs?.isEmpty == true)
        #expect(!holding)
        sleepCount += 1
        if pause { await withCheckedContinuation { waiting = $0 } }
        return nextResult
    }
    var wakeSucceeds = true
    func wakeDisplays() -> Bool { wakeCount += 1; return wakeSucceeds }
    func pausedRequest() async throws -> CheckedContinuation<Void, Never> {
        for _ in 0..<300 {
            if let waiting { return waiting }
            try await Task.sleep(for: .milliseconds(2))
        }
        return try #require(waiting)
    }
}

@MainActor
private final class Rig {
    let domain = "NonStopWork.Tests." + UUID().uuidString
    let defaults: UserDefaults
    let power = TestPower()
    let assertion = TestAssertion()
    let lid = TestLid()
    let monitors = TestDisplays()
    var now: TimeInterval = 100
    lazy var displays = LidDisplaySleep(lid: lid, hardware: monitors, settleDelay: .zero)
    lazy var session = Session(power: power, assertion: assertion, displays: displays, defaults: defaults,
                               now: { [unowned self] in Date(timeIntervalSinceReferenceDate: self.now) })
    init() { defaults = UserDefaults(suiteName: domain)! }
    deinit { defaults.removePersistentDomain(forName: domain) }
}

@Suite @MainActor
struct SessionTests {
    @Test func lidSleepForEverySwitchCombination() async {
        for attached in [false, true] {
            for awake in [false, true] {
                for onClose in [false, true] {
                    for includeExternal in [false, true] {
                        let r = Rig()
                        r.monitors.connectedIDs = attached ? [7] : []
                        r.defaults.set(onClose, forKey: "autoDimOnClose")
                        r.defaults.set(includeExternal, forKey: "sleepExternalOnClose")
                        let session = r.session
                        if awake { await session.start() }
                        r.lid.isClosed = true
                        r.lid.changes.send(())
                        await r.displays.waitUntilSettled()
                        let shouldSleep = awake && onClose && (!attached || includeExternal)
                        #expect(r.monitors.sleepCount == (shouldSleep ? 1 : 0))
                        #expect(r.monitors.holding == (awake && !shouldSleep))
                        #expect(r.power.disabled == awake && r.assertion.running == awake)
                        r.lid.isClosed = false
                        #expect(r.monitors.wakeCount == (shouldSleep ? 1 : 0))
                        #expect(await session.prepareToQuit())
                        #expect(!r.monitors.holding)
                    }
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
        let next = Session(power: r.power, assertion: r.assertion, displays: r.displays, defaults: r.defaults)
        #expect(next.sleepOnClose && next.sleepExternal && !next.canToggleExternal)
        await next.start()
        #expect(next.canToggleExternal && next.sleepExternal)
    }

    @Test func hotPlugAndManualWakeNeverRearmAClosedLid() async {
        let r = Rig()
        await r.session.start()
        r.session.setSleepOnClose(true)
        r.lid.isClosed = true
        await r.displays.waitUntilSettled()
        #expect(r.monitors.sleepCount == 1)
        r.monitors.notify() // Includes a display wake without a new lid close.
        r.lid.changes.send(())
        r.monitors.connectedIDs = [7] // The external display must be usable immediately.
        #expect(r.monitors.wakeCount == 1 && r.monitors.holding)
        r.monitors.connectedIDs = []
        await r.displays.waitUntilSettled()
        #expect(r.monitors.sleepCount == 1)
        r.lid.isClosed = false
        r.monitors.connectedIDs = [7]
        r.session.setSleepExternal(true)
        r.lid.isClosed = true
        await r.displays.waitUntilSettled()
        r.monitors.connectedIDs = [7, 8]
        await r.displays.waitUntilSettled()
        #expect(r.monitors.sleepCount == 2)
    }

    @Test func rapidOpenDisarmOrProtectedExternalCancelsAnUnsentRequest() async {
        let r = Rig()
        await r.session.start()
        r.session.setSleepOnClose(true)
        r.lid.isClosed = true
        r.lid.isClosed = false
        await r.displays.waitUntilSettled()
        r.lid.isClosed = true
        r.session.setSleepOnClose(false)
        await r.displays.waitUntilSettled()
        r.session.setSleepOnClose(true) // Changing a setting is not a lid close.
        await r.displays.waitUntilSettled()
        r.lid.isClosed = false
        r.lid.isClosed = true
        r.monitors.connectedIDs = [7]
        await r.displays.waitUntilSettled()
        #expect(r.monitors.sleepCount == 0 && r.monitors.wakeCount == 0 && r.monitors.holding)
    }

    @Test func uncertainLidOrInventoryLeavesDisplaysAvailable() async {
        let r = Rig()
        await r.session.start()
        r.session.setSleepOnClose(true)
        r.monitors.connectedIDs = nil
        r.lid.isClosed = true
        r.monitors.connectedIDs = []
        await r.displays.waitUntilSettled()
        r.lid.isClosed = false
        r.lid.isClosed = true
        r.lid.isClosed = nil
        r.lid.isClosed = true
        await r.displays.waitUntilSettled()
        #expect(r.monitors.sleepCount == 0 && r.monitors.holding)
        r.lid.isClosed = false
        r.lid.isClosed = true
        await r.displays.waitUntilSettled()
        #expect(r.monitors.sleepCount == 1)
    }

    @Test func lateSleepAfterOpeningGetsACompensatingWake() async throws {
        let r = Rig()
        await r.session.start()
        r.session.setSleepOnClose(true)
        r.monitors.pause = true
        r.lid.isClosed = true
        let waiting = try await r.monitors.pausedRequest()
        r.lid.isClosed = false
        #expect(r.monitors.wakeCount == 1 && r.monitors.holding)
        r.monitors.notify()
        #expect(r.monitors.wakeCount == 1)
        waiting.resume()
        await r.displays.waitUntilSettled()
        #expect(r.monitors.sleepCount == 1 && r.monitors.wakeCount == 2)
    }

    @Test func recloseDuringAnOlderRequestKeepsTheNewLidEdge() async throws {
        let r = Rig()
        await r.session.start()
        r.session.setSleepOnClose(true)
        r.monitors.pause = true
        r.lid.isClosed = true
        let first = try await r.monitors.pausedRequest()
        r.lid.isClosed = false
        r.lid.isClosed = true
        r.monitors.pause = false
        first.resume()
        await r.displays.waitUntilSettled()
        #expect(r.monitors.sleepCount == 2 && r.monitors.wakeCount == 1)
        r.lid.isClosed = false
        #expect(r.monitors.wakeCount == 2 && r.monitors.holding)
    }

    @Test func connectingAProtectedDisplayDuringSubmissionRequestsWake() async throws {
        let r = Rig()
        await r.session.start()
        r.session.setSleepOnClose(true)
        r.monitors.pause = true
        r.lid.isClosed = true
        let first = try await r.monitors.pausedRequest()
        r.monitors.connectedIDs = [9]
        #expect(r.monitors.wakeCount == 1 && r.monitors.holding)
        r.monitors.notify()
        #expect(r.monitors.wakeCount == 1)
        first.resume()
        await r.displays.waitUntilSettled()
        #expect(r.monitors.wakeCount == 2 && r.monitors.sleepCount == 1)
    }

    @Test func failedOrNativeStandbyIsNotRetriedAndAnOpenRequestsWake() async {
        let r = Rig()
        await r.session.start()
        r.session.setSleepOnClose(true)
        for response in [DisplaySleepResult.alreadyAsleep, .failed] {
            let before = r.monitors.sleepCount
            r.monitors.nextResult = response
            r.lid.isClosed = true
            await r.displays.waitUntilSettled()
            #expect((r.displays.issue != nil) == (response == .failed))
            r.monitors.notify()
            await r.displays.waitUntilSettled()
            #expect(r.monitors.sleepCount == before + 1)
            r.lid.isClosed = false
            #expect(r.displays.issue == nil && r.monitors.wakeCount == before + 1)
        }
        r.monitors.nextResult = .requested
        r.lid.isClosed = true
        await r.displays.waitUntilSettled()
        r.monitors.wakeSucceeds = false
        r.lid.isClosed = false
        #expect(r.displays.issue != nil)
    }

    @Test func stopWaitsForAnInFlightStandbyBeforeReturningSystemSleep() async throws {
        let r = Rig()
        await r.session.start()
        r.session.setSleepOnClose(true)
        r.monitors.pause = true
        r.lid.isClosed = true
        let waiting = try await r.monitors.pausedRequest()
        let stop = Task { await r.session.stop() }
        while r.session.phase == .on { await Task.yield() }
        #expect(r.power.disabled && r.assertion.running)
        waiting.resume()
        #expect(await stop.value)
        #expect(!r.power.disabled && !r.assertion.running && r.monitors.wakeCount == 0)
    }

    @Test func nativeSubmissionChecksTheLatestDisplayInventory() async {
        var snapshot: DisplayInventory?
        var calls = 0
        let backend = MacDisplayPower(readDisplays: { snapshot }, requestSleep: { calls += 1; return true })
        #expect(await backend.sleepDisplays(includingExternal: true) == .skipped)
        snapshot = DisplayInventory(hasExternalDisplay: true, hasAwakeDisplay: true)
        #expect(await backend.sleepDisplays(includingExternal: false) == .skipped)
        snapshot = DisplayInventory(hasExternalDisplay: false, hasAwakeDisplay: false)
        #expect(await backend.sleepDisplays(includingExternal: false) == .alreadyAsleep && calls == 0)
        snapshot = DisplayInventory(hasExternalDisplay: false, hasAwakeDisplay: true)
        #expect(await backend.sleepDisplays(includingExternal: false) == .requested && calls == 1)
        snapshot = DisplayInventory(hasExternalDisplay: true, hasAwakeDisplay: true)
        #expect(await backend.sleepDisplays(includingExternal: true) == .requested && calls == 2)
    }

    @Test func upgradeDiscardsLegacyPanelValuesAndPreservesDisplayChoices() async {
        for level in [0.0, 0.625] {
            let r = Rig()
            r.defaults.set(level, forKey: "pendingPanelBrightness")
            r.defaults.set(true, forKey: "autoDimOnClose")
            r.defaults.set(true, forKey: "sleepExternalOnClose")
            r.lid.isClosed = true
            let session = r.session
            await session.recover()
            await session.start()
            await r.displays.waitUntilSettled()
            #expect(session.sleepOnClose && session.sleepExternal)
            #expect(r.defaults.object(forKey: "pendingPanelBrightness") == nil)
            #expect(r.monitors.sleepCount == 0 && r.monitors.wakeCount == 0)
        }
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
        let next = Session(power: r.power, assertion: r.assertion, displays: r.displays, defaults: r.defaults,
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
        r.session.setSleepOnClose(true)
        r.lid.isClosed = true
        await r.displays.waitUntilSettled()
        r.power.refuse = true
        #expect(await !r.session.prepareToQuit())
        await r.displays.waitUntilSettled()
        #expect(r.session.phase == .on && r.assertion.running && r.monitors.sleepCount == 1)
        r.power.refuse = false
        #expect(await r.session.prepareToQuit())
        #expect(!r.power.disabled && !r.assertion.running && !r.monitors.holding)
    }

    @Test func interruptedPersistentWriteCanBeRecoveredOnNextLaunch() async {
        let r = Rig()
        r.power.failAfterWrite = true
        await r.session.start()
        #expect(r.session.phase == .needsRecovery && r.power.disabled && !r.assertion.running)
        let next = Session(power: r.power, assertion: r.assertion, displays: r.displays, defaults: r.defaults)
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
        #expect(!r.session.powerSwitchOn && r.session.sleepOnClose)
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

        r.session.setSleepOnClose(false)
        settings.window?.performClose(nil)
        await r.session.stop()
        settings.refresh()
        #expect(elapsed.stringValue == "--:--:--" && dark.stringValue == "--:--:--")
        #expect(awakeNote.isHidden && darkNote.isHidden && screen.seconds == 2 && screen.interrupted)
        r.now += 1
        await r.session.start()
        #expect(elapsed.stringValue == "00:00:00" && awakeNote.isHidden)
        #expect(dark.stringValue == "00:00:02" && !darkNote.isHidden)
        r.session.setSleepOnClose(true)
        #expect(!darkNote.isHidden)
        let power = try #require(settings.window?.initialFirstResponder as? NSSwitch)
        #expect(power.accessibilityPerformPress())
        #expect(!r.session.powerSwitchOn && r.session.sleepOnClose)
        #expect(elapsed.stringValue == "--:--:--" && dark.stringValue == "--:--:--")
        #expect(awakeNote.isHidden && darkNote.isHidden)
        await r.session.waitForPowerChange()
        #expect(r.session.phase == .off && r.session.sleepOnClose)
        #expect(elapsed.stringValue == "--:--:--" && dark.stringValue == "--:--:--")
        #expect(elapsed.accessibilityValueDescription() == tr("status.off"))
        #expect(dark.accessibilityValueDescription() == tr("status.off"))
        #expect(screen.seconds == 2 && screen.interrupted)
    }

}
