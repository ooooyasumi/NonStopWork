import AppKit
import Combine
import CoreGraphics

@MainActor
final class ScreenOffTimer {
    private let lid: LidSensing
    private let defaults: UserDefaults
    private let now: () -> ContinuousClock.Instant
    private let notifications: NotificationCenter
    private var observers: [NSObjectProtocol] = []
    private var lidObservation: AnyCancellable?
    private var lidClosed: Bool
    private var displaysAsleep: Bool
    private var startedAt: ContinuousClock.Instant?
    private var lastCompleted: Int?
    var onChange: (() -> Void)?

    var isTiming: Bool { startedAt != nil }
    var seconds: Int? {
        startedAt.map(secondsSince) ?? lastCompleted
    }

    init(lid: LidSensing, defaults: UserDefaults,
         notifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
         screenIsAsleep: @escaping () -> Bool = { CGDisplayIsAsleep(CGMainDisplayID()) != 0 },
         now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.lid = lid
        self.defaults = defaults
        self.notifications = notifications
        self.now = now
        // An already closed lid at launch does not supply the start of an interval.
        lidClosed = lid.isClosed ?? false
        displaysAsleep = screenIsAsleep()
        lastCompleted = (defaults.object(forKey: "lastScreenOffSeconds") as? NSNumber)?.intValue
        lidObservation = lid.changes.sink { [weak self] in self?.reconcile() }
        observe(NSWorkspace.screensDidSleepNotification) { true }
        observe(NSWorkspace.screensDidWakeNotification) { false }
        observe(NSWorkspace.willSleepNotification) { true }
        observe(NSWorkspace.didWakeNotification) { [weak self] in
            // A wake may finish an interval. Only an actual sleep/close edge starts one.
            self?.displaysAsleep == true && screenIsAsleep()
        }
    }

    private func observe(_ name: Notification.Name, state: @escaping () -> Bool) {
        let observer = notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile(asleep: state()) }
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
            startedAt = now()
        } else if let startedAt {
            let elapsed = secondsSince(startedAt)
            lastCompleted = elapsed
            defaults.set(elapsed, forKey: "lastScreenOffSeconds")
            self.startedAt = nil
        }
        onChange?()
    }

    private func secondsSince(_ start: ContinuousClock.Instant) -> Int {
        Int(max(0, start.duration(to: now()).components.seconds))
    }

    deinit {
        for observer in observers { notifications.removeObserver(observer) }
    }
}
