import SwiftUI
import LidPilotCore
import LidPilotRuntime

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case safety = "Safety"
    case agents = "Agent Tasks"
    case developer = "Command Line"
    case shortcuts = "Shortcuts"
    case helper = "Helper & Recovery"
    case updates = "Updates"
    case diagnostics = "Diagnostics"

    var id: Self { self }
    var icon: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .safety: "shield"
        case .agents: "bolt.circle"
        case .developer: "terminal"
        case .shortcuts: "keyboard"
        case .helper: "lock.shield"
        case .updates: "arrow.triangle.2.circlepath"
        case .diagnostics: "stethoscope"
        }
    }
}

/// Keep the disclosure label and its controls independently reachable by keyboard and VoiceOver.
private struct SettingsDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 11).accessibilityHidden(true)
                    configuration.label
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            if configuration.isExpanded { configuration.content }
        }
    }
}

private struct SettingsSidebar: View {
    @Binding var section: SettingsSection
    @FocusState private var focus: SettingsSection?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 4) {
            ForEach(SettingsSection.allCases) { item in
                let selected = item == section
                Button {
                    section = item
                    focus = item
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon)
                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                            .frame(width: 19).accessibilityHidden(true)
                        Text(item.rawValue).fontWeight(selected ? .semibold : .regular)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(selected ? Color.accentColor.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Color.accentColor.opacity(contrast == .increased ? 1 : 0.6))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(true, interactions: .edit)
                .focused($focus, equals: item)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .task(id: section) {
            // Let the new form install its controls before moving the keyboard focus.
            await Task.yield()
            guard !Task.isCancelled else { return }
            focus = section
        }
        .onMoveCommand { direction in
            let sections = SettingsSection.allCases
            guard let index = sections.firstIndex(of: section) else { return }
            let target: Int
            switch direction {
            case .up: target = index - 1
            case .down: target = index + 1
            default: return
            }
            guard sections.indices.contains(target) else { return }
            section = sections[target]
            focus = section
        }
    }
}

struct SettingsView: View {
    @Bindable var model: AppModel
    private let onSectionChange: (SettingsSection) -> Void
    @State private var section: SettingsSection = .general
    private struct Report: Identifiable {
        let id = UUID()
        let text: String
    }
    @State private var exportPreview: Report?
    private enum HelperChange { case remove, repair }
    @State private var helperChange: HelperChange?
    @State private var actionError: String?

    init(model: AppModel, initialSection: SettingsSection = .general,
         onSectionChange: @escaping (SettingsSection) -> Void = { _ in }) {
        self.model = model
        self.onSectionChange = onSectionChange
        _section = State(initialValue: initialSection)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    PilotMark(size: 30)
                    Text("LidPilot").font(.title3.weight(.semibold))
                }
                .padding(.horizontal, 16).padding(.top, 16)
                SettingsSidebar(section: $section)
                Spacer()
                HStack(spacing: 7) {
                    Circle().fill(model.controller.phase.color).frame(width: 7, height: 7)
                    Text(model.menuBarStatus).font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .padding(.horizontal, 18).padding(.bottom, 18)
            }
            .frame(width: 197)
            .background(.regularMaterial)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(section.rawValue)
                    .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 30).padding(.top, 23)
                Form {
                    switch section {
                    case .general: general
                    case .safety: safety
                    case .agents: AgentTasksSettings(model: model) { section = .helper }
                    case .developer: developer
                    case .shortcuts: Section("Global shortcuts") { ShortcutSettingsView(shortcuts: model.shortcuts) }
                    case .helper: helper
                    case .updates: updates
                    case .diagnostics: diagnostics
                    }
                }
                .id(section)
                .formStyle(.grouped).scrollContentBackground(.hidden)
                .disclosureGroupStyle(SettingsDisclosureStyle())
            }.frame(width: 511)
        }
        .frame(height: 600)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            if model.controller.phase == .recovery { section = .helper }
        }
        .onChange(of: section, initial: true) { _, value in
            onSectionChange(value)
            if value == .agents { model.refreshHookSetup() }
        }
        .onChange(of: model.controller.phase) { _, phase in
            if phase == .recovery { section = .helper }
        }
        .alert("Restore normal sleep policy?", isPresented: $model.showRecoveryConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Restore Sleep Policy", role: .destructive) { Task { await model.controller.recoverAfterConfirmation() } }
                .disabled(!canAttemptRecovery || !model.helper.enabled)
        } message: {
            Text("This changes the system-wide sleep override. Quit other closed-lid controllers, open the lid and save your work. Your Mac may sleep afterward.")
        }
        .alert(helperChange == .repair ? "Repair the helper?" : "Remove the helper?",
               isPresented: Binding(get: { helperChange != nil }, set: { if !$0 { helperChange = nil } }),
               presenting: helperChange) { change in
            Button("Cancel", role: .cancel) {}
            Button(change == .repair ? "Repair Helper" : "Remove Helper", role: change == .repair ? nil : .destructive) {
                actionError = nil
                Task {
                    do { try await model.changeHelper(repair: change == .repair) }
                    catch { actionError = error.localizedDescription }
                }
            }.disabled(!canManageHelper)
        } message: { change in
            Text(change == .repair
                 ? "Keep the lid open. If the helper is enabled, LidPilot must verify that the sleep override is off before repair. macOS may ask for approval again."
                 : "Keep the lid open. If the helper is enabled, LidPilot must verify that the sleep override is off before removal. Closed-lid modes will need approval again.")
        }
        .sheet(item: $exportPreview) { report in
            VStack(alignment: .leading, spacing: 16) {
                Text("Review before exporting").font(.title2.weight(.semibold))
                Text("This local report contains power status and recent LidPilot events. Review its contents before sharing.").foregroundStyle(.supportingText)
                ScrollView { Text(report.text).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .padding(12).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Button("Cancel") { exportPreview = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Save Report…") { model.exportDiagnostics(report.text); exportPreview = nil }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width: 550, height: 430)
        }
    }

    /// Include labels in the spoken text even when macOS groups adjacent rows.
    private func statusRow(_ title: String, value: String) -> some View {
        LabeledContent(title, value: value)
            .accessibilityRepresentation { Text("\(title): \(value)") }
    }

    // Keep defaults editable for a manual session alongside an armed agent.
    private var canEditSessionDefaults: Bool { model.controller.canStart && !model.controller.hasSession }
    private var sessionDefaultsHint: String {
        guard canEditSessionDefaults else {
            if model.controller.phase == .recovery { return "Finish recovery before changing the defaults." }
            if model.controller.hasSession { return "Finish your current session to change the defaults." }
            return configurationHint
        }
        return model.duration == .until
            ? "The menu bar and the start shortcut use this end time. Choose a new time after it passes."
            : "The menu bar and the start shortcut use these choices for your next session."
    }

    private var configurationHint: String {
        if model.controller.updateBarrier { return "Finish the update before changing these settings." }
        if model.controller.helperChangeInProgress { return "Wait for the helper change to finish." }
        if model.controller.phase == .stopping { return "Wait for cleanup to finish." }
        return "Turn off Agent Tasks and all sessions to change these settings."
    }

    private var general: some View {
        Group {
            Section("Session defaults") {
                Picker("Preferred mode", selection: $model.selectedMode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                }.disabled(!canEditSessionDefaults)
                Picker("Session duration", selection: $model.duration) {
                    ForEach(DurationChoice.allCases) { Text($0.title).tag($0) }
                }.disabled(!canEditSessionDefaults)
                DurationValueEditor(model: model).disabled(!canEditSessionDefaults)
                Text(sessionDefaultsHint).font(.caption).foregroundStyle(.supportingText)
            }
            Section("Startup and notifications") {
                Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLogin($0) }))
                Toggle("Session & safety notifications", isOn: Binding(get: { model.notify }, set: { enabled in
                    if enabled { model.requestNotifications() } else { model.notify = false }
                })).disabled(model.requestingNotifications)
                if model.loginStatus == .requiresApproval {
                    Text("Allow LidPilot in System Settings → General → Login Items & Extensions to launch at login.")
                        .font(.caption)
                } else {
                    Text("LidPilot opens with all sessions off.").font(.caption).foregroundStyle(.supportingText)
                }
                if let error = model.notificationError { Text(error).font(.caption) }
                if let error = model.loginError { Text(error).font(.caption.weight(.medium)).foregroundStyle(.primary) }
            }
            Section("Desktop automation") {
                Toggle("Prevent automatic lock", isOn: Binding(
                    get: { model.keepsDesktopAvailable },
                    set: { model.setKeepsDesktopAvailable($0) }))
                    .disabled(!model.canChangeDesktopAvailability)
                    .accessibilityHint("The same choice is available in the menu-bar popover. Manual Lock remains available.")
                Text("During sessions, this keeps the display from sleeping and may prevent automatic lock. It never unlocks your Mac or changes your password settings.")
                    .font(.caption).foregroundStyle(.supportingText)
                Text(model.canChangeDesktopAvailability
                     ? "Start while unlocked. Follow Lid still dims the built-in display when closed."
                     : configurationHint)
                    .font(.caption).foregroundStyle(.supportingText)
                if let error = model.desktopAvailabilityError { Text(error).font(.caption.weight(.medium)).foregroundStyle(.primary) }
            }
        }
    }
    private var safety: some View {
        Group {
            Section("Battery") {
                Picker("Pause all modes at", selection: $model.batteryFloor) {
                    ForEach([10, 20, 30], id: \.self) { Text("\($0)% remaining").tag($0) }
                }
                Text("The battery cutoff applies to every mode, including Keep Screen On.")
                    .font(.caption).foregroundStyle(.supportingText)
            }.disabled(!model.controller.canChangeConfiguration)
            Section("Follow Lid and Keep Mac Running") {
                Toggle("Allow sessions on battery", isOn: $model.allowBattery)
                Toggle("Pause in Low Power Mode on battery", isOn: $model.respectLowPower)
                    .disabled(!model.allowBattery)
                Text(model.allowBattery
                     ? "These modes can run on battery until a safety limit is reached."
                     : "Unplugging pauses these modes, even with the lid open.")
                    .font(.caption).foregroundStyle(.supportingText)
            }.disabled(!model.controller.canChangeConfiguration)
            Section("Heat and ventilation") {
                statusRow("Thermal protection", value: "Always on")
                Text("Serious or critical thermal pressure ends the session. Safety pauses require an explicit restart.").font(.caption).foregroundStyle(.supportingText)
            }
            Section {
                if !model.controller.canChangeConfiguration {
                    Text(configurationHint).font(.caption).foregroundStyle(.supportingText)
                }
                Text("Keep your Mac on a ventilated surface, never in a bag.")
                    .font(.caption).foregroundStyle(.supportingText)
            }
        }
    }
    private var developer: some View {
        Group {
            Section("Local access") {
                Toggle("Allow local CLI control", isOn: $model.cliEnabled)
                    .disabled(!model.controller.canChangeConfiguration || model.changingAgentTasks)
                if !model.controller.canChangeConfiguration {
                    Text(configurationHint).font(.caption).foregroundStyle(.supportingText)
                }
                Text("Lets scripts running as your Mac user ask this app to start, stop, and report status. Every action uses the same safety checks.")
                    .font(.caption).foregroundStyle(.supportingText)
                if let error = model.controlError {
                    Text(error).font(.caption.weight(.medium)).foregroundStyle(.primary)
                }
                if model.cliEnabled && !model.controlAvailable { LocalConnectionButton(model: model) }
                Button("Install CLI in a Folder…") { model.installCLI() }
                    .disabled(model.isPreview || model.controller.updateBarrier)
                if let message = model.cliInstallMessage { Text(message).font(.caption) }
                Text("Creates a lidpilot link in a folder you choose. Existing files and shell settings are preserved.")
                    .font(.caption).foregroundStyle(.supportingText)
            }
            Section {
                Text("For Codex and Claude Code, use Agent Tasks. You do not need to install a shell command for that connection.")
                    .font(.caption).foregroundStyle(.supportingText)
                Button("Open Agent Tasks") { section = .agents }
            }
        }
    }
    private var canManageHelper: Bool {
        !model.isPreview && model.helper.signed && model.controller.canChangeConfiguration
    }

    private var canAttemptRecovery: Bool {
        model.controller.canChangeConfiguration
    }

    private var helper: some View {
        Group {
            Section("Closed-lid support") {
                statusRow("Helper", value: model.isPreview ? "Simulated" : model.helper.label)
                Text("Follow Lid and Keep Mac Running use a privileged helper to change one sleep setting. Keep Screen On works without it.").font(.caption).foregroundStyle(.supportingText)
                HStack {
                    Button(model.helper.status == .requiresApproval ? "Open System Settings" : "Enable Helper") {
                        actionError = nil
                        model.approveHelper()
                    }.disabled(!canManageHelper || model.helper.enabled)
                    Button("Refresh") { actionError = nil; model.requestObservation() }
                        .accessibilityLabel("Refresh helper status")
                }
                if model.controller.updateBarrier {
                    Text("Finish the update before changing the helper.").font(.caption)
                } else if model.controller.hasSession || model.controller.integrationsArmed {
                    Text("Turn off Agent Tasks and all sessions before changing the helper.").font(.caption)
                } else if !model.helper.signed {
                    Text("Use the publisher-signed app to enable the helper.").font(.caption)
                } else if model.helper.status == .requiresApproval {
                    Text("Allow LidPilot in Login Items & Extensions, then refresh.").font(.caption)
                }
                if let error = actionError ?? model.helper.error {
                    Text(error).font(.caption.weight(.medium)).foregroundStyle(.primary)
                }
            }
            Section("Last observation") {
                statusRow("Session", value: model.menuBarStatus)
                statusRow("System sleep override", value: model.controller.helperState?.flag.rawValue.capitalized ?? "Unknown")
                if let date = model.controller.helperState?.sample?.sampledAt.wallDate {
                    statusRow("Helper reading", value: date.formatted(date: .abbreviated, time: .standard))
                }
                statusRow("Internal panel power", value: "Not measured")
                Text(model.controller.message).font(.subheadline)
            }
            Section("Recovery") {
                Button("Retry LidPilot Cleanup") { Task { await model.controller.stop() } }
                    .disabled(!canAttemptRecovery)
                Button("Restore Normal Sleep Policy…") { model.showRecoveryConfirmation = true }
                    .disabled(!canAttemptRecovery || !model.helper.enabled)
                Button("Remove Helper…") { helperChange = .remove }
                    .disabled(!canManageHelper || model.helper.status == .notRegistered)
                Button("Repair Helper Registration…") { helperChange = .repair }
                    .disabled(!canManageHelper)
            }
            Section {
                DisclosureGroup("Before uninstalling LidPilot") {
                    Text("Keep the lid open. Turn off Agent Tasks and all sessions, then wait for Off. Resolve any recovery warning before continuing.")
                    Text("Remove any LidPilot hooks and command-line link while the app is installed. Disable Launch at login in General, remove the helper and wait for confirmation. Then quit normally and move LidPilot to the Trash.")
                    Link("Open the uninstall guide ↗", destination: URL(string: "https://github.com/Marios1111/lidpilot/blob/main/docs/UNINSTALL.md")!)
                }
            }
        }
    }
    private var updates: some View {
        Group {
            Section("Update method") {
                Picker("Managed by", selection: Binding(get: { model.updateOwnership.method }, set: {
                    model.updateOwnership.select($0)
                    _ = model.updater?.refreshUpdateOwnership()
                })) {
                    ForEach(UpdateMethod.allCases) { Text($0.title).tag($0) }
                }.disabled(model.updater?.isBusy == true || model.controller.updateBarrier)
                Text("Sparkle is the default, even if you installed LidPilot with Homebrew.")
                    .font(.caption).foregroundStyle(.supportingText)
            }
            if model.updateOwnership.method == .sparkle {
                Section("In-app updates") {
                    if let updater = model.updater {
                        Text(updater.status).font(.subheadline).foregroundStyle(.supportingText)
                        Toggle("Check for updates automatically", isOn: Binding(get: { updater.automaticChecks }, set: { updater.automaticChecks = $0 }))
                            .disabled(!updater.configured || updater.isBusy || model.controller.updateBarrier)
                        Button("Check for Updates…") { updater.check() }.disabled(!updater.canCheck)
                        if model.controller.integrationsArmed {
                            Text("Turn off Agent Tasks and finish any sessions before checking for updates.")
                            Button("Open Agent Tasks") { section = .agents }
                        } else if model.controller.hasSession {
                            Text("Turn off your sessions before checking for updates.")
                        }
                    }
                    Text("Automatic checks run about once a day. Keep the lid open to install. LidPilot manages the helper and keeps your Launch at login setting.")
                        .font(.caption).foregroundStyle(.supportingText)
                }
            } else if model.updateOwnership.method == .homebrew {
                homebrewUpdates
            } else {
                manualUpdates
            }
        }
    }

    private var homebrewUpdates: some View {
        Section("Update with Homebrew") {
            if let updater = model.updater {
                Text("Keep the lid open. After LidPilot quits, paste the command into Terminal and press Return.")
                Text(UpdateCoordinator.homebrewCommand.replacingOccurrences(of: " && ", with: " &&\n"))
                    .font(.system(.subheadline, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
                Button("Copy Command & Quit") {
                    Task { await updater.prepareHomebrewUpgrade { NSApp.terminate(nil) } }
                }
                .buttonStyle(.borderedProminent)
                .disabled(updater.homebrewBlocker != nil)
                .accessibilityHint("Checks cleanup and copies the upgrade command before quitting. You run it in Terminal.")
                if let blocker = updater.homebrewBlocker {
                    Text(blocker)
                    if model.controller.integrationsArmed {
                        Button("Open Agent Tasks") { section = .agents }
                    } else if !updater.isBusy && !model.controller.hasSession && updater.configured {
                        Button("Open Helper & Recovery") { section = .helper }
                    }
                } else {
                    Text(updater.status).font(.subheadline).foregroundStyle(.supportingText)
                }
                Text("Reopen LidPilot after the upgrade. It starts Off and restores the helper if it was enabled. macOS may ask for approval. Launch at login and hooks stay as you set them.")
                    .font(.caption).foregroundStyle(.supportingText)
                Link("Homebrew upgrade and removal guide ↗", destination: URL(string: "https://github.com/Marios1111/lidpilot/blob/main/docs/HOMEBREW.md")!)
            }
        }
    }

    private var manualUpdates: some View {
        Section("Before replacing LidPilot") {
            if let updater = model.updater {
                Text(updater.status).font(.subheadline).foregroundStyle(.supportingText)
            }
            Text("Keep the lid open. Turn off Agent Tasks and all sessions. Wait for Off and resolve any recovery warning before continuing.")
            Text("Disable Launch at login in General. In Helper & Recovery, remove the helper if installed and wait for confirmation. Then quit LidPilot normally.")
            Button("Open Helper & Recovery") { section = .helper }
            Link("Download a signed release ↗", destination: URL(string: "https://lidpilot.app/#download")!)
            Text("Keep your hooks and command-line link for upgrades. After replacing the app, enable the helper and Launch at login again if needed.")
                .font(.caption).foregroundStyle(.supportingText)
        }
    }
    private var diagnostics: some View {
        Group {
            Section("Troubleshooting") {
                statusRow("Session", value: model.menuBarStatus)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.controller.message).font(.subheadline)
                    Text(ControlStatus(controller: model.controller).nextStep).font(.caption).foregroundStyle(.supportingText)
                }
            }
            Section {
                statusRow("Power", value: model.controller.observation?.power == .external ? "AC power" : model.controller.observation?.power.rawValue.capitalized ?? "Unknown")
                statusRow("Lid", value: model.controller.observation?.lid.rawValue.capitalized ?? "Unknown")
                statusRow("Thermal pressure", value: model.controller.observation?.thermal.rawValue.capitalized ?? "Unknown")
                statusRow("System assertion", value: model.controller.assertions.system.rawValue.capitalized)
                statusRow("Display assertion", value: model.controller.assertions.display.rawValue.capitalized)
            } header: {
                if let date = model.controller.observation?.sampledAt.wallDate {
                    Text("Last observation at \(date.formatted(date: .omitted, time: .standard))")
                } else {
                    Text("Local status")
                }
            }
            Section("Diagnostics") {
                Text("Events stay on this Mac for up to 7 days (5 MB limit). Reports include task status and identifiers. They omit command arguments and agent content.").font(.caption).foregroundStyle(.supportingText)
                HStack {
                    Button("Copy Status") { model.copyStatus() }
                    Button("Preview Export…") {
                        exportPreview = Report(text: model.diagnosticReport())
                    }
                    Button("Clear Events") { model.diagnostics.clear() }
                    StatusCopyFeedback(result: model.statusCopyResult)
                }
                if let error = model.diagnostics.storageError { Text(error).font(.caption.weight(.medium)).foregroundStyle(.primary) }
            }
        }
    }
}
