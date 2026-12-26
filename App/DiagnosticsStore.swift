import Foundation
import Observation
import LidPilotRuntime

@MainActor @Observable final class DiagnosticsStore {
    typealias Entry = DiagnosticEntry
    private var log: DiagnosticLog
    @ObservationIgnored private var pendingCheck: (message: String, date: Date, previous: Entry)?
    var storageError: String? { log.storageError }

    init(persist: Bool = true) {
        let namespace = HelperIdentity.applicationConfiguration()?.userStateDirectoryName
        let url: URL?
        if persist, let namespace,
           let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true) {
            url = support.appendingPathComponent(namespace, isDirectory: true).appendingPathComponent("diagnostics.json")
        } else {
            url = nil
        }
        log = DiagnosticLog(fileURL: url)
    }

    func record(_ phase: SessionPhase, _ message: String, workloadRenewal: Bool = false) {
        // Hold just the routine check until we know its outcome. On any
        // interruption, preserve the original order and time of the check.
        if let check = pendingCheck {
            pendingCheck = nil
            let age = Date().timeIntervalSince(check.previous.date)
            if phase == .active, message == check.previous.message, log.storageError == nil,
               log.entries.last?.id == check.previous.id, (0...DiagnosticLog.retentionSeconds).contains(age) {
                return
            }
            log.record(state: SessionPhase.starting.rawValue, message: check.message, date: check.date)
        }
        if workloadRenewal, phase == .starting, log.storageError == nil,
           let previous = log.entries.last, previous.state == SessionPhase.active.rawValue,
           let start = log.entries.dropLast().last, start.state == phase.rawValue, start.message == message {
            pendingCheck = (message, Date(), previous)
            return
        }
        log.record(state: phase.rawValue, message: message)
    }
    func clear() {
        pendingCheck = nil
        log.clear()
    }

    func recentEntries() -> [Entry] {
        log.refresh()
        return Array(log.entries.suffix(50))
    }
}
