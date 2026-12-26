import Foundation
import Testing
import LidPilotCore
import LidPilotRuntime

struct HookRouterOrderingTests {
    /// Hooks captured at different times can arrive together on the app's queue.
    private struct Fixture {
        let source: WorkloadSource
        var clock = ClockSample(continuousSeconds: 100, wallDate: Date(timeIntervalSince1970: 1_700_000_000),
                                bootID: "hook-ordering")
        var router = HookRouter()
        var registry = WorkloadRegistry()

        @discardableResult
        mutating func send(_ name: String, at second: Double, turn: String? = nil,
                           task: String? = nil, tool: String? = nil) throws -> [WorkloadEvent] {
            var payload = ["hook_event_name": name, "session_id": "session"]
            payload["turn_id"] = turn
            payload["agent_id"] = task
            payload["tool_use_id"] = tool
            let signal = try #require(try HookSignal.decodeProvider(
                JSONSerialization.data(withJSONObject: payload), source: source,
                version: source == .codex ? "0.154.0" : "2.1.112",
                at: clock.wallDate.addingTimeInterval(second - 60)))
            let events = try router.events(for: signal, workloads: registry.records, now: clock.wallDate)
            for event in events { try registry.apply(event, mode: .display, at: clock) }
            return events
        }
    }

    @Test(arguments: [WorkloadSource.codex, .claude])
    func childCompletionUsesItsOwnLastActivityAcrossTurns(source: WorkloadSource) throws {
        var hooks = Fixture(source: source)
        let old = source == .codex ? "old" : nil
        let first = try #require(try hooks.send("UserPromptSubmit", at: 1, turn: old).first)
        try hooks.send("SubagentStart", at: 2, turn: old, task: "a")
        try hooks.send("SubagentStart", at: 3, turn: old, task: "b")
        try hooks.send("UserPromptSubmit", at: 7, turn: source == .codex ? "new" : nil)
        try hooks.send("PreToolUse", at: 8, turn: old, task: "b", tool: "tool")

        try hooks.send("SubagentStop", at: 4, turn: old, task: "a")
        try hooks.send("SubagentStop", at: 5, turn: old, task: "b")
        if source == .claude {
            #expect(try hooks.send("PostToolUse", at: 5, tool: "unidentified").isEmpty)
            #expect(try hooks.send("Stop", at: 6).isEmpty)
        }
        try hooks.send("SubagentStart", at: 9, turn: old, task: "a")
        let child = try #require(hooks.registry.records.first { $0.taskID == "a" })
        #expect(child.turnID == first.turnID && child.state == .finished)
        #expect(hooks.registry.records.first { $0.taskID == "b" }?.state == .working)
        #expect(hooks.registry.activeHolds(at: hooks.clock).count == 3)
    }

    @Test(arguments: [WorkloadSource.codex, .claude])
    func toolReplayIsScopedToTheResolvedTurnAndTask(source: WorkloadSource) throws {
        var hooks = Fixture(source: source)
        let old = source == .codex ? "old" : nil
        let new = source == .codex ? "new" : nil
        try hooks.send("UserPromptSubmit", at: 1, turn: old)
        try hooks.send("PreToolUse", at: 2, turn: old, tool: "reused")
        #expect(try hooks.send("PreToolUse", at: 3, turn: old, tool: "reused").isEmpty)
        let prompt = try #require(try hooks.send("UserPromptSubmit", at: 4, turn: new).first)
        let tool = try hooks.send("PreToolUse", at: 5, turn: new, tool: "reused")
        #expect(tool.first?.turnID == prompt.turnID)
        let child = try hooks.send("PreToolUse", at: 6, turn: new, task: "child", tool: "reused")
        #expect(child.first?.taskID == "child")
        #expect(try hooks.send("PreToolUse", at: 7, turn: new, task: "child", tool: "reused").isEmpty)
        #expect(try hooks.send("PostToolUse", at: 8, turn: new, tool: "reused").count == 1)
    }

    @Test(arguments: ["SessionEnd", "Interrupt"])
    func delayedCancellationOnlyReleasesMatchingOlderWork(event: String) throws {
        var hooks = Fixture(source: .codex)
        try hooks.send("UserPromptSubmit", at: 1, turn: "old")
        try hooks.send("SubagentStart", at: 2, turn: "old", task: "a")
        try hooks.send("SubagentStart", at: 3, turn: "old", task: "b")
        try hooks.send("UserPromptSubmit", at: 4, turn: "other")
        try hooks.send("PreToolUse", at: 7, turn: "old", task: "b")
        try hooks.send("UserPromptSubmit", at: 8, turn: "new")
        let beforeCancellation = hooks.registry
        try hooks.send(event, at: 6, turn: event == "Interrupt" ? "old" : nil)
        // The controller can suspend while applying a cancellation to several children.
        var pending = hooks
        pending.registry = beforeCancellation
        #expect(try pending.send("PostToolUse", at: 6.5, turn: "old", task: "a").isEmpty)
        try hooks.send("SubagentStop", at: 5, turn: "old", task: "a")
        #expect(try hooks.send("PreToolUse", at: 5, turn: "old", task: "a").isEmpty)
        #expect(try hooks.send("PostToolUse", at: 6.5, turn: "old", task: "a").isEmpty)

        let states = hooks.registry.records.map(\.state)
        #expect(states == [.unknown, .unknown, .working, event == "Interrupt" ? .working : .unknown, .working])
    }

    @Test(arguments: ["PreToolUse", "PostToolUse"])
    func delayedCodexStopAndContinuationAffectOnlyTheirOriginalTurn(tool: String) throws {
        var hooks = Fixture(source: .codex)
        try hooks.send("UserPromptSubmit", at: 1, turn: "old")
        try hooks.send("UserPromptSubmit", at: 5, turn: "new")
        try hooks.send("Stop", at: 3, turn: "old")
        try hooks.send("Stop", at: 4, turn: "new")
        #expect(hooks.registry.records.map(\.state) == [.idle, .working])
        let end = hooks.registry.records.first?.hardDeadline
        hooks.clock = ClockSample(continuousSeconds: 101, wallDate: hooks.clock.wallDate, bootID: hooks.clock.bootID)
        try hooks.send(tool, at: 4, turn: "old")
        try hooks.send("Stop", at: 3.5, turn: "old")
        #expect(hooks.registry.records.first?.state == .working)
        #expect(hooks.registry.records.first?.hardDeadline == end)
        #expect(try hooks.send(tool, at: 4, turn: "missing").isEmpty)
        try hooks.send("SessionStart", at: 7)
        #expect(try hooks.send(tool, at: 6, turn: "old").isEmpty)
    }

    @Test func activeChildOrderingSurvivesHistoryRotation() throws {
        var hooks = Fixture(source: .codex)
        try hooks.send("UserPromptSubmit", at: 1, turn: "turn")
        try hooks.send("SubagentStart", at: 2, turn: "turn", task: "active")
        // Missed starts still consume bounded terminal identities.
        for index in 0..<510 {
            try hooks.send("SubagentStop", at: 4, turn: "turn", task: "missed-\(index)")
        }
        try hooks.send("PreToolUse", at: 5, turn: "turn", tool: "parent")
        try hooks.send("SubagentStop", at: 3, turn: "turn", task: "active")
        #expect(hooks.registry.records.map(\.state) == [.working, .finished])
    }
}
