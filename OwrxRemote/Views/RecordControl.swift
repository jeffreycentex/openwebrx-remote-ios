import OwrxKit
import SwiftUI

/// Record, showing the elapsed time while recording, and the format menu.
struct RecordControl: View {
    @Environment(RadioController.self) private var radio
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            // recordedSeconds isn't observed; refresh twice a second.
            TimelineView(.animation(minimumInterval: 0.5, paused: !radio.isRecording)) { _ in
                let elapsed = Self.elapsed(radio.recordedSeconds)
                Button { radio.toggleRecording() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: radio.isRecording ? "stop.fill" : "record.circle")
                            .foregroundStyle(radio.isRecording ? .white : .red)
                        Text(radio.isRecording ? elapsed : "Record").monospacedDigit()
                    }
                }
                .buttonStyle(ChipStyle(isOn: radio.isRecording, onColor: .red))
                .disabled(!radio.isRecording && !radio.canRecord)
                .accessibilityLabel(radio.isRecording ? "Stop recording" : "Record")
                .accessibilityValue(radio.isRecording ? elapsed : "")
            }
            Menu {
                Picker("Recording format", selection: formatBinding) {
                    ForEach(RecordingFormat.allCases) { Text($0.label).tag($0) }
                }
            } label: {
                Text(radio.recordingFormat.fileExtension.uppercased())
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.accent)
                    .frame(minWidth: 32, minHeight: 32)
                    .contentShape(Rectangle())
            }
            .disabled(radio.isRecording)
            .opacity(radio.isRecording ? 0.5 : 1)
            .accessibilityLabel("Recording format, \(radio.recordingFormat.label)")
        }
    }

    private var formatBinding: Binding<RecordingFormat> {
        Binding(
            get: { radio.recordingFormat },
            set: { radio.recordingFormat = $0 }
        )
    }

    /// Elapsed "M:SS" / "H:MM:SS", rounded down (Countdown.text rounds up).
    static func elapsed(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
