import OwrxKit
import SwiftUI

@main
struct OwrxRemoteApp: App {
    @State private var radio = RadioController()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ListenView()
                .environment(radio)
                .themed(radio.theme)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    radio.sceneActivityChanged(isActive: phase == .active, isBackground: phase == .background)
                }
                #if DEBUG
                .task { await LaunchOptions.apply(to: radio) }
                #endif
        }
    }
}

#if DEBUG
/// For simulator checks: `-OwrxAddress host:port [-OwrxFrequency MHz]
/// [-OwrxMode nfm]` connects at launch. Debug builds only.
private enum LaunchOptions {
    @MainActor static func apply(to radio: RadioController) async {
        let arguments = UserDefaults.standard
        guard let address = arguments.string(forKey: "OwrxAddress") else { return }
        radio.address = address
        if let hz = arguments.string(forKey: "OwrxFrequency").flatMap(FrequencyText.parse) {
            radio.tune(hz: hz, mode: arguments.string(forKey: "OwrxMode").flatMap(OwrxMode.init(name:)))
        }
        await radio.connect()
    }
}
#endif
