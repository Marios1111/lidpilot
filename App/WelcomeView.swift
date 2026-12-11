import SwiftUI
import LidPilotCore

struct WelcomeView: View {
    @Bindable var model: AppModel
    var onDismiss: (() -> Void)?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 8) {
                PilotMark(size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to LidPilot").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text("LidPilot starts off. Choose a mode and duration in the menu bar, then start a session.")
                        .foregroundStyle(.supportingText).fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 15) {
                ForEach(Mode.allCases, id: \.self) { mode in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: mode.symbol)
                            .font(.system(size: 17, weight: .medium)).foregroundStyle(Color.accentColor)
                            .frame(width: 32, height: 24).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(mode.title).font(.body.weight(.semibold))
                            Text(mode.detail(keepDisplayAwake: model.keepsDesktopAvailable))
                                .foregroundStyle(.supportingText).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 10) {
                note("lock.shield", "Follow Lid and Keep Mac Running need helper approval in Settings. Keep Screen On works without it.")
                note("lock.open", "Prevent automatic lock may keep the display on during a session. It never unlocks your Mac.")
                note("thermometer.medium", "Keep your Mac ventilated. Battery and thermal limits can pause a session until you restart it.")
            }
            .padding(.horizontal, 16)

            HStack {
                Text("No account or analytics.").font(.caption).foregroundStyle(.supportingText)
                Spacer()
                Button("Got It") {
                    model.onboardingComplete = true
                    onDismiss?()
                }
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
        }
        .padding(26).frame(width: 520).fixedSize(horizontal: false, vertical: true)
        .background {
            if reduceTransparency { Color(nsColor: .windowBackgroundColor) }
            else { Rectangle().fill(.regularMaterial) }
        }
    }

    private func note(_ icon: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 32).accessibilityHidden(true)
            Text(detail).fixedSize(horizontal: false, vertical: true)
        }.font(.subheadline)
    }
}
