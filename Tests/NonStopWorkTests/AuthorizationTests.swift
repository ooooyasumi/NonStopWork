import Foundation
import Testing
@testable import NonStopWork

private final class CommandFixture {
    var authorized = false
    var rulePresent = false
    var cancel = false
    var disabled = false
    var powerFailure = false
    var authorizations = 0
    var sudoArguments: [[String]] = []

    func settings() -> MacPowerSettings {
        MacPowerSettings(uid: 501, run: run, fileExists: { path in
            #expect(path == "/private/etc/sudoers.d/nonstopwork-501")
            return self.rulePresent
        })
    }

    private func run(_ path: String, _ args: [String]) async throws -> (Int32, String) {
        switch path {
        case "/usr/bin/osascript":
            authorizations += 1
            let grant = SleepAuthorization(uid: 501)
            #expect(args == ["-e", SleepAuthorization.authorizationScript, grant.installScript, tr("power.grantPrompt")])
            if cancel { return (1, "User canceled. (-128)") }
            rulePresent = true
            authorized = true
            return (0, "")
        case "/usr/bin/sudo":
            sudoArguments.append(args)
            guard authorized else { return (1, "sudo: a password is required") }
            guard !powerFailure else { return (1, "Unable to set power setting") }
            disabled = args.last == "1"
            return (0, "")
        case "/usr/bin/pmset":
            #expect(args == ["-g"])
            return (0, "SleepDisabled \(disabled ? 1 : 0)")
        default:
            Issue.record("Unexpected executable \(path)")
            throw PowerError.updateFailed
        }
    }
}

@Suite
struct AuthorizationTests {
    @Test func oneGrantCoversBothDirectionsAcrossFreshAppInstances() async throws {
        let fixture = CommandFixture()
        try await fixture.settings().setSleepDisabled(true)
        try await fixture.settings().setSleepDisabled(false)
        try await fixture.settings().setSleepDisabled(true)
        #expect(fixture.authorizations == 1 && fixture.disabled)
        let fixed = ["-n", "-k", "--", "/usr/bin/pmset", "-a", "disablesleep"]
        #expect(fixture.sudoArguments == ["1", "1", "0", "1"].map { fixed + [$0] })
    }

    @Test func existingPermissionFromAnAdministratorSkipsInstallation() async throws {
        let fixture = CommandFixture()
        fixture.authorized = true
        try await fixture.settings().setSleepDisabled(false)
        #expect(fixture.authorizations == 0 && !fixture.rulePresent)
    }

    @Test func cancellationLeavesPowerUntouchedAndCanBeRetried() async throws {
        let fixture = CommandFixture()
        fixture.cancel = true
        await #expect(throws: PowerError.authorizationCancelled) { try await fixture.settings().setSleepDisabled(true) }
        #expect(!fixture.disabled && !fixture.rulePresent && fixture.sudoArguments.count == 1)
        fixture.cancel = false
        try await fixture.settings().setSleepDisabled(true)
        #expect(fixture.disabled && fixture.authorizations == 2)
    }

    @Test func inactiveRuleOrPowerFailureDoesNotPromptAgain() async {
        let fixture = CommandFixture()
        fixture.rulePresent = true
        await #expect(throws: PowerError.authorizationInactive) { try await fixture.settings().setSleepDisabled(true) }
        fixture.authorized = true
        fixture.powerFailure = true
        await #expect(throws: PowerError.updateFailed) { try await fixture.settings().setSleepDisabled(true) }
        #expect(fixture.authorizations == 0)
    }

    @Test func generatedAccountRuleHasTwoLiteralCommandsAndValidSyntax() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let grant = SleepAuthorization(uid: 502)
        #expect(grant.rule == "#502 ALL=(root) NOPASSWD: NOSETENV: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1")
        let file = directory.appendingPathComponent(grant.filename)
        try (grant.rule + "\n").write(to: file, atomically: true, encoding: .utf8)
        let (status, _) = try await MacPowerSettings.runCommand("/usr/sbin/visudo", ["-c", "-q", "-f", file.path])
        #expect(status == 0)
    }
}
