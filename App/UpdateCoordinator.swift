import AppKit
import Observation
import ServiceManagement
import Sparkle
import LidPilotRuntime

@MainActor protocol UpdateCoordinatorHelper: AnyObject {
    var signed: Bool { get }
    var enabled: Bool { get }
    var status: SMAppService.Status { get }
    func register()
    func unregister(expecting status: SMAppService.Status) async throws
}

extension HelperManager: UpdateCoordinatorHelper {}

@MainActor protocol UpdateCoordinatorModel: AnyObject {
    var controller: SessionController { get }
    var onboardingComplete: Bool { get }
    var updateMethod: UpdateMethod { get }
    var updateHelper: any UpdateCoordinatorHelper { get }
    func refreshHelper()
}

extension UpdateCoordinatorModel {
    var updateMethod: UpdateMethod { .sparkle }
}

extension AppModel: UpdateCoordinatorModel {
    var updateMethod: UpdateMethod { updateOwnership.method }
    var updateHelper: any UpdateCoordinatorHelper { helper }
}

#if LIDPILOT_TESTING
@MainActor protocol UpdateCoordinatorTestUpdater: AnyObject {
    var canCheckForUpdates: Bool { get }
    var sessionInProgress: Bool { get }
    var automaticallyChecksForUpdates: Bool { get set }
    func checkForUpdates()
}
#endif

/// Keep one standard Sparkle controller. Update checks are allowed only while LidPilot is Off.
/// The whole install-capable cycle remains gated before Sparkle can present an update.
@MainActor @Observable final class UpdateCoordinator: NSObject, SPUUpdaterDelegate {
    private static let allowedFeedURLs = [
        "https://lidpilot.app/updates/appcast.xml",
        "https://lidpilot.app/rc/appcast.xml",
        "https://marios1111.github.io/lidpilot/rc/appcast.xml"
    ]
    private static let sparkleAutomaticPreferenceKey = "update.sparkle.automaticChecks"

    @ObservationIgnored private weak var model: (any UpdateCoordinatorModel)?
    @ObservationIgnored private var standard: SPUStandardUpdaterController?
    private var preparing = false
    private var prepared: UpdateMethod?
    private var installationCommitted = false
    @ObservationIgnored private let defaults: UserDefaults
    private let build: String
    @ObservationIgnored private let lidIsOpen: @MainActor () -> Bool
    @ObservationIgnored private var cycleCleanupScheduled = false
    @ObservationIgnored private var appliedUpdateMethod: UpdateMethod = .sparkle
#if LIDPILOT_TESTING
    @ObservationIgnored private var testUpdater: (any UpdateCoordinatorTestUpdater)?
#endif
    private(set) var configured = false
    private(set) var status = "Updates will be available in publisher-signed releases."
    private var checkAvailable = false
    var canCheck: Bool { checkAvailable && !isBusy && checkBlocker(allowRetry: true) == nil }
    @ObservationIgnored private var capabilityObservation: NSKeyValueObservation?
    @ObservationIgnored private var sessionObservation: NSKeyValueObservation?
    private var sparkleSessionActive = false

    var isBusy: Bool { preparing || prepared != nil || installationCommitted || cycleCleanupScheduled || sparkleSessionActive }

    var automaticChecks: Bool {
        get {
            guard model?.updateMethod == .sparkle else { return false }
            return updaterAutomaticChecks
        }
        set {
            guard model?.updateMethod == .sparkle else { return }
            setUpdaterAutomaticChecks(newValue)
            defaults.set(newValue, forKey: Self.sparkleAutomaticPreferenceKey)
        }
    }

    private var updaterAutomaticChecks: Bool {
#if LIDPILOT_TESTING
        if let testUpdater { return testUpdater.automaticallyChecksForUpdates }
#endif
        return standard?.updater.automaticallyChecksForUpdates ?? false
    }

    private func setUpdaterAutomaticChecks(_ enabled: Bool) {
#if LIDPILOT_TESTING
        if let testUpdater {
            testUpdater.automaticallyChecksForUpdates = enabled
            return
        }
#endif
        standard?.updater.automaticallyChecksForUpdates = enabled
    }

    init(model: AppModel) {
        self.model = model
        defaults = .standard
        appliedUpdateMethod = model.updateMethod
        if model.updateMethod != .sparkle { status = Self.ownershipStatus(model.updateMethod) }
        build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unconfigured"
        lidIsOpen = { SystemPowerSampler().sample().lid == .open }
        super.init()
        guard let configuration = HelperIdentity.applicationConfiguration() else {
            if model.updateMethod == .sparkle { status = "Updates are unavailable for this app identity." }
            return
        }
        guard configuration.isProduction else {
            if model.updateMethod == .sparkle { status = "Updates are disabled in development builds." }
            return
        }
        guard !model.isPreview, let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              Self.allowedFeedURLs.contains(feed),
              let url = URL(string: feed), url.scheme == "https",
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              !feed.contains("REPLACE"),
              let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32, model.helper.signed else { return }
        configured = true
        standard = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        restoreOrDisableAutomaticChecks(for: model.updateMethod)
        capabilityObservation = standard?.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshCheckAvailability(preserveSparkleStatus: true)
            }
        }
        sessionObservation = standard?.updater.observe(\.sessionInProgress, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.sparkleSessionActive = self.updaterSessionInProgress
            }
        }
        if defaults.string(forKey: "updatePendingBuild") != nil {
            model.controller.holdInterruptedUpdate()
        }
        standard?.startUpdater()
        refreshCheckAvailability()
        Task { await reconcilePreviousUpdate() }
    }

#if LIDPILOT_TESTING
    init(testing model: any UpdateCoordinatorModel, defaults: UserDefaults, build: String,
         updater: any UpdateCoordinatorTestUpdater, lidIsOpen: @escaping @MainActor () -> Bool) {
        self.model = model
        self.defaults = defaults
        self.build = build
        self.testUpdater = updater
        self.lidIsOpen = lidIsOpen
        super.init()
        appliedUpdateMethod = model.updateMethod
        configured = true
        restoreOrDisableAutomaticChecks(for: model.updateMethod)
        refreshCheckAvailability()
        if defaults.string(forKey: "updatePendingBuild") != nil {
            model.controller.holdInterruptedUpdate()
        }
    }

    func reconcilePreviousUpdateForTesting() async {
        await reconcilePreviousUpdate()
    }

    func authorizeUpdateCheckForTesting(_ kind: SPUUpdateCheck) throws {
        try authorizeUpdateCheck(kind)
    }

    func commitInstallationForTesting() {
        commitInstallation()
    }

    func finishUpdateCycleForTesting(_ kind: SPUUpdateCheck = .updates, error: (any Error)?) {
        finishUpdateCycle(kind, error: error)
    }

    func waitForUpdateCycleCleanupForTesting() async {
        while cycleCleanupScheduled { await Task.yield() }
    }
#endif

    // Sparkle can allow a menu action that only refocuses an existing window.
    // Preparation needs a new, user-initiated cycle that will finish our handoff.
    private var updaterSessionInProgress: Bool {
#if LIDPILOT_TESTING
        if let testUpdater { return testUpdater.sessionInProgress }
#endif
        return standard?.updater.sessionInProgress ?? false
    }

    private var updaterCanCheck: Bool {
#if LIDPILOT_TESTING
        if let testUpdater { return testUpdater.canCheckForUpdates }
#endif
        return standard?.updater.canCheckForUpdates ?? false
    }

    private func refreshCheckAvailability(preserveSparkleStatus: Bool = false) {
        guard let model else {
            checkAvailable = false
            return
        }
        switch model.updateMethod {
        case .sparkle:
            checkAvailable = configured && updaterCanCheck
            if configured && !preserveSparkleStatus { status = Self.ownershipStatus(.sparkle) }
        case .homebrew:
            checkAvailable = false
            if !preserveSparkleStatus { status = Self.ownershipStatus(.homebrew) }
        case .manual:
            checkAvailable = false
            status = Self.ownershipStatus(.manual)
        }
    }

    private static func ownershipStatus(_ method: UpdateMethod) -> String {
        switch method {
        case .sparkle: "LidPilot checks for signed updates. You choose when to install."
        case .homebrew: "Updates are managed by Homebrew. Sparkle checks are off."
        case .manual: "Updates are managed manually. Sparkle checks are off."
        }
    }

    private func restoreOrDisableAutomaticChecks(for method: UpdateMethod) {
        guard method != .sparkle else {
            if let saved = defaults.object(forKey: Self.sparkleAutomaticPreferenceKey) as? Bool {
                setUpdaterAutomaticChecks(saved)
            } else {
                defaults.set(updaterAutomaticChecks, forKey: Self.sparkleAutomaticPreferenceKey)
            }
            return
        }

        if defaults.object(forKey: Self.sparkleAutomaticPreferenceKey) == nil {
            defaults.set(updaterAutomaticChecks, forKey: Self.sparkleAutomaticPreferenceKey)
        }
        setUpdaterAutomaticChecks(false)
    }

    /// Reapplies ownership without replacing the existing Sparkle updater instance.
    /// Call after the user selects a method and only when no update cycle is active.
    @discardableResult
    func refreshUpdateOwnership() -> Bool {
        guard let model else { return false }
        let method = model.updateMethod
        guard method != appliedUpdateMethod else {
            refreshCheckAvailability()
            return true
        }
        guard !isBusy else {
            status = "Finish or cancel the current update activity before changing update ownership."
            return false
        }

        if appliedUpdateMethod == .sparkle && method != .sparkle {
            defaults.set(updaterAutomaticChecks, forKey: Self.sparkleAutomaticPreferenceKey)
        }
        restoreOrDisableAutomaticChecks(for: method)
        appliedUpdateMethod = method
        refreshCheckAvailability()
        return true
    }

    private func checkForUpdates() {
#if LIDPILOT_TESTING
        if let testUpdater {
            testUpdater.checkForUpdates()
            return
        }
#endif
        standard?.checkForUpdates(nil)
    }

    static let homebrewCommand = "brew update && brew upgrade --cask --greedy Marios1111/tap/lidpilot"

    var homebrewBlocker: String? {
        guard let model, model.updateMethod == .homebrew else { return "Choose Homebrew in Updates first." }
        guard configured, model.updateHelper.signed else { return "Use the publisher-signed app to prepare an upgrade." }
        if preparing { return "Preparing to quit…" }
        if isBusy || updaterSessionInProgress { return "Finish the current update check first." }
        if let blocker = preparationBlocker(allowRetry: false) { return blocker }
        switch model.updateHelper.status {
        case .enabled, .notRegistered: return nil
        default: return "Check the helper in Helper & Recovery before upgrading."
        }
    }

    private func preparationBlocker(allowRetry: Bool) -> String? {
        guard let model, model.onboardingComplete else { return "Finish the welcome screen before updating." }
        let controller = model.controller
        if controller.integrationsArmed { return "Turn off Agent Tasks and finish any sessions before updating." }
        if controller.hasSession {
            return model.updateMethod == .sparkle ? "Turn LidPilot Off before checking for updates." : "Turn LidPilot Off before upgrading."
        }
        if controller.canBeginUpdate { return nil }
        if allowRetry, controller.updateBarrier, controller.phase == .updating || controller.phase == .off,
           defaults.string(forKey: "updatePendingBuild") == build {
            return nil
        }
        return "Finish cleanup in Helper & Recovery before updating."
    }

    private func checkBlocker(allowRetry: Bool) -> String? {
        guard model?.updateMethod == .sparkle else { return "Sparkle is not the selected update method." }
        return preparationBlocker(allowRetry: allowRetry)
    }

    func check() {
        guard model?.updateMethod == .sparkle else {
            refreshCheckAvailability()
            return
        }
        guard configured, !isBusy, updaterCanCheck, !updaterSessionInProgress else { return }
        // Sparkle can show a synchronous alert. Do not enter its modal loop during a lease.
        if let blocker = checkBlocker(allowRetry: true) { status = blocker; return }
        preparing = true
        Task { @MainActor in
            defer { preparing = false }
            guard await prepare(.sparkle) else { return }
            status = "LidPilot is Off while the update window is open."
            checkForUpdates()
        }
    }

    /// The user runs the command. No shell, Terminal automation or Homebrew process runs here.
    func prepareHomebrewUpgrade(requestQuit: () -> Void) async {
        guard let model, !isBusy else { return }
        model.refreshHelper()
        if let blocker = homebrewBlocker { status = blocker; return }
        preparing = true
        defer { preparing = false }
        guard await prepare(.homebrew) else { return }
        status = "LidPilot stayed open. Try again when you’re ready to quit."
        requestQuit()
        if !installationCommitted { await finishPreparation(error: status) }
    }

    var homebrewQuitRequested: Bool { prepared == .homebrew && !installationCommitted }

    func confirmHomebrewQuit(copy: (String) -> Bool) -> Bool {
        guard homebrewQuitRequested, let model else { return false }
        model.refreshHelper()
        guard readyToReplace(.homebrew), lidIsOpen() else {
            status = "Keep the lid open and check Helper & Recovery before trying again."
            return false
        }
        guard copy(Self.homebrewCommand) else {
            status = "Couldn’t copy the command. LidPilot stayed open."
            return false
        }
        installationCommitted = true
        return true
    }

    private func readyToReplace(_ method: UpdateMethod) -> Bool {
        guard let model, model.updateMethod == method, model.onboardingComplete,
              model.controller.updateBarrier, model.controller.phase == .updating,
              !model.controller.hasSession, !model.controller.integrationsArmed,
              model.controller.assertions == .off, model.updateHelper.signed else { return false }
        return model.updateHelper.status == .notRegistered || model.updateHelper.status == .notFound
    }

    private func prepare(_ method: UpdateMethod) async -> Bool {
        guard let model, model.updateMethod == method, model.updateHelper.signed,
              !updaterSessionInProgress else { return false }
        if let blocker = preparationBlocker(allowRetry: method == .sparkle) { status = blocker; return false }
        guard lidIsOpen() else { status = "Keep the lid open to update LidPilot."; return false }
        let controller = model.controller
        let retry = controller.updateBarrier
        model.refreshHelper()
        let helper = model.updateHelper
        let initialStatus = helper.status
        guard method != .homebrew || initialStatus == .enabled || initialStatus == .notRegistered else {
            status = "Check the helper in Helper & Recovery before upgrading."
            return false
        }
        do {
            try await controller.beginUpdate(retryingInterruptedUpdate: retry)
        } catch {
            // A competing Start may have won admission. There is no update to unwind.
            status = error.localizedDescription
            return false
        }
        do {
            model.refreshHelper()
            guard model.updateMethod == method, controller.updateBarrier, controller.phase == .updating,
                  helper.status == initialStatus, lidIsOpen() else {
                throw RuntimeFailure.unavailable("Update preparation was interrupted. Check the lid and helper, then try again.")
            }
            // Only a retry can inherit a prior registration intent. A repair hint alone
            // must never enable a helper the user left disabled.
            let restoreHelper = helper.enabled || (retry && defaults.bool(forKey: "updateRestoreHelper"))
            defaults.set(restoreHelper, forKey: "updateRestoreHelper")
            defaults.set(build, forKey: "updatePendingBuild")
            if initialStatus == .enabled || initialStatus == .requiresApproval {
                try await helper.unregister(expecting: initialStatus)
            }
            model.refreshHelper()
            guard readyToReplace(method), !updaterSessionInProgress, method != .sparkle || updaterCanCheck else {
                throw RuntimeFailure.unavailable("Update preparation was interrupted. Try again when LidPilot is off.")
            }
            guard lidIsOpen() else {
                throw RuntimeFailure.unavailable("Keep the lid open to update LidPilot.")
            }
            prepared = method
            return true
        } catch {
            status = error.localizedDescription
            if !retry { await finishPreparation(error: status) }
            return false
        }
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        try authorizeUpdateCheck(updateCheck)
    }

    private func authorizeUpdateCheck(_ updateCheck: SPUUpdateCheck) throws {
        // Only our prepared manual check can enter Sparkle while the barrier is up.
        let preparedCheck = updateCheck == .updates && prepared == .sparkle && !installationCommitted && !cycleCleanupScheduled
        if let blocker = checkBlocker(allowRetry: preparedCheck) { throw updateError(blocker) }
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate updateItem: SUAppcastItem, updateCheck: SPUUpdateCheck) throws {
        guard let model else { throw updateError("LidPilot is unavailable for this update.") }
        guard model.updateMethod == .sparkle else {
            refreshCheckAvailability()
            throw updateError("Sparkle is not the selected update method.")
        }
        model.refreshHelper()
        guard updateCheck == .updates, prepared == .sparkle, readyToReplace(.sparkle), lidIsOpen() else {
            status = "An update is available. Turn LidPilot Off, then choose Check for Updates to install."
            throw updateError(status)
        }
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        commitInstallation()
    }

    private func commitInstallation() {
        guard prepared == .sparkle, model?.updateMethod == .sparkle else {
            refreshCheckAvailability()
            return
        }
        // The pre-download gate already holds the barrier and the helper has been unregistered.
        installationCommitted = true
        status = "Update ready. LidPilot will restart Off."
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState) {
        if state.stage == .installing { commitInstallation() }
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard prepared == .sparkle else { return true }
        guard canTerminate else {
            status = "Open the lid to finish the update."
            Task { @MainActor in
                while self.prepared == .sparkle && !self.canTerminate {
                    try? await Task.sleep(for: .seconds(2))
                }
                if self.prepared == .sparkle { installHandler() }
            }
            return true
        }
        return false
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        finishUpdateCycle(updateCheck, error: error)
    }

    private func finishUpdateCycle(_ kind: SPUUpdateCheck, error: (any Error)?) {
        guard kind == .updates, prepared == .sparkle else { return }
        // A staged install can survive dismissing the dialog and install on quit. Keep its barrier.
        guard !installationCommitted, !cycleCleanupScheduled else { return }
        cycleCleanupScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { cycleCleanupScheduled = false }
            guard prepared == .sparkle, !installationCommitted else { return }
            await finishPreparation(error: error?.localizedDescription)
        }
    }

    var canTerminate: Bool {
        guard let model else { return false }
        guard model.controller.updateBarrier else { return !preparing }
        guard model.updateMethod == .sparkle else { return false }
        return prepared == .sparkle && !model.controller.hasSession && model.controller.assertions == .off &&
            lidIsOpen() &&
            (model.updateHelper.status == .notRegistered || model.updateHelper.status == .notFound)
    }

    private func reconcilePreviousUpdate() async {
        guard let model else { return }
        guard let previous = defaults.string(forKey: "updatePendingBuild") else {
            if defaults.bool(forKey: "updateRestoreHelper") {
                status = "Approve or repair the helper in Settings after the previous update."
            }
            return
        }
        if previous == build, model.updateMethod == .sparkle {
            // A staged Sparkle update may still install on quit.
            model.controller.holdInterruptedUpdate()
            status = "A previous update was interrupted. Choose Check for Updates to finish it."
            return
        }
        // A cancelled or no-op brew upgrade must also restore the old app.
        await finishPreparation(error: previous == build ? "LidPilot reopened without changing versions." : nil)
    }

    private func finishPreparation(error: String?) async {
        guard let model else { return }
        prepared = nil
        let helper = model.updateHelper
        let restore = defaults.string(forKey: "updatePendingBuild") != nil && defaults.bool(forKey: "updateRestoreHelper")
        var warning: String?
        if restore {
            model.refreshHelper()
            if helper.status == .notRegistered {
                helper.register()
                model.refreshHelper()
            }
            if helper.enabled, await model.controller.verifyRestoredHelper(build: build) {
                defaults.removeObject(forKey: "updateRestoreHelper")
            } else {
                warning = "Approve or repair the helper in Settings → Helper & Recovery."
            }
        } else if defaults.string(forKey: "updatePendingBuild") != nil {
            defaults.removeObject(forKey: "updateRestoreHelper")
        }
        defaults.removeObject(forKey: "updatePendingBuild")
        model.controller.endUpdate(error: error)
        if !restore { await model.controller.refreshWhileOff() }
        let messages = [error, warning].compactMap { $0 }
        if messages.isEmpty { refreshCheckAvailability() }
        else { status = messages.joined(separator: " ") }
    }

    private func updateError(_ message: String) -> NSError {
        NSError(domain: "com.lidpilot.update", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
