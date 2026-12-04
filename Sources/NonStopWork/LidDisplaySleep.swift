import AppKit
import Combine
import IOKit.pwr_mgt

struct DisplayInventory {
    let hasExternalDisplay: Bool
    let hasAwakeDisplay: Bool

    static func read() -> Self? {
        guard let ids = onlineDisplayIDs() else { return nil }
        return Self(hasExternalDisplay: ids.contains { CGDisplayIsBuiltin($0) == 0 },
                    hasAwakeDisplay: ids.contains { CGDisplayIsAsleep($0) == 0 })
    }
}

enum DisplaySleepResult: Equatable { case requested, alreadyAsleep, skipped, failed }

@MainActor
protocol DisplayPowerControl: AnyObject {
    var inventory: DisplayInventory? { get }
    var changes: AnyPublisher<Void, Never> { get }
    func preventIdleDisplaySleep(_ prevent: Bool)
    func sleepDisplays(includingExternal: Bool) async -> DisplaySleepResult
    func wakeDisplays() -> Bool
}

@MainActor
final class MacDisplayPower: DisplayPowerControl {
    private let readDisplays: () -> DisplayInventory?
    private let requestSleep: @MainActor () async -> Bool
    private var displayAssertion: IOPMAssertionID?
    private var userActivity = IOPMAssertionID(0)

    init(readDisplays: @escaping () -> DisplayInventory? = DisplayInventory.read,
         requestSleep: @escaping @MainActor () async -> Bool = MacDisplayPower.runSleepCommand) {
        self.readDisplays = readDisplays
        self.requestSleep = requestSleep
    }

    var inventory: DisplayInventory? { readDisplays() }
    var changes: AnyPublisher<Void, Never> {
        let screens = NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
        let wake = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
        return screens.merge(with: wake).map { _ in () }.receive(on: DispatchQueue.main).eraseToAnyPublisher()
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

    func sleepDisplays(includingExternal: Bool) async -> DisplaySleepResult {
        // pmset addresses every display. Check again immediately before submitting it.
        guard !Task.isCancelled, let inventory, includingExternal || !inventory.hasExternalDisplay else { return .skipped }
        guard inventory.hasAwakeDisplay else { return .alreadyAsleep }
        return await requestSleep() ? .requested : .failed
    }

    static func runSleepCommand() async -> Bool {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        // Launch before yielding the main actor. A lid-open event can then either cancel
        // an unsent request or compensate for a command that has actually been launched.
        return await withCheckedContinuation { continuation in
            guard !Task.isCancelled else {
                continuation.resume(returning: false)
                return
            }
            process.terminationHandler = { child in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                let message = String(decoding: data, as: UTF8.self)
                continuation.resume(returning: child.terminationStatus == 0 && !message.localizedCaseInsensitiveContains("failed"))
            }
            do { try process.run() }
            catch { continuation.resume(returning: false) }
        }
    }

    func wakeDisplays() -> Bool {
        IOPMAssertionDeclareUserActivity("NonStopWork display wake" as CFString, kIOPMUserActiveLocal, &userActivity) == kIOReturnSuccess
    }

    deinit { if let displayAssertion { IOPMAssertionRelease(displayAssertion) } }
}

@MainActor
final class LidDisplaySleep {
    private enum CloseAction { case none, pending, attempted }

    private let lid: LidSensing
    private let hardware: DisplayPowerControl
    private let settleDelay: Duration
    private var observations = Set<AnyCancellable>()
    private var timer: Timer?
    private var closed: Bool?
    private var externalPresent: Bool?
    private var awake = false
    private var enabled = false
    private var includingExternal = false
    private var action = CloseAction.none
    private var lastSleepResult: DisplaySleepResult?
    private var work: Task<Void, Never>?
    private var submitting = false

    var hasLid: Bool { closed != nil }
    var hasExternalDisplay: Bool { externalPresent == true }
    var hasPendingWork: Bool { work != nil }
    private(set) var issue: String? { didSet { if issue != oldValue { onChange?() } } }
    var onChange: (() -> Void)?

    init(lid: LidSensing, hardware: DisplayPowerControl, settleDelay: Duration = .milliseconds(500)) {
        self.lid = lid
        self.hardware = hardware
        self.settleDelay = settleDelay
        closed = lid.isClosed
        externalPresent = hardware.inventory?.hasExternalDisplay
        lid.changes.sink { [weak self] in self?.checkLid() }.store(in: &observations)
        hardware.changes.sink { [weak self] in self?.reconcile() }.store(in: &observations)
    }

    func configure(awake: Bool, sleepOnClose: Bool, includingExternal: Bool) {
        self.awake = awake
        enabled = sleepOnClose
        self.includingExternal = includingExternal
        reconcile()
        if awake && enabled {
            guard timer == nil else { return }
            // Recover a missed lid notification without touching the panel or handling keyboard input.
            let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkLid() }
            }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func checkLid() {
        if lid.isClosed != closed { reconcile() }
    }

    private func reconcile() {
        let previousLid = closed
        let previousExternal = externalPresent
        let previousAction = action
        closed = lid.isClosed
        externalPresent = hardware.inventory?.hasExternalDisplay
        if (previousLid != nil) != hasLid || (previousExternal == true) != hasExternalDisplay { onChange?() }
        if previousLid != closed || !awake || !enabled { issue = nil }

        let permitted = awake && enabled && closed == true && externalPresent != nil && (includingExternal || externalPresent == false)
        if !permitted {
            action = .none
        } else if previousLid == false && (includingExternal || previousExternal == false) {
            // Only a genuine close arms a new request. A transient detach during lid close,
            // hot-plug, manual display wake or repeated notification must not rearm it.
            action = .pending
        }

        hardware.preventIdleDisplaySleep(awake && action == .none)
        if action == .none {
            work?.cancel()
            if let result = lastSleepResult {
                lastSleepResult = nil
                if closed == false || (awake && result == .requested) { wake() }
            } else if submitting && (closed == false || awake) {
                if previousAction != .none || (closed == false && previousLid != false) { wake() }
            }
        } else if action == .pending && work == nil {
            work = Task { await performClose() }
        }
    }

    private func performClose() async {
        defer {
            work = nil
            reconcile()
        }
        do { try await Task.sleep(for: settleDelay) } catch { return }
        reconcile()
        guard !Task.isCancelled, action == .pending else { return }
        action = .attempted
        submitting = true
        let finished = await hardware.sleepDisplays(includingExternal: includingExternal)
        submitting = false
        if finished == .skipped {
            if !Task.isCancelled { action = .none }
            return
        }
        // A new physical close while the old command was in flight keeps its own pending request.
        lastSleepResult = finished
        if finished == .failed && !Task.isCancelled { issue = tr("display.sleepError") }
    }

    private func wake() {
        issue = hardware.wakeDisplays() ? nil : tr("display.wakeError")
    }

    func waitUntilSettled() async {
        while let work { await work.value }
    }

    deinit { timer?.invalidate() }
}
