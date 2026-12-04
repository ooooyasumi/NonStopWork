import AppKit
import Combine
import CoreGraphics

@MainActor
final class ScreenOffTimer {
    private struct Completed: Codable {
        let interval: DateInterval
        let seconds: Int
        var interrupted: Bool
    }

    private let lid: LidSensing
    private let defaults: UserDefaults
    private let now: () -> ContinuousClock.Instant
    private let wallNow: () -> Date
    private let notifications: NotificationCenter
    private var observers: [NSObjectProtocol] = []
    private var lidObservation: AnyCancellable?
    private var lidClosed: Bool
    private var displaysAsleep: Bool
    private var startedAt: (instant: ContinuousClock.Instant, date: Date)?
    private var lastCompleted: Completed?
    private let legacySeconds: Int?
    private var sleepHistory: SystemSleepHistory
    var onChange: (() -> Void)?

    var isTiming: Bool { startedAt != nil }
    var seconds: Int? {
        startedAt.map { secondsSince($0.instant) } ?? lastCompleted?.seconds ?? legacySeconds
    }
    var interrupted: Bool {
        if let startedAt { return interrupted(since: startedAt.date) }
        return lastCompleted?.interrupted ?? false
    }

    func interrupted(since start: Date?) -> Bool {
        sleepHistory.interrupted(since: start, until: wallNow())
    }

    init(lid: LidSensing, defaults: UserDefaults,
         notifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
         screenIsAsleep: @escaping () -> Bool = { CGDisplayIsAsleep(CGMainDisplayID()) != 0 },
         now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now },
         wallNow: @escaping () -> Date = Date.init,
         lastSystemSleep: @escaping () -> DateInterval? = SystemSleepHistory.kernelInterval) {
        self.lid = lid
        self.defaults = defaults
        self.notifications = notifications
        self.now = now
        self.wallNow = wallNow
        sleepHistory = SystemSleepHistory(defaults: defaults, readLastSleep: lastSystemSleep)
        legacySeconds = (defaults.object(forKey: "lastScreenOffSeconds") as? NSNumber)?.intValue
        if let data = defaults.data(forKey: "lastScreenOffInterval") {
            lastCompleted = try? PropertyListDecoder().decode(Completed.self, from: data)
        }
        // An already closed lid at launch does not supply the start of an interval.
        lidClosed = lid.isClosed ?? false
        displaysAsleep = screenIsAsleep()
        updateCompletedInterruption()
        lidObservation = lid.changes.sink { [weak self] in self?.reconcile() }
        observe(NSWorkspace.screensDidSleepNotification) { $0.reconcile(asleep: true) }
        observe(NSWorkspace.screensDidWakeNotification) { timer in
            timer.refreshSleepHistory()
            timer.reconcile(asleep: false)
        }
        observe(NSWorkspace.willSleepNotification) { timer in
            timer.sleepHistory.willSleep(at: timer.wallNow())
            timer.reconcile(asleep: true)
        }
        observe(NSWorkspace.didWakeNotification) { timer in
            timer.refreshSleepHistory(didWakeAt: timer.wallNow())
            // A wake may finish an interval. Only an actual sleep/close edge starts one.
            timer.reconcile(asleep: timer.displaysAsleep && screenIsAsleep())
        }
    }

    private func observe(_ name: Notification.Name, action: @escaping (ScreenOffTimer) -> Void) {
        let observer = notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        observers.append(observer)
    }

    private func reconcile(asleep: Bool? = nil) {
        let wasOff = lidClosed || displaysAsleep
        if let closed = lid.isClosed { lidClosed = closed }
        if let asleep { displaysAsleep = asleep }
        let isOff = lidClosed || displaysAsleep
        guard wasOff != isOff else { return }
        if isOff {
            startedAt = (now(), wallNow())
        } else if let startedAt {
            let range = DateInterval(start: startedAt.date, end: max(wallNow(), startedAt.date))
            save(Completed(interval: range, seconds: secondsSince(startedAt.instant),
                           interrupted: sleepHistory.interrupted(since: range.start, until: range.end)))
            self.startedAt = nil
        }
        onChange?()
    }

    private func secondsSince(_ start: ContinuousClock.Instant) -> Int {
        Int(max(0, start.duration(to: now()).components.seconds))
    }

    func refreshSleepHistory(didWakeAt wake: Date? = nil) {
        guard sleepHistory.refresh(didWakeAt: wake) else { return }
        updateCompletedInterruption()
        onChange?()
    }

    private func updateCompletedInterruption() {
        // Display wake can finish the measurement before the system wake notification arrives.
        guard var record = lastCompleted, !record.interrupted,
              sleepHistory.interrupted(since: record.interval.start, until: record.interval.end) else { return }
        record.interrupted = true
        save(record)
    }

    private func save(_ record: Completed) {
        lastCompleted = record
        if let data = try? PropertyListEncoder().encode(record) {
            defaults.set(data, forKey: "lastScreenOffInterval")
        }
    }

    deinit {
        for observer in observers { notifications.removeObserver(observer) }
    }
}
