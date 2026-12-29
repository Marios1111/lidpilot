import Foundation
import Observation
import LidPilotCore

public enum SessionPhase: String, Codable, Sendable {
    case off, starting, active, stopping, paused, unverified, recovery, updating
}

@MainActor @Observable public final class SessionController {
    public private(set) var phase: SessionPhase = .off
    public var requestedMode: Mode? { request?.mode }
    public private(set) var effectiveMode: Mode?
    public private(set) var deadline: SessionDeadline?
    public private(set) var observation: PowerSnapshot?
    public private(set) var assertions = AssertionState.off
    public private(set) var helperState: WireReply?
    public nonisolated static let controlsOffMessage = "LidPilot’s controls are off."
    public private(set) var message = SessionController.controlsOffMessage
    public private(set) var generation: UInt64 = 1
    public private(set) var updateBarrier = false
    public private(set) var helperChangeInProgress = false
    public var helperAvailable = false {
        didSet {
            // A stale successful reply is not a current observation. The ownership
            // hint survives independently until release or recovery is verified.
            if oldValue && !helperAvailable { helperState = nil }
        }
    }
    public private(set) var keepsDesktopAvailable = false
    public var onEvent: ((SessionPhase, String) -> Void)?
    /// Only a live, unchanged workload can make the current check routine.
    /// Observers still receive both phases and every verified lease result.
    @ObservationIgnored public private(set) var checkingWorkloadRenewal = false
    /// A shorter overlapping request can move the heartbeat without a new phase or log entry.
    public var onRequestsChange: (() -> Void)?
    public var onOwnershipChange: ((Bool) -> Void)?

    public private(set) var manualMode: Mode?
    public private(set) var manualDeadline: SessionDeadline?
    public private(set) var workloads = WorkloadRegistry()
    // Replay history belongs to one armed period, including gaps between tasks.
    // Never retain it after a manual stop, safety shutdown or disarm.
    @ObservationIgnored private var hookRouter = HookRouter()
    public private(set) var integrationsArmed = false {
        didSet { if !integrationsArmed { hookRouter.reset() } }
    }
    public var onWorkloadCompletion: ((String) -> Void)?
    public private(set) var lastConfirmedOperation: String?
    private var request: RequestPlan?
    private var notifiedWorkloads: [String: UInt64] = [:]

    private let clock: any RuntimeClock
    private let sampler: any PowerSampling
    private let power: any PowerAssertions
    private let helper: any HelperTransport
    private let brightness: (any DisplayBrightnessControlling)?
    private var sessionID = UUID()
    private var helperMayOwn = false
    private var operation: Task<Void, Never>?
    private var reconciling = false
    private var refreshingWhileOff = false
    private var cleanupVerified = true

    public init(clock: any RuntimeClock, sampler: any PowerSampling,
                power: any PowerAssertions, helper: any HelperTransport, recoveryHint: Bool = false,
                brightness: (any DisplayBrightnessControlling)? = nil) {
        self.clock = clock; self.sampler = sampler; self.power = power; self.helper = helper
        self.brightness = brightness
        helperMayOwn = recoveryHint
        if recoveryHint { phase = .recovery; message = "Checking cleanup from the previous run." }
        // A crash can leave a saved brightness restoration independent of the helper.
        do { try brightness?.setDimmed(false) }
        catch { cleanupVerified = false; phase = .recovery; message = error.localizedDescription }
    }

    public var remaining: Double? { deadline?.remaining(at: clock.now()) }
    public var manualRemaining: Double? { manualDeadline?.remaining(at: clock.now()) }
    /// Only confirmed, unexpired requests may be presented as keeping the Mac awake.
    public var protectedWorkloads: [WorkloadRecord] {
        guard phase == .active else { return [] }
        let now = clock.now()
        return workloads.records.filter { $0.isHolding(at: now) }
    }
    public var nextCheckDelay: Double {
        let now = clock.now()
        return max(0.1, min(15, currentHolds(at: now).compactMap { $0.deadline.remaining(at: now) }.min() ?? 15))
    }
    public var canStart: Bool { !updateBarrier && !helperChangeInProgress && phase != .recovery && phase != .stopping }
    public var hasSession: Bool { requestedMode != nil || phase == .starting || phase == .active }
    public var canChangeConfiguration: Bool {
        !hasSession && !integrationsArmed && !updateBarrier && !helperChangeInProgress && phase != .stopping
    }

    /// Configure before admission so every overlapping request has one policy.
    /// This holds a public idle-display assertion; it never unlocks a session
    /// or changes the user's password/lock preferences.
    public func setKeepsDesktopAvailable(_ enabled: Bool) throws {
        guard canChangeConfiguration else {
            throw RuntimeFailure.unavailable("Turn off sessions and Agent Tasks before changing desktop availability.")
        }
        keepsDesktopAvailable = enabled
    }

    public func refreshWhileOff() async {
        guard !refreshingWhileOff, !hasSession, phase != .stopping, !updateBarrier, !helperChangeInProgress else { return }
        refreshingWhileOff = true
        defer { refreshingWhileOff = false }
        await inspectWhileOff(token: generation)
    }

    private func inspectWhileOff(token: UInt64, duringUpdate: Bool = false) async {
        // Notifications and the periodic refresh can overlap. Share the helper
        // operation queue with Start/Stop so inspection cannot consume its single
        // admission slot while an acquire or release is being sent.
        await enqueue { [self] in
            guard generation == token, !hasSession, phase != .stopping, updateBarrier == duringUpdate else { return }
            observation = sampler.sample(flag: .unknown)
            guard helperAvailable else { return }
            do {
                let response = try await helper.send(WireRequest(operation: .inspect, sessionID: sessionID, generation: token))
                guard generation == token, !hasSession, phase != .stopping, updateBarrier == duringUpdate else { return }
                let needsCleanup = response.ownsOverride || response.recoveryPending || response.leaseActive
                guard helperAvailable || needsCleanup else { return }
                if helperAvailable {
                    helperState = response
                    observation = response.sample ?? observation
                }
                guard response.success || needsCleanup else {
                    throw RuntimeFailure.unavailable(response.message)
                }
                let wasOwned = helperMayOwn
                helperMayOwn = needsCleanup
                if helperMayOwn { publish(.recovery, response.message) }
                else if phase == .recovery || phase == .unverified, cleanupVerified, assertions == .off {
                    deadline = nil
                    publish(.off, Self.controlsOffMessage)
                }
                if wasOwned != helperMayOwn { onOwnershipChange?(helperMayOwn) }
            } catch {
                guard generation == token, !hasSession, phase != .stopping, updateBarrier == duringUpdate else { return }
                helperState = nil
                guard cleanupVerified, assertions == .off else { return }
                if helperMayOwn { publish(.recovery, error.localizedDescription) }
                else { publish(.unverified, "Helper status is unverified: \(error.localizedDescription) Keep Screen On remains available.") }
            }
        }
    }

    public func start(mode: Mode, duration: SessionDuration, policy: SafetyPolicy) async {
        guard canStart else { return }
        let token = generation
        do {
            try policy.validate()
            let end: SessionDeadline
            if let current = manualDeadline, !current.isExpired(at: clock.now()) { end = current }
            else { end = try SessionDeadline(duration: duration, clock: clock.now()) }
            try await admitStart(mode: mode, policy: policy, agent: false)
            manualDeadline = end
            manualMode = mode
            await applyRequests(policy: policy)
        } catch {
            // A safety stop has already published cleanup or recovery.
            guard token == generation else { return }
            if hasSession { message = error.localizedDescription }
            else { publish(.paused, error.localizedDescription) }
        }
    }

    public func armWorkloads() throws {
        guard canStart, phase != .updating else { throw RuntimeFailure.unavailable("Resolve recovery or the update before arming task hooks.") }
        // Explicit re-arm is a new admission period; active requests are preserved.
        if !hasSession { workloads.removeAll(); notifiedWorkloads.removeAll() }
        integrationsArmed = true
    }

    public func disarmWorkloads() async {
        integrationsArmed = false
        workloads.removeAgentRequests()
        notifiedWorkloads.removeAll()
        if let request { await applyRequests(policy: request.policy) }
    }

    public func handleHook(_ signal: HookSignal, mode: Mode, policy: SafetyPolicy, options: WorkloadOptions) async throws {
        guard integrationsArmed else { throw RuntimeFailure.unavailable("Task hooks are disarmed.") }
        let events = try hookRouter.events(for: signal, workloads: workloads.records, at: clock.now())
        for event in events {
            try await handleWorkload(event, mode: mode, policy: policy, options: options)
        }
    }

    public func handleWorkload(_ event: WorkloadEvent, mode: Mode, policy: SafetyPolicy,
                               options: WorkloadOptions, explicitStart: Bool = false) async throws {
        guard canStart else { throw RuntimeFailure.unavailable(message) }
        let existing = workloads.records.first {
            $0.source == event.source && $0.sessionID == event.sessionID &&
            $0.turnID == event.turnID && $0.taskID == event.taskID
        }
        guard event.source == .command ? (explicitStart || existing != nil) : integrationsArmed else {
            throw RuntimeFailure.unavailable("Agent tasks are off. Turn them on in the menu bar or with lidpilot tasks arm.")
        }
        try policy.validate()
        if event.state == .working {
            // Resuming an inactive agent after grace or staleness also requires
            // admission. Do not treat a replay or a live update as a new start.
            let resuming = existing.map { record in
                guard event.source != .command, event.sequence > record.sequence, event.eventID != record.lastEventID,
                      record.state != .finished, record.state != .failed else { return false }
                let now = clock.now()
                return !record.isHolding(at: now) && !record.hardDeadline.isExpired(at: now)
            } ?? false
            if existing == nil || resuming {
                try await admitStart(mode: mode, policy: policy, agent: event.source != .command)
            }
        }
        // The registry validates before committing any change. Mutating it in
        // place avoids copying every retained record for each event.
        let appliedAt = clock.now()
        guard try workloads.apply(event, mode: mode, options: options, at: appliedAt) else {
            if event.source == .command, event.state == .working,
               existing?.isHolding(at: clock.now()) != true {
                throw RuntimeFailure.unavailable("This command's protection has ended. Start a new request explicitly.")
            }
            return
        }
        let renewing = event.state == .working && existing?.state == .working &&
            existing?.mode == mode && existing?.isHolding(at: appliedAt) == true
        await applyRequests(policy: policy, renewingWorkload: renewing)
        if event.state == .working {
            let record = workloads.records.first { $0.source == event.source && $0.sessionID == event.sessionID && $0.turnID == event.turnID && $0.taskID == event.taskID }
            guard phase == .active, let record, record.isHolding(at: clock.now()) else {
                throw RuntimeFailure.unavailable("The workload's protection was not confirmed. It may have been stopped or expired.")
            }
            if record.lastEventID == event.eventID, record.sequence == event.sequence {
                hookRouter.confirmParent(record)
            }
        }
        if event.state == .finished || event.state == .failed {
            let text = event.source == .command
                ? (event.state == .finished && event.exitCode == 0 ? "Command finished successfully." : "Command ended with exit status \(event.exitCode.map(String.init) ?? "unknown").")
                : (event.state == .failed ? "Agent turn failed." : (event.taskID == nil ? "Agent turn ended." : "Agent subtask ended."))
            onWorkloadCompletion?(text + (phase == .off && assertions == .off ? " LidPilot's controls are released." : " Other requests or cleanup may remain."))
        }
        if phase == .paused || phase == .recovery || phase == .unverified {
            throw RuntimeFailure.unavailable(message)
        }
    }

    private struct RequestHold {
        let mode: Mode
        let deadline: SessionDeadline
    }

    private func currentHolds(at now: ClockSample) -> [RequestHold] {
        var result = workloads.records.compactMap { record in
            record.isHolding(at: now) ? RequestHold(mode: record.mode, deadline: record.holdDeadline) : nil
        }
        if let manualMode, let manualDeadline, !manualDeadline.isExpired(at: now) {
            result.append(RequestHold(mode: manualMode, deadline: manualDeadline))
        }
        return result
    }

    /// One clock sample determines all three capability ends. The display can
    /// change independently of both the system deadline and the helper lease.
    private struct RequestPlan: Equatable {
        let mode: Mode
        let end: SessionDeadline
        let helperEnd: SessionDeadline?
        let displayEnd: SessionDeadline?
        let policy: SafetyPolicy

        init?(holds: [RequestHold], policy: SafetyPolicy, at now: ClockSample) {
            func latest(_ requests: [RequestHold]) -> SessionDeadline? {
                requests.max {
                    ($0.deadline.remaining(at: now) ?? .infinity) < ($1.deadline.remaining(at: now) ?? .infinity)
                }?.deadline
            }
            guard let end = latest(holds) else { return nil }
            self.end = end
            self.policy = policy
            helperEnd = latest(holds.filter { $0.mode.needsHelper })
            displayEnd = latest(holds.filter { $0.mode != .closed })
            mode = helperEnd == nil ? .display : (displayEnd == nil ? .closed : .smart)
        }

        func needsRecalculation(at now: ClockSample) -> Bool {
            end.isExpired(at: now) || helperEnd?.isExpired(at: now) == true || displayEnd?.isExpired(at: now) == true
        }
    }

    /// A rejected start also carries a fresh safety reading for existing holds.
    /// Never leave an unsafe plan running until the next scheduled heartbeat.
    private func admitStart(mode: Mode, policy: SafetyPolicy, agent: Bool) async throws {
        let snapshot = sampler.sample(flag: helperState?.flag ?? .unknown)
        let now = clock.now()
        if let request {
            do { try checkSafety(snapshot, for: request, at: now) }
            catch {
                await stop(reason: error.localizedDescription, safety: true)
                throw error
            }
        }
        do {
            try preflight(mode: mode, policy: policy, snapshot: snapshot, at: now, requireOpenLid: mode.needsHelper)
        } catch {
            // An open-lid admission rule alone must not interrupt a safe lease
            // that is already running with the lid closed.
            if agent, !(snapshot.lid == .closed && request?.mode.needsHelper == true) {
                if hasSession { await disarmWorkloads() }
                else { await stop(reason: error.localizedDescription, safety: true) }
            }
            throw error
        }
    }

    private func preflight(mode: Mode, policy: SafetyPolicy, snapshot: PowerSnapshot, at now: ClockSample,
                           requireOpenLid: Bool) throws {
        try policy.validate()
        observation = snapshot
        if let reason = policy.evaluate(snapshot: snapshot, mode: mode, clock: now, requireOpenLid: requireOpenLid) {
            throw RuntimeFailure.unavailable(Self.explanation(reason))
        }
        if mode.needsHelper && !helperAvailable {
            throw RuntimeFailure.unavailable("Approve the LidPilot helper to use this mode.")
        }
    }

    /// One arbiter feeds the existing assertion/lease path. A display request plus
    /// a closed-lid request has Smart's combined requirements, with independent ends.
    private func applyRequests(policy: SafetyPolicy, notifyChange: Bool = true, renewingWorkload: Bool = false) async {
        let now = clock.now()
        if manualDeadline?.isExpired(at: now) == true { manualMode = nil; manualDeadline = nil }
        workloads.expire(at: now)
        if !notifiedWorkloads.isEmpty {
            let retainedIDs = Set(workloads.records.map(\.id))
            notifiedWorkloads = notifiedWorkloads.filter { retainedIDs.contains($0.key) }
        }
        for record in workloads.records where record.state == .idle && record.holdDeadline.isExpired(at: now) {
            if notifiedWorkloads[record.id] != record.sequence {
                notifiedWorkloads[record.id] = record.sequence
                onWorkloadCompletion?("Agent turn ended. Other requests may still be active.")
            }
        }
        guard let plan = RequestPlan(holds: currentHolds(at: now), policy: policy, at: now) else {
            if hasSession {
                let reason: String
                if workloads.records.contains(where: { $0.state == .unknown }) {
                    reason = "Task status is unknown. LidPilot's controls are released."
                } else if workloads.records.contains(where: { $0.state == .waiting }) {
                    reason = "Waiting for input. Task protection is released."
                } else {
                    reason = workloads.records.isEmpty ? Self.explanation(.deadline) : "Task protection has ended."
                }
                await stopControls(reason: reason, safety: false)
            }
            return
        }
        if request == plan {
            if notifyChange {
                onRequestsChange?()
                await waitForActivation()
            }
            return
        }

        let priorExpired = deadline?.isExpired(at: now) == true
        let routine = renewingWorkload && phase == .active && effectiveMode == plan.mode &&
            request?.policy == policy && request?.needsRecalculation(at: now) == false
        let priorGeneration = generation
        let token = advance()
        deadline = plan.end
        request = plan
        publish(.starting, "Checking power state…", checkingRenewal: routine)
        var recalculate = false
        await enqueue { [self] in
            guard token == generation else { return }
            do {
                let snapshot = sampler.sample(flag: helperState?.flag ?? .unknown)
                try preflight(mode: plan.mode, policy: plan.policy, snapshot: snapshot, at: clock.now(),
                              requireOpenLid: plan.mode.needsHelper && (!helperMayOwn || priorExpired))
                guard !plan.needsRecalculation(at: clock.now()) else { recalculate = true; return }

                // Preserve an existing lecture's assertions while adding or removing
                // the helper. Full cleanup is for a fresh start or the final stop.
                if priorExpired || (effectiveMode == nil && !helperMayOwn) {
                    // Finish the expired session with its own generation. Acquiring
                    // with a generation consumed by release is a replay.
                    try await cleanup(token: priorExpired ? priorGeneration : token)
                    guard token == generation else { return }
                }
                if let helperEnd = plan.helperEnd {
                    let op: WireOperation = helperMayOwn ? .replace : .acquire
                    if !helperMayOwn {
                        sessionID = UUID()
                        helperMayOwn = true
                        onOwnershipChange?(true)
                    }
                    let response = try await helper.send(WireRequest(operation: op, sessionID: sessionID,
                        generation: token, deadline: helperEnd, policy: plan.policy, mode: plan.mode))
                    guard token == generation else { return }
                    try confirmLease(response)
                } else if helperMayOwn {
                    try brightness?.setDimmed(false)
                    try await releaseHelper(token: token)
                }
                guard token == generation else { return }
                let current = sampler.sample(flag: helperState?.flag ?? .unknown)
                let now = clock.now()
                try checkSafety(current, for: plan, at: now)
                guard !plan.needsRecalculation(at: now) else { recalculate = true; return }
                try applyAssertions(for: plan, lid: current.lid, at: now)
                try updateBrightness(mode: plan.mode, lid: current.lid)
                effectiveMode = plan.mode
                publish(.active, activeMessage(plan.mode, lid: current.lid))
            } catch {
                guard token == generation else { return }
                clearRequests()
                request = nil; effectiveMode = nil
                publish(.stopping, "Releasing LidPilot's controls…")
                do {
                    try await cleanup(token: token)
                    guard token == generation else { return }
                    deadline = nil
                    publish(.paused, error.localizedDescription)
                } catch {
                    if token == generation { publish(.recovery, error.localizedDescription) }
                }
            }
        }
        // A shorter capability can expire while an unrelated lease is in flight.
        // Recompute outside the operation queue so it cannot wait on itself.
        if recalculate, token == generation { await applyRequests(policy: plan.policy, notifyChange: false) }
        await waitForActivation()
    }

    private func waitForActivation() async {
        // A concurrent request can supersede an operation while its helper reply
        // is in flight. Confirm the combined policy before acknowledging callers.
        while phase == .starting, let pending = operation {
            await pending.value
        }
    }

    private func confirmLease(_ response: WireReply) throws {
        helperState = response
        guard response.success, response.leaseActive, response.ownsOverride, response.flag == .on, !response.recoveryPending else {
            throw RuntimeFailure.unavailable(response.message)
        }
    }

    private func checkSafety(_ snapshot: PowerSnapshot, for plan: RequestPlan, at now: ClockSample) throws {
        observation = snapshot
        if let reason = plan.policy.evaluate(snapshot: snapshot, mode: plan.mode, clock: now) {
            throw RuntimeFailure.unavailable(Self.explanation(reason))
        }
        if plan.mode.needsHelper, !helperAvailable {
            throw RuntimeFailure.unavailable(Self.explanation(.helperUnavailable))
        }
    }

    private func applyAssertions(for plan: RequestPlan, lid: LidState, at now: ClockSample) throws {
        func timeout(_ end: SessionDeadline) -> Double { min(60, end.remaining(at: now) ?? 60) }
        // Closed requests contribute to the display lease only when opted in.
        let displayEnd = keepsDesktopAvailable ? plan.end : plan.displayEnd
        assertions = try power.apply(system: true, display: displayHeld(plan.mode, lid: lid),
                                     timeout: timeout(plan.end), displayTimeout: timeout(displayEnd ?? plan.end))
    }

    private func clearRequests() {
        manualMode = nil; manualDeadline = nil
        workloads.removeAll(); notifiedWorkloads.removeAll()
        integrationsArmed = false
    }

    public func stop(reason: String = SessionController.controlsOffMessage, safety: Bool = false) async {
        clearRequests()
        await stopControls(reason: reason, safety: safety)
    }

    @discardableResult private func stopControls(reason: String, safety: Bool) async -> UInt64 {
        let token = advance()
        request = nil
        effectiveMode = nil
        publish(.stopping, "Releasing LidPilot's controls…")
        await enqueue { [self] in
            guard token == generation else { return }
            do {
                try await cleanup(token: token)
                guard token == generation else { return }
                deadline = nil
                publish(safety ? .paused : .off, reason)
            } catch { if token == generation { publish(.recovery, error.localizedDescription) } }
        }
        return token
    }

    public func reconcile() async {
        #if LIDPILOT_PROFILE
        PerformanceTrace.event("reconcile", fields: ["stage": "begin", "phase": String(describing: phase), "already_reconciling": String(reconciling)])
        defer { PerformanceTrace.event("reconcile", fields: ["stage": "end", "phase": String(describing: phase)]) }
        #endif
        guard let plan = request, phase == .active || phase == .starting else { return }
        let token = generation
        let wasActive = phase == .active
        let lastLid = observation?.lid
        let snapshot = sampler.sample(flag: helperState?.flag ?? .unknown)
        do {
            // A delayed renewal must not swallow a safety event or leave a
            // reopened panel dimmed. Coalesce only the helper work below.
            if snapshot.lid == .open, !reconciling || lastLid != .open { try brightness?.setDimmed(false) }
            let now = clock.now()
            try checkSafety(snapshot, for: plan, at: now)
            if wasActive, plan.mode == .smart, snapshot.lid == .closed, !plan.needsRecalculation(at: now) {
                // Drop on the close edge immediately, without renewing twice on every closed heartbeat.
                if !keepsDesktopAvailable, assertions.display != .off {
                    try applyAssertions(for: plan, lid: snapshot.lid, at: now)
                }
                try brightness?.setDimmed(true)
            }
        } catch {
            if token == generation { await stop(reason: error.localizedDescription, safety: true) }
            return
        }

        guard !reconciling else { return }
        reconciling = true
        defer { reconciling = false }
        await applyRequests(policy: plan.policy, notifyChange: false)
        // A replacement already sampled, verified and renewed the new plan.
        guard wasActive, token == generation, phase == .active else { return }
        if !plan.mode.needsHelper {
            let now = clock.now()
            guard !plan.needsRecalculation(at: now) else { await applyRequests(policy: plan.policy, notifyChange: false); return }
            do { try applyAssertions(for: plan, lid: snapshot.lid, at: now) }
            catch { await stop(reason: error.localizedDescription, safety: true) }
            return
        }

        var reconcileError: (any Error)?
        var recalculate = false
        await enqueue { [self] in
            guard token == generation else { return }
            do {
                let response = try await helper.send(WireRequest(operation: .renew, sessionID: sessionID,
                    generation: token, deadline: plan.helperEnd, policy: plan.policy, mode: plan.mode))
                guard token == generation else { return }
                try confirmLease(response)
                let current = sampler.sample(flag: response.flag)
                let lastLid = observation?.lid
                let now = clock.now()
                try checkSafety(current, for: plan, at: now)
                guard !plan.needsRecalculation(at: now) else { recalculate = true; return }
                try applyAssertions(for: plan, lid: current.lid, at: now)
                if snapshot.lid != current.lid || lastLid != current.lid { try updateBrightness(mode: plan.mode, lid: current.lid) }
                let text = activeMessage(plan.mode, lid: current.lid)
                if message != text { message = text }
            } catch { reconcileError = error }
        }
        guard token == generation else { return }
        if let reconcileError { await stop(reason: reconcileError.localizedDescription, safety: true) }
        else if recalculate { await applyRequests(policy: plan.policy, notifyChange: false) }
    }

    /// Recheck after the user's confirmation and exclude new work throughout
    /// Service Management's asynchronous unregister/register transaction.
    public func performHelperChange(_ change: @MainActor () async throws -> Void) async throws {
        guard canChangeConfiguration else {
            throw RuntimeFailure.unavailable("Finish any sessions, Agent Tasks or updates before changing the helper.")
        }
        helperChangeInProgress = true
        defer { helperChangeInProgress = false }
        let wasEnabled = helperAvailable
        guard sampler.sample(flag: .unknown).lid == .open else {
            throw RuntimeFailure.unavailable("Open the lid before changing the helper.")
        }
        clearRequests()
        let token = await stopControls(reason: Self.controlsOffMessage, safety: false)
        guard token == generation, phase == .off, assertions == .off, cleanupVerified, !helperMayOwn else {
            throw RuntimeFailure.unavailable("Resolve cleanup in Helper & Recovery before changing the helper.")
        }
        try await verifyHelperBeforeChange(token: token, wasEnabled: wasEnabled, duringUpdate: false)
        try await change()
    }

    private func verifyHelperBeforeChange(token: UInt64, wasEnabled: Bool, duringUpdate: Bool) async throws {
        // Local cleanup cannot vouch for a registered helper. A previous Off
        // observation must never authorize this unregister transaction.
        if wasEnabled {
            helperState = nil
            await inspectWhileOff(token: token, duringUpdate: duringUpdate)
            guard token == generation, helperAvailable, phase == (duringUpdate ? .updating : .off),
                  !helperMayOwn, let helperState else {
                throw RuntimeFailure.unavailable("Refresh helper status and resolve any cleanup warning before trying again.")
            }
            do { try confirmRelease(helperState) }
            catch {
                publish(.unverified, error.localizedDescription)
                throw error
            }
        }
        guard token == generation, wasEnabled == helperAvailable, updateBarrier == duringUpdate else {
            throw RuntimeFailure.unavailable("Helper registration changed. Refresh its status and try again.")
        }
        guard sampler.sample(flag: .unknown).lid == .open else {
            throw RuntimeFailure.unavailable("Keep the lid open while changing the helper.")
        }
    }

    public func recoverAfterConfirmation() async {
        guard canChangeConfiguration, helperAvailable || !helperMayOwn else { return }
        let token = advance()
        publish(.stopping, "Checking recovery…")
        await enqueue { [self] in
            do {
                guard token == generation else { return }
                let releaseError = releaseLocalControls()
                if helperAvailable {
                    let response = try await helper.send(WireRequest(operation: .recover, sessionID: sessionID, generation: token))
                    guard token == generation else { return }
                    helperState = response
                    try confirmRelease(response)
                    helperMayOwn = false
                    onOwnershipChange?(false)
                }
                if let releaseError { throw releaseError }
                cleanupVerified = true
                deadline = nil
                publish(.off, "Recovery verified. Normal sleep policy and brightness restored.")
            } catch { if token == generation { publish(.recovery, error.localizedDescription) } }
        }
    }

    public func stopAndSleep() async {
        guard !updateBarrier, !helperChangeInProgress else { return }
        clearRequests()
        let token = await stopControls(reason: Self.controlsOffMessage, safety: false)
        guard token == generation, !updateBarrier, phase == .off, assertions == .off, !helperMayOwn else { return }
        do { try power.sleep() } catch { message = error.localizedDescription }
    }

    public var canBeginUpdate: Bool {
        canChangeConfiguration && (phase == .off || phase == .paused)
    }

    public func beginUpdate(retryingInterruptedUpdate: Bool = false) async throws {
        let retry = retryingInterruptedUpdate && updateBarrier && !hasSession && !integrationsArmed &&
            (phase == .updating || phase == .off)
        guard canBeginUpdate || retry else {
            throw RuntimeFailure.unavailable("Turn LidPilot Off before installing an update.")
        }
        let wasEnabled = helperAvailable
        updateBarrier = true
        let token = advance()
        publish(.updating, "Preparing a safe update…")
        var failure: (any Error)?
        await enqueue { [self] in
            do {
                try await cleanup(token: token)
                guard token == generation, sampler.sample(flag: helperState?.flag ?? .unknown).lid == .open else {
                    throw RuntimeFailure.unavailable("Keep the lid open while installing an update.")
                }
            } catch { failure = error }
        }
        do {
            if let failure { throw failure }
            try await verifyHelperBeforeChange(token: token, wasEnabled: wasEnabled, duringUpdate: true)
        } catch {
            if retry { holdInterruptedUpdate() }
            else { endUpdate(error: error.localizedDescription) }
            throw error
        }
    }

    /// Called synchronously during launch before Sparkle or user actions can run.
    public func holdInterruptedUpdate() {
        guard !hasSession else { return }
        updateBarrier = true
        publish(.updating, "Checking an interrupted update…")
    }

    /// Registration alone does not establish that the replacement daemon is
    /// responsive or running the new build. Keep Start blocked through its reply.
    public func verifyRestoredHelper(build: String) async -> Bool {
        guard updateBarrier, !hasSession, helperAvailable, !helperMayOwn else { return false }
        let token = generation
        helper.disconnect()
        helperState = nil
        await inspectWhileOff(token: token, duringUpdate: true)
        guard token == generation, updateBarrier, helperAvailable, !helperMayOwn, let helperState else { return false }
        guard helperState.helperBuild == build, (try? confirmRelease(helperState)) != nil else {
            publish(.unverified, "Check the helper in Helper & Recovery before using closed-lid modes.")
            return false
        }
        return true
    }

    public func endUpdate(error: String? = nil) {
        updateBarrier = false
        guard phase != .stopping, phase != .unverified else { return }
        publish(helperMayOwn || !cleanupVerified || assertions != .off ? .recovery : .off, error ?? Self.controlsOffMessage)
    }

    /// Attempt all local releases even if one fails. The helper is independent.
    private func releaseLocalControls() -> (any Error)? {
        cleanupVerified = false
        var releaseError: (any Error)?
        do { try brightness?.setDimmed(false) } catch { releaseError = error }
        do { assertions = try power.release() } catch { assertions = power.observed(); releaseError = error }
        if let releaseError { return releaseError }
        return assertions == .off ? nil : RuntimeFailure.unavailable("Assertion cleanup is unverified.")
    }

    private func confirmRelease(_ response: WireReply) throws {
        guard response.success else { throw RuntimeFailure.unavailable(response.message) }
        guard response.flag == .off, !response.ownsOverride, !response.recoveryPending, !response.leaseActive else {
            throw RuntimeFailure.unavailable("The helper could not verify that the sleep override is off.")
        }
    }

    private func releaseHelper(token: UInt64) async throws {
        guard helperAvailable else {
            helperState = nil
            throw RuntimeFailure.unavailable("Helper cleanup is unverified. Reconnect the helper to recover.")
        }
        let response = try await helper.send(WireRequest(operation: .release, sessionID: sessionID, generation: token))
        if token == generation { helperState = response }
        try confirmRelease(response)
        if token != generation { helperState = nil }
        helperMayOwn = false
        onOwnershipChange?(false)
    }

    private func cleanup(token: UInt64) async throws {
        let releaseError = releaseLocalControls()
        if helperMayOwn { try await releaseHelper(token: token) }
        if let releaseError { throw releaseError }
        cleanupVerified = true
    }

    private func enqueue(_ body: @escaping @MainActor () async -> Void) async {
        let previous = operation
        let task = Task { @MainActor in
            await previous?.value
            await body()
        }
        operation = task
        await task.value
    }

    private func advance() -> UInt64 { generation += 1; return generation }
    private func publish(_ phase: SessionPhase, _ text: String, checkingRenewal: Bool = false) {
        if self.phase == phase, phase == .recovery || phase == .unverified {
            if message != text { message = text }
            return
        }
        checkingWorkloadRenewal = checkingRenewal
        self.phase = phase
        if phase == .active || phase == .off { lastConfirmedOperation = text }
        message = text
        onEvent?(phase, text)
    }
    private func updateBrightness(mode: Mode, lid: LidState) throws {
        try brightness?.setDimmed(mode == .smart && lid == .closed)
    }

    private func displayHeld(_ mode: Mode, lid: LidState) -> Bool {
        keepsDesktopAvailable || mode == .display || (mode == .smart && lid == .open)
    }
    private func activeMessage(_ mode: Mode, lid: LidState) -> String {
        if mode == .smart, lid == .closed, brightness != nil {
            return "Mac kept running. Built-in brightness reduced until reopening."
        }
        if keepsDesktopAvailable {
            return "Idle display sleep inhibited. Manual Lock still works."
        }
        if mode == .display { return "Mac and screen kept available. Brightness stays under your control." }
        if mode == .smart, lid == .open { return "Screen available. Ready for the lid to close." }
        return "Mac kept running. Display follows macOS policy."
    }
    public static func explanation(_ reason: SafetyReason) -> String {
        switch reason {
        case .thermal: return "Paused because macOS reports elevated thermal pressure. Restart when conditions improve."
        case .battery: return "Paused at your battery cutoff."
        case .unplugged: return "Paused after switching to battery power."
        case .lowPower: return "Paused for Low Power Mode on battery."
        case .lidUnknown: return "Open the lid so LidPilot can verify a safe starting state."
        case .deadline: return "Your session has ended."
        case .externalChange: return "Another controller changed the sleep policy."
        case .helperUnavailable: return "The helper is unavailable. Cleanup needs verification."
        case .unavailable: return "Power or safety readings are unavailable. Restart after they recover."
        }
    }
}
