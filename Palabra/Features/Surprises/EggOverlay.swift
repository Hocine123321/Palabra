import SwiftUI
import UIKit

extension Notification.Name {
    /// Posted by `UIWindow` when the phone is shaken.
    static let deviceDidShake = Notification.Name("PalabraDeviceDidShake")
}

extension UIWindow {
    /// SwiftUI has no shake event: the window hears it and says so.
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        if motion == .motionShake { NotificationCenter.default.post(name: .deviceDidShake, object: nil) }
    }
}

/// What the hidden surprises share: how many times the phone was shaken this launch, and which burst of paper is
/// showing. See `EasterEggs` for the what and `docs/easter-eggs.md` for the list.
@MainActor
@Observable
final class EggCenter {
    /// Bumped for every burst; 0 = none yet. The overlay uses it as the identity of the confetti, so each one replays.
    private(set) var burst = 0
    private(set) var shakes = 0

    func fireConfetti() { burst += 1 }
    func registerShake() -> Int {
        shakes += 1
        return shakes
    }
}

extension AppEnvironment {
    /// Shows a surprise: its line in the status pill and, when it has one, the confetti.
    func play(_ reaction: EasterEggs.Reaction) {
        if reaction.confetti { eggs.fireConfetti() }
        resilience.post(.verbatim(reaction.text), duration: 5)
    }

    /// The phone was shaken: only on the Spanish tab, where the words are.
    func shaken() {
        guard EasterEggs.enabled, router.tab == .spanish else { return }
        play(EasterEggs.shake(count: eggs.registerShake()))
    }
}

/// Sits over the whole app: draws the confetti and listens for the shake. Never takes a touch.
struct EggOverlay: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        ZStack {
            if environment.eggs.burst > 0 {
                ConfettiBurst()
                    .id(environment.eggs.burst)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .sensoryFeedback(.success, trigger: environment.eggs.burst)
        .onReceive(NotificationCenter.default.publisher(for: .deviceDidShake)) { _ in environment.shaken() }
        // The system's "Undo Typing?" alert would otherwise answer a shake in the add bar.
        .onAppear { UIApplication.shared.applicationSupportsShakeToEdit = false }
    }
}
