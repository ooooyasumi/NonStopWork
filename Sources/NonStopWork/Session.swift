import Foundation

@MainActor
final class Session {
    enum Phase { case off, starting, on, stopping, recovering, needsRecovery }

    private let power: PowerSettings
    private let assertion: IdleAssertion
    let dimming: LidDimming
    let external: ExternalDisplaySleep
    private let defaults: UserDefaults
    private let now: () -> Date
    private(set) var lastEnabledAt: Date?
    private var lastHelperRestart: TimeInterval?
    private(set) var phase: Phase = .off
    private(set) var issue: String?
    private var requestedPower: (enabled: Bool, at: Date)?
    private var powerChange: Task<Void, Never>?
    private var preparingToQuit = false
    var onChange: (() -> Void)?

    init(power: PowerSettings, assertion: IdleAssertion, dimming: LidDimming, external: ExternalDisplaySleep,
         defaults: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.power = power
        self.assertion = assertion
        self.dimming = dimming
        self.external = external
        self.defaults = defaults
        self.now = now
        lastEnabledAt = defaults.object(forKey: "lastEnabledAt") as? Date
        assertion.onUnexpectedExit = { [weak self] in self?.replaceLostAssertion() }
        dimming.onChange = { [weak self] in self?.onChange?() }
        external.onChange = { [weak self] in self?.onChange?() }
        if recoveryTarget != nil { phase = .needsRecovery }
    }

    var isRunning: Bool { phase == .on || phase == .stopping }
    var powerSwitchOn: Bool { requestedPower?.enabled ?? (phase == .starting || phase == .on) }
    var hasPendingPowerRequest: Bool { powerChange != nil }
    var canTogglePower: Bool {
        guard !preparingToQuit else { return false }
        switch phase {
        case .off, .on: return true
        case .starting, .stopping: return hasPendingPowerRequest
        case .recovering, .needsRecovery: return false
        }
    }
    var autoDim: Bool { defaults.bool(forKey: "autoDimOnClose") }
    var sleepExternal: Bool { defaults.bool(forKey: "sleepExternalOnClose") }
    var canToggleDim: Bool { !preparingToQuit && phase == .on && powerSwitchOn && dimming.hasLid }
    var canToggleExternal: Bool { canToggleDim && external.hasDisplay }
    var secondsSinceEnabled: Int? {
        lastEnabledAt.map { Int(max(0, now().timeIntervalSince($0))) }
    }
    static func formatted(_ total: Int) -> String {
        String(format: "%02ld:%02ld:%02ld", total / 3600, total / 60 % 60, total % 60)
    }

    private var recoveryTarget: Bool? {
        (defaults.object(forKey: "sleepSettingToRestore") as? NSNumber)?.boolValue
    }

    private func saveRecoveryTarget(_ target: Bool?) async {
        guard recoveryTarget != target else { return }
        defaults.set(target, forKey: "sleepSettingToRestore")
        await Self.flush(defaults)
    }

    private nonisolated static func flush(_ store: UserDefaults) async { store.synchronize() }

    private func change(_ newPhase: Phase, issue newIssue: String? = nil) {
        phase = newPhase
        issue = newIssue
        updateDisplayPolicy()
        onChange?()
    }

    private func updateDisplayPolicy() {
        let awake = phase == .on && powerSwitchOn && !preparingToQuit
        dimming.setEnabled(awake && autoDim)
        external.configure(awake: awake, enabled: autoDim && sleepExternal)
    }

    func recover() async {
        guard phase == .off || phase == .needsRecovery else { return }
        dimming.setEnabled(false)
        guard let target = recoveryTarget else { return }
        change(.recovering)
        await dimming.waitUntilSettled()
        do {
            try await ensureSleepDisabled(target)
            await saveRecoveryTarget(nil)
            change(.off)
        } catch {
            change(.needsRecovery, issue: error.localizedDescription)
        }
    }

    func setAutoDim(_ enabled: Bool) {
        guard canToggleDim, autoDim != enabled else { return }
        defaults.set(enabled, forKey: "autoDimOnClose")
        updateDisplayPolicy()
        onChange?()
    }

    func setSleepExternal(_ enabled: Bool) {
        guard canToggleExternal, sleepExternal != enabled else { return }
        defaults.set(enabled, forKey: "sleepExternalOnClose")
        updateDisplayPolicy()
        onChange?()
    }

    func requestPower(_ enabled: Bool) {
        guard canTogglePower, enabled != powerSwitchOn else { return }
        requestedPower = (enabled, now())
        updateDisplayPolicy()
        if powerChange == nil {
            powerChange = Task {
                while let request = requestedPower, request.enabled != isRunning {
                    if request.enabled {
                        await start(clickedAt: request.at)
                    } else {
                        await stop()
                    }
                    // A failed or cancelled write must not trigger another authorization prompt.
                    guard isRunning == request.enabled else { break }
                }
                requestedPower = nil
                powerChange = nil
                updateDisplayPolicy()
                onChange?()
            }
        }
        onChange?()
    }

    func waitForPowerChange() async { await powerChange?.value }

    func start(clickedAt: Date? = nil) async {
        guard phase == .off else { return }
        let startedAt = clickedAt ?? now()
        change(.starting)
        do {
            let alreadyDisabled = try await power.sleepDisabled()
            // Start the process first so a launch failure cannot leave pmset changed.
            try assertion.start()
            if !alreadyDisabled {
                await saveRecoveryTarget(false)
                try await power.setSleepDisabled(true)
            }
            // The child may have exited while the authorization sheet was open.
            try assertion.start()
            // Count from the click, even if authorization took time. A cancelled
            // or failed attempt must leave the previous successful click intact.
            let enabledAt = requestedPower.flatMap { $0.enabled ? $0.at : nil } ?? startedAt
            defaults.set(enabledAt, forKey: "lastEnabledAt")
            lastEnabledAt = enabledAt
            lastHelperRestart = nil
            change(.on)
        } catch {
            assertion.stop()
            if let target = recoveryTarget, (try? await power.sleepDisabled()) == target { await saveRecoveryTarget(nil) }
            change(recoveryTarget == nil ? .off : .needsRecovery, issue: error.localizedDescription)
        }
    }

    @discardableResult
    func stop() async -> Bool {
        guard phase == .on else { return phase == .off }
        change(.stopping)
        // Restoring the panel comes first: re-enabling lid sleep can suspend a closed Mac.
        await dimming.waitUntilSettled()
        await external.waitUntilSettled()
        // The saved value exists only when this session changed the system setting.
        if let target = recoveryTarget {
            do {
                try await ensureSleepDisabled(target)
            } catch {
                // A failed verification can follow a successful system write.
                if (try? await power.sleepDisabled()) != target {
                    change(.on, issue: error.localizedDescription)
                    do { try assertion.start() } catch { change(.on, issue: error.localizedDescription) }
                    return false
                }
            }
        }
        assertion.stop()
        await saveRecoveryTarget(nil)
        change(.off)
        return true
    }

    func prepareToQuit() async -> Bool {
        preparingToQuit = true
        defer {
            preparingToQuit = false
            updateDisplayPolicy()
            onChange?()
        }
        await waitForPowerChange()
        if phase == .needsRecovery { await recover() }
        guard await stop() else { return false }
        dimming.setEnabled(false)
        await dimming.waitUntilSettled()
        await external.waitUntilSettled()
        return !dimming.hasPendingRestore
    }

    private func ensureSleepDisabled(_ target: Bool) async throws {
        if try await power.sleepDisabled() != target { try await power.setSleepDisabled(target) }
    }

    private func replaceLostAssertion() {
        guard phase == .on else { return }
        let now = ProcessInfo.processInfo.systemUptime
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
