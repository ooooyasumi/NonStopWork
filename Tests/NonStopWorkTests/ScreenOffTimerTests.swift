import AppKit
import Testing
@testable import NonStopWork

@MainActor
private final class ScreenFixture {
    let domain = "NonStopWork.ScreenTests." + UUID().uuidString
    let defaults: UserDefaults
    let lid = TestLid()
    let events = NotificationCenter()
    var instant = ContinuousClock.now
    var wall = Date(timeIntervalSinceReferenceDate: 1000)
    var kernelSleep: DateInterval?
    var asleep = false

    init() { defaults = UserDefaults(suiteName: domain)! }
    deinit { defaults.removePersistentDomain(forName: domain) }

    func timer() -> ScreenOffTimer {
        ScreenOffTimer(lid: lid, defaults: defaults, notifications: events,
                       screenIsAsleep: { [unowned self] in self.asleep },
                       now: { [unowned self] in self.instant },
                       wallNow: { [unowned self] in self.wall },
                       lastSystemSleep: { [unowned self] in self.kernelSleep })
    }

    func post(_ name: Notification.Name) { events.post(name: name, object: nil) }
    func advance(_ seconds: Int) {
        instant = instant.advanced(by: .seconds(seconds))
        wall.addTimeInterval(TimeInterval(seconds))
    }
}

@Suite @MainActor
struct ScreenOffTimerTests {
    @Test func lidTimerRunsWithoutPowerOrDimmingAndFreezesAtOpen() {
        let f = ScreenFixture()
        let timer = f.timer()
        let enabledAt = f.wall
        #expect(timer.seconds == nil)
        f.lid.isClosed = true
        f.advance(3662)
        #expect(timer.isTiming && timer.seconds == 3662)
        f.lid.isClosed = false
        f.advance(150)
        #expect(!timer.isTiming && timer.seconds == 3662)
        f.lid.isClosed = true
        #expect(timer.seconds == 0)
        f.advance(7)
        f.lid.isClosed = false
        #expect(timer.seconds == 7)
        #expect(!timer.interrupted && !timer.interrupted(since: enabledAt))
    }

    @Test func desktopDisplaySleepAndWakePreserveCompletedIntervalAcrossLaunches() {
        let f = ScreenFixture()
        f.lid.isClosed = nil
        let timer = f.timer()
        f.post(NSWorkspace.screensDidSleepNotification)
        f.advance(9123)
        f.post(NSWorkspace.screensDidSleepNotification)
        #expect(timer.isTiming && timer.seconds == 9123)
        f.post(NSWorkspace.screensDidWakeNotification)
        f.advance(300)
        f.post(NSWorkspace.screensDidWakeNotification)
        #expect(!timer.isTiming && f.timer().seconds == 9123)
        #expect(!timer.interrupted)
    }

    @Test func overlappingLidAndDisplayEventsCountOneInterval() {
        let f = ScreenFixture()
        let timer = f.timer()
        f.lid.isClosed = true
        f.advance(10)
        f.post(NSWorkspace.screensDidSleepNotification)
        f.advance(10)
        f.lid.isClosed = false
        #expect(timer.isTiming && timer.seconds == 20)
        f.advance(3)
        f.post(NSWorkspace.screensDidWakeNotification)
        #expect(!timer.isTiming && timer.seconds == 23)

        f.post(NSWorkspace.screensDidSleepNotification)
        f.lid.isClosed = true
        f.advance(60)
        f.lid.isClosed = nil
        f.post(NSWorkspace.screensDidWakeNotification)
        #expect(timer.isTiming && timer.seconds == 60)
        f.advance(5)
        f.lid.isClosed = false
        #expect(!timer.isTiming && timer.seconds == 65)
    }

    @Test func standbyCountsAndADarkWakeDoesNotFinishTheTimer() {
        let f = ScreenFixture()
        let timer = f.timer()
        f.post(NSWorkspace.willSleepNotification)
        f.advance(8 * 3600)
        f.asleep = true
        f.post(NSWorkspace.didWakeNotification)
        #expect(timer.isTiming)
        f.advance(600)
        f.asleep = false
        f.post(NSWorkspace.didWakeNotification)
        #expect(!timer.isTiming && timer.seconds == 8 * 3600 + 600)
        f.asleep = true
        f.post(NSWorkspace.didWakeNotification)
        #expect(!timer.isTiming)
    }

    @Test func startingWhileAlreadyClosedKeepsLastCompleteMeasurement() {
        let f = ScreenFixture()
        f.defaults.set(80, forKey: "lastScreenOffSeconds")
        f.lid.isClosed = true
        let timer = f.timer()
        f.advance(250)
        f.lid.isClosed = false
        #expect(!timer.isTiming && timer.seconds == 80)
    }

    @Test func millisecondOfSleepMarksOnlyTheIntervalsThatContainIt() {
        let f = ScreenFixture()
        let timer = f.timer()
        let enabledAt = f.wall
        f.advance(5)
        f.lid.isClosed = true
        f.post(NSWorkspace.willSleepNotification)
        #expect(!timer.interrupted)
        f.instant = f.instant.advanced(by: .milliseconds(1))
        f.wall.addTimeInterval(0.001)
        f.post(NSWorkspace.didWakeNotification)
        #expect(timer.isTiming && timer.seconds == 0 && timer.interrupted)
        #expect(timer.interrupted(since: enabledAt))
        let wake = f.wall
        f.lid.isClosed = false
        #expect(f.timer().interrupted)
        f.advance(5)
        f.post(NSWorkspace.didWakeNotification) // Duplicate without another sleep.
        #expect(!timer.interrupted(since: wake))
        f.lid.isClosed = true
        f.advance(4)
        f.lid.isClosed = false
        #expect(timer.seconds == 4 && !timer.interrupted && !f.timer().interrupted)
        #expect(timer.interrupted(since: enabledAt))
    }

    @Test func delayedSystemWakeUpdatesTheFinishedIntervalOnly() {
        let f = ScreenFixture()
        let timer = f.timer()
        let sleep = f.wall
        f.post(NSWorkspace.willSleepNotification)
        f.advance(10)
        let wake = f.wall
        f.post(NSWorkspace.screensDidWakeNotification)
        #expect(!timer.isTiming && !timer.interrupted && timer.seconds == 10)
        f.advance(4)
        f.lid.isClosed = true // A new measurement starts before the old wake notification arrives.
        f.kernelSleep = DateInterval(start: sleep, end: wake)
        f.post(NSWorkspace.didWakeNotification)
        #expect(timer.isTiming && !timer.interrupted && !timer.interrupted(since: wake))
        #expect(f.timer().interrupted) // The saved, completed measurement was corrected.
    }

    @Test func relaunchChecksSystemHistoryAndKeepsEvidenceIfTheKernelRecordDisappears() {
        let f = ScreenFixture()
        let enabledAt = f.wall
        f.defaults.set(55, forKey: "lastScreenOffSeconds")
        f.advance(30)
        f.kernelSleep = DateInterval(start: f.wall, duration: 0.05)
        f.advance(20)
        let timer = f.timer()
        #expect(timer.interrupted(since: enabledAt) && !timer.interrupted(since: f.wall))
        #expect(timer.seconds == 55 && !timer.interrupted) // Legacy durations have no interval bounds.
        f.kernelSleep = nil
        #expect(f.timer().interrupted(since: enabledAt))
    }
}
