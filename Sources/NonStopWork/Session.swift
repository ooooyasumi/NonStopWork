import Foundation

@MainActor
final class Session {
    enum Phase { case off, starting, on, stopping, recovering, needsRecovery }

    private let power: PowerSettings
    private let assertion: IdleAssertion
    let dimming: LidDimming
    private let defaults: UserDefaults
    private let uptime: () -> TimeInterval
    private var originalSleepDisabled = false
    private var startedAt: TimeInterval?
    private var lastHelperRestart: TimeInterval?
    private(set) var phase: Phase = .off
    private(set) var issue: String?
    var onChange: (() -> Void)?

    init(power: PowerSettings, assertion: IdleAssertion, dimming: LidDimming,
         defaults: UserDefaults, uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.power = power
        self.assertion = assertion
        self.dimming = dimming
        self.defaults = defaults
        self.uptime = uptime
        assertion.onUnexpectedExit = { [weak self] in self?.replaceLostAssertion() }
        dimming.onChange = { [weak self] in self?.onChange?() }
        if recoveryTarget != nil { phase = .needsRecovery }
    }

    var isRunning: Bool { startedAt != nil }
    var autoDim: Bool { defaults.bool(forKey: "autoDimOnClose") }
    var hasLastDuration: Bool { defaults.object(forKey: "lastDuration") != nil }
    var elapsed: Int {
        let seconds = startedAt.map { uptime() - $0 } ?? defaults.double(forKey: "lastDuration")
        return Int(max(0, seconds))
    }
    static func formatted(_ total: Int) -> String {
        String(format: "%02ld:%02ld:%02ld", total / 3600, total / 60 % 60, total % 60)
    }

    private var recoveryTarget: Bool? {
        get { (defaults.object(forKey: "sleepSettingToRestore") as? NSNumber)?.boolValue }
        set {
            defaults.set(newValue, forKey: "sleepSettingToRestore")
            defaults.synchronize()
        }
    }

    private func change(_ newPhase: Phase, issue newIssue: String? = nil) {
        phase = newPhase
        issue = newIssue
        onChange?()
    }

    func recover() async {
        guard phase == .off || phase == .needsRecovery else { return }
        dimming.setEnabled(false)
        guard let target = recoveryTarget else { return }
        change(.recovering)
        do {
            try await ensureSleepDisabled(target)
            recoveryTarget = nil
            change(.off)
        } catch {
            change(.needsRecovery, issue: error.localizedDescription)
        }
    }

    func setAutoDim(_ enabled: Bool) {
        guard phase == .on, dimming.hasLid else { return }
        defaults.set(enabled, forKey: "autoDimOnClose")
        dimming.setEnabled(enabled)
        onChange?()
    }

    func start() async {
        guard phase == .off else { return }
        change(.starting)
        do {
            originalSleepDisabled = try await power.sleepDisabled()
            // Start the process first so a launch failure cannot leave pmset changed.
            try assertion.start()
            if !originalSleepDisabled {
                recoveryTarget = false
                try await power.setSleepDisabled(true)
            }
            // The child may have exited while the authorization sheet was open.
            try assertion.start()
            startedAt = uptime()
            lastHelperRestart = nil
            change(.on)
            dimming.setEnabled(autoDim)
        } catch {
            assertion.stop()
            if let target = recoveryTarget, (try? await power.sleepDisabled()) == target { recoveryTarget = nil }
            change(recoveryTarget == nil ? .off : .needsRecovery, issue: error.localizedDescription)
        }
    }

    @discardableResult
    func stop(quitting: Bool = false) async -> Bool {
        guard phase == .on else { return phase == .off }
        change(.stopping)
        // Restoring the panel comes first: re-enabling lid sleep can suspend a closed Mac.
        dimming.setEnabled(false)
        let target = quitting ? originalSleepDisabled : false
        let previousRecovery = recoveryTarget
        do {
            // An existing override is owned by its original setter. If the app
            // never changed it, quitting should also respect later external edits.
            if !(quitting && originalSleepDisabled), try await power.sleepDisabled() != target {
                recoveryTarget = target
                try await power.setSleepDisabled(target)
            }
        } catch {
            let current = try? await power.sleepDisabled()
            if current != target {
                if current != nil { recoveryTarget = previousRecovery }
                change(.on, issue: error.localizedDescription)
                dimming.setEnabled(autoDim)
                // The process might have exited during an authorization prompt.
                do { try assertion.start() } catch { change(.on, issue: error.localizedDescription) }
                return false
            }
            // A failure during verification can follow a successful system write.
        }
        defaults.set(elapsed, forKey: "lastDuration")
        startedAt = nil
        assertion.stop()
        recoveryTarget = nil
        change(.off)
        return true
    }

    func prepareToQuit() async -> Bool {
        if phase == .needsRecovery { await recover() }
        guard await stop(quitting: true) else { return false }
        dimming.setEnabled(false)
        return !dimming.hasPendingRestore
    }

    private func ensureSleepDisabled(_ target: Bool) async throws {
        if try await power.sleepDisabled() != target { try await power.setSleepDisabled(target) }
    }

    private func replaceLostAssertion() {
        guard phase == .on else { return }
        let now = uptime()
        // Surface repeated failures instead of spawning a tight restart loop.
        if let lastHelperRestart, now - lastHelperRestart < 10 {
            change(.on, issue: PowerError.helperStopped.localizedDescription)
            return
        }
        lastHelperRestart = now
        do { try assertion.start() }
        catch { change(.on, issue: PowerError.helperStopped.localizedDescription) }
    }
}
