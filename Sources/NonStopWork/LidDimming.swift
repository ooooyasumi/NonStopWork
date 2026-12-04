import Combine
import Foundation

@MainActor
final class LidDimming {
    private let lid: LidSensing
    private let panel: PanelAdjustment
    private var armed = false
    private var applying: PanelTarget?
    private var queued: PanelTarget?
    private var adjustment: Task<Void, Never>?
    private var timer: Timer?
    private var lidObservation: AnyCancellable?
    private(set) var issue: String? {
        didSet { if issue != oldValue { onChange?() } }
    }
    var onChange: (() -> Void)?
    private(set) var hasLid: Bool
    private(set) var hasPendingRestore: Bool
    var hasPendingWork: Bool { adjustment != nil }

    init(lid: LidSensing, panel: PanelBrightness, defaults: UserDefaults) {
        self.lid = lid
        hasLid = lid.isClosed != nil
        let saved = (defaults.object(forKey: PanelAdjustment.savedLevelKey) as? NSNumber)?.floatValue
        hasPendingRestore = saved != nil
        self.panel = PanelAdjustment(panel: panel, defaults: defaults, savedLevel: saved)
        lidObservation = lid.changes.sink { [weak self] in self?.reconcile() }
    }

    func setEnabled(_ enabled: Bool) {
        let wasArmed = armed
        armed = enabled
        if armed || wasArmed || hasPendingRestore || hasPendingWork {
            schedule(lidClosed: enabled ? lid.isClosed : nil)
        }
        updateTimer()
    }

    func reconcile() {
        let closed = lid.isClosed
        if hasLid != (closed != nil) {
            hasLid = closed != nil
            onChange?()
        }
        if armed || hasPendingRestore || hasPendingWork { schedule(lidClosed: closed) }
    }

    private func schedule(lidClosed: Bool?) {
        let target = PanelTarget(enabled: armed, lidClosed: armed ? lidClosed : nil)
        // Repeated system notifications can arrive while DisplayServices is waiting.
        // Only the latest target needs applying after the in-flight operation.
        queued = target == applying ? nil : target
        guard adjustment == nil else { return }
        adjustment = Task {
            while let target = queued {
                applying = target
                queued = nil
                let result = await panel.apply(target)
                hasPendingRestore = result.needsRestore
                if queued == nil { issue = result.issue }
            }
            applying = nil
            adjustment = nil
            updateTimer()
        }
    }

    func waitUntilSettled() async { await adjustment?.value }

    private func updateTimer() {
        guard armed || hasPendingRestore else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        // Sample open-lid brightness and retry while the panel reconnects.
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    deinit { timer?.invalidate() }
}

private struct PanelTarget: Equatable {
    let enabled: Bool
    let lidClosed: Bool?
}

// Serial ownership keeps brightness reads, saves and writes in order off the UI thread.
private actor PanelAdjustment {
    static let savedLevelKey = "pendingPanelBrightness"
    private let panel: PanelBrightness
    private let defaults: UserDefaults
    private var lastOpenLevel: Float?
    private var dimmed = false
    private var issue: String?
    private var savedLevel: Float? {
        didSet {
            defaults.set(savedLevel, forKey: Self.savedLevelKey)
            // Commit the original brightness before setting it to zero.
            defaults.synchronize()
        }
    }

    init(panel: PanelBrightness, defaults: UserDefaults, savedLevel: Float?) {
        self.panel = panel
        self.defaults = defaults
        self.savedLevel = savedLevel
    }

    func apply(_ target: PanelTarget) -> (needsRestore: Bool, issue: String?) {
        update(enabled: target.enabled, closed: target.lidClosed)
        return (savedLevel != nil, issue)
    }

    private func update(enabled: Bool, closed: Bool?) {
        if !enabled { lastOpenLevel = nil }
        // An absent property is not evidence that the lid opened.
        if enabled && closed == nil { return }
        if enabled && closed == true {
            guard !dimmed else { return }
            if savedLevel == nil {
                let current = panel.read()
                // Some panels already report zero when the close event is delivered.
                guard let level = current.flatMap({ $0 > 0 ? $0 : nil }) ?? lastOpenLevel ?? current else {
                    issue = tr("brightness.unavailable")
                    return
                }
                savedLevel = level
            }
            dimmed = panel.write(0)
            issue = dimmed ? nil : tr("brightness.dimError")
            return
        }
        if let level = savedLevel {
            guard panel.write(level) else {
                dimmed = false
                issue = tr("brightness.restoreError")
                return
            }
            savedLevel = nil
            dimmed = false
            lastOpenLevel = enabled ? level : nil
            issue = nil
        } else if enabled {
            if let value = panel.read() {
                lastOpenLevel = value
                issue = nil
            } else {
                issue = tr("brightness.unavailable")
            }
        } else {
            issue = nil
        }
    }
}
