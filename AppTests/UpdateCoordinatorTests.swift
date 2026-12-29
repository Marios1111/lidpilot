import Foundation
import ServiceManagement
import Sparkle
import XCTest
import LidPilotCore
import LidPilotRuntime

@MainActor final class UpdateCoordinatorTests: XCTestCase {
    func testHomebrewCopiesOnceAndReopensOffWithOnlyTheOriginalHelper() async throws {
        for wasEnabled in [false, true] {
            for nextBuild in ["100", "101"] {
                let first = try makeFixture(build: "100", restoreHelper: true,
                                            helperStatus: wasEnabled ? .enabled : .notRegistered,
                                            updateMethod: .homebrew)
                defer { first.cleanupDefaults() }
                let coordinator = first.coordinator
                let controller = first.model.controller
                var copies: [String] = []
                XCTAssertNil(coordinator.homebrewBlocker)
                await coordinator.prepareHomebrewUpgrade {
                    XCTAssertTrue(controller.updateBarrier && !controller.canStart)
                    XCTAssertFalse(first.helper.enabled)
                    do {
                        try coordinator.authorizeUpdateCheckForTesting(.updates)
                        XCTFail("Sparkle cannot take over a Homebrew upgrade")
                    } catch {}
                    coordinator.finishUpdateCycleForTesting(error: nil)
                    XCTAssertTrue(coordinator.confirmHomebrewQuit { copies.append($0); return true })
                    XCTAssertFalse(coordinator.confirmHomebrewQuit { copies.append($0); return true })
                }
                await coordinator.waitForUpdateCycleCleanupForTesting()
                XCTAssertEqual(copies, ["brew update && brew upgrade --cask --greedy Marios1111/tap/lidpilot"])
                XCTAssertEqual(first.helper.unregisterCount, wasEnabled ? 1 : 0)
                XCTAssertEqual(first.helper.registerCount, 0)
                XCTAssertEqual(first.model.transport.operations, wasEnabled ? [.inspect] : [])
                XCTAssertEqual(first.updater.checkCount, 0)
                XCTAssertTrue(controller.updateBarrier)
                XCTAssertEqual(first.defaults.string(forKey: "updatePendingBuild"), "100")
                XCTAssertEqual(first.defaults.bool(forKey: "updateRestoreHelper"), wasEnabled)

                let next = makeModel(updateMethod: .homebrew)
                next.transport.build = nextBuild
                let relaunched = UpdateCoordinator(testing: next, defaults: first.defaults, build: nextBuild,
                                                   updater: first.updater, lidIsOpen: { true })
                XCTAssertFalse(next.controller.canStart)
                await relaunched.reconcilePreviousUpdateForTesting()
                XCTAssertEqual(next.controller.phase, .off)
                XCTAssertTrue(next.controller.canStart)
                XCTAssertFalse(next.controller.integrationsArmed)
                XCTAssertEqual(next.helper.registerCount, wasEnabled ? 1 : 0)
                XCTAssertEqual(next.helper.enabled, wasEnabled)
                XCTAssertEqual(next.transport.operations, wasEnabled ? [.inspect] : [])
                XCTAssertNil(first.defaults.object(forKey: "updatePendingBuild"))
                XCTAssertNil(first.defaults.object(forKey: "updateRestoreHelper"))
                XCTAssertFalse(relaunched.automaticChecks)
            }
        }
    }

    func testHomebrewNeverInterruptsSessionsArmedWorkOrUnresolvedRegistration() async throws {
        for mode in [UpdateMethod.sparkle, .manual, .homebrew] {
            let fixture = try makeFixture(build: "100", helperStatus: .enabled, updateMethod: mode)
            defer { fixture.cleanupDefaults() }
            let controller = fixture.model.controller
            let unexpectedQuit = { XCTFail("An update cannot interrupt work or use another method") }
            if mode != .homebrew { await fixture.coordinator.prepareHomebrewUpgrade(requestQuit: unexpectedQuit) }
            try controller.armWorkloads()
            await fixture.coordinator.prepareHomebrewUpgrade(requestQuit: unexpectedQuit)
            XCTAssertTrue(controller.integrationsArmed)
            await controller.disarmWorkloads()
            await controller.start(mode: .display, duration: .seconds(300), policy: SafetyPolicy())
            await fixture.coordinator.prepareHomebrewUpgrade(requestQuit: unexpectedQuit)
            XCTAssertEqual(controller.phase, .active)
            XCTAssertEqual(controller.assertions.display, .on)
            XCTAssertEqual(fixture.helper.unregisterCount, 0)
            XCTAssertEqual(fixture.model.transport.operations, [])
            XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
            await controller.stop()
        }
        for status in [SMAppService.Status.requiresApproval, .notFound] {
            let fixture = try makeFixture(build: "100", helperStatus: status, updateMethod: .homebrew)
            defer { fixture.cleanupDefaults() }
            await fixture.coordinator.prepareHomebrewUpgrade { XCTFail("Resolve registration first") }
            XCTAssertEqual(fixture.helper.unregisterCount, 0)
            XCTAssertEqual(fixture.helper.registerCount, 0)
            XCTAssertFalse(fixture.model.controller.updateBarrier)
        }
    }

    func testHomebrewRollsBackCancelledQuitClosedLidAndClipboardFailure() async throws {
        enum Outcome: CaseIterable { case cancel, closed, clipboard }
        for outcome in Outcome.allCases {
            let lid = TestUpdateLid()
            let f = try makeFixture(build: "100", helperStatus: .enabled, updateMethod: .homebrew,
                                    lidIsOpen: { lid.isOpen })
            defer { f.cleanupDefaults() }
            var copies = 0
            await f.coordinator.prepareHomebrewUpgrade {
                XCTAssertTrue(f.coordinator.homebrewQuitRequested)
                if outcome == .cancel { return }
                if outcome == .closed { lid.isOpen = false }
                XCTAssertFalse(f.coordinator.confirmHomebrewQuit { _ in copies += 1; return false })
            }
            XCTAssertEqual(copies, outcome == .clipboard ? 1 : 0)
            XCTAssertTrue(f.helper.enabled)
            XCTAssertEqual(f.helper.registerCount, 1)
            XCTAssertEqual(f.model.transport.operations, [.inspect, .inspect])
            XCTAssertFalse(f.coordinator.isBusy)
            XCTAssertTrue(f.model.controller.canStart)
            XCTAssertEqual(f.model.controller.phase, .off)
            XCTAssertNil(f.defaults.object(forKey: "updatePendingBuild"))
            XCTAssertNil(f.defaults.object(forKey: "updateRestoreHelper"))
        }
    }

    func testBothUpdatePathsRefuseStaleStatusAndRegistrationChanges() async throws {
        for method in [UpdateMethod.sparkle, .homebrew] {
            for registrationChange in [false, true] {
                let f = try makeFixture(build: "100", helperStatus: .enabled, updateMethod: method)
                defer { f.cleanupDefaults() }
                f.model.refreshHelper()
                await f.model.controller.refreshWhileOff()
                XCTAssertEqual(f.model.controller.helperState?.flag, .off)
                if registrationChange {
                    f.model.transport.onInspect = { [weak helper = f.helper] in helper?.status = .notRegistered }
                } else { f.model.transport.failInspect = true }
                if method == .sparkle {
                    f.coordinator.check()
                    let settled = await waitUntil { !f.coordinator.isBusy }
                    XCTAssertTrue(settled)
                } else {
                    await f.coordinator.prepareHomebrewUpgrade { XCTFail("Preparation should have failed") }
                }
                XCTAssertFalse(f.model.controller.updateBarrier)
                XCTAssertEqual(f.updater.checkCount, 0)
                XCTAssertEqual(f.helper.unregisterCount, 0)
                XCTAssertEqual(f.helper.registerCount, 0)
                XCTAssertEqual(f.model.transport.operations, [.inspect, .inspect])
                XCTAssertNil(f.defaults.object(forKey: "updatePendingBuild"))
                if !registrationChange { XCTAssertEqual(f.model.controller.phase, .unverified) }
            }
        }
    }

    func testRestorationWaitsForCurrentHelperBuildAndKeepsARepairHintOnMismatch() async throws {
        let f = try makeFixture(build: "101", pendingBuild: "100", restoreHelper: true, updateMethod: .homebrew)
        defer { f.cleanupDefaults() }
        f.model.transport.build = "100"
        f.model.transport.onInspect = { [weak controller = f.model.controller] in
            XCTAssertFalse(controller?.canStart == true)
            XCTAssertEqual(controller?.updateBarrier, true)
        }
        await f.coordinator.reconcilePreviousUpdateForTesting()
        XCTAssertTrue(f.helper.enabled)
        XCTAssertEqual(f.model.controller.phase, .unverified)
        XCTAssertTrue(f.defaults.bool(forKey: "updateRestoreHelper"))
        XCTAssertNil(f.defaults.object(forKey: "updatePendingBuild"))
        XCTAssertTrue(f.coordinator.status.contains("Approve or repair"))
    }

    func testWaitingForAgentWorkDefersUpdatesWithoutDisarmingOrRemovingHelper() async throws {
        let fixture = try makeFixture(build: "100", helperStatus: .enabled)
        defer { fixture.cleanupDefaults() }
        let controller = fixture.model.controller
        try controller.armWorkloads()
        XCTAssertFalse(fixture.coordinator.canCheck)
        XCTAssertThrowsError(try fixture.coordinator.authorizeUpdateCheckForTesting(.updatesInBackground))
        fixture.coordinator.check()
        _ = await waitUntil { !fixture.coordinator.isBusy || fixture.updater.checkCount > 0 }
        XCTAssertFalse(controller.updateBarrier)
        XCTAssertTrue(controller.integrationsArmed)
        XCTAssertEqual(fixture.helper.unregisterCount, 0)
        XCTAssertEqual(fixture.updater.checkCount, 0)
        XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
        await controller.disarmWorkloads()
        XCTAssertTrue(fixture.coordinator.canCheck)
        XCTAssertNoThrow(try fixture.coordinator.authorizeUpdateCheckForTesting(.updatesInBackground))
    }

    func testUpdateCannotWinAdmissionAfterHooksArmOrBeforeOnboarding() async throws {
        for racingArm in [false, true] {
            let fixture = try makeFixture(build: "100", helperStatus: .enabled)
            defer { fixture.cleanupDefaults() }
            fixture.model.onboardingComplete = racingArm
            fixture.coordinator.check()
            if racingArm { try fixture.model.controller.armWorkloads() }
            _ = await waitUntil { !fixture.coordinator.isBusy || fixture.updater.checkCount > 0 }
            XCTAssertFalse(fixture.model.controller.updateBarrier)
            XCTAssertEqual(fixture.model.controller.integrationsArmed, racingArm)
            XCTAssertEqual(fixture.helper.unregisterCount, 0)
            XCTAssertEqual(fixture.updater.checkCount, 0)
        }
    }

    func testDiscoveryWaitsForVerifiedStateAndDoesNotInterruptPreparedChecks() async throws {
        let fixture = try makeFixture(build: "100", helperStatus: .enabled)
        defer { fixture.cleanupDefaults() }
        let controller = fixture.model.controller
        fixture.model.transport.failInspect = true
        fixture.model.refreshHelper()
        await controller.refreshWhileOff()
        XCTAssertEqual(controller.phase, .unverified)
        XCTAssertThrowsError(try fixture.coordinator.authorizeUpdateCheckForTesting(.updatesInBackground))
        fixture.model.transport.failInspect = false
        await controller.refreshWhileOff()
        fixture.coordinator.check()
        let started = await waitUntil { fixture.updater.checkCount == 1 }
        XCTAssertTrue(started)
        XCTAssertNoThrow(try fixture.coordinator.authorizeUpdateCheckForTesting(.updates))
        XCTAssertThrowsError(try fixture.coordinator.authorizeUpdateCheckForTesting(.updatesInBackground))
        fixture.coordinator.finishUpdateCycleForTesting(error: nil)
        await fixture.coordinator.waitForUpdateCycleCleanupForTesting()
        XCTAssertFalse(controller.updateBarrier)
        XCTAssertTrue(fixture.helper.enabled)
    }

    func testSecondCheckCannotTearDownPreparedUpdate() async throws {
        let fixture = try makeFixture(build: "100", helperStatus: .enabled)
        defer { fixture.cleanupDefaults() }
        fixture.coordinator.check()
        let ready = await waitUntil { fixture.updater.checkCount == 1 }
        XCTAssertTrue(ready)
        fixture.coordinator.check()
        XCTAssertFalse(fixture.coordinator.canCheck)
        XCTAssertEqual(fixture.helper.unregisterCount, 1)
        XCTAssertEqual(fixture.updater.checkCount, 1)
        XCTAssertEqual(fixture.model.offEventCount, 0)
        XCTAssertTrue(fixture.model.controller.updateBarrier)
        fixture.coordinator.finishUpdateCycleForTesting(error: nil)
        await fixture.coordinator.waitForUpdateCycleCleanupForTesting()
        XCTAssertEqual(fixture.helper.registerCount, 1)
        XCTAssertTrue(fixture.coordinator.canCheck)
    }

    func testEarlierCycleFinishingDuringPreparationCannotReleaseBarrier() async throws {
        let fixture = try makeFixture(build: "100", helperStatus: .enabled)
        defer { fixture.cleanupDefaults() }
        fixture.helper.afterUnregister = { [weak coordinator = fixture.coordinator] in
            coordinator?.finishUpdateCycleForTesting(error: nil)
        }
        fixture.coordinator.check()
        let ready = await waitUntil { fixture.updater.checkCount == 1 }
        XCTAssertTrue(ready)
        await fixture.coordinator.waitForUpdateCycleCleanupForTesting()
        XCTAssertTrue(fixture.model.controller.updateBarrier)
        XCTAssertEqual(fixture.helper.registerCount, 0)
        fixture.coordinator.finishUpdateCycleForTesting(error: nil)
        await fixture.coordinator.waitForUpdateCycleCleanupForTesting()
        XCTAssertEqual(fixture.helper.registerCount, 1)
    }

    func testUpdateLosingAdmissionToStartCannotClearSession() async throws {
        let fixture = try makeFixture(build: "100")
        defer { fixture.cleanupDefaults() }
        let controller = fixture.model.controller
        fixture.coordinator.check()
        await controller.start(mode: .display, duration: .seconds(300), policy: SafetyPolicy())
        let settled = await waitUntil { !fixture.coordinator.isBusy }
        XCTAssertTrue(settled)
        XCTAssertEqual(fixture.model.offEventCount, 0)
        XCTAssertEqual(fixture.updater.checkCount, 0)
        XCTAssertEqual(fixture.helper.unregisterCount, 0)
        XCTAssertEqual(controller.phase, .active)
        XCTAssertEqual(controller.assertions.display, .on)
        await controller.stop()
    }

    func testShortcutsHaveNoDefaultsAndPreserveAssignmentsOnConflicts() throws {
        let suite = "com.lidpilot.ShortcutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shortcuts = GlobalShortcuts(defaults: defaults, enabled: false) { _ in XCTFail("No shortcut should run in this test.") }
        XCTAssertTrue(shortcuts.bindings.isEmpty)
        XCTAssertFalse(shortcuts.setShortcut(for: .openPanel, keyCode: 40, modifiers: [.command], keyLabel: "k"))
        XCTAssertTrue(shortcuts.setShortcut(for: .openPanel, keyCode: 40, modifiers: [.command, .option], keyLabel: "k"))
        XCTAssertFalse(shortcuts.setShortcut(for: .toggleSession, keyCode: 40, modifiers: [.command, .option], keyLabel: "k"))
        let restored = GlobalShortcuts(defaults: defaults, enabled: false) { _ in }
        XCTAssertEqual(restored.shortcut(for: .openPanel), shortcuts.shortcut(for: .openPanel))
        restored.clearShortcut(for: .openPanel)
        XCTAssertTrue(GlobalShortcuts(defaults: defaults, enabled: false) { _ in }.bindings.isEmpty)
    }

    func testHomebrewOwnershipDisablesSparkleAndRestoresPreferenceWhenSelectedAgain() throws {
        let fixture = try makeFixture(build: "100", updateMethod: .homebrew)
        defer { fixture.cleanupDefaults() }

        XCTAssertFalse(fixture.updater.automaticallyChecksForUpdates)
        XCTAssertFalse(fixture.coordinator.automaticChecks)
        XCTAssertFalse(fixture.coordinator.canCheck)
        XCTAssertTrue(fixture.coordinator.status.contains("Homebrew"))
        XCTAssertThrowsError(try fixture.coordinator.authorizeUpdateCheckForTesting(.updatesInBackground))

        fixture.coordinator.check()
        XCTAssertEqual(fixture.updater.checkCount, 0)
        XCTAssertEqual(fixture.helper.unregisterCount, 0)

        fixture.model.updateMethod = .sparkle
        XCTAssertTrue(fixture.coordinator.refreshUpdateOwnership())
        XCTAssertTrue(fixture.updater.automaticallyChecksForUpdates)
        XCTAssertTrue(fixture.coordinator.canCheck)
    }

    func testSparkleDefaultRestoresTheSavedCheckPreferenceAfterHomebrewDetection() throws {
        for saved in [true, false] {
            let fixture = try makeFixture(build: "100", updateMethod: .homebrew)
            defer { fixture.cleanupDefaults() }
            fixture.defaults.set(saved, forKey: "update.sparkle.automaticChecks")
            let owner = UpdateOwnership(defaults: fixture.defaults)
            let model = makeModel(updateMethod: owner.method)
            let coordinator = UpdateCoordinator(testing: model, defaults: fixture.defaults, build: "101",
                                                updater: fixture.updater, lidIsOpen: { true })
            XCTAssertTrue(coordinator.canCheck)
            XCTAssertEqual(coordinator.automaticChecks, saved)
            XCTAssertEqual(fixture.updater.automaticallyChecksForUpdates, saved)
            XCTAssertEqual(fixture.updater.checkCount, 0)
        }
    }

    func testNormalQuitIsAllowedForEveryUpdateMethodWithoutPendingUpdate() throws {
        for method in [UpdateMethod.sparkle, .homebrew, .manual] {
            let fixture = try makeFixture(build: "100", updateMethod: method, lidIsOpen: { false })
            defer { fixture.cleanupDefaults() }

            XCTAssertFalse(fixture.model.controller.updateBarrier)
            XCTAssertTrue(fixture.coordinator.canTerminate, "Normal quit must work for \(method).")
        }
    }

    func testInstallationCallbackCannotCommitAfterOwnershipChanges() async throws {
        let fixture = try makeFixture(build: "100", helperStatus: .enabled)
        defer { fixture.cleanupDefaults() }
        fixture.coordinator.check()
        let updateCheckStarted = await waitUntil { fixture.updater.checkCount == 1 }
        XCTAssertTrue(updateCheckStarted)

        fixture.model.updateMethod = .manual
        fixture.coordinator.commitInstallationForTesting()
        fixture.coordinator.finishUpdateCycleForTesting(error: nil)
        await fixture.coordinator.waitForUpdateCycleCleanupForTesting()

        XCTAssertTrue(fixture.helper.enabled)
        XCTAssertFalse(fixture.model.controller.updateBarrier)
        XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
        XCTAssertFalse(fixture.coordinator.canCheck)
        XCTAssertTrue(fixture.coordinator.status.contains("manually"))
    }

    func testSameBuildInterruptedUpdateCleansUpAfterSwitchToHomebrew() async throws {
        let fixture = try makeFixture(build: "100", pendingBuild: "100", restoreHelper: true,
                                      helperStatus: .notRegistered, updateMethod: .homebrew)
        defer { fixture.cleanupDefaults() }
        XCTAssertTrue(fixture.model.controller.updateBarrier)
        XCTAssertFalse(fixture.coordinator.canTerminate)

        await fixture.coordinator.reconcilePreviousUpdateForTesting()

        XCTAssertTrue(fixture.helper.enabled)
        XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
        XCTAssertNil(fixture.defaults.object(forKey: "updateRestoreHelper"))
        XCTAssertFalse(fixture.model.controller.updateBarrier)
        XCTAssertFalse(fixture.coordinator.canCheck)
        XCTAssertTrue(fixture.coordinator.canTerminate)
    }

    func testSparkleIsTheDefaultAndOnlyAnExplicitSelectionChangesIt() throws {
        let suite = "com.lidpilot.UpdateOwnershipTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            throw UpdateTestFailure.defaultsUnavailable
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let initial = UpdateOwnership(defaults: defaults)
        XCTAssertEqual(initial.method, .sparkle)
        XCTAssertNil(defaults.string(forKey: "update.ownership.method"))

        defaults.set("homebrew", forKey: "update.ownership.method")
        XCTAssertEqual(UpdateOwnership(defaults: defaults).method, .homebrew)

        for choice in [UpdateMethod.homebrew, .manual, .sparkle] {
            initial.select(choice)
            let relaunched = UpdateOwnership(defaults: defaults)
            XCTAssertEqual(relaunched.method, choice)
        }
    }

    func testCurrentBuildInterruptionHoldsBarrierSynchronouslyAndWaitsForUser() async throws {
        let fixture = try makeFixture(build: "100", pendingBuild: "100", restoreHelper: true)
        defer { fixture.cleanupDefaults() }

        XCTAssertTrue(fixture.model.controller.updateBarrier)
        XCTAssertFalse(fixture.model.controller.canStart)

        await fixture.coordinator.reconcilePreviousUpdateForTesting()

        XCTAssertEqual(fixture.defaults.string(forKey: "updatePendingBuild"), "100")
        XCTAssertTrue(fixture.defaults.bool(forKey: "updateRestoreHelper"))
        XCTAssertTrue(fixture.model.controller.updateBarrier)
        XCTAssertEqual(fixture.helper.registerCount, 0)
        XCTAssertEqual(fixture.updater.checkCount, 0)
    }

    func testInterruptedUpdateKeepsBarrierAfterFailedRetryUntilARealCycleFinishes() async throws {
        let lid = TestUpdateLid()
        let fixture = try makeFixture(build: "100", pendingBuild: "100", restoreHelper: true,
                                      lidIsOpen: { lid.isOpen })
        defer { fixture.cleanupDefaults() }
        await fixture.coordinator.reconcilePreviousUpdateForTesting()
        XCTAssertTrue(fixture.coordinator.canCheck)
        XCTAssertThrowsError(try fixture.coordinator.authorizeUpdateCheckForTesting(.updatesInBackground))

        lid.isOpen = false
        fixture.coordinator.check()
        let failed = await waitUntil { !fixture.coordinator.isBusy }
        XCTAssertTrue(failed)
        XCTAssertEqual(fixture.updater.checkCount, 0)
        XCTAssertTrue(fixture.model.controller.updateBarrier)
        XCTAssertFalse(fixture.model.controller.canStart)
        XCTAssertFalse(fixture.coordinator.canTerminate)
        XCTAssertEqual(fixture.model.offEventCount, 0)
        XCTAssertEqual(fixture.helper.registerCount, 0)
        XCTAssertEqual(fixture.defaults.string(forKey: "updatePendingBuild"), "100")
        XCTAssertTrue(fixture.defaults.bool(forKey: "updateRestoreHelper"))

        lid.isOpen = true
        fixture.coordinator.check()
        let resumed = await waitUntil { fixture.updater.checkCount == 1 }
        XCTAssertTrue(resumed)
        XCTAssertNoThrow(try fixture.coordinator.authorizeUpdateCheckForTesting(.updates))
        XCTAssertTrue(fixture.model.controller.updateBarrier)
        fixture.coordinator.finishUpdateCycleForTesting(error: nil)
        await fixture.coordinator.waitForUpdateCycleCleanupForTesting()
        XCTAssertFalse(fixture.model.controller.updateBarrier)
        XCTAssertTrue(fixture.model.controller.canStart)
        XCTAssertEqual(fixture.helper.registerCount, 1)
        XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
    }

    func testOlderBuildRestoresHelperAndClearsPersistedMarkers() async throws {
        let fixture = try makeFixture(build: "100", pendingBuild: "99", restoreHelper: true,
                                     helperStatus: .notRegistered, registrationResult: .enabled)
        defer { fixture.cleanupDefaults() }
        XCTAssertTrue(fixture.model.controller.updateBarrier)

        await fixture.coordinator.reconcilePreviousUpdateForTesting()

        XCTAssertEqual(fixture.helper.registerCount, 1)
        XCTAssertTrue(fixture.helper.enabled)
        XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
        XCTAssertNil(fixture.defaults.object(forKey: "updateRestoreHelper"))
        XCTAssertFalse(fixture.model.controller.updateBarrier)
        XCTAssertEqual(fixture.model.controller.phase, .off)
    }

    func testOlderBuildKeepsRepairHintWhenHelperNeedsApproval() async throws {
        let fixture = try makeFixture(build: "100", pendingBuild: "99", restoreHelper: true,
                                     helperStatus: .notRegistered, registrationResult: .requiresApproval)
        defer { fixture.cleanupDefaults() }

        await fixture.coordinator.reconcilePreviousUpdateForTesting()

        XCTAssertEqual(fixture.helper.registerCount, 1)
        XCTAssertFalse(fixture.helper.enabled)
        XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
        XCTAssertTrue(fixture.defaults.bool(forKey: "updateRestoreHelper"))
        XCTAssertFalse(fixture.model.controller.updateBarrier)
        XCTAssertTrue(fixture.coordinator.status.localizedCaseInsensitiveContains("approve or repair"))
    }

    func testUnregisterFailureVetoesUpdateAndRunsCleanup() async throws {
        let fixture = try makeFixture(build: "100", helperStatus: .enabled,
                                     unregisterError: UpdateTestFailure.unregister)
        defer { fixture.cleanupDefaults() }

        fixture.coordinator.check()
        let cleanupFinished = await waitUntil {
            fixture.helper.unregisterCount == 1 && !fixture.model.controller.updateBarrier &&
                fixture.coordinator.status.contains("scripted unregister failure")
        }
        XCTAssertTrue(cleanupFinished)

        XCTAssertEqual(fixture.updater.checkCount, 0)
        XCTAssertEqual(fixture.helper.registerCount, 0, "A still-registered helper must not be registered twice")
        XCTAssertTrue(fixture.helper.enabled)
        XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
        XCTAssertNil(fixture.defaults.object(forKey: "updateRestoreHelper"))
        XCTAssertFalse(fixture.model.controller.updateBarrier)
        XCTAssertTrue(fixture.coordinator.status.contains("scripted unregister failure"))
        XCTAssertEqual(fixture.model.transport.operations, [.inspect, .inspect])
    }

    func testNetworkFailureAndDuplicateFinishCallbacksRestoreExactlyOnce() async throws {
        let fixture = try makeFixture(build: "100", helperStatus: .enabled)
        defer { fixture.cleanupDefaults() }
        fixture.coordinator.check()
        let updateCheckStarted = await waitUntil { fixture.updater.checkCount == 1 }
        XCTAssertTrue(updateCheckStarted)
        XCTAssertTrue(fixture.model.controller.updateBarrier)
        XCTAssertEqual(fixture.defaults.string(forKey: "updatePendingBuild"), "100")
        XCTAssertTrue(fixture.defaults.bool(forKey: "updateRestoreHelper"))
        XCTAssertEqual(fixture.helper.status, .notRegistered)

        let networkError = URLError(.notConnectedToInternet)
        fixture.coordinator.finishUpdateCycleForTesting(error: networkError)
        fixture.coordinator.finishUpdateCycleForTesting(error: networkError)
        await fixture.coordinator.waitForUpdateCycleCleanupForTesting()

        XCTAssertEqual(fixture.helper.registerCount, 1)
        XCTAssertTrue(fixture.helper.enabled)
        XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
        XCTAssertNil(fixture.defaults.object(forKey: "updateRestoreHelper"))
        XCTAssertFalse(fixture.model.controller.updateBarrier)
        XCTAssertEqual(fixture.model.controller.phase, .off)
        XCTAssertEqual(fixture.model.offEventCount, 1)
        XCTAssertEqual(fixture.coordinator.status, networkError.localizedDescription)
        XCTAssertEqual(fixture.model.transport.operations, [.inspect, .inspect])
    }

    func testExistingSparkleWindowOrRacingDiscoveryCannotStrandAHelper() async throws {
        let f = try makeFixture(build: "100", helperStatus: .enabled)
        defer { f.cleanupDefaults() }
        f.updater.sessionInProgress = true
        f.coordinator.check()
        XCTAssertFalse(f.coordinator.isBusy)
        XCTAssertEqual(f.helper.unregisterCount, 0)
        f.updater.sessionInProgress = false
        f.helper.afterUnregister = { [weak updater = f.updater] in updater?.sessionInProgress = true }
        f.coordinator.check()
        let settled = await waitUntil { !f.coordinator.isBusy }
        XCTAssertTrue(settled)
        XCTAssertEqual(f.updater.checkCount, 0)
        XCTAssertEqual(f.helper.registerCount, 1)
        XCTAssertTrue(f.helper.enabled)
        XCTAssertFalse(f.model.controller.updateBarrier)
        XCTAssertNil(f.defaults.object(forKey: "updatePendingBuild"))
    }

    func testUnrelatedCompletionAndLateInstallationCannotReleaseManualBarrier() async throws {
        let f = try makeFixture(build: "100", helperStatus: .enabled)
        defer { f.cleanupDefaults() }
        f.coordinator.check()
        let started = await waitUntil { f.updater.checkCount == 1 }
        XCTAssertTrue(started)
        f.coordinator.finishUpdateCycleForTesting(.updatesInBackground, error: nil)
        await f.coordinator.waitForUpdateCycleCleanupForTesting()
        XCTAssertTrue(f.model.controller.updateBarrier)
        XCTAssertEqual(f.helper.registerCount, 0)
        f.coordinator.finishUpdateCycleForTesting(error: nil)
        f.coordinator.commitInstallationForTesting()
        await f.coordinator.waitForUpdateCycleCleanupForTesting()
        XCTAssertTrue(f.model.controller.updateBarrier)
        XCTAssertFalse(f.model.controller.canStart)
        XCTAssertEqual(f.helper.registerCount, 0)
        XCTAssertEqual(f.defaults.string(forKey: "updatePendingBuild"), "100")
        XCTAssertTrue(f.defaults.bool(forKey: "updateRestoreHelper"))
    }

    func testCommittedInstallRetainsBarrierAndSameBuildRelaunchKeepsIt() async throws {
        let first = try makeFixture(build: "100", helperStatus: .enabled)
        defer { first.cleanupDefaults() }
        first.coordinator.check()
        let updateCheckStarted = await waitUntil { first.updater.checkCount == 1 }
        XCTAssertTrue(updateCheckStarted)
        XCTAssertTrue(first.model.controller.updateBarrier)

        first.coordinator.commitInstallationForTesting()
        first.coordinator.finishUpdateCycleForTesting(error: nil)
        await first.coordinator.waitForUpdateCycleCleanupForTesting()

        XCTAssertTrue(first.model.controller.updateBarrier)
        XCTAssertEqual(first.defaults.string(forKey: "updatePendingBuild"), "100")
        XCTAssertTrue(first.defaults.bool(forKey: "updateRestoreHelper"))
        XCTAssertEqual(first.helper.registerCount, 0)
        XCTAssertFalse(first.model.controller.canStart)

        let relaunchedModel = makeModel()
        let relaunchedUpdater = TestUpdater()
        let relaunched = UpdateCoordinator(testing: relaunchedModel, defaults: first.defaults, build: "100",
                                           updater: relaunchedUpdater, lidIsOpen: { true })
        XCTAssertTrue(relaunchedModel.controller.updateBarrier)
        await relaunched.reconcilePreviousUpdateForTesting()

        XCTAssertTrue(relaunchedModel.controller.updateBarrier)
        XCTAssertEqual(first.defaults.string(forKey: "updatePendingBuild"), "100")
        XCTAssertEqual(relaunchedUpdater.checkCount, 0)
        XCTAssertFalse(relaunchedModel.controller.canStart)
    }

    func testAutomaticCheckIsRejectedWithoutDisturbingActiveDisplaySession() async throws {
        let fixture = try makeFixture(build: "100")
        defer { fixture.cleanupDefaults() }
        await fixture.model.controller.start(mode: .display, duration: .seconds(600), policy: SafetyPolicy())
        XCTAssertEqual(fixture.model.controller.phase, .active)
        XCTAssertTrue(fixture.model.controller.hasSession)
        XCTAssertEqual(fixture.model.controller.assertions.display, .on)

        do {
            try fixture.coordinator.authorizeUpdateCheckForTesting(.updatesInBackground)
            XCTFail("Expected an automatic background update check to be deferred during an active session.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Turn LidPilot Off"))
        }
        fixture.coordinator.check()

        XCTAssertEqual(fixture.coordinator.status, "Turn LidPilot Off before checking for updates.")
        XCTAssertEqual(fixture.updater.checkCount, 0)
        XCTAssertEqual(fixture.helper.unregisterCount, 0)
        XCTAssertEqual(fixture.model.controller.phase, .active)
        XCTAssertEqual(fixture.model.controller.assertions.display, .on)
        XCTAssertFalse(fixture.model.controller.updateBarrier)
        XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
        XCTAssertEqual(fixture.model.transport.operations, [])

        await fixture.model.controller.stop()
        XCTAssertNoThrow(try fixture.coordinator.authorizeUpdateCheckForTesting(.updatesInBackground))
        XCTAssertEqual(fixture.model.controller.assertions, .off)
    }

    func testLidClosureDuringPreparationCancelsCheckAndRestoresHelper() async throws {
        let lid = TestUpdateLid()
        let fixture = try makeFixture(build: "100", helperStatus: .enabled, lidIsOpen: { lid.isOpen })
        defer { fixture.cleanupDefaults() }
        fixture.helper.afterUnregister = { lid.isOpen = false }

        fixture.coordinator.check()
        let cleaned = await waitUntil {
            fixture.helper.registerCount == 1 && !fixture.model.controller.updateBarrier
        }
        XCTAssertTrue(cleaned)
        XCTAssertEqual(fixture.updater.checkCount, 0)
        XCTAssertTrue(fixture.helper.enabled)
        XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
        XCTAssertNil(fixture.defaults.object(forKey: "updateRestoreHelper"))
        XCTAssertEqual(fixture.model.controller.phase, .off)
        XCTAssertEqual(fixture.model.controller.assertions, .off)
        XCTAssertTrue(fixture.coordinator.status.contains("Keep the lid open"))
        XCTAssertEqual(fixture.model.transport.operations, [.inspect, .inspect])
    }

    func testCommittedInstallCannotTerminateWithClosedLidAndResumesWhenOpen() async throws {
        let lid = TestUpdateLid()
        let fixture = try makeFixture(build: "100", helperStatus: .enabled, lidIsOpen: { lid.isOpen })
        defer { fixture.cleanupDefaults() }
        fixture.coordinator.check()
        let started = await waitUntil { fixture.updater.checkCount == 1 }
        XCTAssertTrue(started)
        fixture.coordinator.commitInstallationForTesting()
        XCTAssertTrue(fixture.coordinator.canTerminate)

        lid.isOpen = false
        XCTAssertFalse(fixture.coordinator.canTerminate)
        fixture.coordinator.finishUpdateCycleForTesting(error: URLError(.cancelled))
        await fixture.coordinator.waitForUpdateCycleCleanupForTesting()
        XCTAssertTrue(fixture.model.controller.updateBarrier)
        XCTAssertFalse(fixture.model.controller.canStart)
        XCTAssertEqual(fixture.helper.registerCount, 0)
        XCTAssertEqual(fixture.defaults.string(forKey: "updatePendingBuild"), "100")

        lid.isOpen = true
        XCTAssertTrue(fixture.coordinator.canTerminate)
        XCTAssertEqual(fixture.model.controller.assertions, .off)
    }

    func testFailedHelperRestorationAfterCancellationKeepsRepairHint() async throws {
        let fixture = try makeFixture(build: "100", helperStatus: .enabled,
                                      registrationResult: .notRegistered)
        defer { fixture.cleanupDefaults() }
        fixture.coordinator.check()
        let started = await waitUntil { fixture.updater.checkCount == 1 }
        XCTAssertTrue(started)
        fixture.coordinator.finishUpdateCycleForTesting(error: nil)
        await fixture.coordinator.waitForUpdateCycleCleanupForTesting()

        XCTAssertEqual(fixture.helper.registerCount, 1)
        XCTAssertFalse(fixture.helper.enabled)
        XCTAssertTrue(fixture.defaults.bool(forKey: "updateRestoreHelper"))
        XCTAssertNil(fixture.defaults.object(forKey: "updatePendingBuild"))
        XCTAssertFalse(fixture.model.controller.updateBarrier)
        XCTAssertEqual(fixture.model.controller.phase, .off)
        XCTAssertEqual(fixture.model.controller.assertions, .off)
        XCTAssertTrue(fixture.coordinator.status.contains("Approve or repair"))
        XCTAssertEqual(fixture.model.transport.operations, [.inspect])
    }

    private func makeFixture(build: String, pendingBuild: String? = nil, restoreHelper: Bool = false,
                             helperStatus: SMAppService.Status = .notRegistered,
                             registrationResult: SMAppService.Status = .enabled,
                             unregisterError: (any Error)? = nil,
                             updateMethod: UpdateMethod = .sparkle,
                             lidIsOpen: @escaping @MainActor () -> Bool = { true }) throws -> Fixture {
        let suite = "com.lidpilot.UpdateCoordinatorTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            throw UpdateTestFailure.defaultsUnavailable
        }
        defaults.removePersistentDomain(forName: suite)
        if let pendingBuild { defaults.set(pendingBuild, forKey: "updatePendingBuild") }
        if restoreHelper { defaults.set(true, forKey: "updateRestoreHelper") }

        let helper = TestUpdateHelper(status: helperStatus, registrationResult: registrationResult,
                                     unregisterError: unregisterError)
        let model = makeModel(helper: helper, updateMethod: updateMethod)
        let updater = TestUpdater()
        let coordinator = UpdateCoordinator(testing: model, defaults: defaults, build: build,
                                            updater: updater, lidIsOpen: lidIsOpen)
        return Fixture(suite: suite, defaults: defaults, model: model, helper: helper,
                       updater: updater, coordinator: coordinator)
    }

    private func makeModel(helper: TestUpdateHelper = TestUpdateHelper(),
                           updateMethod: UpdateMethod = .sparkle) -> TestUpdateModel {
        let (controller, transport) = makeTestSession()
        return TestUpdateModel(controller: controller, helper: helper, transport: transport,
                               updateMethod: updateMethod)
    }

    private func waitUntil(_ predicate: @MainActor () -> Bool, attempts: Int = 200) async -> Bool {
        for _ in 0..<attempts {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return predicate()
    }
}

@MainActor private struct Fixture {
    let suite: String
    let defaults: UserDefaults
    let model: TestUpdateModel
    let helper: TestUpdateHelper
    let updater: TestUpdater
    let coordinator: UpdateCoordinator

    func cleanupDefaults() {
        defaults.removePersistentDomain(forName: suite)
    }
}

@MainActor private final class TestUpdateModel: UpdateCoordinatorModel {
    let controller: SessionController
    let helper: TestUpdateHelper
    let transport: TestUpdateTransport
    var onboardingComplete = true
    var updateMethod: UpdateMethod
    private(set) var offEventCount = 0

    var updateHelper: any UpdateCoordinatorHelper { helper }

    init(controller: SessionController, helper: TestUpdateHelper, transport: TestUpdateTransport,
         updateMethod: UpdateMethod) {
        self.controller = controller
        self.helper = helper
        self.transport = transport
        self.updateMethod = updateMethod
        controller.onEvent = { [weak self] phase, _ in
            if phase == .off { self?.offEventCount += 1 }
        }
    }

    func refreshHelper() {
        controller.helperAvailable = helper.enabled
    }
}

@MainActor private final class TestUpdateHelper: UpdateCoordinatorHelper {
    var afterUnregister: (@MainActor () -> Void)?
    let signed = true
    var status: SMAppService.Status
    let registrationResult: SMAppService.Status
    let unregisterError: (any Error)?
    private(set) var registerCount = 0
    private(set) var unregisterCount = 0

    var enabled: Bool { status == .enabled }

    init(status: SMAppService.Status = .notRegistered,
         registrationResult: SMAppService.Status = .enabled,
         unregisterError: (any Error)? = nil) {
        self.status = status
        self.registrationResult = registrationResult
        self.unregisterError = unregisterError
    }

    func register() {
        registerCount += 1
        status = registrationResult
    }

    func unregister(expecting confirmedStatus: SMAppService.Status) async throws {
        XCTAssertEqual(confirmedStatus, status)
        unregisterCount += 1
        if let unregisterError { throw unregisterError }
        status = .notRegistered
        afterUnregister?()
    }
}

@MainActor private final class TestUpdateLid {
    var isOpen = true
}

@MainActor private final class TestUpdater: UpdateCoordinatorTestUpdater {
    var canCheckForUpdates = true
    var sessionInProgress = false
    var automaticallyChecksForUpdates = true
    private(set) var checkCount = 0

    func checkForUpdates() { checkCount += 1 }
}

@MainActor func makeTestSession(recoveryHint: Bool = false) -> (SessionController, TestUpdateTransport) {
    let stamp = ClockSample(continuousSeconds: 10, wallDate: Date(timeIntervalSince1970: 1_700_000_000), bootID: "test-boot")
    let sample = PowerSnapshot(sampledAt: stamp, lid: .open, power: .external, thermal: .nominal,
                               lowPowerMode: false, externalDisplayCount: 0, sleepDisabled: .off)
    let transport = TestUpdateTransport()
    let controller = SessionController(clock: FixedUpdateClock(sample: stamp),
                                       sampler: FixedUpdateSampler(sample: sample),
                                       power: TestUpdateAssertions(), helper: transport, recoveryHint: recoveryHint)
    return (controller, transport)
}

private struct FixedUpdateClock: RuntimeClock {
    let sample: ClockSample
    func now() -> ClockSample { sample }
}

private struct FixedUpdateSampler: PowerSampling {
    let sample: PowerSnapshot
    func sample(flag: FlagState) -> PowerSnapshot {
        PowerSnapshot(sampledAt: sample.sampledAt, lid: sample.lid, power: sample.power,
                      batteryPercent: sample.batteryPercent, thermal: sample.thermal,
                      lowPowerMode: sample.lowPowerMode, externalDisplayCount: sample.externalDisplayCount,
                      sleepDisabled: flag)
    }
}

@MainActor private final class TestUpdateAssertions: PowerAssertions {
    private(set) var state = AssertionState.off
    func apply(system: Bool, display: Bool, timeout: Double, displayTimeout: Double) throws -> AssertionState {
        state = AssertionState(system: system ? .on : .off, display: display ? .on : .off)
        return state
    }
    func release() throws -> AssertionState {
        state = .off
        return state
    }
    func observed() -> AssertionState { state }
    func sleep() throws { XCTFail("Update tests must never request system sleep.") }
}

@MainActor final class TestUpdateTransport: HelperTransport {
    var build = "100"
    var failInspect = false
    var onInspect: (() -> Void)?
    private(set) var operations: [WireOperation] = []
    func send(_ request: WireRequest) async throws -> WireReply {
        operations.append(request.operation)
        guard request.operation == .inspect else {
            XCTFail("An update must never mutate a lease")
            throw RuntimeFailure.unavailable("Unexpected helper operation.")
        }
        onInspect?()
        if failInspect { throw RuntimeFailure.unavailable("Helper unavailable.") }
        return WireReply(helperBuild: build, flag: .off, success: true)
    }
    func disconnect() {}
}

private enum UpdateTestFailure: LocalizedError {
    case defaultsUnavailable
    case unregister

    var errorDescription: String? {
        switch self {
        case .defaultsUnavailable: "Could not create an isolated defaults suite."
        case .unregister: "scripted unregister failure"
        }
    }
}
