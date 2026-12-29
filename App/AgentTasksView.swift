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
        let hint = model.agentTaskHint
        VStack(alignment: .leading, spacing: 5) {
            Toggle(isOn: Binding(get: { model.controller.integrationsArmed }, set: { model.armTasks($0) })) {
                Label("Agent Tasks", systemImage: "bolt.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small)
            .disabled(model.changingAgentTasks || (!model.controller.integrationsArmed && !model.canEnableAgentTasks))
            .accessibilityLabel("Agent Tasks")
            .accessibilityHint(model.controller.integrationsArmed
                ? "Turning this off leaves manual sessions and command tasks running."
                : hint)
            if model.controller.integrationsArmed || hasUnknownAgentTask {
                Label(model.agentTaskStatus(protected: protected), systemImage: protected > 0 ? "bolt.fill" : hasUnknownAgentTask ? "questionmark.circle" : "clock")
                    .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    .labelStyle(TaskStatusStyle(color: color))
            }
            Text(hint).font(.caption).foregroundStyle(.supportingText)
                .fixedSize(horizontal: false, vertical: true)
            if let error = model.controlError, model.cliEnabled, !hint.contains(error) {
                Text(error).font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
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

/// Uses the existing listener path. Reconnecting never rewrites an agent's hooks.
struct LocalConnectionButton: View {
    let model: AppModel

    var body: some View {
        Button(model.cliEnabled ? "Retry Local Connection" : "Enable Local Connection") {
            model.enableOrRetryLocalConnection()
        }
        .disabled(model.isPreview || model.changingAgentTasks || !model.controller.canChangeConfiguration)
        .accessibilityHint("Enable local control without changing your agent’s hooks.")
    }
}

struct AgentTasksSettings: View {
    @Bindable var model: AppModel
    let openHelper: () -> Void

    private var lockedReason: String? {
        if model.controller.updateBarrier { return "Wait for the update to finish before changing connections." }
        if model.controller.helperChangeInProgress { return "Wait for the helper change to finish before changing connections." }
        if model.changingAgentTasks || model.controller.phase == .stopping { return "Wait for cleanup before changing connections." }
        if model.controller.integrationsArmed { return "Turn off Agent Tasks and finish any sessions before changing connections." }
        if model.controller.hasSession { return "You can choose a folder now. End the session before changing hooks." }
        return nil
    }

    var body: some View {
        Section {
            AgentTaskControl(model: model)
            if !model.controlAvailable && (model.cliEnabled || model.hookInstallations.values.contains(.installed)) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Local programs running as you can control sessions. Your hooks won’t change.")
                        .font(.caption).foregroundStyle(.supportingText)
                    LocalConnectionButton(model: model)
                }
            }
            if model.controller.integrationsArmed {
                WorkloadActivityView(model: model)
            }
            Picker("While an agent works", selection: $model.workloadMode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.title).tag($0) }
            }.disabled(lockedReason != nil)
            if model.workloadMode.needsHelper && !model.closedLidReady {
                HStack {
                    Text("Keep Screen On works without the helper.").font(.caption).foregroundStyle(.supportingText)
                    Spacer()
                    Button("Open Helper & Recovery", action: openHelper)
                }
            }
        }
        Section("Local agents · Experimental") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Connecting adds LidPilot hooks and lets local programs running as you control sessions. Other hooks stay in place.")
                Text("Cloud and remote tasks aren’t monitored. LidPilot doesn’t save prompts or transcripts.")
                if let reason = lockedReason {
                    Text(reason).fontWeight(.medium).foregroundStyle(.primary)
                }
                if let message = model.agentSetupMessage, message != model.controlError, message != model.agentTaskHint {
                    Text(message).fontWeight(.medium).foregroundStyle(.primary)
                }
            }
            .font(.caption).foregroundStyle(.supportingText)
            .fixedSize(horizontal: false, vertical: true)
            ForEach(AppModel.agentSources, id: \.self) { source in
                AgentConnectionRow(model: model, source: source, locked: lockedReason != nil)
            }
        }
        Section("Options") {
            Toggle("Show Agent Tasks in the menu bar", isOn: $model.showAgentControls)
            Text("Controls stay visible while Agent Tasks is on. Turning off Agent Tasks leaves manual sessions and command tasks running.")
                .font(.caption).foregroundStyle(.supportingText)
            Text("Agent Tasks starts off each time you open LidPilot. Turn Off All Requests and safety pauses switch it off again.")
                .font(.caption).foregroundStyle(.supportingText)
            Text("For desktop automation, select Prevent automatic lock in General before starting. The display may stay on. LidPilot can’t unlock your Mac.")
                .font(.caption).foregroundStyle(.supportingText)
            DisclosureGroup("Waiting & missing events") {
                Picker("Release after waiting", selection: $model.waitingGrace) {
                    ForEach([30.0, 60, 120, 300, 600], id: \.self) { Text(intervalLabel($0)).tag($0) }
                }.disabled(!model.controller.canChangeConfiguration || model.changingAgentTasks)
                Picker("If events go missing", selection: $model.staleAfter) {
                    ForEach([60.0, 300, 900, 1800], id: \.self) { Text(intervalLabel($0)).tag($0) }
                }.disabled(!model.controller.canChangeConfiguration || model.changingAgentTasks)
                Text("LidPilot marks missing events unknown and releases the hold. Turns settle for 3 seconds. Each task has an 8-hour limit.")
                    .font(.caption).foregroundStyle(.supportingText)
            }
        }
    }

    private func intervalLabel(_ seconds: Double) -> String {
        if seconds == 30 { return "30 seconds" }
        return seconds == 60 ? "1 minute" : "\(Int(seconds / 60)) minutes"
    }
}

private struct AgentConnectionRow: View {
    let model: AppModel
    let source: WorkloadSource
    let locked: Bool

    private var installation: HookConfiguration.Installation { model.hookInstallations[source] ?? .missing }
    private var error: String? { model.hookSetupErrors[source] }
    private var lastEvent: Date? { model.controller.integrationsArmed ? model.lastHookReceived[source] : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(source.agentTitle).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                if let version = HookSignal.versions[source] {
                    Text("Adapter \(version)").font(.caption).foregroundStyle(.supportingText)
                        .accessibilityLabel("Adapter version \(version)")
                }
                Spacer(minLength: 4)
                if error != nil {
                    Label("Cannot read configuration", systemImage: "exclamationmark.triangle")
                        .font(.caption.weight(.medium))
                } else if installation == .installed {
                    Label("Hooks installed", systemImage: "checkmark.circle").font(.caption.weight(.medium))
                } else {
                    connectButton
                }
                Button { model.refreshHookSetup() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 22, height: 22)
                }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Refresh \(source.agentTitle) configuration")
                    .help("Check \(source.agentTitle) hooks again")
            }
            if let error { Text(error).font(.caption.weight(.medium)) }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text((model.hookConfigURL(source).path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced()).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Choose Folder…") { model.chooseHookConfig(source) }
                    .buttonStyle(.link).fixedSize()
                    .accessibilityLabel("Choose \(source.agentTitle) configuration folder")
                    .disabled(model.controller.integrationsArmed || model.controller.updateBarrier || model.isPreview)
            }
            if let lastEvent {
                LabeledContent("Last \(source.agentTitle) event") { Text(lastEvent, style: .time).monospacedDigit() }
                    .font(.caption)
            }
            if error == nil && installation != .missing {
                if installation == .installed && lastEvent == nil {
                    reviewInstructions
                }
                DisclosureGroup("Manage \(source.agentTitle) hooks") {
                    VStack(alignment: .leading, spacing: 6) {
                        if source == .codex {
                            Text("If Codex doesn’t show hook review, use /hooks in Codex CLI with the same configuration. LidPilot never changes your trust or permission settings.")
                        } else {
                            Text("Some Claude Code endings can’t be matched to a task. LidPilot may keep the Mac awake until the missing-event timeout.")
                        }
                        HStack {
                            if installation == .installed { connectButton }
                            Button("Remove Connection") { model.configureAgent(source, install: false) }
                                .accessibilityLabel("Remove \(source.agentTitle) connection")
                                .disabled(locked || model.isPreview)
                        }
                    }.font(.caption).fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption)
            }
        }
        .controlSize(.small)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var connectButton: some View {
        Button(installation == .missing ? "Connect \(source.agentTitle)" : "Repair Connection") {
            model.configureAgent(source, install: true)
        }
        .accessibilityLabel(installation == .missing ? "Connect \(source.agentTitle)" : "Repair \(source.agentTitle) connection")
        .disabled(locked || model.isPreview)
    }

    @ViewBuilder private var reviewInstructions: some View {
        if source == .codex {
            Text("Review and trust LidPilot’s hooks in Codex.")
                .font(.caption).foregroundStyle(.supportingText)
            Link("How to review Codex hooks ↗", destination: URL(string: "https://developers.openai.com/codex/hooks/#review-and-trust-hooks")!)
                .font(.caption)
        } else {
            Text("Restart Claude Code after connecting so it can load the hooks.")
                .font(.caption).foregroundStyle(.supportingText)
        }
    }
}

extension WorkloadSource {
    var agentTitle: String {
        switch self { case .codex: "Codex"; case .claude: "Claude Code"; case .command: "Command" }
    }
}
