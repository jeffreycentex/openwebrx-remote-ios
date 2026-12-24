import AVKit
import SwiftUI

/// Volume slider with the system audio-route picker (speaker, Bluetooth, …).
struct VolumeSlider: View {
    @Environment(RadioController.self) private var radio

    var body: some View {
        @Bindable var bindable = radio
        HStack(spacing: 8) {
            Image(systemName: "speaker.wave.2.fill")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Slider(value: $bindable.volume, in: 0...1) {
                Text("Volume")
            }
            RoutePicker()
                .frame(width: 32, height: 32)
                .accessibilityLabel("Audio output")
        }
    }
}

/// `AVRoutePickerView` wrapped for SwiftUI.
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = .secondaryLabel
        view.activeTintColor = .tintColor
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
