import AVKit
import SwiftUI

/// Volume slider with the system audio-route picker (speaker, Bluetooth, …).
struct VolumeSlider: View {
    var isCompact = false

    @Environment(RadioController.self) private var radio

    var body: some View {
        @Bindable var bindable = radio
        let pickerSize: CGFloat = isCompact ? 30 : 36
        HStack(spacing: isCompact ? 8 : 12) {
            Image(systemName: "speaker.fill")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Slider(value: $bindable.volume, in: 0...1) {
                Text("Volume")
            }
            Image(systemName: "speaker.wave.3.fill")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            RoutePicker()
                .frame(width: pickerSize, height: pickerSize)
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
