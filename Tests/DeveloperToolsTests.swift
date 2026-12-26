import Foundation
import Darwin
import Testing
import LidPilotCore
@testable import LidPilotRuntime

struct DeveloperToolsTests {
    @Test func parserRequiresBoundedDurationsAndNeverAcceptsArbitraryControlCommands() throws {
        #expect(try CLICommand.parse(["start", "--mode", "display", "--for", "2h"]) == .start(.display, 7200))
        #expect(try CLICommand.parse(["run", "--mode", "closed", "--", "/bin/echo", "hello world"]) == .run(.closed, 28_800, ["/bin/echo", "hello world"]))
        for args in [["start", "--mode", "display"], ["start", "--mode", "display", "--for", "nanm"],
                     ["stop", "--command", "something"], ["status", "--json", "--json"], ["run", "--"]] {
            #expect(throws: (any Error).self) { try CLICommand.parse(args) }
        }
    }

    @Test func hookProjectionDiscardsAllContentAndRejectsPathsAsIdentifiers() throws {
        let raw = Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"session","turn_id":"turn","prompt":"PRIVATE PROMPT","cwd":"/private/project","transcript_path":"/secret/transcript","tool_input":{"password":"secret"}}"#.utf8)
        let signal = try #require(try HookSignal.decodeProvider(raw, source: .codex, version: "0.154.0"))
        let encoded = String(decoding: try JSONEncoder().encode(signal), as: UTF8.self)
        #expect(!encoded.contains("PRIVATE") && !encoded.contains("password") && !encoded.contains("/secret") && !encoded.contains("cwd"))
        let bad = Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"/private/project","turn_id":"turn"}"#.utf8)
        #expect(throws: (any Error).self) { try HookSignal.decodeProvider(bad, source: .codex, version: "0.154.0") }
        #expect(throws: (any Error).self) { try HookSignal.decodeProvider(raw, source: .codex, version: "0.153.0") }
    }

    @Test func hookLifecycleNeverTreatsSessionOpenOrStopAsFinalTaskSuccess() throws {
        var router = HookRouter()
        let now = Date()
        func signal(_ name: String, turn: String? = nil, task: String? = nil, nonce: String = UUID().uuidString) -> HookSignal {
            HookSignal(source: .codex, adapterVersion: "0.154.0", eventName: name, sessionID: "s", turnID: turn, taskID: task, capturedAt: now, nonce: nonce)
        }
        #expect(try router.events(for: signal("SessionStart"), now: now).isEmpty)
        let start = signal("UserPromptSubmit", turn: "turn", nonce: "event-1")
        #expect(try router.events(for: start, now: now).first?.state == .working)
        #expect(try router.events(for: start, now: now).isEmpty)
        #expect(try router.events(for: signal("PermissionRequest", turn: "turn"), now: now).first?.state == .waiting)
        #expect(try router.events(for: signal("SubagentStart", turn: "turn", task: "child"), now: now).first?.taskID == "child")
        #expect(try router.events(for: signal("Stop", turn: "turn"), now: now).first?.state == .idle)
        #expect(try router.events(for: signal("PreToolUse", turn: "turn"), now: now).first?.state == .working)
        #expect(try router.events(for: signal("SubagentStop", turn: "turn", task: "child"), now: now).first?.state == .finished)
    }

    @Test func hookConfigInstallIsIdempotentAndRemovalPreservesOtherHandlers() throws {
        let original = Data(#"{"theme":"light","hooks":{"Stop":[{"matcher":"","hooks":[{"type":"command","command":"my-existing-hook"}]}]}}"#.utf8)
        let first = try HookConfiguration.updated(original, source: .claude, version: "2.1.112", executable: "/Applications/My App's.app/Contents/MacOS/lidpilot", install: true)
        let second = try HookConfiguration.updated(first, source: .claude, version: "2.1.112", executable: "/Applications/My App's.app/Contents/MacOS/lidpilot", install: true)
        #expect(first == second)
        let removed = try HookConfiguration.updated(second, source: .claude, version: "2.1.112", executable: "/anywhere/lidpilot", install: false)
        let dictionary = try #require(try JSONSerialization.jsonObject(with: removed) as? NSDictionary)
        #expect(dictionary == (try JSONSerialization.jsonObject(with: original) as? NSDictionary))
        #expect(String(decoding: first, as: UTF8.self).contains("my-existing-hook"))
    }

    @Test func hookEditsPreserveEmptyGroupsAndCommandsThatOnlyMentionTheMarker() throws {
        let original = Data(#"""
        {"hooks":{"Stop":[
          {"matcher":"future","hooks":[]},
          {"hooks":[
            {"type":"command","command":"echo hook codex --adapter-version 0.154.0 # lidpilot-hook-v1"},
            {"type":"command","command":"'/bin/echo' 'other' hook codex --adapter-version 0.154.0 # lidpilot-hook-v1"},
            {"type":"command","command":"'/bin/echo' hook codex --adapter-version 0.154.0 && other # lidpilot-hook-v1"}
          ]}
        ]}}
        """#.utf8)
        let path = "/Applications/It's Sam's.app/Contents/MacOS/lidpilot-cli"
        #expect(try HookConfiguration.installation(original, source: .codex, executable: path) == .missing)
        let installed = try HookConfiguration.updated(original, source: .codex, version: "0.154.0", executable: path, install: true)
        #expect(try HookConfiguration.installation(installed, source: .codex, executable: path) == .installed)
        let removed = try HookConfiguration.updated(installed, source: .codex, version: "0.154.0", executable: "/moved/lidpilot", install: false)
        #expect(try JSONSerialization.jsonObject(with: removed) as? NSDictionary == JSONSerialization.jsonObject(with: original) as? NSDictionary)
    }

    @Test func repeatedHookEditsLeaveExistingBytesAndFileIdentityAlone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lidpilot-no-op-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("hooks.json"), executable = URL(fileURLWithPath: "/bin/echo")
        func change(_ install: Bool) throws {
            try CLIFileOperations.configureHooks(at: url, source: .codex, version: "0.154.0", executable: executable, install: install)
        }
        try change(false)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        for install in [true, false] {
            try change(install)
            let data = try Data(contentsOf: url) + Data("\n\n".utf8)
            try data.write(to: url)
            var before = stat(), after = stat()
            try #require(lstat(url.path, &before) == 0)
            try change(install)
            try #require(lstat(url.path, &after) == 0)
            #expect(before.st_ino == after.st_ino)
            #expect(try Data(contentsOf: url) == data)
        }
    }

    @Test func hookEditsRefuseConcurrentWritersWithoutChangingTheFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lidpilot-hook-write-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("settings.json")
        let original = Data(#"{"other":true}"#.utf8)
        try CLIFileOperations.export(original, to: file)
        let lock = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        try #require(lock >= 0)
        defer { close(lock) }
        try #require(flock(lock, LOCK_EX | LOCK_NB) == 0)
        #expect(throws: ControlError.busy) {
            try CLIFileOperations.configureHooks(at: file, source: .claude, version: "2.1.112",
                executable: URL(fileURLWithPath: "/bin/echo"), install: true)
        }
        #expect(try Data(contentsOf: file) == original)
    }

    @Test func hookInstallationDistinguishesMissingCompletePartialAndDifferentApp() throws {
        let executable = "/Applications/LidPilot.app/Contents/MacOS/lidpilot-cli"
        #expect(try HookConfiguration.installation(nil, source: .codex, executable: executable) == .missing)
        let installed = try HookConfiguration.updated(nil, source: .codex, version: "0.154.0", executable: executable, install: true)
        #expect(try HookConfiguration.installation(installed, source: .codex, executable: executable) == .installed)
        #expect(try HookConfiguration.installation(installed, source: .codex, executable: "/different/lidpilot-cli") == .needsRepair)
        var document = try #require(try JSONSerialization.jsonObject(with: installed) as? [String: Any])
        var hooks = try #require(document["hooks"] as? [String: Any])
        hooks.removeValue(forKey: "UserPromptSubmit"); document["hooks"] = hooks
        let partial = try JSONSerialization.data(withJSONObject: document)
        #expect(try HookConfiguration.installation(partial, source: .codex, executable: executable) == .needsRepair)
        var duplicateDocument = try #require(try JSONSerialization.jsonObject(with: installed) as? [String: Any])
        var duplicateHooks = try #require(duplicateDocument["hooks"] as? [String: Any])
        let stop = try #require(duplicateHooks["Stop"] as? [[String: Any]])
        duplicateHooks["Stop"] = stop + stop
        duplicateDocument["hooks"] = duplicateHooks
        #expect(try HookConfiguration.installation(JSONSerialization.data(withJSONObject: duplicateDocument), source: .codex, executable: executable) == .needsRepair)
        let repaired = try HookConfiguration.updated(JSONSerialization.data(withJSONObject: duplicateDocument), source: .codex, version: "0.154.0", executable: executable, install: true)
        #expect(try HookConfiguration.installation(repaired, source: .codex, executable: executable) == .installed)
        #expect(throws: (any Error).self) {
            try HookConfiguration.installation(Data("not JSON".utf8), source: .codex, executable: executable)
        }
    }

    @Test func nativeHookSetupUsesGuardedFilesAndPreservesUnrelatedConfiguration() throws {
        let folder = URL(fileURLWithPath: "/private/tmp/lidpilot-hook-setup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("hooks.json"), executable = URL(fileURLWithPath: "/bin/echo")
        let original = Data(#"{"other":true,"hooks":{"Stop":[{"hooks":[{"type":"command","command":"other-hook"}]}]}}"#.utf8)
        try CLIFileOperations.export(original, to: url)
        try CLIFileOperations.configureHooks(at: url, source: .codex, version: "0.154.0", executable: executable, install: true)
        #expect(try CLIFileOperations.hookInstallation(at: url, source: .codex, executable: executable) == .installed)
        try CLIFileOperations.configureHooks(at: url, source: .codex, version: "0.154.0", executable: executable, install: false)
        #expect(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary == JSONSerialization.jsonObject(with: original) as? NSDictionary)
        #expect(try CLIFileOperations.hookInstallation(at: url, source: .codex, executable: executable) == .missing)
        let link = folder.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        #expect(throws: ControlError.unsafePath) { try CLIFileOperations.hookInstallation(at: link, source: .codex, executable: executable) }
        #expect(throws: ControlError.unsafePath) {
            try CLIFileOperations.configureHooks(at: link, source: .codex, version: "0.154.0", executable: executable, install: true)
        }
    }

    @Test func managedCodexLinkRequiresConfirmedLocalTargetAndPreservesHandlers() throws {
        let home = URL(fileURLWithPath: "/private/tmp/LP-\(UUID())", isDirectory: true)
        let folder = home.appendingPathComponent("managed/hooks", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let config = home.appendingPathComponent("hooks.json")
        let file = folder.appendingPathComponent("codex-hooks.json")
        let executable = URL(fileURLWithPath: "/bin/echo")
        let prior = Data(#"{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"other"}]}]}}"#.utf8)
        try CLIFileOperations.export(prior, to: file)
        try FileManager.default.createSymbolicLink(at: config, withDestinationURL: file)
        func change(_ install: Bool, _ target: URL?) throws {
            try CLIFileOperations.configureHooks(at: config, source: .codex, version: "0.154.0",
                executable: executable, install: install, confirmedTarget: target)
        }
        #expect(try CLIFileOperations.hookInstallation(at: config, source: .codex, executable: executable) == .missing)
        #expect(throws: ControlError.unsafePath) { try change(true, nil) }
        try change(true, file)
        #expect(try CLIFileOperations.hookInstallation(at: config, source: .codex, executable: executable) == .installed)
        try change(false, file)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: config.path) == file.path)
        #expect(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary == JSONSerialization.jsonObject(with: prior) as? NSDictionary)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: folder.path)
        #expect(throws: ControlError.unsafePath) { try change(true, file) }
        try FileManager.default.removeItem(at: config)
        try FileManager.default.createSymbolicLink(at: config, withDestinationURL: home.deletingLastPathComponent().appendingPathComponent("outside.json"))
        #expect(throws: ControlError.unsafePath) { try change(true, file) }
    }

    @Test func oversizedHookUpdatePreservesTheOriginalReadableConfiguration() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lidpilot-hooks-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("hooks.json"), executable = URL(fileURLWithPath: "/bin/echo")
        let original = try JSONSerialization.data(withJSONObject: ["other": String(repeating: "x", count: 1_048_000)])
        try CLIFileOperations.export(original, to: url)
        #expect(throws: ControlError.oversized) {
            try CLIFileOperations.configureHooks(at: url, source: .codex, version: "0.154.0", executable: executable, install: true)
        }
        #expect(try Data(contentsOf: url) == original)
        #expect(try CLIFileOperations.hookInstallation(at: url, source: .codex, executable: executable) == .missing)
    }

    @Test func uncorrelatedClaudeStopCannotEndNewerTurnAndDisconnectReleasesChildren() throws {
        var router = HookRouter(), registry = WorkloadRegistry()
        let clock = ClockSample(continuousSeconds: 100, wallDate: Date(), bootID: "hooks-test")
        func signal(_ name: String, task: String? = nil) -> HookSignal {
            HookSignal(source: .claude, adapterVersion: "2.1.112", eventName: name, sessionID: "session", taskID: task, capturedAt: clock.wallDate)
        }
        let first = try #require(try router.events(for: signal("UserPromptSubmit"), now: clock.wallDate).first)
        try registry.apply(first, mode: .display, at: clock)
        let child = try #require(try router.events(for: signal("SubagentStart", task: "child"), now: clock.wallDate).first)
        try registry.apply(child, mode: .display, at: clock)
        let second = try #require(try router.events(for: signal("UserPromptSubmit"), now: clock.wallDate).first)
        try registry.apply(second, mode: .display, at: clock)
        #expect(first.turnID != second.turnID)
        #expect(try router.events(for: signal("Stop"), workloads: registry.records, now: clock.wallDate).isEmpty)
        let finishedChild = try #require(try router.events(for: signal("SubagentStop", task: "child"), workloads: registry.records, now: clock.wallDate).first)
        #expect(finishedChild.turnID == first.turnID)
        let disconnected = try router.events(for: signal("SessionEnd"), workloads: registry.records, now: clock.wallDate)
        #expect(disconnected.count == 3 && disconnected.allSatisfy { $0.state == .unknown })
    }

    @Test func incompleteSocketFrameHasAnAbsoluteDeadline() throws {
        var sockets: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0)
        defer { close(sockets[0]); close(sockets[1]) }
        var header: UInt32 = UInt32(20).bigEndian
        _ = withUnsafeBytes(of: &header) { Darwin.write(sockets[0], $0.baseAddress!, $0.count) }
        let began = ProcessInfo.processInfo.systemUptime
        #expect(throws: ControlError.timedOut) { try LocalControl.readFrame(sockets[1], timeout: 0.1) }
        #expect(ProcessInfo.processInfo.systemUptime - began < 1)
    }

    @Test func exportAndInstallRefuseToOverwriteAndRemovalChecksOwnership() throws {
        let directory = URL(fileURLWithPath: "/private/tmp/lidpilot-cli-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("report.json")
        try CLIFileOperations.export(Data("report".utf8), to: target)
        #expect(throws: (any Error).self) { try CLIFileOperations.export(Data("overwritten".utf8), to: target) }
        #expect(try Data(contentsOf: target) == Data("report".utf8))
        try CLIFileOperations.install(executable: URL(fileURLWithPath: "/bin/echo"), directory: directory)
        #expect(throws: (any Error).self) { try CLIFileOperations.install(executable: URL(fileURLWithPath: "/bin/cat"), directory: directory) }
        #expect(throws: (any Error).self) { try CLIFileOperations.install(executable: URL(fileURLWithPath: "/bin/cat"), directory: directory, remove: true) }
        try CLIFileOperations.install(executable: URL(fileURLWithPath: "/bin/echo"), directory: directory, remove: true)
    }

    @Test func failedExportCleansOnlyThePartialFileItCreated() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lidpilot-failed-export-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("report.json")
        let other = Data("another writer".utf8)
        for replaced in [false, true] {
            #expect(throws: ControlError.unsafePath) {
                try CLIFileOperations.withNewFile(at: url.path) { fd in
                    try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: Data("partial".utf8))
                    if replaced { try other.write(to: url, options: .atomic) }
                    throw ControlError.unsafePath
                }
            }
            if replaced {
                #expect(try Data(contentsOf: url) == other)
            } else {
                #expect(!FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    @Test func socketRoundTripIsBoundedAndRejectsUnsafeEndpointDirectory() async throws {
        let directory = "/private/tmp/lp-socket-\(UUID().uuidString)"
        let path = directory + "/control.sock"
        let server = LocalControlServer { request in ControlReply(code: .success, message: request.operation.rawValue) }
        try server.start(path: path)
        defer { server.stop(); try? FileManager.default.removeItem(atPath: directory) }
        let response = try await Task.detached { try LocalControl.send(ControlRequest(.status), path: path, timeout: 2) }.value
        #expect(response.code == .success && response.message == "status")
        let retry = LocalControlServer { _ in ControlReply(code: .success, message: "reconnected") }
        defer { retry.stop() }
        #expect(throws: ControlError.busy) { try retry.start(path: path) }
        let original = try await Task.detached { try LocalControl.send(ControlRequest(.status), path: path, timeout: 2) }.value
        #expect(original.message == "status")
        server.stop()
        try retry.start(path: path)
        let restored = try await Task.detached { try LocalControl.send(ControlRequest(.status), path: path, timeout: 2) }.value
        #expect(restored.message == "reconnected")
        chmod(directory, 0o755)
        #expect(throws: (any Error).self) { try LocalControl.send(ControlRequest(.status), path: path) }
        chmod(directory, 0o700)
    }

    @Test func releasingAControlServerRemovesOnlyItsOwnSocket() throws {
        let directory = "/private/tmp/lp-lifetime-\(UUID().uuidString)"
        let path = directory + "/control.sock"
        defer { try? FileManager.default.removeItem(atPath: directory) }
        for replacePath in [false, true] {
            var server: LocalControlServer? = LocalControlServer { _ in ControlReply(code: .success, message: "ok") }
            try server?.start(path: path)
            #expect(FileManager.default.fileExists(atPath: path))
            if replacePath {
                try FileManager.default.moveItem(atPath: path, toPath: directory + "/retired.sock")
                try Data("replacement".utf8).write(to: URL(fileURLWithPath: path))
            }
            server = nil
            #expect(FileManager.default.fileExists(atPath: path) == replacePath)
        }
    }

    @Test func commandSupervisorPreservesStatusAndWaitsForKnownChildren() throws {
        #expect(try CommandSupervisor.run(arguments: ["/bin/sh", "-c", "exit 23"], heartbeat: {}) == 23)
        #expect(try CommandSupervisor.run(arguments: ["/a/missing/lidpilot-test-command"], heartbeat: {}) == 127)
        let start = ProcessInfo.processInfo.systemUptime
        #expect(try CommandSupervisor.run(arguments: ["/bin/sh", "-c", "sleep 0.4 & exit 0"], heartbeat: {}) == 0)
        #expect(ProcessInfo.processInfo.systemUptime - start >= 0.35)
    }
}
