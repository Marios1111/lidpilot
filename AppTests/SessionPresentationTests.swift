import Foundation
import XCTest
import LidPilotCore
import LidPilotRuntime

@MainActor final class SessionPresentationTests: XCTestCase {
    func testRenewalHistoryKeepsChangedResultsFailuresAndInterveningEvents() {
        let history = DiagnosticsStore(persist: false)
        func check() { history.record(.starting, "Check", workloadRenewal: true) }
        func messages() -> [String] { history.recentEntries().map(\.message) }
        history.record(.starting, "Check")
        history.record(.active, "Screen on")
        check()
        history.record(.active, "Screen on")
        XCTAssertEqual(messages(), ["Check", "Screen on"])
        check()
        history.record(.active, "Screen dimmed")
        XCTAssertEqual(messages(), ["Check", "Screen on", "Check", "Screen dimmed"])
        check()
        history.record(.active, "Another task ended")
        history.record(.active, "Screen dimmed")
        XCTAssertEqual(messages().suffix(3), ["Check", "Another task ended", "Screen dimmed"])

        history.record(.starting, "Check")
        history.record(.active, "Screen dimmed")
        check()
        history.record(.stopping, "Releasing")
        history.record(.recovery, "Cleanup needs attention")
        XCTAssertEqual(messages().suffix(5), ["Check", "Screen dimmed", "Check", "Releasing", "Cleanup needs attention"])
        history.clear()
        check()
        history.record(.active, "Screen dimmed")
        XCTAssertEqual(messages(), ["Check", "Screen dimmed"])
        check()
        history.clear()
        history.record(.paused, "Battery cutoff")
        XCTAssertEqual(messages(), ["Battery cutoff"])
    }

    func testCancellingInvalidShortcutKeepsThePreviousBinding() throws {
        let suite = "com.lidpilot.CancelShortcut.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shortcuts = GlobalShortcuts(defaults: defaults, enabled: false) { _ in }
        XCTAssertTrue(shortcuts.setShortcut(for: .openPanel, keyCode: 49, modifiers: [.command, .option], keyLabel: " "))
        XCTAssertFalse(shortcuts.setShortcut(for: .openPanel, keyCode: 6, modifiers: [], keyLabel: "z"))
        XCTAssertNotNil(shortcuts.error)
        shortcuts.clearInputError()
        XCTAssertNil(shortcuts.error)
        XCTAssertEqual(shortcuts.shortcut(for: .openPanel)?.label, "⌘⌥Space")
    }

    func testSpecialShortcutKeysHaveReadableAndSpokenNamesAfterReload() throws {
        let suite = "com.lidpilot.ShortcutNames.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shortcuts = GlobalShortcuts(defaults: defaults, enabled: false) { _ in }
        XCTAssertTrue(shortcuts.setShortcut(for: .openPanel, keyCode: 49, modifiers: [.command, .option], keyLabel: " "))
        let saved = GlobalShortcuts(defaults: defaults, enabled: false) { _ in }
        let binding = try XCTUnwrap(saved.shortcut(for: .openPanel))
        XCTAssertEqual(binding.label, "⌘⌥Space")
        XCTAssertEqual(binding.spokenLabel, "Command Option Space")
        XCTAssertEqual(ShortcutBinding.keyName(for: 49, characters: "Key 49"), "Space")
        XCTAssertEqual(ShortcutBinding.keyName(for: 36, characters: "\r"), "Return")
        XCTAssertEqual(ShortcutBinding.keyName(for: 123, characters: "\u{F702}"), "Left Arrow")
        XCTAssertEqual(ShortcutBinding.keyName(for: 122, characters: nil), "F1")
        XCTAssertEqual(ShortcutBinding.keyName(for: 0, characters: "a"), "A")
        XCTAssertEqual(ShortcutBinding.keyName(for: 0, characters: "α"), "Α")
    }

    func testExternalManualSessionOverridesPreferenceOnlyWhileRunning() async {
        let (controller, _) = makeTestSession()
        func panel() -> SessionPresentation {
            SessionPresentation(controller: controller, preference: .closed, helperReady: false)
        }
        XCTAssertEqual(panel().primary, .setUpHelper)
        XCTAssertNil(panel().active)
        await controller.start(mode: .display, duration: .seconds(45), policy: SafetyPolicy())
        XCTAssertEqual(panel().selection, .display)
        XCTAssertEqual(panel().active, .display)
        XCTAssertEqual(panel().primary, .turnOff)
        XCTAssertNil(panel().additional)
        await controller.stop()
        XCTAssertEqual(panel().selection, .closed)
        XCTAssertNil(panel().active)
    }

    func testArmedTasksKeepStopAvailableWhenManualModeNeedsApproval() throws {
        let (controller, _) = makeTestSession()
        try controller.armWorkloads()
        let panel = SessionPresentation(controller: controller, preference: .smart, helperReady: false)
        XCTAssertNil(panel.active)
        XCTAssertEqual(panel.primary, .turnOffAll)
        XCTAssertEqual(panel.additional, .setUpHelper)
        let display = SessionPresentation(controller: controller, preference: .display, helperReady: false)
        XCTAssertEqual(display.additional, .addManual)
    }

    func testUnverifiedHelperStillAllowsDisplayButRecoveryBlocksIt() async {
        let (controller, transport) = makeTestSession()
        transport.failInspect = true
        controller.helperAvailable = true
        await controller.refreshWhileOff()
        XCTAssertEqual(controller.phase, .unverified)
        XCTAssertEqual(SessionPresentation(controller: controller, preference: .smart, helperReady: true).primary, .checkHelper)
        XCTAssertEqual(SessionPresentation(controller: controller, preference: .display, helperReady: true).primary, .start)
        let (recovering, _) = makeTestSession(recoveryHint: true)
        XCTAssertEqual(SessionPresentation(controller: recovering, preference: .display, helperReady: true).primary, .recovery)
    }

    func testRelaunchNeverExtendsAnAbsoluteEndTime() {
        let now = Date(timeIntervalSinceReferenceDate: 750_000_000)
        let until = DurationChoice.until
        let future = now.addingTimeInterval(420)
        let expired = now.addingTimeInterval(-30)
        XCTAssertEqual(until.initialEndDate(saved: future, now: now), future)
        XCTAssertEqual(until.initialEndDate(saved: expired, now: now), expired)
        for date in [nil, expired, Date(timeIntervalSinceReferenceDate: .infinity)] {
            let restored = until.initialEndDate(saved: date, now: now)
            XCTAssertNotNil(until.problem(minutes: 90, end: restored, now: now))
        }
        XCTAssertEqual(DurationChoice.hour.initialEndDate(saved: expired, now: now), now.addingTimeInterval(3600))
    }

    func testCannotStartWithInvalidMinutesOrAStaleEndTime() {
        let now = Date()
        for value in [0, -1, 10_081] {
            XCTAssertNotNil(DurationChoice.custom.problem(minutes: value, end: now))
        }
        for value in [1, 10_080] {
            XCTAssertNil(DurationChoice.custom.problem(minutes: value, end: now))
        }
        XCTAssertNotNil(DurationChoice.until.problem(minutes: 1, end: now, now: now))
        XCTAssertNil(DurationChoice.until.problem(minutes: 1, end: now.addingTimeInterval(60), now: now))
        XCTAssertNil(DurationChoice.hour.problem(minutes: 0, end: now))
    }
}
