import Accessibility
import AppKit
import Observation
import ServiceManagement
import UserNotifications
import LidPilotCore
import LidPilotRuntime

enum DurationChoice: String, CaseIterable, Identifiable {
    case halfHour, hour, twoHours, fourHours, custom, until, indefinite
    var id: Self { self }
    func initialEndDate(saved: Date?, now: Date = Date()) -> Date {
        guard self == .until else { return now.addingTimeInterval(3600) }
        // A legacy or expired absolute time must prompt for a new choice.
        // Launching the app must never silently add another hour.
        guard let saved, saved.timeIntervalSinceReferenceDate.isFinite else { return now }
        return saved
    }

    var title: String {
        switch self {
        case .halfHour: "30 min"
        case .hour: "1 hour"
        case .twoHours: "2 hours"
        case .fourHours: "4 hours"
        case .custom: "Custom…"
        case .until: "Until a time…"
        case .indefinite: "Until I stop"
        }
    }
}

@MainActor @Observable final class AppModel {
    let controller: SessionController
    let helper = HelperManager()
    let diagnostics: DiagnosticsStore
    let updateOwnership: UpdateOwnership
    let isPreview: Bool
    #if DEBUG
    let previewMachine: PreviewMachine?
    #endif
    var updater: UpdateCoordinator?
    var selectedMode: Mode { didSet { defaults.set(selectedMode.rawValue, forKey: "preferredMode") } }
    var duration: DurationChoice {
        didSet {
            if duration == .until { defaults.set(untilDate, forKey: "untilDate") }
            defaults.set(duration.rawValue, forKey: "duration")
        }
    }
    var customMinutesText: String {
        didSet {
            if DurationChoice.minuteRange.contains(customMinutes) { defaults.set(customMinutes, forKey: "customMinutes") }
        }
    }
    var customMinutes: Int { Int(customMinutesText) ?? 0 }
    var untilDate: Date {
        didSet { if duration == .until { defaults.set(untilDate, forKey: "untilDate") } }
    }
    var batteryFloor: Int { didSet { defaults.set(batteryFloor, forKey: "batteryFloor") } }
    var allowBattery: Bool { didSet { defaults.set(allowBattery, forKey: "allowBattery") } }
    var respectLowPower: Bool { didSet { defaults.set(respectLowPower, forKey: "respectLowPower") } }
    var notify: Bool { didSet { defaults.set(notify, forKey: "notifications") } }
    var onboardingComplete: Bool { didSet { defaults.set(onboardingComplete, forKey: "onboardingComplete") } }
    var showRecoveryConfirmation = false
    var loginError: String?
    private(set) var loginStatus = SMAppService.mainApp.status
    var launchAtLogin: Bool { loginStatus == .enabled }
    private(set) var notificationError: String?
    private(set) var requestingNotifications = false
    var cliEnabled: Bool { didSet { defaults.set(cliEnabled, forKey: "cliEnabled"); configureControl() } }
    var workloadMode: Mode { didSet { defaults.set(workloadMode.rawValue, forKey: "workloadMode") } }
    var waitingGrace: Double { didSet { defaults.set(waitingGrace, forKey: "waitingGrace") } }
    var staleAfter: Double { didSet { defaults.set(staleAfter, forKey: "staleAfter") } }
    var showAgentControls: Bool { didSet { defaults.set(showAgentControls, forKey: "showAgentControls") } }
    var hookInstallations: [WorkloadSource: HookConfiguration.Installation] = [:]
    var hookSetupErrors: [WorkloadSource: String] = [:]
    var lastHookReceived: [WorkloadSource: Date] = [:]
    var agentSetupMessage: String?
    var changingAgentTasks = false
    private(set) var controlAvailable = false
    var controlError: String?
    private(set) var cliInstallMessage: String?
    private(set) var desktopAvailabilityError: String?
    var openPanel: (() -> Void)?
    var openWelcome: (() -> Void)?
    var onStatusChange: (() -> Void)?
    var shortcuts: GlobalShortcuts!
    private var controlServer: LocalControlServer?
    private let defaults: UserDefaults
    private let observer: StateObserver?
    @ObservationIgnored private var hookRefresh: Task<Void, Never>?
    @ObservationIgnored private var pendingObservation: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var heartbeatDue: Double?
    private var heartbeatGeneration = 0

    init(defaults store: UserDefaults = .standard) {
        #if DEBUG
        isPreview = ProcessInfo.processInfo.environment["LIDPILOT_UI_TESTING"] == "1"
        #else
        isPreview = false
        #endif
        diagnostics = DiagnosticsStore(persist: !isPreview)
        observer = isPreview ? nil : StateObserver()
        helper.mutationsAllowed = !isPreview
        let defaults = isPreview ? UserDefaults(suiteName: "com.lidpilot.ui-testing")! : store
        self.defaults = defaults
        updateOwnership = UpdateOwnership(defaults: defaults)
        let previewControl = isPreview && ProcessInfo.processInfo.environment["LIDPILOT_CONTROL_TESTING"] == "1"
        cliEnabled = previewControl || defaults.bool(forKey: "cliEnabled")
        showAgentControls = defaults.object(forKey: "showAgentControls") as? Bool ?? true
        workloadMode = Mode(rawValue: defaults.string(forKey: "workloadMode") ?? "closed") ?? .closed
        let waiting = defaults.double(forKey: "waitingGrace")
        waitingGrace = (30...600).contains(waiting) ? waiting : 120
        let stale = defaults.double(forKey: "staleAfter")
        staleAfter = (60...1800).contains(stale) ? stale : 900
        selectedMode = Mode(rawValue: defaults.string(forKey: "preferredMode") ?? "smart") ?? .smart
        let savedDuration = DurationChoice(rawValue: defaults.string(forKey: "duration") ?? "hour") ?? .hour
        duration = savedDuration
        untilDate = savedDuration.initialEndDate(saved: defaults.object(forKey: "untilDate") as? Date)
        let savedMinutes = defaults.integer(forKey: "customMinutes")
        customMinutesText = String(DurationChoice.minuteRange.contains(savedMinutes) ? savedMinutes : 90)
        let savedFloor = defaults.integer(forKey: "batteryFloor")
        batteryFloor = [10, 20, 30].contains(savedFloor) ? savedFloor : 20
        allowBattery = defaults.bool(forKey: "allowBattery")
        respectLowPower = defaults.object(forKey: "respectLowPower") as? Bool ?? true
        notify = defaults.bool(forKey: "notifications")
        onboardingComplete = previewControl || defaults.bool(forKey: "onboardingComplete")
        let clock = SystemClock()
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unconfigured"
        #if DEBUG
        if isPreview {
            let machine = PreviewMachine()
            previewMachine = machine
            controller = SessionController(clock: machine, sampler: machine, power: PreviewAssertions(), helper: PreviewTransport(machine: machine))
        } else {
            previewMachine = nil
            controller = SessionController(clock: clock, sampler: SystemPowerSampler(clock: clock),
                                           power: NativeAssertions(), helper: XPCTransport(build: build),
                                           recoveryHint: defaults.bool(forKey: "cleanupPending"),
                                       brightness: NativeDisplayBrightness())
        }
        #else
        controller = SessionController(clock: clock, sampler: SystemPowerSampler(clock: clock),
                                       power: NativeAssertions(), helper: XPCTransport(build: build),
                                       recoveryHint: defaults.bool(forKey: "cleanupPending"),
                                       brightness: NativeDisplayBrightness())
        #endif
        controller.helperAvailable = closedLidReady
        try? controller.setKeepsDesktopAvailable(defaults.bool(forKey: "keepsDesktopAvailable"))
        controller.onOwnershipChange = { [weak self] owned in self?.defaults.set(owned, forKey: "cleanupPending") }
        controller.onEvent = { [weak self] phase, message in self?.sessionChanged(phase, message) }
        controller.onRequestsChange = { [weak self] in self?.scheduleHeartbeat() }
        controller.onWorkloadCompletion = { [weak self] message in self?.notifyWorkload(message) }
        observer?.onChange = { [weak self] in self?.requestObservation() }
        observer?.onStop = { [weak self] reason in self?.stopForSystemEvent(reason) }
        updater = UpdateCoordinator(model: self)
        shortcuts = GlobalShortcuts(defaults: defaults, enabled: !isPreview) { [weak self] action in
            guard let self else { return }
            switch action {
            case .openPanel: self.openPanel?()
            case .toggleSession:
                if self.controller.hasSession || self.controller.integrationsArmed { Task { await self.controller.stop() } } else { self.start() }
            case .smart: self.chooseMode(.smart)
            case .display: self.chooseMode(.display)
            case .closed: self.chooseMode(.closed)
            }
        }
        configureControl()
        requestObservation()
    }

    var policy: SafetyPolicy { SafetyPolicy(batteryFloor: batteryFloor, allowBattery: allowBattery, respectLowPowerMode: respectLowPower) }
    var keepsDesktopAvailable: Bool { controller.keepsDesktopAvailable }
    func setKeepsDesktopAvailable(_ enabled: Bool) {
        do {
            try controller.setKeepsDesktopAvailable(enabled)
            defaults.set(enabled, forKey: "keepsDesktopAvailable")
            desktopAvailabilityError = nil
        } catch { desktopAvailabilityError = error.localizedDescription }
    }
    var closedLidReady: Bool { isPreview || helper.enabled }
    var sessionDuration: SessionDuration {
        switch duration {
        case .halfHour: .seconds(1800)
        case .hour: .seconds(3600)
        case .twoHours: .seconds(7200)
        case .fourHours: .seconds(14400)
        case .custom: .seconds(Double(customMinutes) * 60)
        case .until: .until(untilDate)
        case .indefinite: .indefinite
        }
    }

    // A burst of power and screen notifications needs one current reading.
    // Never debounce sleep or user-switch stops behind an asynchronous inspection.
    func requestObservation() {
        guard !isPreview, pendingObservation == nil else { return }
        pendingObservation = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            pendingObservation = nil
            #if LIDPILOT_PROFILE
            PerformanceTrace.event("reconcile_trigger", fields: ["source": "observer", "phase": String(describing: controller.phase)])
            #endif
            refreshHelper()
            if controller.hasSession { await controller.reconcile() }
            else { await controller.refreshWhileOff() }
        }
    }

    func stopForSystemEvent(_ reason: String) {
        guard controller.hasSession || controller.integrationsArmed else { return }
        Task { await controller.stop(reason: reason, safety: true) }
    }

    var canChangeDesktopAvailability: Bool { controller.canChangeConfiguration }

    func chooseMode(_ mode: Mode) {
        guard controller.manualMode != nil else { selectedMode = mode; return }
        guard controller.manualMode != mode, controller.canStart else { return }
        refreshHelper()
        Task {
            await controller.start(mode: mode, duration: sessionDuration, policy: policy)
            if controller.manualMode == mode { selectedMode = mode }
        }
    }
    func start() {
        guard onboardingComplete else { openWelcome?(); return }
        guard durationProblem == nil else { openPanel?(); return }
        refreshHelper()
        let mode = selectedMode, duration = sessionDuration
        Task { await controller.start(mode: mode, duration: duration, policy: policy) }
    }
    func refreshHelper() { helper.refresh(); controller.helperAvailable = closedLidReady }
    func approveHelper() {
        guard !isPreview, helper.signed, controller.canChangeConfiguration else { return }
        refreshHelper()
        if helper.status == .requiresApproval { helper.openApproval() }
        else if !helper.enabled { helper.register(); refreshHelper() }
    }

    func changeHelper(repair: Bool) async throws {
        guard !isPreview, helper.signed else {
            throw RuntimeFailure.unavailable("Use the publisher-signed app to change the helper.")
        }
        refreshHelper()
        let confirmedStatus = helper.status
        try await controller.performHelperChange {
            defer { refreshHelper() }
            try await helper.unregister(expecting: confirmedStatus)
            if repair { helper.register() }
        }
        if repair { await controller.refreshWhileOff() }
    }
    func setLogin(_ enabled: Bool) {
        guard !isPreview else { return }
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription }
        loginStatus = SMAppService.mainApp.status
    }
    func refreshPermissions() {
        guard !isPreview else { return }
        loginStatus = SMAppService.mainApp.status
        if loginStatus == .enabled { loginError = nil }
        guard !requestingNotifications, notify || notificationError != nil else { return }
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            guard !requestingNotifications else { return }
            notificationError = status == .denied ? Self.notificationDenied : nil
        }
    }

    private static let notificationDenied = "Notifications are blocked. Allow LidPilot in System Settings → Notifications."
    func requestNotifications() {
        guard !isPreview else { notify = true; return }
        guard !requestingNotifications else { return }
        requestingNotifications = true
        Task {
            defer { requestingNotifications = false }
            do {
                notify = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                notificationError = notify ? nil : Self.notificationDenied
            } catch {
                notify = false
                notificationError = "Could not request notifications. Check System Settings → Notifications."
            }
        }
    }
    enum StatusCopyResult: String {
        case copied = "Status copied"
        case failed = "Copy failed"
    }
    private(set) var statusCopyResult: StatusCopyResult?
    @ObservationIgnored private var copyReset: Task<Void, Never>?

    func copyStatus() {
        let snapshot = controller.observation
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        let lines = [
            "LidPilot \(version) (\(build)) — status snapshot",
            "State: \(controller.phase.rawValue)",
            "Requested mode: \(controller.requestedMode?.title ?? "None")",
            "Effective mode: \(controller.effectiveMode?.title ?? "None")",
            "Status: \(controller.message)",
            "Helper: \(helper.label)",
            "Lid (last observation): \(snapshot?.lid.rawValue ?? "unknown")",
            "Power (last observation): \(snapshot?.power.rawValue ?? "unknown")",
            "Thermal (last observation): \(snapshot?.thermal.rawValue ?? "unknown")",
            "System assertion: \(controller.assertions.system.rawValue)",
            "Display assertion: \(controller.assertions.display.rawValue)",
            "Keep desktop available: \(keepsDesktopAvailable ? "on" : "off")",
            "Sleep override (last read-back): \(controller.helperState?.flag.rawValue ?? "unknown")",
            "Physical panel power: not measured"
        ]
        let result: StatusCopyResult = writeStatus(lines.joined(separator: "\n")) ? .copied : .failed
        copyReset?.cancel()
        statusCopyResult = result
        if !isPreview { AccessibilityNotification.Announcement(result.rawValue).post() }
        copyReset = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.4)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.statusCopyResult = nil
        }
    }

    private func writeStatus(_ text: String) -> Bool {
        guard !isPreview else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    func exportDiagnostics(_ report: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "LidPilot-diagnostics.json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do { try report.write(to: url, atomically: true, encoding: .utf8) }
            catch { diagnostics.record(.off, "Diagnostic export failed.") }
        }
    }
    func diagnosticReport() -> String {
        let report = ControlReply(code: .success, message: controller.message, status: ControlStatus(controller: controller),
                                  diagnostics: diagnostics.recentEntries())
        return (try? report.encoded()).flatMap { String(data: $0, encoding: .utf8) } ?? "Could not encode diagnostics."
    }
    func installCLI() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder for the lidpilot command"
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/lidpilot-cli")
        do {
            try CLIFileOperations.install(executable: executable, directory: directory)
            cliInstallMessage = controlAvailable ? "CLI link installed." : "CLI link installed. Connect local control to use it."
        } catch { cliInstallMessage = error.localizedDescription }
    }
    func stopObserving() {
        pendingObservation?.cancel()
        hookRefresh?.cancel()
        heartbeat?.cancel()
        observer?.stop()
        controlServer?.stop()
        shortcuts.stop()
    }

    static let agentSources: [WorkloadSource] = [.codex, .claude]
    var hookExecutable: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/lidpilot-cli") }
    func hookConfigURL(_ source: WorkloadSource) -> URL {
        if let path = defaults.string(forKey: "hookConfig.\(source.rawValue)") { return URL(fileURLWithPath: path) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(source == .codex ? ".codex/hooks.json" : ".claude/settings.json")
    }
    func refreshHookSetup() {
        // Mock UI never inspects or edits the user's agent configuration.
        guard !isPreview else { return }
        let locations = Self.agentSources.map { ($0, hookConfigURL($0)) }
        let executable = hookExecutable
        hookRefresh?.cancel()
        hookRefresh = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let installations = await Task.detached(priority: .utility) {
                locations.map { source, url in
                    (source, try? CLIFileOperations.hookInstallation(at: url, source: source, executable: executable))
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            for (source, installation) in installations {
                hookInstallations[source] = installation
                hookSetupErrors[source] = installation == nil
                    ? "Could not read the configuration safely. Choose the agent’s config folder or repair its file." : nil
            }
        }
    }
    func chooseHookConfig(_ source: WorkloadSource) {
        guard !isPreview, !controller.integrationsArmed, !controller.updateBarrier else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose the \(source == .codex ? "Codex" : "Claude Code") configuration folder"
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, !controller.integrationsArmed, !controller.updateBarrier, let folder = panel.url else { return }
        let url = folder.appendingPathComponent(source == .codex ? "hooks.json" : "settings.json")
        defaults.set(url.path, forKey: "hookConfig.\(source.rawValue)")
        agentSetupMessage = nil
        refreshHookSetup()
    }
    func configureAgent(_ source: WorkloadSource, install: Bool) {
        guard !isPreview, !changingAgentTasks, controller.canChangeConfiguration,
              let version = HookSignal.versions[source] else { return }
        do {
            guard FileManager.default.isExecutableFile(atPath: hookExecutable.path) else { throw ControlError.unavailable }
            let config = hookConfigURL(source)
            let target = try CLIFileOperations.linkedConfiguration(at: config, source: source)
            if let target {
                let alert = NSAlert()
                alert.messageText = "Edit the linked Codex configuration?"
                alert.informativeText = "hooks.json points to \(target.path)\n\nLidPilot will update its hooks in this file and keep the link. A tool that manages this file may overwrite the change."
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: install ? "Update Hooks" : "Remove Hooks")
                guard alert.runModal() == .alertSecondButtonReturn, config == hookConfigURL(source),
                      !changingAgentTasks, controller.canChangeConfiguration else { return }
            }
            try CLIFileOperations.configureHooks(at: config, source: source, version: version,
                executable: hookExecutable, install: install, confirmedTarget: target)
            if install {
                enableOrRetryLocalConnection()
                if !controlAvailable {
                    agentSetupMessage = "Hooks installed. Retry the local connection above before turning on Agent Tasks."
                }
            } else {
                agentSetupMessage = "LidPilot’s hooks were removed. Your other hooks are unchanged."
            }
        } catch {
            agentSetupMessage = "Could not change the connection: \(error.localizedDescription) Open your agent once to create its configuration folder, or choose that folder below."
        }
        refreshHookSetup()
    }

    var canEnableAgentTasks: Bool {
        onboardingComplete && cliEnabled && controlAvailable && controller.canStart &&
            (!workloadMode.needsHelper || closedLidReady)
    }
    func agentTaskStatus(protected active: Int) -> String {
        if active > 0 { return "\(active) \(active == 1 ? "task" : "tasks") keeping Mac awake" }
        guard controller.integrationsArmed else { return "Off · no agent protection" }
        let records = controller.workloads.records.filter { $0.source != .command }
        if controller.phase == .starting, !records.isEmpty { return "Starting task protection…" }
        if records.contains(where: { $0.state == .unknown }) { return "Task status unknown · protection released" }
        if records.contains(where: { $0.state == .waiting }) { return "Waiting for you · protection released" }
        return lastHookReceived.isEmpty ? "On · waiting for first event" : "On · waiting for next task"
    }
    var agentTaskHint: String {
        if !onboardingComplete { return "Finish Welcome & Help to enable agent tasks." }
        if !cliEnabled {
            if hookInstallations.values.contains(.installed) { return "Enable the local connection to use your installed hooks." }
            if !hookSetupErrors.isEmpty || hookInstallations.values.contains(.needsRepair) {
                return "Check your agent’s configuration, then connect or repair it."
            }
            return "Connect Codex or Claude Code to enable this switch."
        }
        if !controlAvailable { return controlError ?? "The local connection is unavailable. Try reconnecting." }
        if workloadMode.needsHelper && !closedLidReady { return "Enable the helper in Settings for \(workloadMode.title)." }
        if controller.helperChangeInProgress { return "Wait for the helper change to finish." }
        if !controller.canStart { return controller.message }
        if !controller.integrationsArmed {
            if !hookInstallations.values.contains(.installed) {
                return "Connect an agent or check its existing hooks before starting a task."
            }
            return "Turn this on before a new task to use \(workloadMode.title)."
        }
        if !controller.workloads.records.contains(where: { $0.source != .command }) {
            return "Start a new local turn. Monitoring alone won’t keep your Mac awake."
        }
        return "While an agent works, use \(workloadMode.title)."
    }

    var workloadOptions: WorkloadOptions {
        WorkloadOptions(waitingGrace: waitingGrace, settlingInterval: 3, staleAfter: staleAfter, maximumDuration: 28_800)
    }

    func armTasks(_ armed: Bool) {
        guard !changingAgentTasks else { return }
        if armed {
            do {
                guard canEnableAgentTasks else { controlError = agentTaskHint; return }
                guard !controller.integrationsArmed else { return }
                try controller.armWorkloads()
                controlError = nil
                lastHookReceived.removeAll()
                onStatusChange?()
            } catch { controlError = error.localizedDescription }
        } else {
            changingAgentTasks = true
            Task {
                await controller.disarmWorkloads()
                changingAgentTasks = false
                onStatusChange?()
            }
        }
    }

    func enableOrRetryLocalConnection() {
        guard controller.canChangeConfiguration, !changingAgentTasks else { return }
        if !cliEnabled { cliEnabled = true }
        else if !controlAvailable { configureControl() }
        agentSetupMessage = nil
    }

    #if DEBUG
    func setPreviewControlAvailable(_ available: Bool) {
        guard isPreview, ProcessInfo.processInfo.environment["LIDPILOT_CONTROL_TESTING"] != "1" else { return }
        controlAvailable = available && cliEnabled
    }
    #endif

    private func configureControl() {
        controlAvailable = false
        controlError = nil
        guard cliEnabled else {
            controlServer?.stop(); controlServer = nil
            if controller.integrationsArmed { armTasks(false) }
            return
        }
        let previewControl = isPreview && ProcessInfo.processInfo.environment["LIDPILOT_CONTROL_TESTING"] == "1"
        guard !isPreview || previewControl else { controlAvailable = true; return }
        let channel = previewControl ? "preview" : (HelperIdentity.applicationConfiguration()?.isProduction == true ? "production" : "development")
        if controlServer == nil {
            controlServer = LocalControlServer { [weak self] request in
                guard let self else { return ControlReply(code: .unavailable, message: "LidPilot is closing.") }
                return await self.handleControl(request)
            }
        }
        do {
            guard let controlServer else { throw ControlError.unavailable }
            try controlServer.start(path: LocalControl.path(channel: channel))
            controlAvailable = true
        }
        catch { controlError = error.localizedDescription }
    }

    func handleControl(_ request: ControlRequest) async -> ControlReply {
        func reply(_ code: ControlCode, _ text: String? = nil, diagnostics entries: [DiagnosticEntry]? = nil) -> ControlReply {
            let omitStatus = request.operation == .hook && request.omitHookStatus == true
            return ControlReply(code: code, message: text ?? controller.message,
                                status: omitStatus ? nil : ControlStatus(controller: controller), diagnostics: entries)
        }
        guard cliEnabled else { return reply(.blocked, "CLI control is disabled.") }
        do { try request.validate() } catch { return reply(.invalidInput) }
        if request.operation == .status || request.operation == .diagnostics {
            refreshHelper()
            if controller.hasSession { await controller.reconcile() } else { await controller.refreshWhileOff() }
            return reply(.success, diagnostics: request.operation == .diagnostics ? diagnostics.recentEntries() : nil)
        }
        if request.operation == .stop {
            await controller.stop()
            return reply(controller.phase == .off ? .success : .unverified)
        }
        guard onboardingComplete else { return reply(.approvalRequired, "Complete LidPilot's welcome screen first.") }
        guard controller.canStart else { return reply(.blocked) }
        if request.operation == .hook, let signal = request.hook {
            // Providers can keep invoking installed hooks while monitoring is off.
            // Ignore them without touching the UI or querying Service Management.
            guard controller.integrationsArmed else { return reply(.blocked, "Task hooks are disarmed.") }
            lastHookReceived[signal.source] = Date()
        }
        refreshHelper()
        let mode = request.mode ?? workloadMode
        if [.start, .taskStart, .arm].contains(request.operation), mode.needsHelper, !closedLidReady {
            return reply(.approvalRequired, "Approve the helper in LidPilot Settings before starting closed-lid work.")
        }
        do {
            switch request.operation {
            case .start:
                // The CLI owns the same manual request as the menu-bar Start.
                // Its existing deadline is preserved by mode changes.
                let before = controller.generation
                await controller.start(mode: mode, duration: .seconds(request.seconds!), policy: policy)
                guard controller.phase == .active, controller.manualMode == mode, controller.generation >= before else { return reply(resultCode) }
            case .arm:
                if !controller.integrationsArmed {
                    try controller.armWorkloads()
                    lastHookReceived.removeAll()
                    onStatusChange?()
                }
            case .disarm:
                await controller.disarmWorkloads()
                onStatusChange?()
            case .taskStart, .taskEvent:
                let options = WorkloadOptions(waitingGrace: waitingGrace, settlingInterval: 3, staleAfter: 60,
                                              maximumDuration: request.seconds ?? 28_800)
                try await controller.handleWorkload(request.event!, mode: mode, policy: policy, options: options,
                                                    explicitStart: request.operation == .taskStart)
            case .hook:
                do {
                    try await controller.handleHook(request.hook!, mode: workloadMode, policy: policy, options: workloadOptions)
                } catch {
                    if !controller.integrationsArmed {
                        onStatusChange?()
                        if controller.hasSession { controlError = "Agent Tasks turned off. \(error.localizedDescription)" }
                    }
                    throw error
                }
            default: return reply(.invalidInput)
            }
            return reply(.success)
        } catch is WorkloadError {
            return reply(.invalidInput, "Invalid or stale workload event.")
        } catch ControlError.invalid {
            return reply(.invalidInput, "Invalid task hook event.")
        } catch {
            return reply(resultCode, error.localizedDescription)
        }
    }

    private var resultCode: ControlCode {
        if controller.phase == .recovery || controller.phase == .unverified { return .unverified }
        if controller.helperState?.flag == .on, controller.helperState?.ownsOverride == false { return .conflict }
        if controller.requestedMode?.needsHelper == true, !closedLidReady { return .approvalRequired }
        return .blocked
    }

    private func notifyWorkload(_ message: String) {
        diagnostics.record(controller.phase, message)
        guard !isPreview, notify else { return }
        let content = UNMutableNotificationContent()
        content.title = "LidPilot task update"; content.body = message; content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }

    private func sessionChanged(_ phase: SessionPhase, _ message: String) {
        diagnostics.record(phase, message, workloadRenewal: controller.checkingWorkloadRenewal)
        onStatusChange?()
        scheduleHeartbeat()
        if !isPreview, notify, phase == .paused || phase == .recovery || (phase == .off && message == SessionController.explanation(.deadline)) {
            let content = UNMutableNotificationContent()
            content.title = phase == .recovery ? "Cleanup needs attention" : (phase == .paused ? "LidPilot paused" : "Session finished")
            content.body = message
            content.sound = .default
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            let center = UNUserNotificationCenter.current()
            Task { [weak self] in
                do {
                    try await center.add(request)
                    let settings = await center.notificationSettings()
                    self?.diagnostics.record(phase, "macOS accepted a session notification; authorization status: \(settings.authorizationStatus.rawValue). Presentation remains subject to macOS notification settings.")
                } catch {
                    self?.diagnostics.record(phase, "Could not queue a session notification: \(error.localizedDescription)")
                }
            }
        }
    }

    private func scheduleHeartbeat() {
        guard controller.hasSession else {
            heartbeatGeneration += 1; heartbeat?.cancel(); heartbeat = nil; heartbeatDue = nil
            return
        }
        let delay = controller.nextCheckDelay
        let due = ProcessInfo.processInfo.systemUptime + delay
        // Busy hook traffic must never postpone a scheduled lease renewal.
        if heartbeat != nil, let heartbeatDue, heartbeatDue <= due { return }
        heartbeatGeneration += 1
        let token = heartbeatGeneration
        heartbeat?.cancel()
        heartbeatDue = due
        heartbeat = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, !Task.isCancelled, token == self.heartbeatGeneration else { return }
            self.heartbeat = nil; self.heartbeatDue = nil
            #if LIDPILOT_PROFILE
            PerformanceTrace.event("heartbeat", fields: ["stage": "fire", "delay_s": String(delay), "phase": String(describing: self.controller.phase)])
            PerformanceTrace.event("reconcile_trigger", fields: ["source": "heartbeat", "phase": String(describing: self.controller.phase)])
            #endif
            await self.controller.reconcile()
            self.scheduleHeartbeat()
        }
    }
}
