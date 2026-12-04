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
    var asleep = false

    init() { defaults = UserDefaults(suiteName: domain)! }
    deinit { defaults.removePersistentDomain(forName: domain) }

    func timer() -> ScreenOffTimer {
        ScreenOffTimer(lid: lid, defaults: defaults, notifications: events,
                       screenIsAsleep: { [unowned self] in self.asleep },
                       now: { [unowned self] in self.instant })
    }

    func post(_ name: Notification.Name) { events.post(name: name, object: nil) }
    func advance(_ seconds: Int) { instant = instant.advanced(by: .seconds(seconds)) }
}

@Suite @MainActor
struct ScreenOffTimerTests {
    @Test func lidTimerRunsWithoutPowerOrDimmingAndFreezesAtOpen() {
        let f = ScreenFixture()
        let timer = f.timer()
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
}
