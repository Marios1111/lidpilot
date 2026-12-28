import Foundation
import Testing
import LidPilotCore
@testable import LidPilotRuntime

@MainActor struct WorkloadControllerTests {
    func setup() -> (SessionController, TestPlatform, TestAssertions, TestTransport) {
        let platform = TestPlatform(), assertions = TestAssertions()
        let transport = TestTransport(platform)
        let controller = SessionController(clock: platform, sampler: platform, power: assertions, helper: transport)
        controller.helperAvailable = true
        return (controller, platform, assertions, transport)
    }
    func event(_ platform: TestPlatform, id: String, sequence: UInt64 = 1, state: WorkloadState = .working,
               source: WorkloadSource = .command, exit: Int? = nil) -> WorkloadEvent {
        WorkloadEvent(eventID: UUID().uuidString, source: source, adapterVersion: "1", sessionID: id,
                      turnID: id, sequence: sequence, timestamp: platform.now().wallDate, state: state, exitCode: exit)
    }

    @Test func hookHistoryPreservesDuplicateChecksAndIndependentRouterCopies() throws {
        let now = Date()
        func signal(_ invocation: Int) -> HookSignal {
            HookSignal(source: .codex, adapterVersion: "0.154.0", eventName: "PreToolUse", sessionID: "session",
                       turnID: "turn", invocationID: "tool-\(invocation)", capturedAt: now)
        }
        var router = HookRouter()
        for i in 0..<512 {
            let events = try router.events(for: signal(i), now: now)
            #expect(events.first?.sequence == UInt64(i + 1))
        }
        // A replay at capacity must be rejected before the window rotates.
        #expect(try router.events(for: signal(511), now: now).isEmpty)
        var copy = router
        #expect(try router.events(for: signal(512), now: now).first?.sequence == 513)
        #expect(try router.events(for: signal(512), now: now).isEmpty)
        #expect(try copy.events(for: signal(511), now: now).isEmpty)
        #expect(try copy.events(for: signal(512), now: now).first?.sequence == 513)
        router.reset()
        #expect(try router.events(for: signal(512), now: now).first?.sequence == 1)
        #expect(try copy.events(for: signal(512), now: now).isEmpty)
    }

    @Test(arguments: [false, true])
    func delayedChildRequiresConfirmedParentDuringAcquisition(parentActive: Bool) async throws {
        let (c, p, a, transport) = setup()
        try c.armWorkloads()
        let now = p.now().wallDate
        func send(_ name: String, _ seconds: Double, task: String? = nil) async throws {
            let signal = HookSignal(source: .codex, adapterVersion: "0.154.0", eventName: name,
                                    sessionID: "session", turnID: "turn", taskID: task,
                                    capturedAt: now.addingTimeInterval(seconds))
            try await c.handleHook(signal, mode: parentActive ? .display : .closed,
                                   policy: SafetyPolicy(), options: WorkloadOptions())
        }
        func waitUntil(_ ready: () -> Bool) async throws {
            let limit = ContinuousClock.now.advanced(by: .seconds(3))
            while !ready() && ContinuousClock.now < limit { await Task.yield() }
            try #require(ready())
        }

        // Hold the first helper reply. In the second case the parent is
        // already protected and the helper is for an independent timer.
        if parentActive { try await send("UserPromptSubmit", -5) }
        transport.delayAcquire = true
        defer { transport.gate?.resume(); transport.gate = nil }
        let pending = Task {
            if parentActive { await c.start(mode: .closed, duration: .seconds(600), policy: SafetyPolicy()) }
            else { try await send("UserPromptSubmit", -5) }
        }
        try await waitUntil { transport.gate != nil }
        let first = Task { try await send("SubagentStart", -1, task: "first") }
        try await waitUntil { c.workloads.records.contains { $0.taskID == "first" } }
        #expect(c.phase == .starting && c.protectedWorkloads.isEmpty)
        var returned = false
        let late = Task {
            defer { returned = true }
            try await send("SubagentStart", -3, task: "late")
        }
        try await waitUntil { returned || c.workloads.records.contains { $0.taskID == "late" } }
        let stop = Task { try await send("Stop", 0) }
        try await waitUntil { c.workloads.records.first?.state == .idle }
        let finish = Task { try await send("SubagentStop", 0, task: "first") }
        try await waitUntil { c.workloads.records.contains { $0.taskID == "first" && $0.state == .finished } }
        transport.delayAcquire = false
        transport.gate?.resume()
        transport.gate = nil
        _ = await pending.result
        _ = await first.result
        try await late.value
        try await stop.value
        try await finish.value
        p.time += 4
        await c.reconcile()
        if parentActive {
            #expect(c.protectedWorkloads.map(\.taskID) == ["late"])
            #expect(c.manualMode == .closed && p.flag == .on)
        } else {
            #expect(!c.workloads.records.contains { $0.taskID == "late" })
            #expect(c.phase == .off && c.protectedWorkloads.isEmpty)
            #expect(a.state == .off && p.flag == .off && p.record == nil)
        }
        await c.stop()
        #expect(c.phase == .off && a.state == .off && p.flag == .off)
    }

    @Test(arguments: ["none", "Stop", "PermissionRequest", "Interrupt", "SessionEnd", "SubagentStop",
                      "childWait", "siblingStop", "SessionStart", "expired", "missingParent", "earlierThanParent"])
    func delayedChildStartRequiresConfirmedParentAndUninterruptedWork(boundary: String) async throws {
        let (c, p, _, _) = setup()
        try c.armWorkloads()
        let now = p.now().wallDate
        func send(_ name: String, _ seconds: Double, task: String? = nil, turn: String? = "turn") async throws {
            let signal = HookSignal(source: .codex, adapterVersion: "0.154.0", eventName: name,
                                    sessionID: "session", turnID: turn, taskID: task,
                                    capturedAt: now.addingTimeInterval(seconds))
            try await c.handleHook(signal, mode: .display, policy: SafetyPolicy(), options: WorkloadOptions())
        }
        try await send("UserPromptSubmit", -5)
        let parentDeadline = c.workloads.records.first?.hardDeadline
        try await send("SubagentStart", -1, task: "first")
        switch boundary {
        case "SubagentStop": try await send(boundary, -2, task: "second")
        case "childWait": try await send("PermissionRequest", -2, task: "second")
        case "siblingStop": try await send("SubagentStop", 0, task: "first")
        case "Stop", "PermissionRequest", "Interrupt": try await send(boundary, -2)
        case "SessionEnd", "SessionStart": try await send(boundary, -2, turn: nil)
        case "expired":
            // Same wall date, but the parent's continuous-clock hold has expired.
            p.time += 901
            p.wallAdvance -= 901
            p.advanceWallOnClockCall = p.clockCallCount + 1
        default: break
        }
        let turn = boundary == "missingParent" ? "other" : "turn"
        let start = boundary == "earlierThanParent" ? -6.0 : -3.0
        try await send("SubagentStart", start, task: "second", turn: turn)
        let child = c.workloads.records.first { $0.taskID == "second" }
        if boundary == "none" {
            #expect(child?.state == .working && c.protectedWorkloads.count == 3)
            #expect(c.workloads.records.first?.hardDeadline == parentDeadline)
            p.time += 1
            try await send("SubagentStart", start, task: "second")
            #expect(c.workloads.records.first { $0.taskID == "second" } == child)
        } else {
            #expect(child == nil)
        }
        await c.stop()
    }

    @Test(arguments: [false, true])
    func hookReplaysStayBlockedUntilStopOrDisarm(disarm: Bool) async throws {
        let (controller, platform, _, _) = setup()
        let signal = HookSignal(source: .codex, adapterVersion: "0.154.0", eventName: "PreToolUse",
                                sessionID: "session", turnID: "turn", invocationID: "event", capturedAt: platform.now().wallDate)
        func send() async throws {
            try await controller.handleHook(signal, mode: .display, policy: SafetyPolicy(), options: WorkloadOptions())
        }
        try controller.armWorkloads()
        try await send()
        #expect(controller.phase == .active)
        let deadline = controller.workloads.records.first?.holdDeadline
        platform.time += 1
        try await send()
        #expect(controller.workloads.records.first?.holdDeadline == deadline)
        if disarm { await controller.disarmWorkloads() } else { await controller.stop() }
        #expect(!controller.integrationsArmed && controller.workloads.records.isEmpty)
        try controller.armWorkloads()
        try await send()
        #expect(controller.phase == .active && controller.workloads.records.first?.sequence == 1)
        await controller.stop()
    }

    @Test func finishedCommandPreservesLectureAndReleasesOnlyClosedHold() async throws {
        let (c, p, a, t) = setup()
        await c.start(mode: .display, duration: .seconds(3600), policy: SafetyPolicy())
        let lecture = c.manualDeadline
        try await c.handleWorkload(event(p, id: "build"), mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions(), explicitStart: true)
        #expect(c.effectiveMode == .smart && p.flag == .on && a.state.display == .on)
        try await c.handleWorkload(event(p, id: "build", sequence: 2, state: .finished, exit: 0), mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions())
        #expect(c.effectiveMode == .display && c.manualDeadline == lecture)
        #expect(p.flag == .off && a.state.display == .on)
        #expect(t.requests.contains { $0.operation == .release })
    }

    @Test func finishingOneOfTwoClosedTasksNeverDropsOtherLeaseWithLidClosed() async throws {
        let (c, p, _, t) = setup()
        try await c.handleWorkload(event(p, id: "first"), mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions(), explicitStart: true)
        p.time += 2
        try await c.handleWorkload(event(p, id: "second"), mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions(), explicitStart: true)
        p.lid = .closed
        try await c.handleWorkload(event(p, id: "first", sequence: 2, state: .finished, exit: 0), mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions())
        await c.reconcile()
        #expect(c.phase == .active && c.effectiveMode == .closed && p.flag == .on)
        #expect(t.requests.filter { $0.operation == .acquire }.count == 1)
        #expect(!t.requests.contains { $0.operation == .release })
    }

    @Test func expiredLectureLeavesTaskAndDropsDisplayWithoutNewOpenLidStart() async throws {
        let (c, p, a, t) = setup()
        await c.start(mode: .display, duration: .seconds(10), policy: SafetyPolicy())
        try await c.handleWorkload(event(p, id: "task"), mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions(), explicitStart: true)
        p.time += 11; p.lid = .closed
        await c.reconcile()
        #expect(c.manualMode == nil && c.phase == .active && c.effectiveMode == .closed)
        #expect(a.state.display == .off && p.flag == .on)
        #expect(t.requests.map(\.operation) == [.acquire, .replace])
    }

    @Test func displayLeaseTracksShorterAndLongerOverlapsWithoutChangingTheHelperEnd() async throws {
        let (c, p, a, _) = setup()
        await c.start(mode: .display, duration: .seconds(10), policy: SafetyPolicy())
        try await c.handleWorkload(event(p, id: "background"), mode: .closed, policy: SafetyPolicy(),
                                   options: WorkloadOptions(), explicitStart: true)
        let end = c.deadline
        #expect(a.screenTimeout == 10)
        try await c.handleWorkload(event(p, id: "screen"), mode: .display, policy: SafetyPolicy(),
                                   options: WorkloadOptions(staleAfter: 60), explicitStart: true)
        #expect(a.screenTimeout == 60 && c.deadline == end)
        p.time += 2
        try await c.handleWorkload(event(p, id: "screen", sequence: 2, state: .finished, exit: 0),
                                   mode: .display, policy: SafetyPolicy(), options: WorkloadOptions())
        #expect(a.screenTimeout == 8 && a.systemTimeout == 60 && c.deadline == end)
    }

    @Test func survivingLectureKeepsAssertionsDuringDelayedHelperAcquisitionAndRelease() async throws {
        let (c, p, a, t) = setup()
        await c.start(mode: .display, duration: .seconds(300), policy: SafetyPolicy())
        t.delayAcquire = true
        let start = Task {
            try await c.handleWorkload(event(p, id: "job"), mode: .closed, policy: SafetyPolicy(),
                                       options: WorkloadOptions(), explicitStart: true)
        }
        while t.gate == nil { await Task.yield() }
        #expect(a.state == AssertionState(system: .on, display: .on))
        t.gate?.resume(); t.gate = nil
        try await start.value
        t.delayRelease = true
        let finish = Task {
            try await c.handleWorkload(event(p, id: "job", sequence: 2, state: .finished, exit: 0),
                                       mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions())
        }
        while t.gate == nil { await Task.yield() }
        #expect(a.state == AssertionState(system: .on, display: .on))
        t.gate?.resume(); t.gate = nil
        try await finish.value
        #expect(c.effectiveMode == .display && a.state.display == .on && p.flag == .off)
    }

    @Test func lectureExpiringDuringAcquisitionCannotBeReassertedByTheDelayedReply() async throws {
        let (c, p, a, t) = setup()
        await c.start(mode: .display, duration: .seconds(5), policy: SafetyPolicy())
        a.appliedDisplayStates.removeAll()
        t.delayAcquire = true
        let job = Task {
            try await c.handleWorkload(event(p, id: "job"), mode: .closed, policy: SafetyPolicy(),
                                       options: WorkloadOptions(), explicitStart: true)
        }
        while t.gate == nil { await Task.yield() }
        p.time += 6
        t.gate?.resume(); t.gate = nil
        try await job.value
        #expect(c.phase == .active && c.manualMode == nil && c.effectiveMode == .closed)
        #expect(a.appliedDisplayStates == [false] && p.flag == .on)
        #expect(t.requests.map(\.operation) == [.acquire, .replace])
    }

    @Test func shorterOverlapReschedulesWithoutLoggingOrRenewingTheSamePlan() async throws {
        let (c, p, a, _) = setup()
        var changes: [SessionPhase] = []
        var delays: [Double] = []
        c.onEvent = { phase, _ in changes.append(phase) }
        c.onRequestsChange = { [weak c] in if let c { delays.append(c.nextCheckDelay) } }
        try await c.handleWorkload(event(p, id: "lecture"), mode: .display, policy: SafetyPolicy(),
                                   options: WorkloadOptions(), explicitStart: true)
        await c.start(mode: .display, duration: .seconds(5), policy: SafetyPolicy())
        #expect(delays == [5] && changes == [.starting, .active])
        #expect(a.appliedDisplayStates == [true])
        await c.reconcile()
        #expect(delays == [5] && changes == [.starting, .active])
    }

    @Test func stopDisarmsHooksAndLateHeartbeatCannotRestart() async throws {
        let (c, p, a, _) = setup()
        try c.armWorkloads()
        try await c.handleWorkload(event(p, id: "agent", source: .codex), mode: .display, policy: SafetyPolicy(), options: WorkloadOptions())
        await c.stop()
        #expect(!c.integrationsArmed)
        await #expect(throws: (any Error).self) {
            try await c.handleWorkload(event(p, id: "agent", sequence: 2, source: .codex), mode: .display, policy: SafetyPolicy(), options: WorkloadOptions())
        }
        await #expect(throws: (any Error).self) {
            try await c.handleWorkload(event(p, id: "wrapper", sequence: 2), mode: .display, policy: SafetyPolicy(), options: WorkloadOptions())
        }
        #expect(c.phase == .off && a.state == .off)
    }

    @Test func explicitRestartAfterExpiryGetsNewDeadlineBeforeHeartbeat() async throws {
        let (c, p, _, _) = setup()
        await c.start(mode: .display, duration: .seconds(10), policy: SafetyPolicy())
        p.time += 11
        await c.start(mode: .display, duration: .seconds(300), policy: SafetyPolicy())
        #expect(c.phase == .active && c.manualRemaining == 300)
    }

    @Test func explicitHelperRestartAfterExpiryUsesANewOpenLidAcquisition() async {
        let (c, p, _, t) = setup()
        await c.start(mode: .smart, duration: .seconds(10), policy: SafetyPolicy())
        p.time += 11
        await c.start(mode: .smart, duration: .seconds(300), policy: SafetyPolicy())
        #expect(c.phase == .active && c.manualRemaining == 300)
        #expect(t.requests.map(\.operation) == [.acquire, .release, .acquire])
        #expect(t.requests.first?.sessionID != t.requests.last?.sessionID)
    }

    @Test func assertionCapabilitiesHaveIndependentTimeouts() async throws {
        let (c, p, a, _) = setup()
        await c.start(mode: .display, duration: .seconds(10), policy: SafetyPolicy())
        try await c.handleWorkload(event(p, id: "build"), mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions(), explicitStart: true)
        #expect(a.systemTimeout == 60 && a.screenTimeout == 10)
    }

    @Test func optedInClosedTaskRetainsDisplayAfterShorterDisplayRequestEnds() async throws {
        let (c, p, a, _) = setup()
        let options = WorkloadOptions(staleAfter: 60)
        try c.setKeepsDesktopAvailable(true)
        await c.start(mode: .display, duration: .seconds(10), policy: SafetyPolicy())
        try await c.handleWorkload(event(p, id: "build"), mode: .closed, policy: SafetyPolicy(), options: options, explicitStart: true)
        #expect(a.screenTimeout == 60)
        p.time += 11; p.lid = .closed
        await c.reconcile()
        #expect(c.manualMode == nil && c.effectiveMode == .closed && a.state.display == .on)
        #expect(a.screenTimeout == 49)
        try await c.handleWorkload(event(p, id: "build", sequence: 2, state: .finished, exit: 0), mode: .closed,
            policy: SafetyPolicy(), options: options)
        #expect(c.phase == .off && a.state == .off && p.flag == .off)
    }

    @Test func onlyLiveRenewalsAreRoutineAndTheyStillCheckTheHelperAndSafety() async throws {
        let (c, p, a, transport) = setup()
        var checks: [Bool] = []
        var phases: [SessionPhase] = []
        c.onEvent = { [weak c] phase, _ in
            phases.append(phase)
            if phase == .starting { checks.append(c?.checkingWorkloadRenewal == true) }
        }
        try c.armWorkloads()
        func send(_ sequence: UInt64, _ state: WorkloadState = .working) async throws {
            p.time += 1
            try await c.handleWorkload(event(p, id: "agent", sequence: sequence, state: state, source: .codex),
                                       mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions())
        }
        try await send(1)
        try await send(2)
        try await send(3, .waiting)
        try await send(4)
        #expect(checks == [false, true, false, false])
        #expect(phases == [.starting, .active, .starting, .active, .starting, .active, .starting, .active])
        #expect(transport.requests.filter { $0.operation == .replace }.count == 3)
        p.thermal = .serious
        await #expect(throws: RuntimeFailure.self) { try await send(5) }
        #expect(phases.suffix(3) == [.starting, .stopping, .paused])
        #expect(p.flag == .off && a.state == .off && !c.integrationsArmed)
    }

    @Test func disarmingAgentHooksPreservesCommandAndManualRequests() async throws {
        let (c, p, _, _) = setup()
        await c.start(mode: .display, duration: .seconds(300), policy: SafetyPolicy())
        try c.armWorkloads()
        try await c.handleWorkload(event(p, id: "agent", source: .codex), mode: .display, policy: SafetyPolicy(), options: WorkloadOptions())
        try await c.handleWorkload(event(p, id: "command"), mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions(), explicitStart: true)
        await c.disarmWorkloads()
        #expect(!c.integrationsArmed && c.manualMode == .display && c.phase == .active)
        #expect(c.workloads.records.count == 1 && c.workloads.records[0].source == .command)
        #expect(c.effectiveMode == .smart)
    }

    @Test func taskPresentationRequiresConfirmedProtectionAndReleasesExpiredWaitingGrace() async throws {
        let (c, p, _, _) = setup()
        try c.armWorkloads()
        #expect(c.protectedWorkloads.isEmpty)
        await c.start(mode: .display, duration: .seconds(300), policy: SafetyPolicy())
        let options = WorkloadOptions(waitingGrace: 30)
        try await c.handleWorkload(event(p, id: "codex", source: .codex), mode: .display, policy: SafetyPolicy(), options: options)
        #expect(c.protectedWorkloads.count == 1)
        try await c.handleWorkload(event(p, id: "codex", sequence: 2, state: .waiting, source: .codex), mode: .display, policy: SafetyPolicy(), options: options)
        #expect(c.protectedWorkloads.first?.state == .waiting)
        p.time += 31
        // The label must stop claiming protection even before the next reconcile.
        #expect(c.protectedWorkloads.isEmpty)
        await c.reconcile()
        #expect(c.phase == .active && c.manualMode == .display)
        #expect(c.workloads.records.first?.state == .waiting)
        await c.disarmWorkloads()
        #expect(c.protectedWorkloads.isEmpty && c.manualMode == .display)
    }

    @Test(arguments: [ThermalLevel.serious, .critical, .unknown])
    func blockedFirstTurnRequiresExplicitRearm(thermal: ThermalLevel) async throws {
        let (c, p, a, t) = setup()
        try c.armWorkloads()
        p.thermal = thermal
        let signal = HookSignal(source: .codex, adapterVersion: "0.154.0", eventName: "UserPromptSubmit",
                                sessionID: "session", turnID: "one", invocationID: "first", capturedAt: p.now().wallDate)
        func send() async throws {
            try await c.handleHook(signal, mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions())
        }
        await #expect(throws: (any Error).self) { try await send() }
        #expect(!c.integrationsArmed && c.phase == .paused && c.workloads.records.isEmpty)
        p.thermal = .nominal
        await #expect(throws: (any Error).self) { try await send() }
        #expect(t.requests.isEmpty && a.state == .off)
        try c.armWorkloads()
        try await send()
        #expect(c.phase == .active && p.flag == .on)
        await c.stop()
    }

    @Test func blockedClosedTurnLeavesIndependentSafeScreenAndCommandIntact() async throws {
        let (c, p, a, t) = setup()
        await c.start(mode: .display, duration: .seconds(300), policy: SafetyPolicy())
        let end = c.manualDeadline
        try await c.handleWorkload(event(p, id: "supervised"), mode: .display, policy: SafetyPolicy(),
                                   options: WorkloadOptions(), explicitStart: true)
        try c.armWorkloads()
        p.power = .battery
        await #expect(throws: (any Error).self) {
            try await c.handleWorkload(event(p, id: "blocked", source: .claude), mode: .closed,
                                       policy: SafetyPolicy(), options: WorkloadOptions())
        }
        #expect(!c.integrationsArmed && c.phase == .active && c.manualDeadline == end)
        #expect(c.protectedWorkloads.map(\.source) == [.command])
        #expect(a.state.display == .on && t.requests.isEmpty && p.flag == .off)
        await c.stop()
    }

    @Test func blockedResumeAfterWaitingDoesNotEndIndependentScreenSession() async throws {
        let (c, p, a, _) = setup()
        await c.start(mode: .display, duration: .seconds(300), policy: SafetyPolicy())
        try c.armWorkloads()
        for (index, state) in [WorkloadState.working, .waiting].enumerated() {
            try await c.handleWorkload(event(p, id: "agent", sequence: UInt64(index + 1), state: state, source: .codex),
                                       mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions(waitingGrace: 30))
        }
        p.time += 31
        await c.reconcile()
        #expect(p.flag == .off && c.effectiveMode == .display)
        p.power = .battery
        await #expect(throws: (any Error).self) {
            try await c.handleWorkload(event(p, id: "agent", sequence: 3, source: .codex), mode: .closed,
                                       policy: SafetyPolicy(), options: WorkloadOptions())
        }
        #expect(!c.integrationsArmed && c.phase == .active && a.state.display == .on)
        #expect(c.manualRemaining == 269 && c.workloads.records.isEmpty && p.flag == .off)
        await c.stop()
    }

    @Test func deniedNewStartWithLidClosedDoesNotInterruptASafeExistingLease() async throws {
        let (c, p, _, t) = setup()
        try c.armWorkloads()
        try await c.handleWorkload(event(p, id: "first", source: .codex), mode: .closed,
                                   policy: SafetyPolicy(), options: WorkloadOptions())
        p.lid = .closed
        await #expect(throws: (any Error).self) {
            try await c.handleWorkload(event(p, id: "second", source: .codex), mode: .closed,
                                       policy: SafetyPolicy(), options: WorkloadOptions())
        }
        #expect(c.integrationsArmed && c.protectedWorkloads.map(\.turnID) == ["first"])
        #expect(p.flag == .on && t.requests.map(\.operation) == [.acquire])
        await c.stop()
    }

    @Test(arguments: [20, 19, nil] as [Int?])
    func blockedTurnImmediatelyReleasesUnsafeHoldsAtOrBelowFloorOrWithoutReading(battery: Int?) async throws {
        let (c, p, a, t) = setup()
        let policy = SafetyPolicy(allowBattery: true)
        await c.start(mode: .smart, duration: .seconds(300), policy: policy)
        try c.armWorkloads()
        try await c.handleWorkload(event(p, id: "first", source: .codex), mode: .closed,
                                   policy: policy, options: WorkloadOptions())
        #expect(p.flag == .on)
        p.power = .battery
        p.batteryPercent = battery
        await #expect(throws: (any Error).self) {
            try await c.handleWorkload(event(p, id: "second", source: .claude), mode: .closed,
                                       policy: policy, options: WorkloadOptions())
        }
        #expect(c.phase == .paused && !c.integrationsArmed && c.manualMode == nil)
        #expect(c.workloads.records.isEmpty && a.state == .off && p.flag == .off)
        #expect(t.requests.last?.operation == .release)
    }

    @Test func rejectedManualModeChangeDoesNotLeaveUnsafeHoldUntilHeartbeat() async throws {
        let (c, p, a, _) = setup()
        try c.armWorkloads()
        await c.start(mode: .smart, duration: .seconds(300), policy: SafetyPolicy())
        p.thermal = .serious
        await c.start(mode: .display, duration: .seconds(300), policy: SafetyPolicy())
        #expect(c.phase == .paused && !c.integrationsArmed && !c.hasSession)
        #expect(a.state == .off && p.flag == .off)
    }

    @Test func safetyAndUpdateBarrierApplyToEveryRequest() async throws {
        let (c, p, a, _) = setup()
        try c.armWorkloads()
        try await c.handleWorkload(event(p, id: "agent", source: .codex), mode: .display, policy: SafetyPolicy(), options: WorkloadOptions())
        p.thermal = .serious
        await c.reconcile()
        #expect(c.phase == .paused && !c.integrationsArmed && a.state == .off)
        p.thermal = .nominal
        await c.stop()
        try await c.beginUpdate()
        await #expect(throws: (any Error).self) {
            try await c.handleWorkload(event(p, id: "build"), mode: .display, policy: SafetyPolicy(), options: WorkloadOptions(), explicitStart: true)
        }
        #expect(c.phase == .updating && a.state == .off)
    }

    @Test func delayedTaskActivationCannotReportSuccessAfterStop() async throws {
        let (c, p, a, t) = setup()
        t.delayAcquire = true
        let pending = Task { try await c.handleWorkload(event(p, id: "build"), mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions(), explicitStart: true) }
        while t.gate == nil { await Task.yield() }
        let stop = Task { await c.stop() }
        while c.phase != .stopping { await Task.yield() }
        t.gate?.resume(); t.gate = nil
        await #expect(throws: (any Error).self) { try await pending.value }
        await stop.value
        #expect(c.phase == .off && p.flag == .off && a.state == .off)
    }

    @Test func concurrentCommandStartsWaitForCombinedProtection() async throws {
        let (c, p, a, t) = setup()
        t.replacementDelay = .milliseconds(25)
        await c.start(mode: .display, duration: .seconds(3600), policy: SafetyPolicy())
        let lecture = c.manualDeadline
        t.delayAcquire = true
        let first = Task {
            try await c.handleWorkload(event(p, id: "first"), mode: .closed,
                policy: SafetyPolicy(), options: WorkloadOptions(), explicitStart: true)
        }
        while t.gate == nil { await Task.yield() }
        let second = Task {
            try await c.handleWorkload(event(p, id: "second"), mode: .display,
                policy: SafetyPolicy(), options: WorkloadOptions(), explicitStart: true)
        }
        while c.workloads.records.count != 2 { await Task.yield() }
        t.gate?.resume(); t.gate = nil
        let firstResult = await first.result
        let secondResult = await second.result
        try firstResult.get()
        try secondResult.get()
        #expect(c.phase == .active && c.effectiveMode == .smart)
        #expect(p.flag == .on && a.state.display == .on && c.manualDeadline == lecture)
        try await c.handleWorkload(event(p, id: "first", sequence: 2, state: .finished, exit: 0),
            mode: .closed, policy: SafetyPolicy(), options: WorkloadOptions())
        #expect(c.phase == .active && c.effectiveMode == .display && p.flag == .off)
        #expect(c.manualDeadline == lecture && a.state.display == .on)
        await c.stop()
    }

    @Test func waitingAndStaleTasksReleaseWithoutInventingCompletion() async throws {
        let (c, p, a, _) = setup()
        try c.armWorkloads()
        let options = WorkloadOptions(waitingGrace: 30, settlingInterval: 3, staleAfter: 60)
        try await c.handleWorkload(event(p, id: "agent", source: .codex), mode: .display, policy: SafetyPolicy(), options: options)
        try await c.handleWorkload(event(p, id: "agent", sequence: 2, state: .waiting, source: .codex), mode: .display, policy: SafetyPolicy(), options: options)
        p.time += 31
        await c.reconcile()
        #expect(c.phase == .off && c.workloads.records.first?.state == .waiting && a.state == .off)
        try await c.handleWorkload(event(p, id: "agent", sequence: 3, source: .codex), mode: .display, policy: SafetyPolicy(), options: options)
        p.time += 61
        await c.reconcile()
        #expect(c.phase == .off && c.workloads.records.first?.state == .unknown)
    }

    @Test func helperReplacementCannotAcquireOrReplayOrBypassSafety() throws {
        let p = TestPlatform(); let engine = p.engine(); let client = UUID(), session = UUID()
        let deadline = try SessionDeadline(duration: .seconds(300), clock: p.now())
        func request(_ operation: WireOperation, _ generation: UInt64) -> WireRequest {
            WireRequest(operation: operation, sessionID: session, generation: generation, deadline: deadline, policy: SafetyPolicy(), mode: .closed)
        }
        #expect(!engine.handle(request(.replace, 2), client: client).success)
        #expect(p.flag == .off)
        #expect(engine.handle(request(.acquire, 3), client: client).success)
        p.sampleLatency = 0.001
        p.lid = .closed
        #expect(engine.handle(request(.replace, 4), client: client).success)
        #expect(!engine.handle(request(.replace, 4), client: client).success)
        #expect(!engine.handle(request(.replace, 5), client: UUID()).success)
        p.thermal = .serious
        #expect(!engine.handle(request(.replace, 5), client: client).success)
        #expect(p.flag == .off)
    }
}
