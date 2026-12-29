import Foundation
import Testing
import LidPilotCore
@testable import LidPilotRuntime

@MainActor final class TestAssertions: PowerAssertions {
    var state = AssertionState.off
    var sleepRequests = 0
    var failRelease = false
    var systemTimeout: Double = 0
    var screenTimeout: Double = 0
    var appliedDisplayStates: [Bool] = []
    func apply(system: Bool, display: Bool, timeout: Double, displayTimeout: Double) throws -> AssertionState {
        appliedDisplayStates.append(display)
        systemTimeout = timeout; screenTimeout = displayTimeout
        state = AssertionState(system: system ? .on : .off, display: display ? .on : .off)
        return state
    }
    func release() throws -> AssertionState {
        if failRelease { throw RuntimeFailure.unavailable("assertion release failed") }
        state = .off
        return state
    }
    func observed() -> AssertionState { state }
    func sleep() throws { sleepRequests += 1 }
}

@MainActor final class TestTransport: HelperTransport {
    let platform: TestPlatform
    let engine: HelperEngine
    let client = UUID()
    var gate: CheckedContinuation<Void, Never>?
    var delayAcquire = false
    var delayRenew = false
    var delayRelease = false
    var releaseFlag: FlagState?
    var delayNextInspect = false
    var replacementDelay: Duration?
    var failInspect = false
    var requests: [WireRequest] = []
    private var inFlight = 0
    private(set) var maximumInFlight = 0
    init(_ platform: TestPlatform) { self.platform = platform; engine = platform.engine() }
    func send(_ request: WireRequest) async throws -> WireReply {
        requests.append(request)
        inFlight += 1
        maximumInFlight = max(maximumInFlight, inFlight)
        defer { inFlight -= 1 }
        if delayNextInspect, request.operation == .inspect {
            delayNextInspect = false
            await withCheckedContinuation { gate = $0 }
        }
        if failInspect, request.operation == .inspect { throw RuntimeFailure.unavailable("status unavailable") }
        if (delayAcquire && request.operation == .acquire) || (delayRenew && request.operation == .renew)
            || (delayRelease && request.operation == .release) {
            await withCheckedContinuation { gate = $0 }
        }
        if request.operation == .replace, let replacementDelay {
            try await Task.sleep(for: replacementDelay)
        }
        var reply = engine.handle(request, client: client)
        if request.operation == .release, let releaseFlag { reply.flag = releaseFlag }
        return reply
    }
    func disconnect() { engine.disconnected(client: client) }
}

private final class CountingSampler: PowerSampling, @unchecked Sendable {
    let platform: TestPlatform
    var count = 0
    init(_ platform: TestPlatform) { self.platform = platform }
    func sample(flag: FlagState) -> PowerSnapshot {
        count += 1
        return platform.sample(flag: flag)
    }
}

@MainActor struct SessionControllerTests {
    private func setup() -> (SessionController, TestPlatform, TestAssertions, TestTransport) {
        let platform = TestPlatform(); let power = TestAssertions(); let transport = TestTransport(platform)
        let controller = SessionController(clock: platform, sampler: platform, power: power, helper: transport)
        controller.helperAvailable = true
        return (controller, platform, power, transport)
    }

    @Test func staleRecoveryConfirmationCannotInterruptAgentMonitoring() async throws {
        let (controller, _, _, transport) = setup()
        try controller.armWorkloads()
        await controller.recoverAfterConfirmation()
        #expect(controller.integrationsArmed && transport.requests.isEmpty)
    }

    @Test func staleHelperConfirmationDoesNotStopNewWorkOrUnregisterDuringUpdates() async throws {
        let (c, _, power, _) = setup()
        var changes = 0
        try c.armWorkloads()
        await #expect(throws: (any Error).self) { try await c.performHelperChange { changes += 1 } }
        #expect(c.integrationsArmed)
        await c.disarmWorkloads()
        await c.start(mode: .display, duration: .seconds(300), policy: SafetyPolicy())
        await #expect(throws: (any Error).self) { try await c.performHelperChange { changes += 1 } }
        #expect(c.phase == .active && power.state.display == .on)
        await c.stop()
        try await c.beginUpdate()
        await #expect(throws: (any Error).self) { try await c.performHelperChange { changes += 1 } }
        #expect(changes == 0 && c.updateBarrier)
    }

    @Test func helperChangeBlocksCompetingOperationsUntilFailureOrSuccess() async throws {
        let (c, _, power, transport) = setup()
        var changes = 0
        do {
            try await c.performHelperChange {
                changes += 1
                await Task.yield()
                #expect(c.helperChangeInProgress && !c.canChangeConfiguration && !c.canBeginUpdate)
                await c.start(mode: .smart, duration: .seconds(300), policy: SafetyPolicy())
                #expect(throws: (any Error).self) { try c.armWorkloads() }
                await #expect(throws: (any Error).self) { try await c.beginUpdate() }
                await #expect(throws: (any Error).self) { try await c.performHelperChange { changes += 1 } }
                await c.recoverAfterConfirmation()
                await c.stopAndSleep()
                #expect(c.phase == .off && power.sleepRequests == 0 && power.state == .off)
                #expect(!transport.requests.contains { $0.operation != .inspect })
                throw RuntimeFailure.unavailable("Simulated registration failure")
            }
            Issue.record("Registration failure was swallowed")
        } catch { #expect(error.localizedDescription == "Simulated registration failure") }
        #expect(c.canChangeConfiguration && c.canStart && c.canBeginUpdate)
        try await c.performHelperChange { changes += 1 }
        #expect(changes == 2 && !c.helperChangeInProgress)
    }

    @Test func helperChangeRequiresOpenLidAndVerifiedLocalCleanup() async throws {
        let (c, platform, power, _) = setup()
        var changes = 0
        platform.lid = .closed
        await #expect(throws: (any Error).self) { try await c.performHelperChange { changes += 1 } }
        platform.lid = .open
        power.failRelease = true
        await #expect(throws: (any Error).self) { try await c.performHelperChange { changes += 1 } }
        #expect(changes == 0 && c.phase == .recovery && !c.helperChangeInProgress)
    }

    @Test func helperChangeRequiresFreshOffAndNeverClearsAnExternalOverride() async throws {
        let (c, platform, _, transport) = setup()
        var changes = 0
        await c.refreshWhileOff()
        #expect(c.helperState?.flag == .off)
        transport.failInspect = true
        await #expect(throws: (any Error).self) { try await c.performHelperChange { changes += 1 } }
        #expect(changes == 0 && c.phase == .unverified && c.helperState == nil)
        #expect(c.canChangeConfiguration && !c.helperChangeInProgress)

        transport.failInspect = false
        platform.failRead = true
        await #expect(throws: (any Error).self) { try await c.performHelperChange { changes += 1 } }
        #expect(changes == 0 && c.phase == .unverified)
        platform.failRead = false
        platform.flag = .on
        await #expect(throws: (any Error).self) { try await c.performHelperChange { changes += 1 } }
        #expect(changes == 0 && c.phase == .unverified && c.helperState?.flag == .on)
        #expect(platform.flag == .on && platform.writes.isEmpty)

        platform.flag = .off
        try await c.performHelperChange { changes += 1 }
        #expect(changes == 1 && c.phase == .off && c.helperState?.flag == .off)
        #expect(transport.requests.map(\.operation) == Array(repeating: .inspect, count: 5))
    }

    @Test func helperChangePreservesNewlyDiscoveredOwnershipForRecovery() async throws {
        let (c, platform, _, transport) = setup()
        let acquire = try platform.acquire()
        #expect(transport.engine.handle(acquire, client: transport.client).success)
        var ownership: [Bool] = []
        c.onOwnershipChange = { ownership.append($0) }
        await #expect(throws: (any Error).self) {
            try await c.performHelperChange { Issue.record("Changed a helper with an active lease") }
        }
        #expect(c.phase == .recovery && c.helperState?.leaseActive == true)
        #expect(ownership == [true] && platform.writes == [true])
        transport.disconnect()
        await c.refreshWhileOff()
        #expect(ownership == [true, false] && c.phase == .off)
    }

    @Test func unregisteredHelperCanBeEnabledWithoutAnInspection() async throws {
        let (c, _, _, transport) = setup()
        c.helperAvailable = false
        var changes = 0
        try await c.performHelperChange { changes += 1 }
        #expect(changes == 1 && transport.requests.isEmpty)
    }

    @Test func helperChangeRechecksLidAndRegistrationAfterInspection() async throws {
        let (c, platform, _, _) = setup()
        var changes = 0
        platform.onFence = { [weak platform] in platform?.lid = .closed }
        await #expect(throws: (any Error).self) { try await c.performHelperChange { changes += 1 } }
        #expect(changes == 0 && !c.helperChangeInProgress)
        platform.lid = .open
        platform.onFence = { [weak c] in c?.helperAvailable = false }
        await #expect(throws: (any Error).self) { try await c.performHelperChange { changes += 1 } }
        #expect(changes == 0 && c.helperState == nil && !c.helperChangeInProgress)
    }

    @Test func startsOffAndDisplayDoesNotUseHelper() async {
        let (controller, _, power, transport) = setup()
        #expect(controller.phase == .off && controller.requestedMode == nil)
        await controller.start(mode: .display, duration: .seconds(3600), policy: SafetyPolicy())
        #expect(controller.phase == .active && power.state.display == .on)
        #expect(transport.requests.isEmpty)
        await controller.stop()
        #expect(controller.phase == .off && power.state == .off)
    }

    @Test func completedOperationQueueReleasesControllerAndTransport() async {
        weak var owner: SessionController?
        weak var client: TestTransport?
        do {
            let (controller, _, _, transport) = setup()
            owner = controller
            client = transport
            await controller.start(mode: .smart, duration: .seconds(300), policy: SafetyPolicy())
            await controller.reconcile()
            await controller.stop()
            #expect(transport.requests.map(\.operation) == [.acquire, .renew, .release])
        }
        await Task.yield()
        #expect(owner == nil && client == nil)
    }

    @Test(arguments: [FlagState.on, .unknown])
    func stopAndSleepRequiresAnOffReadbackEvenWhenReleaseReportsSuccess(flag: FlagState) async {
        let (controller, _, power, transport) = setup()
        await controller.start(mode: .smart, duration: .seconds(120), policy: SafetyPolicy())
        #expect(controller.phase == .active)
        transport.releaseFlag = flag
        await controller.stopAndSleep()
        #expect(controller.phase == .recovery)
        #expect(power.sleepRequests == 0)
    }

    @Test(arguments: [Mode.smart, Mode.closed])
    func desktopAvailabilityKeepsBoundedDisplayHoldAcrossLidClosure(mode: Mode) async throws {
        let (controller, platform, power, _) = setup()
        #expect(!controller.keepsDesktopAvailable)
        try controller.setKeepsDesktopAvailable(true)
        #expect(controller.phase == .off && power.state == .off)
        await controller.start(mode: mode, duration: .seconds(120), policy: SafetyPolicy())
        platform.lid = .closed
        platform.time += 5
        await controller.reconcile()
        #expect(controller.phase == .active && controller.effectiveMode == mode)
        #expect(power.state.system == .on && power.state.display == .on)
        #expect(power.appliedDisplayStates.allSatisfy { $0 })
        #expect(power.screenTimeout == 60 && controller.manualRemaining == 115)
        await controller.stop()
        #expect(controller.phase == .off && power.state == .off && platform.flag == .off)
    }

    @Test(arguments: [false, true])
    func desktopAvailabilityEndsOnExpiryAndMandatorySafety(thermal: Bool) async throws {
        let (controller, platform, power, _) = setup()
        try controller.setKeepsDesktopAvailable(true)
        await controller.start(mode: .closed, duration: .seconds(10), policy: SafetyPolicy())
        #expect(power.screenTimeout == 10)
        platform.lid = .closed
        if thermal { platform.thermal = .serious } else { platform.time += 11 }
        await controller.reconcile()
        #expect(controller.phase == (thermal ? .paused : .off))
        #expect(power.state == .off && platform.flag == .off)
        #expect(controller.manualMode == nil && !controller.integrationsArmed)
    }

    @Test func desktopAvailabilityCannotChangeDuringAdmissionOrUpdate() async throws {
        let (controller, _, power, _) = setup()
        try controller.setKeepsDesktopAvailable(true)
        await controller.start(mode: .display, duration: .seconds(60), policy: SafetyPolicy())
        #expect(throws: (any Error).self) { try controller.setKeepsDesktopAvailable(false) }
        #expect(controller.keepsDesktopAvailable && power.state.display == .on)
        await controller.stop()
        try controller.armWorkloads()
        #expect(throws: (any Error).self) { try controller.setKeepsDesktopAvailable(false) }
        await controller.disarmWorkloads()
        try await controller.beginUpdate()
        #expect(throws: (any Error).self) { try controller.setKeepsDesktopAvailable(false) }
        controller.endUpdate()
        try controller.setKeepsDesktopAvailable(false)
        #expect(!controller.keepsDesktopAvailable && power.state == .off)
    }

    @Test func desktopAvailabilityDoesNotSurviveAnExplicitStopAndSleep() async throws {
        let (controller, platform, power, _) = setup()
        try controller.setKeepsDesktopAvailable(true)
        await controller.start(mode: .smart, duration: .seconds(60), policy: SafetyPolicy())
        await controller.stopAndSleep()
        #expect(power.sleepRequests == 1 && power.state == .off && platform.flag == .off)
        #expect(controller.phase == .off)
    }

    @Test func failedStatusIsUnverifiedAndDisplayRemainsIndependent() async {
        let (controller, _, power, transport) = setup()
        transport.failInspect = true
        await controller.refreshWhileOff()
        #expect(controller.phase == .unverified && power.state == .off)
        transport.failInspect = false
        await controller.refreshWhileOff()
        #expect(controller.phase == .off)
        transport.failInspect = true
        await controller.refreshWhileOff()
        await controller.start(mode: .display, duration: .seconds(60), policy: SafetyPolicy())
        #expect(controller.phase == .active && controller.effectiveMode == .display)
        #expect(transport.requests.allSatisfy { $0.operation == .inspect })
    }

    @Test func failedInspectionDoesNotPresentAPreviousHealthyReplyAsCurrent() async {
        let (controller, _, _, transport) = setup()
        await controller.refreshWhileOff()
        #expect(controller.helperState?.success == true)
        transport.failInspect = true
        await controller.refreshWhileOff()
        #expect(controller.phase == .unverified && controller.helperState == nil)
        #expect(controller.observation?.sleepDisabled == .unknown)
        transport.failInspect = false
        await controller.refreshWhileOff()
        controller.helperAvailable = false
        await controller.refreshWhileOff()
        #expect(controller.helperState == nil && controller.observation?.sleepDisabled == .unknown)
    }

    @Test func inspectionPublishesRecoveryOnceAndDoesNotRepeatOwnershipWrites() async throws {
        let (controller, platform, _, transport) = setup()
        var changes: [SessionPhase] = []
        var ownership: [Bool] = []
        controller.onEvent = { phase, _ in changes.append(phase) }
        controller.onOwnershipChange = { ownership.append($0) }
        let acquire = try platform.acquire()
        #expect(transport.engine.handle(acquire, client: transport.client).success)
        await controller.refreshWhileOff()
        await controller.refreshWhileOff()
        #expect(changes == [.recovery] && ownership == [true])
        transport.disconnect()
        await controller.refreshWhileOff()
        #expect(changes == [.recovery, .off] && ownership == [true, false])
    }

    @Test func originalDeadlineSurvivesAChangeToImmutableHelperPolicy() async {
        let (controller, platform, _, transport) = setup()
        await controller.start(mode: .smart, duration: .seconds(300), policy: SafetyPolicy())
        let original = controller.deadline
        platform.time += 5
        let changed = SafetyPolicy(batteryFloor: 30)
        await controller.start(mode: .smart, duration: .indefinite, policy: changed)
        await controller.reconcile()
        #expect(transport.requests.map(\.operation) == [.acquire, .replace, .renew])
        #expect(transport.requests.last?.policy == changed)
        #expect(controller.phase == .active && controller.deadline == original)
    }

    @Test func supersededActivationFailureCannotPublishAfterNewerStop() async {
        let (controller, platform, power, transport) = setup()
        platform.failEnable = true
        transport.delayRelease = true
        var changes: [SessionPhase] = []
        controller.onEvent = { phase, _ in changes.append(phase) }
        let start = Task { await controller.start(mode: .smart, duration: .seconds(60), policy: SafetyPolicy()) }
        while transport.gate == nil { await Task.yield() }
        let generation = controller.generation
        let stop = Task { await controller.stop(reason: "Explicit stop.") }
        while controller.generation == generation { await Task.yield() }
        transport.delayRelease = false
        transport.gate?.resume(); transport.gate = nil
        await start.value; await stop.value
        #expect(!changes.contains(.paused) && !changes.contains(.recovery))
        #expect(controller.phase == .off && controller.message == "Explicit stop.")
        #expect(controller.deadline == nil && platform.flag == .off && power.state == .off)
    }

    @Test(arguments: [Mode.display, .smart, .closed])
    func steadyHeartbeatSamplesAroundHelperWorkAndAppliesAssertionsOnce(mode: Mode) async {
        let platform = TestPlatform(), power = TestAssertions(), transport = TestTransport(platform)
        let sampler = CountingSampler(platform)
        let controller = SessionController(clock: platform, sampler: sampler, power: power, helper: transport)
        controller.helperAvailable = true
        await controller.start(mode: mode, duration: .seconds(300), policy: SafetyPolicy())
        platform.lid = .closed
        await controller.reconcile()
        sampler.count = 0
        power.appliedDisplayStates.removeAll()
        await controller.reconcile()
        #expect(controller.phase == .active && sampler.count == (mode.needsHelper ? 2 : 1))
        #expect(power.appliedDisplayStates == [mode == .display])
    }

    @Test func overlappingOffRefreshesShareOneInspectionAndAllowLaterRefresh() async {
        let (controller, _, _, transport) = setup()
        transport.delayNextInspect = true
        let first = Task { await controller.refreshWhileOff() }
        while transport.gate == nil { await Task.yield() }

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<30 { group.addTask { await controller.refreshWhileOff() } }
        }
        #expect(transport.requests.map(\.operation) == [.inspect])
        #expect(transport.maximumInFlight == 1)
        transport.gate?.resume(); transport.gate = nil
        await first.value
        #expect(controller.phase == .off)

        await controller.refreshWhileOff()
        #expect(transport.requests.map(\.operation) == [.inspect, .inspect])
    }

    @Test(arguments: [false, true]) func startWaitsForOffInspectionAndIgnoresItsStaleReply(failInspect: Bool) async {
        let (controller, platform, power, transport) = setup()
        transport.delayNextInspect = true
        transport.failInspect = failInspect
        let refresh = Task { await controller.refreshWhileOff() }
        while transport.gate == nil { await Task.yield() }
        let start = Task { await controller.start(mode: .smart, duration: .seconds(600), policy: SafetyPolicy()) }
        while controller.requestedMode == nil { await Task.yield() }

        #expect(transport.requests.map(\.operation) == [.inspect])
        #expect(controller.helperState == nil)
        transport.gate?.resume(); transport.gate = nil
        await refresh.value; await start.value

        #expect(transport.maximumInFlight == 1)
        #expect(transport.requests.map(\.operation) == [.inspect, .acquire])
        #expect(controller.phase == .active && platform.flag == .on)
        #expect(power.state.system == .on && power.state.display == .on)
        #expect(controller.helperState?.leaseActive == true)
    }

    @Test func stopSupersedesStartQueuedBehindOffInspection() async {
        let (controller, platform, power, transport) = setup()
        transport.delayNextInspect = true
        let refresh = Task { await controller.refreshWhileOff() }
        while transport.gate == nil { await Task.yield() }
        let start = Task { await controller.start(mode: .smart, duration: .seconds(600), policy: SafetyPolicy()) }
        while controller.requestedMode == nil { await Task.yield() }
        let generation = controller.generation
        let stop = Task { await controller.stop() }
        while controller.generation == generation { await Task.yield() }

        transport.gate?.resume(); transport.gate = nil
        await refresh.value; await start.value; await stop.value

        #expect(transport.requests.map(\.operation) == [.inspect])
        #expect(controller.phase == .off && controller.requestedMode == nil)
        #expect(controller.helperState == nil)
        #expect(power.state == .off && platform.flag == .off)
    }

    @Test(arguments: [false, true]) func stopInvalidatesDelayedOffInspection(failInspect: Bool) async {
        let (controller, platform, power, transport) = setup()
        transport.delayNextInspect = true
        transport.failInspect = failInspect
        let refresh = Task { await controller.refreshWhileOff() }
        while transport.gate == nil { await Task.yield() }
        let generation = controller.generation
        let stop = Task { await controller.stop(reason: "Explicit stop.") }
        while controller.generation == generation { await Task.yield() }
        transport.gate?.resume(); transport.gate = nil
        await refresh.value; await stop.value

        #expect(controller.phase == .off && controller.message == "Explicit stop.")
        #expect(controller.helperState == nil)
        #expect(power.state == .off && platform.flag == .off)
        #expect(transport.maximumInFlight == 1)
        transport.failInspect = false
        await controller.refreshWhileOff()
        #expect(transport.requests.map(\.operation) == [.inspect, .inspect])
        #expect(controller.phase == .off)
    }

    @Test func smartCloseDropsDisplayReopenReverifiesLease() async {
        let (controller, platform, power, transport) = setup()
        await controller.start(mode: .smart, duration: .seconds(3600), policy: SafetyPolicy())
        #expect(power.state.display == .on && platform.flag == .on)
        platform.lid = .closed
        await controller.reconcile()
        #expect(power.state.display == .off && power.state.system == .on)
        platform.lid = .open
        await controller.reconcile()
        #expect(power.state.display == .on)
        #expect(transport.requests.filter { $0.operation == .renew }.count == 2)
    }

    @Test func stopWinsAgainstDelayedEnable() async {
        let (controller, platform, power, transport) = setup()
        transport.delayAcquire = true
        let start = Task { await controller.start(mode: .smart, duration: .seconds(600), policy: SafetyPolicy()) }
        while transport.gate == nil { await Task.yield() }
        let stop = Task { await controller.stop() }
        while controller.phase != .stopping { await Task.yield() }
        transport.gate?.resume(); transport.gate = nil
        await start.value; await stop.value
        #expect(controller.phase == .off && platform.flag == .off && power.state == .off)
        #expect(controller.effectiveMode == nil)
    }

    @Test func safetyWinsDuringActivationAndNeverAutoResumes() async {
        let (controller, platform, power, transport) = setup()
        transport.delayAcquire = true
        let start = Task { await controller.start(mode: .smart, duration: .seconds(600), policy: SafetyPolicy()) }
        while transport.gate == nil { await Task.yield() }
        platform.thermal = .serious
        let safety = Task { await controller.reconcile() }
        while controller.phase != .stopping { await Task.yield() }
        transport.gate?.resume(); transport.gate = nil
        await start.value; await safety.value
        #expect(controller.phase == .paused && platform.flag == .off && power.state == .off)
        platform.thermal = .nominal
        await controller.reconcile()
        #expect(controller.phase == .paused)
    }

    @Test func switchingModesKeepsDeadlineAndCleansHelper() async {
        let (controller, platform, _, _) = setup()
        await controller.start(mode: .smart, duration: .seconds(60), policy: SafetyPolicy())
        let deadline = controller.deadline
        platform.time += 20
        await controller.start(mode: .display, duration: .indefinite, policy: SafetyPolicy())
        #expect(controller.deadline == deadline && platform.flag == .off)
        #expect(controller.remaining == 40)
        platform.time += 41
        await controller.reconcile()
        #expect(controller.phase == .off)
    }

    @Test func closedModeNeverHoldsDisplayAndSleepRequiresCleanup() async {
        let (controller, platform, power, _) = setup()
        await controller.start(mode: .closed, duration: .indefinite, policy: SafetyPolicy())
        #expect(power.state.display == .off && power.state.system == .on)
        platform.failRestore = true
        await controller.stopAndSleep()
        #expect(controller.phase == .recovery && power.sleepRequests == 0)
        platform.failRestore = false
        await controller.stopAndSleep()
        #expect(controller.phase == .off && power.sleepRequests == 1)
    }

    @Test func updateBarrierRejectsActiveSessionAndBlocksActivation() async throws {
        let (controller, _, power, _) = setup()
        await controller.start(mode: .display, duration: .indefinite, policy: SafetyPolicy())
        await #expect(throws: (any Error).self) { try await controller.beginUpdate() }
        #expect(controller.phase == .active)
        await controller.stop()
        try await controller.beginUpdate()
        await controller.start(mode: .display, duration: .indefinite, policy: SafetyPolicy())
        #expect(controller.phase == .updating && power.state == .off)
        controller.endUpdate()
        #expect(controller.phase == .off)
    }

    @Test func stopWaitsForInFlightRenewalWithoutReactivation() async {
        let (controller, platform, power, transport) = setup()
        await controller.start(mode: .smart, duration: .seconds(600), policy: SafetyPolicy())
        transport.delayRenew = true
        let renewal = Task { await controller.reconcile() }
        while transport.gate == nil { await Task.yield() }
        let stop = Task { await controller.stop() }
        while controller.phase != .stopping { await Task.yield() }
        #expect(transport.requests.last?.operation == .renew)
        transport.gate?.resume(); transport.gate = nil
        await renewal.value; await stop.value
        #expect(controller.phase == .off && platform.flag == .off && power.state == .off)
    }

    @Test func thermalEventDuringRenewalWinsEvenIfPressureClearsBeforeReply() async {
        let (controller, platform, power, transport) = setup()
        await controller.start(mode: .smart, duration: .seconds(600), policy: SafetyPolicy())
        transport.delayRenew = true
        let renewal = Task { await controller.reconcile() }
        while transport.gate == nil { await Task.yield() }
        platform.thermal = .serious
        let interruption = Task { await controller.reconcile() }
        while controller.phase == .active { await Task.yield() }
        platform.thermal = .nominal
        transport.gate?.resume(); transport.gate = nil
        await renewal.value; await interruption.value
        #expect(controller.phase == .paused && controller.message == SessionController.explanation(.thermal))
        #expect(platform.flag == .off && power.state == .off)
        #expect(transport.requests.map(\.operation) == [.acquire, .renew, .release])
    }

    @Test func lostHelperStopsRenewingAndRetainsUnverifiedOwnershipUntilCleanup() async {
        let (controller, platform, power, transport) = setup()
        await controller.start(mode: .closed, duration: .seconds(600), policy: SafetyPolicy())
        controller.helperAvailable = false
        await controller.reconcile()
        #expect(controller.phase == .recovery && !controller.canStart && power.state == .off)
        #expect(controller.helperState == nil && controller.observation?.sleepDisabled == .unknown)
        #expect(transport.requests.map(\.operation) == [.acquire])
        controller.helperAvailable = true
        await controller.stop()
        #expect(controller.phase == .off && platform.flag == .off)
        #expect(transport.requests.map(\.operation) == [.acquire, .release])
    }

    @Test func invalidModeSwitchPreservesRunningSession() async {
        let (controller, _, power, _) = setup()
        await controller.start(mode: .display, duration: .seconds(600), policy: SafetyPolicy())
        let generation = controller.generation
        await controller.start(mode: .smart, duration: .seconds(600), policy: SafetyPolicy(batteryFloor: 99))
        #expect(controller.phase == .active && controller.effectiveMode == .display)
        #expect(controller.generation == generation && power.state.display == .on)
    }

    @Test func interruptedUpdateBlocksActivationSynchronously() async {
        let (controller, _, power, _) = setup()
        controller.holdInterruptedUpdate()
        await controller.start(mode: .display, duration: .indefinite, policy: SafetyPolicy())
        #expect(controller.phase == .updating && controller.updateBarrier && power.state == .off)
    }

    @Test func updateRequiresFreshOffFromAnEnabledHelper() async throws {
        let (c, platform, _, transport) = setup()
        await c.refreshWhileOff()
        #expect(c.helperState?.flag == .off)
        transport.failInspect = true
        await #expect(throws: (any Error).self) { try await c.beginUpdate() }
        #expect(!c.updateBarrier && c.phase == .unverified && c.helperState == nil)

        transport.failInspect = false
        await c.refreshWhileOff()
        platform.flag = .on
        await #expect(throws: (any Error).self) { try await c.beginUpdate() }
        #expect(!c.updateBarrier && c.phase == .unverified && platform.writes.isEmpty)
        platform.flag = .off
        await c.refreshWhileOff()
        try await c.beginUpdate()
        #expect(c.updateBarrier && c.phase == .updating)
        #expect(transport.requests.map(\.operation) == Array(repeating: .inspect, count: 6))
    }

    @Test func updateDoesNotReleaseANewlyDiscoveredLease() async throws {
        let (c, platform, _, transport) = setup()
        let acquire = try platform.acquire()
        #expect(transport.engine.handle(acquire, client: transport.client).success)
        await #expect(throws: (any Error).self) { try await c.beginUpdate() }
        #expect(c.phase == .recovery && !c.updateBarrier && c.helperState?.leaseActive == true)
        #expect(transport.requests.map(\.operation) == [.inspect] && platform.writes == [true])
        transport.disconnect()
    }

    @Test func updateExcludesStartsAndChecksLidAfterInspection() async throws {
        let (c, platform, power, transport) = setup()
        transport.delayNextInspect = true
        var finished = false
        let update = Task { defer { finished = true }; try await c.beginUpdate() }
        while transport.gate == nil && !finished { await Task.yield() }
        let gate = try #require(transport.gate)
        #expect(c.updateBarrier && !c.canStart && !c.canChangeConfiguration)
        await c.start(mode: .display, duration: .indefinite, policy: SafetyPolicy())
        #expect(throws: (any Error).self) { try c.armWorkloads() }
        platform.lid = .closed
        gate.resume()
        await #expect(throws: (any Error).self) { try await update.value }
        #expect(!c.updateBarrier && c.phase == .off && power.state == .off && !c.integrationsArmed)
        #expect(transport.requests.map(\.operation) == [.inspect])
    }

    @Test func updateRefusesClosedLidAndRecoveryFailure() async {
        let (controller, platform, power, _) = setup()
        platform.lid = .closed
        await #expect(throws: (any Error).self) { try await controller.beginUpdate() }
        #expect(!controller.updateBarrier)
        platform.lid = .open; power.failRelease = true
        await #expect(throws: (any Error).self) { try await controller.beginUpdate() }
        #expect(!controller.updateBarrier && controller.phase == .recovery)
    }
}
