import Foundation
import LidPilotCore

/// An allowlist projection of provider stdin. Everything else (including prompts,
/// tool arguments, paths and transcripts) is discarded before IPC or storage.
public struct HookSignal: Codable, Sendable {
    public let source: WorkloadSource
    public let adapterVersion: String
    public let eventName: String
    public let sessionID: String
    public let turnID: String?
    public let taskID: String?
    public let invocationID: String?
    public let capturedAt: Date
    public let nonce: String

    public init(source: WorkloadSource, adapterVersion: String, eventName: String, sessionID: String,
                turnID: String? = nil, taskID: String? = nil, invocationID: String? = nil,
                capturedAt: Date = Date(), nonce: String = UUID().uuidString) {
        self.source = source; self.adapterVersion = adapterVersion; self.eventName = eventName
        self.sessionID = sessionID; self.turnID = turnID; self.taskID = taskID
        self.invocationID = invocationID; self.capturedAt = capturedAt; self.nonce = nonce
    }

    public static let versions: [WorkloadSource: String] = [.codex: "0.154.0", .claude: "2.1.112"]
    public static func events(for source: WorkloadSource) -> [String] {
        let common = ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "SubagentStart", "SubagentStop", "Stop"]
        return common + (source == .codex ? ["Interrupt"] : ["StopFailure", "Notification"])
    }
    static func opaque(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 128 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 58, 95].contains($0)
        }
    }
    public func validate() throws {
        guard Self.versions[source] == adapterVersion, Self.events(for: source).contains(eventName),
              Self.opaque(sessionID), Self.opaque(nonce), turnID.map(Self.opaque) ?? true,
              taskID.map(Self.opaque) ?? true, invocationID.map(Self.opaque) ?? true,
              capturedAt.timeIntervalSinceReferenceDate.isFinite else { throw ControlError.invalid }
        if eventName == "SubagentStart" || eventName == "SubagentStop" {
            guard taskID != nil else { throw ControlError.invalid }
        }
        if source == .codex, !["SessionStart", "SessionEnd"].contains(eventName), turnID == nil { throw ControlError.invalid }
    }

    public static func decodeProvider(_ data: Data, source: WorkloadSource, version: String, at date: Date = Date()) throws -> Self? {
        guard data.count <= 1_048_576,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["hook_event_name"] as? String,
              let session = object["session_id"] as? String else { throw ControlError.invalid }
        // Only a provider's approval/idle notification can change work state.
        if name == "Notification", !["permission_prompt", "idle_prompt"].contains(object["notification_type"] as? String ?? "") { return nil }
        let result = Self(source: source, adapterVersion: version, eventName: name, sessionID: session,
            turnID: object["turn_id"] as? String, taskID: object["agent_id"] as? String,
            invocationID: object["tool_use_id"] as? String, capturedAt: date)
        try result.validate()
        return result
    }
}

/// Provider differences end here. The controller receives the same small, ordered
/// workload event contract as the supervised command wrapper.
public struct HookRouter: Sendable {
    private struct Target: Hashable, Sendable {
        let turn: String
        let task: String?
    }

    private struct Invocation: Hashable, Sendable {
        let name: String
        let id: String
        let turn: String?
        let task: String?
    }

    private struct Session: Sendable {
        var turn: String?
        var sequence: UInt64 = 0
        var latest: Date = .distantPast
        var sessionBoundary: Date = .distantPast
        var lastInterruption: Date = .distantPast
        var latestByTarget: [Target: (date: Date, sequence: UInt64, parentConfirmed: Bool)] = [:]
        var nonces = Set<String>()
        var invocations = Set<Invocation>()

        mutating func remember(_ signal: HookSignal, turn: String?) -> Bool {
            let tool = signal.invocationID.map {
                Invocation(name: signal.eventName, id: $0, turn: turn, task: signal.taskID)
            }
            guard !nonces.contains(signal.nonce), tool.map({ !invocations.contains($0) }) ?? true else { return false }
            // Keep transport replay checks independent of a Claude turn inferred at delivery.
            if nonces.count >= 512 { nonces.removeAll(); invocations.removeAll() }
            nonces.insert(signal.nonce)
            if let tool { invocations.insert(tool) }
            latest = max(latest, signal.capturedAt)
            return true
        }
    }
    private var sessions: [String: Session] = [:]
    public init() {}
    public mutating func reset() { sessions.removeAll() }

    /// A registry entry is provisional while the helper is acquiring a lease.
    /// Confirm only its current sequence, never a later stop or a new turn.
    mutating func confirmParent(_ record: WorkloadRecord) {
        guard record.source != .command, record.taskID == nil, record.state == .working else { return }
        let key = record.source.rawValue + ":" + record.sessionID
        let target = Target(turn: record.turnID, task: nil)
        guard sessions[key]?.latestByTarget[target]?.sequence == record.sequence else { return }
        sessions[key]?.latestByTarget[target]?.parentConfirmed = true
    }

    public mutating func events(for signal: HookSignal, workloads: [WorkloadRecord] = [], now: Date = Date()) throws -> [WorkloadEvent] {
        try events(for: signal, workloads: workloads, now: now, clock: nil)
    }

    mutating func events(for signal: HookSignal, workloads: [WorkloadRecord], at clock: ClockSample) throws -> [WorkloadEvent] {
        try events(for: signal, workloads: workloads, now: clock.wallDate, clock: clock)
    }

    private mutating func events(for signal: HookSignal, workloads: [WorkloadRecord],
                                 now: Date, clock: ClockSample?) throws -> [WorkloadEvent] {
        try signal.validate()
        guard (-5...60).contains(now.timeIntervalSince(signal.capturedAt)) else { throw ControlError.invalid }
        let key = signal.source.rawValue + ":" + signal.sessionID
        guard sessions[key] != nil || sessions.count < 128 else { throw ControlError.busy }
        // Borrow the dictionary entry so inserting a nonce doesn't copy its entire history.
        return Self.route(signal, workloads: workloads, clock: clock, session: &sessions[key, default: Session()])
    }

    private static func route(_ signal: HookSignal, workloads: [WorkloadRecord],
                              clock: ClockSample?, session: inout Session) -> [WorkloadEvent] {
        guard signal.capturedAt >= session.sessionBoundary else { return [] }
        let late = signal.capturedAt < session.latest
        let state: WorkloadState
        switch signal.eventName {
        case "SessionStart":
            if session.remember(signal, turn: signal.turnID) { session.sessionBoundary = signal.capturedAt }
            return []
        case "UserPromptSubmit", "PreToolUse", "PostToolUse", "SubagentStart": state = .working
        case "PermissionRequest", "Notification": state = .waiting
        case "Stop": state = .idle // A stop hook can still be followed by continuation.
        case "SubagentStop": state = .finished
        case "StopFailure": state = .failed
        case "Interrupt", "SessionEnd": state = .unknown
        default: return []
        }
        // Even a wait or stop for an unseen child must fence a delayed start.
        // It can arrive before that child's first event has reached the registry.
        if state != .working { session.lastInterruption = max(session.lastInterruption, signal.capturedAt) }
        let disconnect = signal.eventName == "SessionEnd" || (signal.eventName == "Interrupt" && signal.taskID == nil)
        let correlatedTurn = signal.turnID ?? signal.taskID.flatMap { taskID in workloads.first {
            $0.source == signal.source && $0.sessionID == signal.sessionID && $0.taskID == taskID
        }?.turnID }
        if late && signal.eventName == "SubagentStart" {
            // A sibling may have arrived first. Require an explicit turn plus
            // the applied, still-live parent. A wall clock alone cannot prove it.
            guard let clock, let turn = signal.turnID, let child = signal.taskID,
                  signal.capturedAt > session.lastInterruption,
                  session.latestByTarget[Target(turn: turn, task: child)] == nil,
                  let parent = session.latestByTarget[Target(turn: turn, task: nil)],
                  parent.parentConfirmed, parent.date >= session.sessionBoundary, parent.date <= signal.capturedAt,
                  workloads.contains(where: {
                      $0.source == signal.source && $0.sessionID == signal.sessionID &&
                      $0.turnID == turn && $0.taskID == nil && $0.sequence == parent.sequence &&
                      $0.state == .working && $0.isHolding(at: clock)
                  }) else { return [] }
        } else if late && !disconnect {
            // A sibling may have already reported newer work. Only a correlated
            // transition for a known, older target can bypass the session cutoff.
            guard let turn = correlatedTurn,
                  let previous = session.latestByTarget[Target(turn: turn, task: signal.taskID)],
                  signal.capturedAt >= previous.date else { return [] }
            if state == .working {
                // Only an observed tool continuation can keep a known turn alive.
                // Matching the applied sequence also excludes a pending cancellation.
                guard signal.eventName == "PreToolUse" || signal.eventName == "PostToolUse",
                      workloads.contains(where: {
                          $0.source == signal.source && $0.sessionID == signal.sessionID &&
                          $0.turnID == turn && $0.taskID == signal.taskID && $0.sequence == previous.sequence &&
                          ($0.state == .working || $0.state == .idle || $0.state == .waiting)
                      }) else { return [] }
            }
        }
        guard session.remember(signal, turn: correlatedTurn ?? session.turn) else { return [] }

        // Retain ordering across replay-window rotation. At the identity bound,
        // discard only entries no longer represented in the bounded registry.
        if session.latestByTarget.count >= 512 {
            let retained = Set(workloads.lazy.filter {
                $0.source == signal.source && $0.sessionID == signal.sessionID
            }.map { Target(turn: $0.turnID, task: $0.taskID) })
            session.latestByTarget = session.latestByTarget.filter { retained.contains($0.key) }
        }
        if disconnect {
            if signal.eventName == "SessionEnd" { session.sessionBoundary = signal.capturedAt }
            // Disconnect/cancel is unknown, never successful completion. Release
            // matching children too, without cancelling work after this signal.
            return workloads.compactMap { record in
                guard record.source == signal.source, record.sessionID == signal.sessionID,
                      signal.eventName == "SessionEnd" || record.turnID == signal.turnID,
                      record.state != .finished, record.state != .failed else { return nil }
                let target = Target(turn: record.turnID, task: record.taskID)
                if late {
                    guard let previous = session.latestByTarget[target], signal.capturedAt >= previous.date else { return nil }
                }
                session.sequence = max(session.sequence, record.sequence) + 1
                session.latestByTarget[target] = (signal.capturedAt, session.sequence, false)
                return WorkloadEvent(eventID: UUID().uuidString, source: signal.source, adapterVersion: signal.adapterVersion,
                    sessionID: signal.sessionID, turnID: record.turnID, taskID: record.taskID,
                    sequence: session.sequence, timestamp: signal.capturedAt, state: .unknown, exitCode: nil)
            }
        }
        if signal.eventName == "UserPromptSubmit" {
            session.turn = signal.turnID ?? UUID().uuidString
        }
        // Claude does not provide a native main-turn identifier in this adapter
        // version. An uncorrelated late Stop/wait/failure cannot end a newer turn.
        // Keep its last confirmed work state until the bounded missing-event limit.
        if signal.source == .claude, correlatedTurn == nil,
           ["Stop", "StopFailure", "PermissionRequest", "Notification"].contains(signal.eventName) { return [] }
        guard let turn = correlatedTurn ?? session.turn else { return [] }
        session.sequence += 1
        session.latestByTarget[Target(turn: turn, task: signal.taskID)] = (signal.capturedAt, session.sequence, false)
        return [WorkloadEvent(eventID: signal.nonce, source: signal.source, adapterVersion: signal.adapterVersion,
            sessionID: signal.sessionID, turnID: turn,
            taskID: signal.taskID,
            sequence: session.sequence, timestamp: signal.capturedAt, state: state, exitCode: nil)]
    }
}

public enum HookConfiguration {
    static let maximumBytes = 1_048_576
    private static let marker = " # lidpilot-hook-v1"

    public enum Installation: Equatable, Sendable {
        case missing, installed, needsRepair
    }

    /// Configuration is not proof of delivery or provider trust. Require every
    /// event to target this app before describing the installation as complete.
    public static func installation(_ data: Data?, source: WorkloadSource, executable: String) throws -> Installation {
        guard let data else { return .missing }
        guard data.count <= maximumBytes,
              let document = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ControlError.invalid }
        guard let rawHooks = document["hooks"] else { return .missing }
        guard let hooks = rawHooks as? [String: Any], let version = HookSignal.versions[source] else { throw ControlError.invalid }
        let expected = command(source: source, version: version, executable: executable)
        var found = false
        var complete = true
        for name in HookSignal.events(for: source) {
            guard let rawGroups = hooks[name] else { complete = false; continue }
            guard let groups = rawGroups as? [[String: Any]] else { throw ControlError.invalid }
            var matches = false
            var ownedCount = 0
            for group in groups {
                guard let entries = group["hooks"] as? [[String: Any]] else { throw ControlError.invalid }
                let ours = entries.filter { isOurs($0, source: source) }
                ownedCount += ours.count
                found = found || !ours.isEmpty
                if matchesAll(group),
                   ours.contains(where: { $0["command"] as? String == expected }) { matches = true }
            }
            complete = complete && matches && ownedCount == 1
        }
        return complete ? .installed : (found ? .needsRepair : .missing)
    }

    private static func command(source: WorkloadSource, version: String, executable: String) -> String {
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "\(quoted) hook \(source.rawValue) --adapter-version \(version)\(marker)"
    }

    private static func matchesAll(_ group: [String: Any]) -> Bool {
        group["matcher"] == nil || (group["matcher"] as? String) == ""
    }

    private static func validPath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("\n") && !path.contains("\r") && !path.contains("\0")
    }

    /// Returns replacement bytes so callers can preview/test edits and perform a
    /// guarded atomic save. Unrelated hook handlers and all other keys survive.
    public static func updated(_ data: Data?, source: WorkloadSource, version: String, executable: String, install: Bool) throws -> Data {
        guard HookSignal.versions[source] == version, validPath(executable),
              (data?.count ?? 0) <= maximumBytes else { throw ControlError.invalid }
        var document: [String: Any]
        if let data {
            guard let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ControlError.invalid }
            document = decoded
        } else { document = [:] }
        if let existing = document["hooks"], !(existing is [String: Any]) { throw ControlError.invalid }
        var hooks = document["hooks"] as? [String: Any] ?? [:]
        let command = command(source: source, version: version, executable: executable)
        var changed = false
        for name in HookSignal.events(for: source) {
            if let existing = hooks[name], !(existing is [[String: Any]]) { throw ControlError.invalid }
            let existing = hooks[name] as? [[String: Any]] ?? []
            var installed = false
            var groups = try existing.compactMap { group -> [String: Any]? in
                guard let entries = group["hooks"] as? [[String: Any]] else { throw ControlError.invalid }
                let retained = entries.filter { handler in
                    guard isOurs(handler, source: source) else { return true }
                    guard install, !installed, matchesAll(group), handler["command"] as? String == command else { return false }
                    installed = true
                    return true
                }
                guard retained.count != entries.count else { return group }
                changed = true
                if retained.isEmpty && group.count == 1 { return nil }
                var updated = group; updated["hooks"] = retained; return updated
            }
            if install && !installed {
                groups.append(["hooks": [["type": "command", "command": command, "timeout": 2]]])
                changed = true
            }
            if groups.isEmpty && existing.isEmpty { continue }
            if groups.isEmpty { hooks.removeValue(forKey: name) } else { hooks[name] = groups }
        }
        if !changed, let data { return data }
        if hooks.isEmpty { document.removeValue(forKey: "hooks") } else { document["hooks"] = hooks }
        let replacement = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
        // Keep every published configuration within the repair and removal reader's bound.
        guard replacement.count <= maximumBytes else { throw ControlError.oversized }
        return replacement
    }

    private static func isOurs(_ handler: [String: Any], source: WorkloadSource) -> Bool {
        // Only accept the exact shell quoting we generate, including older app locations
        // and adapter versions. A wrapper or another command can mention the marker.
        guard handler["type"] as? String == "command", let raw = handler["command"] as? String,
              raw.hasPrefix("'/"), raw.hasSuffix(marker),
              let invocation = raw.range(of: "' hook \(source.rawValue) --adapter-version ", options: .backwards)
        else { return false }
        let version = raw[invocation.upperBound...].dropLast(marker.count)
        guard version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil else { return false }
        let path = raw[..<invocation.lowerBound].dropFirst().replacingOccurrences(of: "'\\''", with: "'")
        return validPath(path) && raw == command(source: source, version: String(version), executable: path)
    }
}
