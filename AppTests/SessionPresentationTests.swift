import Foundation
import XCTest
import LidPilotCore
import LidPilotRuntime

@MainActor final class SessionPresentationTests: XCTestCase {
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
        let (controller, _) = makeTestSession()
        controller.helperAvailable = true
        await controller.refreshWhileOff()
        XCTAssertEqual(controller.phase, .unverified)
        XCTAssertEqual(SessionPresentation(controller: controller, preference: .smart, helperReady: true).primary, .checkHelper)
        XCTAssertEqual(SessionPresentation(controller: controller, preference: .display, helperReady: true).primary, .start)
        let (recovering, _) = makeTestSession(recoveryHint: true)
        XCTAssertEqual(SessionPresentation(controller: recovering, preference: .display, helperReady: true).primary, .recovery)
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
