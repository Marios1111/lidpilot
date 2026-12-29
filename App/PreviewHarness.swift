#if DEBUG
import Foundation
import SwiftUI
import AppKit
import LidPilotCore
import LidPilotRuntime

/// Native UI QA fixture. Compiled out of Release; no IOKit writes, XPC, helper registration, or pmset.
final class PreviewMachine: RuntimeClock, PowerSampling, SleepFlagControlling, RecoveryStoring, @unchecked Sendable {
    private let clock = SystemClock()
    private var flag: FlagState = .off
    private var record: RecoveryRecord?
    var powerSource: PowerSource = .external
    func now() -> ClockSample { clock.now() }
    func sample(flag: FlagState) -> PowerSnapshot {
        PowerSnapshot(sampledAt: now(), lid: .open, power: powerSource, batteryPercent: 82,
                      thermal: .nominal, lowPowerMode: false, externalDisplayCount: 0, sleepDisabled: flag)
    }
    func read() throws -> FlagState { flag }
    func setDisabled(_ disabled: Bool) throws { flag = disabled ? .on : .off }
    func load() throws -> RecoveryRecord? { record }
    func save(_ record: RecoveryRecord) throws { self.record = record }
    func clear() throws { record = nil }
}

@MainActor final class PreviewAssertions: PowerAssertions {
    private var state = AssertionState.off
    func apply(system: Bool, display: Bool, timeout: Double, displayTimeout: Double) throws -> AssertionState {
        state = AssertionState(system: system ? .on : .off, display: display ? .on : .off)
        return state
    }
    func release() throws -> AssertionState { state = .off; return state }
    func observed() -> AssertionState { state }
    func sleep() throws {}
}

@MainActor final class PreviewTransport: HelperTransport {
    private let engine: HelperEngine
    private let id = UUID()
    init(machine: PreviewMachine) {
        engine = HelperEngine(driver: machine, sampler: machine, journal: machine, clock: machine, build: "preview")
    }
    enum Inspection { case normal, unavailable, recovery }
    static var inspection: Inspection = .normal
    func send(_ request: WireRequest) async throws -> WireReply {
        if request.operation == .inspect {
            switch Self.inspection {
            case .normal: break
            case .unavailable: throw RuntimeFailure.unavailable("The helper did not respond.")
            case .recovery:
                return WireReply(helperBuild: "preview", recoveryPending: true,
                                 message: "Keep the lid open and retry cleanup in Helper & Recovery.")
            }
        }
        return engine.handle(request, client: id)
    }
    func disconnect() { engine.disconnected(client: id) }
}
/// Renders only this app's mock views to image artifacts; never captures the desktop.
@MainActor func renderPreviewSnapshots(model: AppModel, directory: String) async throws {
    guard let machine = model.previewMachine else {
        throw RuntimeFailure.unavailable("Native snapshots require a mock power source.")
    }
    let folder = URL(fileURLWithPath: directory, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func render<V: View>(_ view: V, name: String, width: CGFloat, scheme: ColorScheme = .light) throws {
        // Render our own AppKit-backed view so native menus and Forms are not
        // replaced by ImageRenderer's unsupported-control placeholders.
        let host = NSHostingView(rootView: view
            .environment(\.colorScheme, scheme)
            .background(scheme == .dark ? Color(nsColor: .windowBackgroundColor) : .white))
        host.setFrameSize(NSSize(width: width, height: 1))
        let height = max(1, host.fittingSize.height)
        let bounds = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = bounds
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw RuntimeFailure.unavailable("The native preview could not be rendered.")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw RuntimeFailure.unavailable("The native preview could not be encoded.")
        }
        try data.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
    }
    model.onboardingComplete = true
    model.allowBattery = false
    model.setKeepsDesktopAvailable(false)
    model.cliEnabled = false
    model.showAgentControls = true
    model.selectedMode = .smart
    model.duration = .hour
    model.untilDate = Date().addingTimeInterval(3600)
    await model.controller.refreshWhileOff()
    model.duration = .custom
    for invalid in ["", "not a number", "10081"] {
        model.customMinutesText = invalid
        guard model.durationProblem != nil else { throw RuntimeFailure.unavailable("Invalid duration accepted.") }
    }
    model.customMinutesText = "90"
    model.duration = .hour
    try render(PilotPanel(model: model), name: "panel-off-light", width: 370)
    try render(PilotPanel(model: model), name: "panel-off-dark", width: 370, scheme: .dark)
    try render(PilotPanel(model: model, showsPreviewNotice: false), name: "product-off", width: 370)
    for (choice, name) in [(DurationChoice.indefinite, "indefinite"), (.custom, "custom"), (.until, "until")] {
        model.duration = choice
        try render(PilotPanel(model: model), name: "panel-duration-" + name, width: 370)
        if choice != .indefinite {
            try render(SettingsView(model: model), name: "settings-duration-" + name, width: 709)
        }
    }
    model.untilDate = Date().addingTimeInterval(-3600)
    guard model.durationProblem != nil else { throw RuntimeFailure.unavailable("Expired end time accepted.") }
    try render(SettingsView(model: model), name: "settings-duration-expired", width: 709)
    model.untilDate = Date().addingTimeInterval(3600)
    model.duration = .indefinite
    await model.controller.start(mode: .smart, duration: .indefinite, policy: model.policy)
    guard model.controller.phase == .active, model.controller.manualRemaining == nil else {
        throw RuntimeFailure.unavailable("Mock indefinite session activation failed.")
    }
    try render(PilotPanel(model: model), name: "panel-active-indefinite", width: 370)
    machine.powerSource = .battery
    await model.controller.reconcile()
    guard model.controller.phase == .paused, model.controller.observation?.power == .battery,
          model.controller.message == SessionController.explanation(.unplugged),
          !model.controller.hasSession, model.controller.assertions == .off,
          try machine.read() == .off, try machine.load() == nil else {
        throw RuntimeFailure.unavailable("Mock disconnect did not pause and release the session.")
    }
    try render(PilotPanel(model: model), name: "panel-paused", width: 370)
    machine.powerSource = .external
    await model.controller.refreshWhileOff()
    guard model.controller.observation?.power == .external, model.controller.phase == .paused,
          !model.controller.hasSession, model.controller.assertions == .off, try machine.read() == .off else {
        throw RuntimeFailure.unavailable("Mock reconnect did not stay paused.")
    }
    await model.controller.stop()
    model.duration = .hour
    await model.controller.start(mode: .smart, duration: .seconds(3600), policy: model.policy)
    guard model.controller.phase == .active, model.controller.effectiveMode == .smart else {
        throw RuntimeFailure.unavailable("Mock session activation failed.")
    }
    try render(PilotPanel(model: model), name: "panel-active", width: 370)
    try render(PilotPanel(model: model), name: "panel-active-dark", width: 370, scheme: .dark)
    try render(PilotPanel(model: model, showsPreviewNotice: false), name: "product-follow-lid", width: 370)
    await model.controller.stop()
    guard model.controller.phase == .off, model.controller.assertions == .off else {
        throw RuntimeFailure.unavailable("Mock cleanup failed.")
    }
    // QA artifacts retain their banner; separate product captures stage the
    // same supported UI without QA chrome. Neither is hardware evidence.
    for (mode, name) in [(Mode.display, "keep-screen-on"), (.closed, "keep-mac-running")] {
        model.selectedMode = mode
        await model.controller.start(mode: mode, duration: .seconds(3600), policy: model.policy)
        guard model.controller.phase == .active, model.controller.effectiveMode == mode else {
            throw RuntimeFailure.unavailable("Product preview activation failed.")
        }
        try render(PilotPanel(model: model), name: name, width: 370)
        try render(PilotPanel(model: model, showsPreviewNotice: false), name: "product-" + name, width: 370)
        await model.controller.stop()
        guard model.controller.phase == .off, model.controller.assertions == .off else {
            throw RuntimeFailure.unavailable("Product preview cleanup failed.")
        }
    }
    try render(SettingsView(model: model, initialSection: .agents), name: "settings-agents-new", width: 709)
    model.hookSetupErrors[.codex] = "Could not read the configuration safely. Choose the agent’s config folder or repair its file."
    try render(SettingsView(model: model, initialSection: .agents), name: "settings-agents-unreadable", width: 709)
    model.hookSetupErrors.removeAll()
    model.cliEnabled = true
    // Installed hooks can keep firing after Turn Off. They must not update
    // the connection UI or start a request while monitoring is disabled.
    let ignored = HookSignal(source: .codex, adapterVersion: "0.154.0",
                             eventName: "UserPromptSubmit", sessionID: "preview", turnID: "ignored")
    let ignoredReply = await model.handleControl(ControlRequest(.hook, hook: ignored))
    guard ignoredReply.code == .blocked, model.lastHookReceived.isEmpty,
          model.controller.phase == .off, model.controller.workloads.records.isEmpty else {
        throw RuntimeFailure.unavailable("A disarmed hook changed the preview state.")
    }
    model.hookInstallations[.codex] = .installed
    model.setPreviewControlAvailable(false)
    model.controlError = "The local connection is unavailable. Check your configuration, then try again."
    guard !model.canEnableAgentTasks else { throw RuntimeFailure.unavailable("Unavailable local connection allowed monitoring.") }
    try render(SettingsView(model: model, initialSection: .agents), name: "settings-agents-retry", width: 709)
    model.enableOrRetryLocalConnection()
    guard model.controlAvailable, model.controlError == nil, model.hookInstallations[.codex] == .installed else {
        throw RuntimeFailure.unavailable("Retry should reconnect without changing installed hooks.")
    }
    model.armTasks(true)
    guard model.controller.integrationsArmed, model.controller.protectedWorkloads.isEmpty else {
        throw RuntimeFailure.unavailable("Agent monitoring was not enabled independently of protection.")
    }
    try render(PilotPanel(model: model), name: "panel-agent-ready", width: 370)
    try render(SettingsView(model: model, initialSection: .agents), name: "settings-agents-waiting", width: 709)
    model.showAgentControls = false
    try render(PilotPanel(model: model), name: "panel-agent-visible-while-on", width: 370)
    model.showAgentControls = true
    model.selectedMode = .display
    await model.controller.start(mode: .display, duration: .seconds(3600), policy: model.policy)
    try model.controller.armWorkloads()
    let task = WorkloadEvent(eventID: UUID().uuidString, source: .codex, adapterVersion: "0.154.0",
        sessionID: "preview", turnID: "turn", sequence: 1, timestamp: Date(), state: .working, exitCode: nil)
    try await model.controller.handleWorkload(task, mode: .closed, policy: model.policy, options: model.workloadOptions)
    model.lastHookReceived[.codex] = Date()
    try render(PilotPanel(model: model), name: "panel-tasks-light", width: 370)
    try render(PilotPanel(model: model), name: "panel-tasks-dark", width: 370, scheme: .dark)
    try render(SettingsView(model: model, initialSection: .agents), name: "settings-agents-working", width: 709, scheme: .dark)
    model.armTasks(false)
    for _ in 0..<200 where model.changingAgentTasks { try await Task.sleep(for: .milliseconds(5)) }
    guard !model.controller.integrationsArmed, model.controller.manualMode == .display,
          model.controller.workloads.records.isEmpty else {
        throw RuntimeFailure.unavailable("The agent switch must preserve the manual session.")
    }
    model.armTasks(true)
    model.cliEnabled = false
    for _ in 0..<200 where model.changingAgentTasks { try await Task.sleep(for: .milliseconds(5)) }
    guard !model.controller.integrationsArmed else {
        throw RuntimeFailure.unavailable("Disabling the connection must also turn off agent monitoring.")
    }
    await model.controller.stop()
    model.showAgentControls = false
    try render(PilotPanel(model: model), name: "panel-agent-hidden", width: 370)
    model.showAgentControls = true
    model.cliEnabled = true
    model.setKeepsDesktopAvailable(true)
    try render(PilotPanel(model: model), name: "panel-lock-prevention-selected", width: 370)
    try render(SettingsView(model: model), name: "settings-desktop-availability", width: 709)
    model.selectedMode = .closed
    await model.controller.start(mode: .closed, duration: .seconds(120), policy: model.policy)
    guard model.controller.assertions.display == .on else {
        throw RuntimeFailure.unavailable("Mock desktop-availability assertion was not held.")
    }
    try render(PilotPanel(model: model), name: "panel-desktop-availability", width: 370)
    try render(PilotPanel(model: model), name: "panel-desktop-availability-dark", width: 370, scheme: .dark)
    await model.controller.stop()
    model.setKeepsDesktopAvailable(false)
    for section in SettingsSection.allCases {
        let name = section == .general ? "settings" : "settings-" + String(describing: section)
        try render(SettingsView(model: model, initialSection: section), name: name, width: 709)
        try render(SettingsView(model: model, initialSection: section), name: name + "-dark", width: 709, scheme: .dark)
    }
    model.cliEnabled = false
    guard !model.canEnableAgentTasks, !model.controlAvailable, model.hookInstallations[.codex] == .installed else {
        throw RuntimeFailure.unavailable("An installed hook cannot enable monitoring without local control.")
    }
    try render(SettingsView(model: model, initialSection: .agents), name: "settings-agents-enable", width: 709)
    try render(WelcomeView(model: model), name: "welcome", width: 520)
    try render(WelcomeView(model: model), name: "welcome-dark", width: 520, scheme: .dark)
    for (state, name) in [(PreviewTransport.Inspection.unavailable, "unverified"), (.recovery, "recovery")] {
        PreviewTransport.inspection = state
        await model.controller.refreshWhileOff()
        guard model.controller.phase == (state == .unavailable ? .unverified : .recovery) else {
            throw RuntimeFailure.unavailable("Could not stage helper failure.")
        }
        try render(PilotPanel(model: model), name: "panel-" + name, width: 370)
        try render(PilotPanel(model: model), name: "panel-" + name + "-dark", width: 370, scheme: .dark)
    }
    PreviewTransport.inspection = .normal
    await model.controller.refreshWhileOff()
    guard model.controller.phase == .off, model.controller.assertions == .off else {
        throw RuntimeFailure.unavailable("Mock helper recovery failed.")
    }
    model.cliEnabled = true
    model.armTasks(true)
    guard model.controller.integrationsArmed, !model.controller.hasSession else {
        throw RuntimeFailure.unavailable("Could not stage waiting Agent Tasks.")
    }
    model.stopForSystemEvent("Simulated sleep while waiting.")
    for _ in 0..<200 where model.controller.phase != .paused { try await Task.sleep(for: .milliseconds(5)) }
    guard !model.controller.integrationsArmed, model.controller.phase == .paused else {
        throw RuntimeFailure.unavailable("Waiting Agent Tasks stayed armed across sleep.")
    }
    model.cliEnabled = false
    await model.controller.stop()
    guard model.controller.phase == .off, model.controller.assertions == .off else {
        throw RuntimeFailure.unavailable("Could not stop the simulated session.")
    }
    FileHandle.standardOutput.write(Data("Native mock views rendered; session ended Off.\n".utf8))
}
#endif
