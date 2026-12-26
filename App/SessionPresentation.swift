import Foundation
import SwiftUI
import LidPilotCore
import LidPilotRuntime

/// The manual choice, combined protection and pending action can all differ.
struct SessionPresentation {
    enum Action: Equatable {
        case start, addManual, turnOff, turnOffAll, setUpHelper, checkHelper, recovery, stopping, updating

        var title: String {
            switch self {
            case .start: "Start Session"
            case .addManual: "Add Manual Session"
            case .turnOff: "Turn Off"
            case .turnOffAll: "Turn Off All Requests"
            case .setUpHelper: "Set Up Closed-Lid Support"
            case .checkHelper: "Check Helper Status"
            case .recovery: "Open Recovery"
            case .stopping: "Turning Off…"
            case .updating: "Update in Progress"
            }
        }

        var symbol: String {
            switch self {
            case .start, .addManual: "play.fill"
            case .turnOff, .turnOffAll, .stopping: "stop.fill"
            case .setUpHelper, .checkHelper: "lock.shield"
            case .recovery, .updating: "arrow.clockwise"
            }
        }
    }

    let selection: Mode
    let active: Mode?
    let primary: Action
    let additional: Action?

    @MainActor init(controller: SessionController, preference: Mode, helperReady: Bool) {
        selection = controller.manualMode ?? preference
        active = controller.phase == .active ? controller.effectiveMode : nil
        let needsHelper = selection.needsHelper && (!helperReady || controller.phase == .unverified)
        let setup: Action = controller.phase == .unverified ? .checkHelper : .setUpHelper
        if controller.updateBarrier {
            primary = .updating
        } else if controller.phase == .stopping || controller.helperChangeInProgress {
            primary = .stopping
        } else if controller.phase == .recovery {
            primary = .recovery
        } else if controller.integrationsArmed || controller.hasSession {
            let hasTasks = controller.integrationsArmed || !controller.workloads.records.isEmpty
            primary = hasTasks ? .turnOffAll : .turnOff
            if controller.manualMode == nil, controller.phase != .starting {
                additional = needsHelper ? setup : .addManual
                return
            }
        } else {
            primary = needsHelper ? setup : .start
        }
        additional = nil
    }
}

extension DurationChoice {
    static let minuteRange = 1...10_080
    func problem(minutes: Int, end: Date, now: Date = Date()) -> String? {
        switch self {
        case .custom where !Self.minuteRange.contains(minutes): "Enter 1 to 10,080 minutes."
        case .until where end <= now: "Choose an end time in the future."
        default: nil
        }
    }
}

extension AppModel {
    var durationProblem: String? { duration.problem(minutes: customMinutes, end: untilDate) }
    var presentation: SessionPresentation {
        SessionPresentation(controller: controller, preference: selectedMode, helperReady: closedLidReady)
    }
}

extension ShapeStyle where Self == Color {
    /// Small instructions need more contrast than the native secondary label on tinted rows.
    static var supportingText: Color { Color.primary.opacity(0.82) }
}
