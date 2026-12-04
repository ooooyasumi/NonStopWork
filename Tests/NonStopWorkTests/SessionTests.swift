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
    var pause = false
    var waiting: CheckedContinuation<Void, Never>?
    func sleepDisabled() async throws -> Bool { disabled }
    func setSleepDisabled(_ value: Bool) async throws {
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
private final class TestPanel: PanelBrightness {
    var level: Float? = 0.625
    var writable = true
    var writes = [Float]()
    func read() -> Float? { level }
    func write(_ value: Float) -> Bool {
        guard writable else { return false }
        writes.append(value)
        level = value
        return true
    }
}

@MainActor
private final class Rig {
    let domain = "NonStopWork.Tests." + UUID().uuidString
    let defaults: UserDefaults
    let power = TestPower()
    let assertion = TestAssertion()
    let lid = TestLid()
    let panel = TestPanel()
    var now: TimeInterval = 100
    lazy var dimming = LidDimming(lid: lid, panel: panel, defaults: defaults)
    lazy var session = Session(power: power, assertion: assertion, dimming: dimming, defaults: defaults,
                               now: { [unowned self] in Date(timeIntervalSinceReferenceDate: self.now) })
    init() { defaults = UserDefaults(suiteName: domain)! }
    deinit { defaults.removePersistentDomain(forName: domain) }
}

@Suite @MainActor
struct SessionTests {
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
        let next = Session(power: r.power, assertion: r.assertion, dimming: r.dimming, defaults: r.defaults,
                           now: { Date(timeIntervalSinceReferenceDate: r.now) })
        #expect(!next.isRunning && next.secondsSinceEnabled == r.session.secondsSinceEnabled)
        r.power.refuse = true
        await next.start()
        #expect(next.secondsSinceEnabled == 101 * 3600 + 162)
        r.power.refuse = false
        await next.start()
        #expect(next.secondsSinceEnabled == 0)
    }

    @Test func quitRestoresPriorSettingAndExplicitOffAllowsSleep() async {
        let r = Rig()
        r.power.disabled = true
        await r.session.start()
        #expect(await r.session.prepareToQuit())
        #expect(r.power.disabled && r.power.writes.isEmpty && !r.assertion.running)
        await r.session.start()
        #expect(await r.session.stop())
        #expect(r.power.writes == [false])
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
        r.power.refuse = true
        #expect(await !r.session.prepareToQuit())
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
        let next = Session(power: r.power, assertion: r.assertion, dimming: r.dimming, defaults: r.defaults)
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

    @Test func lidEdgesRestoreTheMostRecentOpenLevelOnlyOnce() async {
        let r = Rig()
        r.session.setAutoDim(true)
        #expect(!r.session.autoDim)
        await r.session.start()
        r.session.setAutoDim(true)
        r.panel.level = 0.37
        r.dimming.reconcile()
        r.panel.level = 0 // The OS blanked the panel before delivering the close edge.
        r.lid.isClosed = true
        r.dimming.reconcile()
        r.lid.isClosed = nil
        #expect(r.panel.writes == [0] && r.dimming.hasPendingRestore)
        r.lid.isClosed = false
        #expect(r.panel.writes == [0, 0.37] && !r.dimming.hasPendingRestore)
        r.panel.level = 0.81
        r.lid.isClosed = true
        r.session.setAutoDim(false)
        #expect(r.panel.writes == [0, 0.37, 0, 0.81])
    }

    @Test func failedRestoreIsRetriedEvenWithAutomaticDimmingOff() async {
        let r = Rig()
        await r.session.start()
        r.session.setAutoDim(true)
        r.lid.isClosed = true
        r.panel.writable = false
        r.session.setAutoDim(false)
        #expect(r.dimming.hasPendingRestore && r.dimming.issue != nil)
        #expect(await !r.session.prepareToQuit())
        r.panel.writable = true
        r.lid.isClosed = false
        #expect(r.panel.level == 0.625 && !r.dimming.hasPendingRestore)
        #expect(await r.session.prepareToQuit())
    }

    @Test func savedBrightnessSurvivesRelaunchIncludingAZeroLevel() {
        let r = Rig()
        r.panel.level = 0
        r.dimming.setEnabled(true)
        r.lid.isClosed = true
        #expect(r.dimming.hasPendingRestore)
        let next = LidDimming(lid: TestLid(), panel: r.panel, defaults: r.defaults)
        next.setEnabled(false)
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
        #expect(r.dimming.issue != nil && r.panel.writes.isEmpty)
    }
}
