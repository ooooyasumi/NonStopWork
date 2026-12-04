import Foundation

func tr(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

enum PowerError: LocalizedError, Equatable {
    case unreadable, authorizationCancelled, authorizationFailed, authorizationInactive, updateFailed, helperStopped

    var errorDescription: String? {
        switch self {
        case .unreadable: return tr("power.readError")
        case .authorizationCancelled: return tr("power.cancelled")
        case .authorizationFailed: return tr("power.grantError")
        case .authorizationInactive: return tr("power.grantInactive")
        case .updateFailed: return tr("power.writeError")
        case .helperStopped: return tr("power.helperError")
        }
    }
}

protocol PowerSettings {
    func sleepDisabled() async throws -> Bool
    func setSleepDisabled(_ enabled: Bool) async throws
}

struct MacPowerSettings: PowerSettings {
    typealias RunCommand = (String, [String]) async throws -> (Int32, String)
    private let grant: SleepAuthorization
    private let run: RunCommand
    private let fileExists: (String) -> Bool

    init(uid: uid_t = getuid(), run: @escaping RunCommand = runCommand,
         fileExists: @escaping (String) -> Bool = FileManager.default.fileExists(atPath:)) {
        self.grant = SleepAuthorization(uid: uid)
        self.run = run
        self.fileExists = fileExists
    }

    static func runCommand(_ path: String, _ arguments: [String]) async throws -> (Int32, String) {
        // Reading the pipe to EOF also drains it while the child is running.
        try await Task.detached {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            if path == "/usr/bin/sudo" {
                var environment = ProcessInfo.processInfo.environment
                environment["LC_ALL"] = "C"
                process.environment = environment
            }
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }

    static func parseSleepDisabled(_ output: String) throws -> Bool {
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.first == "SleepDisabled" {
                guard fields.count == 2, ["0", "1"].contains(fields[1]) else {
                    throw PowerError.unreadable
                }
                return fields[1] == "1"
            }
        }
        // pmset omits the key on systems where the override has never been set.
        guard output.contains("Currently in use:") else { throw PowerError.unreadable }
        return false
    }

    func sleepDisabled() async throws -> Bool {
        let (status, output) = try await run("/usr/bin/pmset", ["-g"])
        guard status == 0 else { throw PowerError.unreadable }
        return try Self.parseSleepDisabled(output)
    }

    func setSleepDisabled(_ enabled: Bool) async throws {
        // With a command, -k ignores cached credentials. -n never asks for a
        // password, so this also honors an existing administrator-provided grant.
        let arguments = ["-n", "-k", "--", "/usr/bin/pmset", "-a", "disablesleep", enabled ? "1" : "0"]
        var (status, output) = try await run("/usr/bin/sudo", arguments)
        if status != 0 && SleepAuthorization.isAuthenticationFailure(output) {
            guard !fileExists(grant.path) else { throw PowerError.authorizationInactive }
            try await installGrant()
            (status, output) = try await run("/usr/bin/sudo", arguments)
            if status != 0 && SleepAuthorization.isAuthenticationFailure(output) { throw PowerError.authorizationInactive }
        }
        guard status == 0, try await sleepDisabled() == enabled else { throw PowerError.updateFailed }
    }

    private func installGrant() async throws {
        let (status, output) = try await run("/usr/bin/osascript", [
            "-e", SleepAuthorization.authorizationScript, grant.installScript, tr("power.grantPrompt")
        ])
        if status != 0 && output.contains("(-128)") { throw PowerError.authorizationCancelled }
        guard status == 0 else { throw PowerError.authorizationFailed }
    }
}

@MainActor
protocol IdleAssertion: AnyObject {
    var onUnexpectedExit: (() -> Void)? { get set }
    func start() throws
    func stop()
}

@MainActor
final class Caffeinate: IdleAssertion {
    var onUnexpectedExit: (() -> Void)?
    private var child: Process?

    func start() throws {
        if child?.isRunning == true { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        // -i holds idle system sleep, -d holds display sleep, -w ties both to this app.
        process.arguments = ["-i", "-d", "-w", String(ProcessInfo.processInfo.processIdentifier)]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] finished in
            Task { @MainActor in
                guard let self, self.child === finished else { return }
                self.child = nil
                self.onUnexpectedExit?()
            }
        }
        try process.run()
        child = process
    }

    func stop() {
        guard let process = child else { return }
        child = nil
        if process.isRunning { process.terminate() }
    }
}
