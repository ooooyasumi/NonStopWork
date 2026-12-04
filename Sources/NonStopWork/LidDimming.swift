import Combine
import Foundation

@MainActor
final class LidDimming {
    private let lid: LidSensing
    private let panel: PanelBrightness
    private let defaults: UserDefaults
    private let savedLevelKey = "pendingPanelBrightness"
    private var armed = false
    private var dimmed = false
    private var lastOpenLevel: Float?
    private var timer: Timer?
    private var lidObservation: AnyCancellable?
    private(set) var issue: String? {
        didSet { if issue != oldValue { onChange?() } }
    }
    var onChange: (() -> Void)?
    var hasLid: Bool { lid.isClosed != nil }
    var hasPendingRestore: Bool { savedLevel != nil }

    private var savedLevel: Float? {
        get { (defaults.object(forKey: savedLevelKey) as? NSNumber)?.floatValue }
        set {
            defaults.set(newValue, forKey: savedLevelKey)
            // Save before writing zero, including when the app is killed at the lid edge.
            defaults.synchronize()
        }
    }

    init(lid: LidSensing, panel: PanelBrightness, defaults: UserDefaults) {
        self.lid = lid
        self.panel = panel
        self.defaults = defaults
        lidObservation = lid.changes.sink { [weak self] in self?.reconcile() }
    }

    func setEnabled(_ enabled: Bool) {
        armed = enabled && hasLid
        if !armed { lastOpenLevel = nil }
        reconcile()
    }

    func reconcile() {
        defer { updateTimer() }
        guard armed || hasPendingRestore else { issue = nil; return }
        let closed = lid.isClosed
        // An absent property is not evidence that the lid opened.
        if armed && closed == nil { return }
        if armed && closed == true {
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
            lastOpenLevel = level
            issue = nil
        } else if armed {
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

    private func updateTimer() {
        guard armed || hasPendingRestore else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        // Notifications handle close/open immediately. Sampling preserves the latest
        // open-lid brightness and retries while the panel reconnects after opening.
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    deinit { timer?.invalidate() }
}
