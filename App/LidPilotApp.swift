import SwiftUI
import AppKit
import UserNotifications
import LidPilotCore
import LidPilotRuntime

@main struct LidPilotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        delegate.model = model
    }
    var body: some Scene {
        #if DEBUG
        Window("LidPilot · UI Preview", id: "ui-preview") {
            if model.isPreview {
                PilotPanel(model: model, onSettings: { delegate.showSettings(section: $0) })
                    .onAppear { delegate.model = model }
            }
        }
        .defaultLaunchBehavior(model.isPreview ? .presented : .suppressed)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        #endif

        Settings { SettingsView(model: model) }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Open LidPilot") { model.openPanel?() }
                    Divider()
                    Button("Settings…") { delegate.showSettings() }.keyboardShortcut(",", modifiers: .command)
                }
            }

    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    weak var model: AppModel?
    private var terminationRequested = false
    private var cleanupConfirmed = false
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var releasePopover: Task<Void, Never>?
    private var settingsWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private var settingsFrame: NSWindow.PersistableFrameDescriptor?
    private var welcomeFrame: NSWindow.PersistableFrameDescriptor?
    private var lastSettingsSection: SettingsSection = .general
    private var iconAppearanceObservation: NSKeyValueObservation?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMenuBar()
        // The center keeps its delegate weakly. SwiftUI's application adaptor
        // retains this delegate for the lifetime of the process.
        if model?.isPreview != true {
            UNUserNotificationCenter.current().delegate = self
        }
        // Update only on appearance changes, never on a timer. Finder retains
        // the default icon; the running app uses the matching native variant.
        iconAppearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { _, _ in
            Task { @MainActor in
                guard let artwork = NSImage(named: "PilotIcon") else { return }
                // 256 points produces a 512-pixel Retina icon without the larger
                // offscreen bitmap copies. Finder retains the full bundle icon.
                let icon = NSImage(size: NSSize(width: 256, height: 256))
                NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                    icon.lockFocus()
                    artwork.draw(in: NSRect(x: 0, y: 0, width: 256, height: 256))
                    icon.unlockFocus()
                }
                NSApp.applicationIconImage = icon
            }
        }
        #if DEBUG
        if let model, model.isPreview,
           let directory = ProcessInfo.processInfo.environment["LIDPILOT_PREVIEW_CAPTURE_DIR"] {
            Task { @MainActor in
                do {
                    try await checkPreviewWindowLifetime()
                    try await renderPreviewSnapshots(model: model, directory: directory)
                }
                catch { FileHandle.standardError.write(Data("Preview export failed: \(error)\n".utf8)) }
                NSApp.terminate(nil)
            }
        }
        #endif
    }
    private func installMenuBar() {
        guard let model else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        model.openPanel = { [weak self] in self?.showPanel() }
        model.openWelcome = { [weak self] in self?.showWelcome() }
        model.onStatusChange = { [weak self] in self?.refreshMenuBar() }
        refreshMenuBar()
    }

    private func refreshMenuBar() {
        guard let model, let button = statusItem?.button else { return }
        let symbol: String
        switch model.controller.phase {
        case .active: symbol = "laptopcomputer.and.arrow.down"
        case .paused, .unverified, .recovery: symbol = "exclamationmark.triangle"
        case .starting, .stopping, .updating: symbol = "clock"
        case .off: symbol = "laptopcomputer"
        }
        let agentState = model.controller.integrationsArmed ? "On" : "Off"
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "LidPilot, \(model.menuBarStatus), Agent Tasks \(agentState)")
        button.image?.isTemplate = true
        button.toolTip = "LidPilot · \(model.menuBarStatus)\nAgent Tasks: \(agentState)"
    }

    @objc private func togglePanel() {
        if let popover, popover.isShown { popover.performClose(nil) }
        else { showPanel() }
    }

    private func showPanel() {
        guard let model, let button = statusItem?.button else { return }
        guard model.isPreview || model.onboardingComplete else { showWelcome(); return }
        releasePopover?.cancel()
        releasePopover = nil
        model.requestObservation()
        if popover == nil {
            let panel = NSPopover()
            panel.behavior = .transient
            panel.delegate = self
            panel.contentViewController = NSHostingController(rootView: PilotPanel(model: model,
                onSettings: { [weak self] section in self?.showSettings(section: section) }))
            popover = panel
        }
        guard let popover else { return }
        NSApp.activate(ignoringOtherApps: true)
        if !popover.isShown { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        guard let panel = notification.object as? NSPopover, panel === popover else { return }
        // Keep quick reopens inexpensive without retaining a hidden SwiftUI tree all day.
        releasePopover?.cancel()
        releasePopover = Task { [weak self, weak panel] in
            do { try await Task.sleep(for: .seconds(4), tolerance: .milliseconds(500)) } catch { return }
            guard let self, let panel, panel === self.popover, !panel.isShown, !Task.isCancelled else { return }
            self.popover = nil
            self.releasePopover = nil
        }
    }

    private func auxiliaryWindow(_ title: String, content: NSViewController,
                                 frame: NSWindow.PersistableFrameDescriptor?) -> NSWindow {
        let window = NSWindow(contentViewController: content)
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        if let frame { window.setFrame(from: frame) } else { window.center() }
        return window
    }

    fileprivate func showSettings(section: SettingsSection? = nil) {
        guard let model else { return }
        popover?.performClose(nil)
        model.refreshPermissions()
        model.requestObservation()
        if settingsWindow == nil || section != nil {
            let view = SettingsView(model: model, initialSection: section ?? lastSettingsSection) { [weak self] in
                self?.lastSettingsSection = $0
            }
            let host = NSHostingController(rootView: view)
            if let settingsWindow {
                settingsWindow.contentViewController = host
            } else {
                let window = auxiliaryWindow("LidPilot Settings", content: host, frame: settingsFrame)
                window.styleMask.insert(.miniaturizable)
                settingsWindow = window
            }
        }
        NSApp.setActivationPolicy(.regular)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    fileprivate func showWelcome() {
        guard let model else { return }
        popover?.performClose(nil)
        if welcomeWindow == nil {
            let view = WelcomeView(model: model, onDismiss: { [weak self] in self?.welcomeWindow?.close() })
            welcomeWindow = auxiliaryWindow("Welcome to LidPilot", content: NSHostingController(rootView: view),
                                            frame: welcomeFrame)
        }
        NSApp.setActivationPolicy(.regular)
        welcomeWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard settingsWindow?.isVisible == true else { return }
        model?.refreshPermissions()
        model?.requestObservation()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsWindow {
            settingsFrame = window.frameDescriptor
            settingsWindow = nil
        } else if window === welcomeWindow {
            welcomeFrame = window.frameDescriptor
            welcomeWindow = nil
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.settingsWindow?.isVisible != true && self.welcomeWindow?.isVisible != true {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    #if DEBUG
    private func checkPreviewWindowLifetime() async throws {
        guard let model, model.isPreview, popover == nil else {
            throw RuntimeFailure.unavailable("The menu panel should be created on demand.")
        }
        let completed = model.onboardingComplete
        defer { model.onboardingComplete = completed }
        model.onboardingComplete = false
        model.start()
        showSettings(section: .safety)
        await Task.yield()
        let hosts = NSHashTable<NSViewController>.weakObjects()
        hosts.add(settingsWindow?.contentViewController)
        hosts.add(welcomeWindow?.contentViewController)
        guard hosts.allObjects.count == 2, !model.controller.hasSession else {
            throw RuntimeFailure.unavailable("The auxiliary windows did not open.")
        }
        settingsWindow?.close()
        welcomeWindow?.close()
        for _ in 0..<100 {
            if hosts.anyObject == nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard settingsWindow == nil, welcomeWindow == nil, hosts.anyObject == nil,
              lastSettingsSection == .safety else {
            throw RuntimeFailure.unavailable("Closed windows should release their content and remember the selected section.")
        }
    }
    #endif

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if cleanupConfirmed { return .terminateNow }
        guard let model else { return .terminateNow }
        guard !model.controller.helperChangeInProgress else {
            let alert = NSAlert()
            alert.messageText = "Wait for the helper change to finish"
            alert.informativeText = "Check Helper & Recovery, then quit LidPilot again."
            alert.runModal()
            return .terminateCancel
        }
        guard !terminationRequested else { return .terminateCancel }
        if let updater = model.updater, updater.homebrewQuitRequested {
            // Preparation already completed cleanup. Copy only on the final
            // synchronous quit decision, with no second Stop or async gap.
            guard updater.confirmHomebrewQuit(copy: model.copyToClipboard) else { return .terminateCancel }
            model.stopObserving()
            cleanupConfirmed = true
            return .terminateNow
        }
        if model.updater?.canTerminate == false {
            let alert = NSAlert()
            alert.messageText = "Finish the update with the lid open"
            alert.informativeText = "LidPilot is holding new sessions while the update is pending. Open the lid and finish the update before quitting."
            alert.runModal()
            return .terminateCancel
        }
        terminationRequested = true
        Task { @MainActor in
            await model.controller.stop()
            let clean = model.controller.phase == .off
            if clean, !model.controller.helperChangeInProgress, model.updater?.canTerminate != false {
                model.stopObserving()
                cleanupConfirmed = true
                NSApp.terminate(nil)
            }
            else {
                terminationRequested = false
                let alert = NSAlert()
                alert.messageText = "Cleanup needs attention"
                alert.informativeText = model.controller.message + " Open Settings → Helper & Recovery to check the helper."
                alert.addButton(withTitle: "Keep LidPilot Open")
                alert.runModal()
            }
        }
        // Returning now lets the current Swift concurrency job finish. A nested
        // AppKit terminate-later loop can otherwise starve its cleanup Task.
        return .terminateCancel
    }
}

nonisolated extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        Task { @MainActor [weak self] in
            guard self?.model?.isPreview == false, self?.model?.notify == true else {
                completionHandler([])
                return
            }
            if let model = self?.model {
                model.diagnostics.record(model.controller.phase, "Requested foreground notification banner, list and sound from macOS.")
            }
            completionHandler([.banner, .list, .sound])
        }
    }
}

extension Mode {
    var symbol: String {
        switch self { case .smart: "laptopcomputer.and.arrow.down"; case .display: "display"; case .closed: "laptopcomputer" }
    }
    func detail(keepDisplayAwake: Bool) -> String {
        switch self {
        case .smart: "Screen on when open. Closing the lid dims the built-in screen and keeps your Mac awake."
        case .display: "Screen on while open. Closing the lid follows macOS settings."
        case .closed: keepDisplayAwake
            ? "Mac stays awake with the lid open or closed. The display may stay on."
            : "Mac stays awake with the lid open or closed. The display can sleep."
        }
    }
}

extension SessionPhase {
    var title: String {
        switch self {
        case .off: "Off"
        case .starting: "Starting…"
        case .active: "Session active"
        case .stopping: "Turning off…"
        case .paused: "Paused"
        case .unverified: "Unverified"
        case .recovery: "Recovery required"
        case .updating: "Preparing update"
        }
    }
    var color: Color {
        switch self { case .active: .green; case .paused, .unverified, .recovery: .orange; case .starting, .stopping, .updating: .accentColor; case .off: .secondary }
    }
}

extension AppModel {
    var menuBarStatus: String {
        if controller.phase == .active, let mode = controller.effectiveMode { return "\(mode.title) active" }
        if controller.phase == .off && controller.integrationsArmed { return "Waiting for tasks" }
        return controller.phase.title
    }
}
