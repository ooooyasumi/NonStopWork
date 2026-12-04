import AppKit
import Combine
import IOKit.pwr_mgt

enum DisplaySleepResult { case requested, alreadyAsleep, failed }

@MainActor
protocol ExternalDisplayControl: AnyObject {
    var connectedIDs: Set<CGDirectDisplayID>? { get }
    var changes: AnyPublisher<Void, Never> { get }
    func preventIdleDisplaySleep(_ prevent: Bool)
    func sleepDisplays() async -> DisplaySleepResult
    func wakeDisplays()
}

@MainActor
final class MacExternalDisplays: ExternalDisplayControl {
    private var displayAssertion: IOPMAssertionID?
    var changes: AnyPublisher<Void, Never> {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .map { _ in () }.receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }
    var connectedIDs: Set<CGDirectDisplayID>? {
        // The online list includes sleeping and mirrored displays.
        onlineDisplayIDs().map { Set($0.filter { CGDisplayIsBuiltin($0) == 0 }) }
    }

    func preventIdleDisplaySleep(_ prevent: Bool) {
        guard prevent != (displayAssertion != nil) else { return }
        if let assertion = displayAssertion {
            IOPMAssertionRelease(assertion)
            displayAssertion = nil
        } else {
            var assertion = IOPMAssertionID(0)
            if IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "NonStopWork" as CFString, &assertion) == kIOReturnSuccess {
                displayAssertion = assertion
            }
        }
    }

    func sleepDisplays() async -> DisplaySleepResult {
        guard let ids = connectedIDs else { return .failed }
        guard ids.contains(where: { CGDisplayIsAsleep($0) == 0 }) else { return .alreadyAsleep }
        guard let (code, output) = try? await MacPowerSettings.runCommand("/usr/bin/pmset", ["displaysleepnow"]),
              code == 0, !output.localizedCaseInsensitiveContains("failed") else { return .failed }
        return .requested
    }

    func wakeDisplays() {
        var activity = IOPMAssertionID(0)
        // This one-shot declaration times out according to the system display timer.
        IOPMAssertionDeclareUserActivity("NonStopWork display wake" as CFString, kIOPMUserActiveLocal, &activity)
    }

    deinit { if let displayAssertion { IOPMAssertionRelease(displayAssertion) } }
}

@MainActor
final class ExternalDisplaySleep {
    private let lid: LidSensing
    private let hardware: ExternalDisplayControl
    private let settleDelay: Duration
    private var observations = Set<AnyCancellable>()
    private var connected: Set<CGDirectDisplayID>
    private var closed: Bool
    private var awake = false
    private var enabled = false
    private var attempted = Set<CGDirectDisplayID>()
    private var putToSleep = Set<CGDirectDisplayID>()
    private var work: Task<Void, Never>?
    var hasDisplay: Bool { !connected.isEmpty }
    private(set) var issue: String? {
        didSet { if issue != oldValue { onChange?() } }
    }
    var onChange: (() -> Void)?

    init(lid: LidSensing, hardware: ExternalDisplayControl, settleDelay: Duration = .milliseconds(500)) {
        self.lid = lid
        self.hardware = hardware
        self.settleDelay = settleDelay
        connected = hardware.connectedIDs ?? []
        closed = lid.isClosed ?? false
        lid.changes.sink { [weak self] in
            guard let self, let value = self.lid.isClosed, self.closed != value else { return }
            self.closed = value
            self.reconcile()
        }.store(in: &observations)
        hardware.changes.sink { [weak self] in self?.refreshDisplays() }.store(in: &observations)
    }

    func configure(awake: Bool, enabled: Bool) {
        self.awake = awake
        self.enabled = enabled
        reconcile()
    }

    private func refreshDisplays() {
        guard let ids = hardware.connectedIDs, connected != ids else { return }
        let wasVisible = hasDisplay
        connected = ids
        reconcile()
        if wasVisible != hasDisplay { onChange?() }
    }

    private var targets: Set<CGDirectDisplayID> { awake && enabled && closed ? connected : [] }

    private func reconcile() {
        let targets = self.targets
        hardware.preventIdleDisplaySleep(awake && targets.isEmpty)
        attempted.formIntersection(targets)
        putToSleep.formIntersection(connected)
        if targets.isEmpty {
            work?.cancel()
            issue = nil
            if !awake { putToSleep.removeAll() }
        }
        guard work == nil else { return }
        if targets.isEmpty {
            if !putToSleep.isEmpty {
                putToSleep.removeAll()
                hardware.wakeDisplays()
            }
        } else if !targets.isSubset(of: attempted) {
            // Clamshell mode can rearrange displays just after the lid notification.
            work = Task {
                defer {
                    work = nil
                    reconcile()
                }
                do { try await Task.sleep(for: settleDelay) } catch { return }
                refreshDisplays()
                let current = self.targets
                if !current.isSubset(of: attempted) {
                    attempted.formUnion(current)
                    switch await hardware.sleepDisplays() {
                    case .requested:
                        putToSleep.formUnion(current.intersection(connected))
                        issue = nil
                    case .alreadyAsleep: issue = nil
                    case .failed:
                        if !self.targets.isEmpty { issue = tr("external.sleepError") }
                    }
                }
            }
        }
    }

    func waitUntilSettled() async {
        while let work { await work.value }
    }
}
