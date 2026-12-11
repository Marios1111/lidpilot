import Foundation
import Observation
import LidPilotRuntime

@MainActor @Observable final class DiagnosticsStore {
    typealias Entry = DiagnosticEntry
    private var log: DiagnosticLog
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

    func record(_ phase: SessionPhase, _ message: String) {
        log.record(state: phase.rawValue, message: message)
    }
    func clear() { log.clear() }

    func recentEntries() -> [Entry] {
        log.refresh()
        return Array(log.entries.suffix(50))
    }
}
