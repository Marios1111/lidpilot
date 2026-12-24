import SwiftUI
import LidPilotCore
import LidPilotRuntime

/// The same switch and status in Settings and the menu bar. Turning it off only
/// withdraws agent requests; manual sessions and supervised commands keep running.
struct AgentTaskControl: View {
    @Bindable var model: AppModel

    var body: some View {
        let protected = model.controller.protectedWorkloads.lazy.filter { $0.source != .command }.count
        let color: Color = protected > 0 ? .green : hasUnknownAgentTask ? .orange : .secondary
        VStack(alignment: .leading, spacing: 5) {
            Toggle(isOn: Binding(get: { model.controller.integrationsArmed }, set: { model.armTasks($0) })) {
                Label("Agent Tasks", systemImage: "bolt.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small)
            .disabled(model.changingAgentTasks || (!model.controller.integrationsArmed && !model.canEnableAgentTasks))
            .accessibilityLabel("Keep awake for agent tasks")
            .accessibilityHint(model.agentTaskHint)
            if model.controller.integrationsArmed || hasUnknownAgentTask {
                Label(model.agentTaskStatus(protected: protected), systemImage: protected > 0 ? "bolt.fill" : hasUnknownAgentTask ? "questionmark.circle" : "clock")
                    .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    .labelStyle(TaskStatusStyle(color: color))
            }
            Text(model.agentTaskHint).font(.caption).foregroundStyle(.supportingText)
                .fixedSize(horizontal: false, vertical: true)
            if let error = model.controlError, model.cliEnabled {
                Text(error).font(.caption.weight(.medium)).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var hasUnknownAgentTask: Bool {
        model.controller.workloads.records.contains { $0.source != .command && $0.state == .unknown }
    }
    private struct TaskStatusStyle: LabelStyle {
        let color: Color
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 7) {
                configuration.icon.foregroundStyle(color).accessibilityHidden(true)
                configuration.title
            }
        }
    }
}

struct WorkloadActivityView: View {
    let model: AppModel
    var agents = true
    var limit = 3

    var body: some View {
        let held = Set(model.controller.protectedWorkloads.map(\.id))
        let records = model.controller.workloads.records.filter { ($0.source != .command) == agents }.sorted {
            if held.contains($0.id) != held.contains($1.id) { return held.contains($0.id) }
            return $0.updatedAt.continuousSeconds > $1.updatedAt.continuousSeconds
        }
        ForEach(records.prefix(limit)) { record in
            let protected = held.contains(record.id)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: protected ? "bolt.fill" : (record.state == .unknown ? "questionmark.circle" : "circle"))
                    .foregroundStyle(protected ? Color.green : (record.state == .unknown ? Color.orange : Color.secondary))
                    .accessibilityHidden(true)
                Text(record.source.agentTitle + (record.taskID == nil ? "" : " · subtask"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(stateLabel(record, held: protected))
                    .font(.caption)
                    .foregroundStyle(record.state == .unknown ? Color.primary : Color.supportingText)
                    .multilineTextAlignment(.trailing)
            }.font(.caption).accessibilityElement(children: .combine)
        }
        if records.count > limit {
            Text("\(records.count - limit) more in the diagnostic report")
                .font(.caption2).foregroundStyle(.supportingText)
        }
    }
    private func stateLabel(_ record: WorkloadRecord, held: Bool) -> String {
        switch record.state {
        case .working: return held ? "Working · awake" : "Not protected"
        case .waiting: return held ? "Waiting · grace period" : "Waiting · released"
        case .idle: return held ? "Turn ending · awake" : "Turn ended"
        case .finished: return "Ended"
        case .failed: return "Failed"
        case .unknown: return "Unknown · released"
        }
    }
}

struct AgentTasksSettings: View {
    @Bindable var model: AppModel
    private var configurationLocked: Bool { model.controller.integrationsArmed || model.controller.hasSession || model.controller.updateBarrier }

    var body: some View {
        Section {
            AgentTaskControl(model: model)
            Toggle("Show Agent Tasks in the menu bar", isOn: $model.showAgentControls)
            Text("Hidden controls reappear while Agent Tasks is on. Switching off agent protection keeps manual sessions and command tasks running.")
                .font(.caption).foregroundStyle(.supportingText)
            if let message = model.agentSetupMessage { Text(message).font(.caption).foregroundStyle(.supportingText) }
        }
        Section("Connect Codex") {
            connection(.codex)
        }
        Section("Task behavior") {
            Text("For desktop automation, choose Prevent automatic lock before starting. It may keep the display on and cannot unlock your Mac.")
                .font(.caption).foregroundStyle(.supportingText)
            Picker("While an agent works", selection: $model.workloadMode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.title).tag($0) }
            }.disabled(configurationLocked)
            Text("Turn on Agent Tasks before starting a new turn. Launch, Turn Off All Requests, and safety pauses switch it off again.")
                .font(.caption).foregroundStyle(.supportingText)
            DisclosureGroup("Waiting & missing events") {
                Picker("Release after waiting", selection: $model.waitingGrace) {
                    ForEach([30.0, 60, 120, 300, 600], id: \.self) { Text($0 < 60 ? "30 seconds" : "\(Int($0 / 60)) minutes").tag($0) }
                }.disabled(model.controller.hasSession)
                Picker("If events go missing", selection: $model.staleAfter) {
                    ForEach([60.0, 300, 900, 1800], id: \.self) { Text("\(Int($0 / 60)) minutes").tag($0) }
                }.disabled(model.controller.hasSession)
                Text("Missing events are marked unknown, never finished. Turns settle for 3 seconds. Each task has an 8-hour limit.")
                    .font(.caption).foregroundStyle(.supportingText)
            }
        }
        Section {
            DisclosureGroup("Claude Code") { connection(.claude) }
        }
    }

    @ViewBuilder private func connection(_ source: WorkloadSource) -> some View {
        let installation = model.hookInstallations[source] ?? .missing
        HStack {
            Label(model.hookSetupErrors[source] != nil ? "Cannot read configuration" : (installation == .installed ? "Hooks installed" : (installation == .needsRepair ? "Connection needs repair" : "Not set up in this folder")),
                  systemImage: installation == .installed ? "checkmark.circle" : "circle.dashed")
            Spacer()
            Text("Experimental").font(.caption).foregroundStyle(.supportingText)
            Button("Refresh") { model.refreshHookSetup() }.controlSize(.small)
        }
        if let date = model.lastHookReceived[source] {
            LabeledContent("Last event received") { Text(date, style: .time).monospacedDigit() }
        } else {
            Text("No event received in this monitoring period.").font(.caption).foregroundStyle(.supportingText)
        }
        if let error = model.hookSetupErrors[source] { Text(error).font(.caption.weight(.medium)).foregroundStyle(.primary) }
        if configurationLocked {
            Text(model.controller.updateBarrier ? "Wait for the update to finish before changing connections."
                 : model.controller.integrationsArmed ? "Turn off Agent Tasks and finish active sessions before changing connections."
                 : "You can choose a folder now. Finish the active session before changing hooks.")
                .font(.caption).foregroundStyle(.supportingText)
        }
        HStack {
            if installation == .installed && !model.cliEnabled {
                Button("Enable Local Connection") { model.cliEnabled = true }
            }
            Button(installation == .installed ? "Repair Connection" : "Connect \(source.agentTitle)") { model.configureAgent(source, install: true) }
            if installation != .missing {
                Button("Remove Connection") { model.configureAgent(source, install: false) }
            }
        }.disabled(configurationLocked || model.isPreview || model.hookSetupErrors[source] != nil)
        Text("Connecting adds hooks and lets local programs running as you control LidPilot. Other hooks stay unchanged.")
            .font(.caption).foregroundStyle(.supportingText)
        if source == .codex {
            Text("Review the hooks in Codex, turn on Agent Tasks, then start a local turn. The first event confirms the connection.")
                .font(.caption).foregroundStyle(.supportingText)
            Link("Codex hook review instructions ↗", destination: URL(string: "https://developers.openai.com/codex/hooks/#review-and-trust-hooks")!)
                .font(.caption)
        } else {
            Text("Restart Claude Code after connecting. Some turn endings cannot be matched safely, so protection may continue until the missing-event limit.")
                .font(.caption).foregroundStyle(.supportingText)
        }
        DisclosureGroup("Configuration & compatibility") {
            Text((model.hookConfigURL(source).path as NSString).abbreviatingWithTildeInPath)
                .font(.caption.monospaced()).textSelection(.enabled)
            Button("Choose Config Folder…") { model.chooseHookConfig(source) }
                .disabled(model.controller.integrationsArmed || model.controller.updateBarrier || model.isPreview)
            Text("Experimental · \(source.agentTitle) adapter \(HookSignal.versions[source] ?? "unknown"). Local tasks only; cloud and remote tasks are not monitored. Prompts and transcripts are never stored.")
                .font(.caption).foregroundStyle(.supportingText)
            if source == .codex {
                Text("If your desktop build has no hook review, use /hooks in Codex CLI with this same configuration. LidPilot never changes Codex's trust or permission settings.")
                    .font(.caption).foregroundStyle(.supportingText)
            }
        }
    }
}

extension WorkloadSource {
    var agentTitle: String {
        switch self { case .codex: "Codex"; case .claude: "Claude Code"; case .command: "Command" }
    }
}
