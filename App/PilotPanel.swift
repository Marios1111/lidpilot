import AppKit
import SwiftUI
import LidPilotCore
import LidPilotRuntime

/// Separate from the session state so copy feedback can never hide a warning.
struct StatusCopyFeedback: View {
    let result: AppModel.StatusCopyResult?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .leading) {
            label(.copied).hidden().accessibilityHidden(true)
            if let result {
                label(result).transition(.opacity.combined(with: .offset(y: 2)))
            }
        }
        .font(.caption.weight(.medium))
        .fixedSize()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: result != nil)
    }

    private func label(_ value: AppModel.StatusCopyResult) -> some View {
        Label(value.rawValue, systemImage: value == .copied ? "checkmark" : "exclamationmark.circle")
            .labelStyle(.titleAndIcon)
            .accessibilityLabel(value.rawValue)
    }
}

struct PilotPanel: View {
    let model: AppModel
    #if DEBUG
    var showsPreviewNotice = true
    #endif
    var onSettings: ((SettingsSection?) -> Void)?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var visible = false

    private var controller: SessionController { model.controller }

    var body: some View {
        let session = model.presentation
        let availableHeight = max(220, (NSScreen.main?.visibleFrame.height ?? 800) - 210)
        VStack(alignment: .leading, spacing: 14) {
            header
            ViewThatFits(in: .vertical) {
                controls(session).fixedSize(horizontal: false, vertical: true)
                ScrollView { controls(session) }.frame(height: availableHeight)
            }
            .frame(maxHeight: availableHeight)
            .fixedSize(horizontal: false, vertical: true)
            footer(session.primary)
        }
        .padding(18)
        .frame(width: 370)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if reduceTransparency { Color(nsColor: .windowBackgroundColor) }
            else {
                Rectangle().fill(.regularMaterial)
                    .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.45))
            }
        }
        .onAppear {
            visible = true
            if model.showAgentControls || controller.integrationsArmed { model.refreshHookSetup() }
        }
        .onDisappear { visible = false }
    }

    private var header: some View {
        HStack(spacing: 10) {
            PilotMark(size: 38)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Text("LidPilot").font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    StatusCopyFeedback(result: model.statusCopyResult)
                }
                HStack(spacing: 5) {
                    Circle().fill(controller.phase.color).frame(width: 7, height: 7)
                    Text(model.menuBarStatus).font(.subheadline.weight(.medium))
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Status, \(model.menuBarStatus)")
            }
            Spacer(minLength: 4)
            Button { onSettings?(nil) } label: {
                Image(systemName: "gearshape").frame(width: 24, height: 24)
            }.buttonStyle(.borderless).accessibilityLabel("Open Settings").help("Settings")
            Menu {
                Button("Copy Status") { model.copyStatus() }
                if model.updateOwnership.method == .sparkle {
                    Button("Check for Updates…") { model.updater?.check() }
                        .disabled(model.updater?.canCheck != true)
                } else {
                    Button("Update Settings…") { onSettings?(.updates) }
                }
                Button("Welcome & Help") { model.openWelcome?() }
                Divider()
                Button("Quit LidPilot") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More LidPilot actions")
        }
    }

    private func controls(_ session: SessionPresentation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            #if DEBUG
            if model.isPreview && showsPreviewNotice {
                Label("Preview · power controls are simulated", systemImage: "testtube.2")
                    .font(.caption).foregroundStyle(.supportingText)
            }
            #endif
            if let message = statusMessage(session) {
                Label {
                    Text(message).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: statusSymbol).foregroundStyle(controller.phase.color)
                }
                .font(.subheadline).accessibilityElement(children: .combine)
            }
            VStack(spacing: 6) {
                ForEach(Mode.allCases, id: \.self) { mode in modeRow(mode, session: session) }
            }
            .disabled(!controller.canStart || controller.phase == .starting)

            // An armed agent can coexist with a new manual session.
            SessionLength(model: model, visible: visible)
                .disabled(!controller.canStart || controller.phase == .starting)
            if let additional = session.additional {
                Button(additional.title) { perform(additional) }
                    .disabled(additional == .addManual && model.durationProblem != nil)
            }
            Divider()
            desktopControl
            if model.showAgentControls || controller.integrationsArmed {
                Divider()
                agentControls
            }
            if controller.workloads.records.contains(where: { $0.source == .command }) {
                Divider()
                Label("Command Tasks", systemImage: "terminal").font(.subheadline.weight(.semibold))
                WorkloadActivityView(model: model, agents: false)
            }
        }
    }

    private func statusMessage(_ session: SessionPresentation) -> String? {
        if controller.phase == .off {
            if session.primary == .setUpHelper {
                return "\(session.selection.title) needs the helper. Keep Screen On works without it."
            }
            if controller.message == SessionController.controlsOffMessage { return nil }
        }
        if controller.message == controller.lastConfirmedOperation,
           let active = session.active, let manual = controller.manualMode, active != manual {
            return "Your \(manual.title) session and task requests combine to use \(active.title)."
        }
        return controller.message
    }

    private var statusSymbol: String {
        switch controller.phase {
        case .active: "checkmark.shield"
        case .paused, .unverified, .recovery: "exclamationmark.triangle"
        case .starting, .stopping, .updating: "arrow.triangle.2.circlepath"
        case .off: "info.circle"
        }
    }

    private func modeRow(_ mode: Mode, session: SessionPresentation) -> some View {
        let selected = session.selection == mode
        let active = session.active == mode
        let detail = mode.detail(keepDisplayAwake: model.keepsDesktopAvailable)
        let outline = selected ? Color.accentColor.opacity(contrast == .increased ? 1 : 0.7)
            : Color.primary.opacity(contrast == .increased ? 0.45 : 0.09)
        return Button { model.chooseMode(mode) } label: {
            HStack(spacing: 10) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(mode.title).font(.body.weight(.medium))
                        if active && !selected {
                            Text("Active").font(.caption.weight(.semibold))
                        }
                    }
                    Text(detail).font(.caption).foregroundStyle(contrast == .increased ? Color.primary : Color.supportingText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16)).foregroundStyle(selected ? Color.accentColor : .secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(selected ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor).opacity(0.72),
                        in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(outline, lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityValue(active ? "Active" : (selected ? "Selected" : ""))
        .accessibilityHint(detail + (controller.manualMode == nil ? "" : " Switching keeps the same end time."))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var desktopControl: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { model.keepsDesktopAvailable }, set: { model.setKeepsDesktopAvailable($0) })) {
                Label("Prevent automatic lock", systemImage: model.keepsDesktopAvailable ? "lock.open" : "lock")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small)
            .disabled(!model.canChangeDesktopAvailability)
            .accessibilityLabel("Prevent automatic screen lock during sessions")
            .accessibilityHint("Choose before starting. Manual Lock remains available.")
            Text(!model.canChangeDesktopAvailability ? "Turn off sessions and Agent Tasks to change this."
                 : model.keepsDesktopAvailable ? "The display may stay on. Manual Lock still works."
                 : "The Mac can lock when the display sleeps.")
                .font(.caption).foregroundStyle(.supportingText).fixedSize(horizontal: false, vertical: true)
            if let error = model.desktopAvailabilityError { Text(error).font(.caption) }
        }
    }

    private var agentControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            AgentTaskControl(model: model)
            WorkloadActivityView(model: model)
            HStack {
                let connections = AppModel.agentSources.filter { model.hookInstallations[$0] == .installed }
                let needsAttention = !model.hookSetupErrors.isEmpty || model.hookInstallations.values.contains(.needsRepair)
                if needsAttention {
                    Text("Check agent setup")
                } else if !controller.integrationsArmed && !connections.isEmpty {
                    Text(connections.map(\.agentTitle).joined(separator: ", ") + " hooks installed")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                let isNew = connections.isEmpty && model.lastHookReceived.isEmpty && !controller.integrationsArmed
                Button(isNew && !needsAttention ? "Set Up Agent Tasks…" : "Manage Agent Tasks…") {
                    onSettings?(.agents)
                }.buttonStyle(.link).fixedSize()
                    .accessibilityHint("Connect a local agent, check events or repair the connection in Settings.")
            }.font(.caption)
        }
    }

    private func footer(_ action: SessionPresentation.Action) -> some View {
        VStack(spacing: 10) {
            Button { perform(action) } label: {
                Label(action.title, systemImage: action.symbol)
                    .font(.body.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 5)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(action == .stopping || action == .updating || (action == .start && model.durationProblem != nil))

            HStack {
                Button { Task { await controller.stopAndSleep() } } label: {
                    Label("Stop & Sleep", systemImage: "moon.zzz")
                }
                .disabled(controller.updateBarrier || controller.helperChangeInProgress || controller.phase == .stopping)
                .help("Release LidPilot’s controls and ask macOS to sleep")
                Spacer()
                if let sample = controller.observation {
                    let source = switch sample.power {
                    case .external: "AC power"
                    case .battery: "Battery"
                    case .unknown: "Power unknown"
                    }
                    let percentage = sample.batteryPercent.map { " \($0)%" } ?? ""
                    Text(source + percentage)
                        .foregroundStyle(.supportingText)
                        .accessibilityLabel("Last power reading, \(source)\(percentage)")
                }
            }.font(.caption).controlSize(.small)
        }
    }

    private func perform(_ action: SessionPresentation.Action) {
        switch action {
        case .turnOff, .turnOffAll: Task { await controller.stop() }
        case .recovery, .setUpHelper, .checkHelper: onSettings?(.helper)
        case .start, .addManual: model.start()
        case .stopping, .updating: break
        }
    }
}

private struct SessionLength: View {
    @Bindable var model: AppModel
    let visible: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(model.controller.manualMode == nil ? "Session length" : "Manual session", systemImage: "timer")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if model.controller.manualMode != nil {
                    countdown
                } else {
                    Text(summary).font(.subheadline.monospacedDigit())
                }
            }
            if model.controller.manualMode == nil { editor }
        }
    }

    @ViewBuilder private var countdown: some View {
        if model.controller.manualRemaining == nil {
            Text("Until you stop")
        } else if visible {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                #if LIDPILOT_PROFILE
                let _ = PerformanceTrace.event("ui_timeline_render", fields: ["visible": String(visible)])
                #endif
                Text(timeLeft).monospacedDigit()
            }
        } else {
            Text(timeLeft).monospacedDigit()
        }
    }

    @ViewBuilder private var editor: some View {
        HStack(spacing: 5) {
            ForEach([DurationChoice.halfHour, .hour, .twoHours, .indefinite]) { choice in
                let selected = model.duration == choice
                Button { model.duration = choice } label: {
                    Text(choice.title).font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 27)
                        .background(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.accentColor : .clear))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Menu {
                ForEach([DurationChoice.fourHours, .custom, .until]) { choice in
                    Button { model.duration = choice } label: {
                        if model.duration == choice { Label(choice.title, systemImage: "checkmark") }
                        else { Text(choice.title) }
                    }
                }
            } label: { Text("More").font(.caption.weight(.medium)) }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("More session durations")
        }
        DurationValueEditor(model: model)
    }

    private var timeLeft: String {
        let value = max(0, Int((model.controller.manualRemaining ?? 0).rounded(.up)))
        let countdown = value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
            : String(format: "%d:%02d", value / 60, value % 60)
        return "Ends in \(countdown)"
    }

    private var summary: String {
        switch model.duration {
        case .custom: model.durationProblem == nil ? "\(model.customMinutes) min" : "Custom"
        case .until: model.untilDate.formatted(date: .abbreviated, time: .shortened)
        default: model.duration.title
        }
    }
}

/// Keep the same validated value and limits in both entry points.
struct DurationValueEditor: View {
    @Bindable var model: AppModel

    var body: some View {
        if model.duration == .custom {
            LabeledContent("Minutes") {
                HStack {
                    TextField("Minutes", text: $model.customMinutesText)
                        .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 90)
                        .accessibilityLabel("Session length in minutes")
                        .accessibilityHint("Enter a whole number from 1 to 10,080.")
                    Stepper("Minutes", value: Binding(
                        get: { min(max(model.customMinutes, 1), DurationChoice.minuteRange.upperBound) },
                        set: { model.customMinutesText = String($0) }
                    ), in: DurationChoice.minuteRange).labelsHidden()
                        .accessibilityLabel("Adjust session length in minutes")
                }
            }.font(.subheadline)
        } else if model.duration == .until {
            // Show an expired saved value as-is so the validation message and
            // the field agree, and let the user replace it with a future time.
            DatePicker("End at", selection: $model.untilDate, in: min(model.untilDate, Date())...,
                       displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.field).font(.subheadline)
        }
        if let problem = model.durationProblem {
            Label(problem, systemImage: "exclamationmark.circle").font(.caption)
            if model.duration == .until {
                Button("Use One Hour from Now") { model.untilDate = Date().addingTimeInterval(3600) }
                    .controlSize(.small)
            }
        }
    }
}

/// The same light/dark LP artwork used by the native application icon.
struct PilotMark: View {
    var size: CGFloat = 40
    var body: some View {
        Image("PilotIcon")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
