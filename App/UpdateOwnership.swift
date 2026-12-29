import Foundation
import Observation

enum UpdateMethod: String, CaseIterable, Identifiable {
    case sparkle
    case homebrew
    case manual

    var id: Self { self }

    var title: String {
        switch self {
        case .sparkle: "Sparkle"
        case .homebrew: "Homebrew"
        case .manual: "Manual"
        }
    }
}

@MainActor @Observable final class UpdateOwnership {
    private static let methodKey = "update.ownership.method"

    private(set) var method: UpdateMethod
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Earlier versions stored only explicit choices. An inferred Homebrew
        // installation therefore adopts Sparkle without a preference migration.
        method = defaults.string(forKey: Self.methodKey).flatMap(UpdateMethod.init(rawValue:)) ?? .sparkle
    }

    func select(_ method: UpdateMethod) {
        self.method = method
        defaults.set(method.rawValue, forKey: Self.methodKey)
    }
}
