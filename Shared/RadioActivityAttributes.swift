import ActivityKit
import Foundation

/// Live Activity data, shared by the app (which starts and updates the
/// activity) and the OwrxRemoteWidgets extension (which draws it). Compiled
/// into both targets; keep it free of app-only types.
///
/// The encoded `ContentState` must stay small (ActivityKit limits the
/// payload to 4 KB), so it carries display text, not models.
struct RadioActivityAttributes: ActivityAttributes, Sendable {
    /// Set when the activity starts; fixed for its lifetime.
    var receiverName: String

    struct ContentState: Codable, Hashable, Sendable {
        /// e.g. "162.550000" (MHz).
        var frequencyText: String
        /// e.g. "AM", "USB".
        var modeText: String
        /// e.g. "Connected", "Reconnecting in 5 s (attempt 2)".
        var statusText: String
        /// e.g. "-49 dB", "—".
        var sMeterLabel: String
        /// 0...1 position on the S-meter bar.
        var sMeterFraction: Double
        var isRecording: Bool
        /// When the current recording started (for a live elapsed timer).
        var recordingStartedAt: Date?
        /// When the next reconnect attempt starts , if known. The widget counts down to it, so
        /// the app doesn't have to send a new status text every second.
        var reconnectAt: Date?

        init(
            frequencyText: String,
            modeText: String,
            statusText: String,
            sMeterLabel: String,
            sMeterFraction: Double,
            isRecording: Bool,
            recordingStartedAt: Date? = nil,
            reconnectAt: Date? = nil
        ) {
            self.frequencyText = frequencyText
            self.modeText = modeText
            self.statusText = statusText
            self.sMeterLabel = sMeterLabel
            self.sMeterFraction = sMeterFraction
            self.isRecording = isRecording
            self.recordingStartedAt = recordingStartedAt
            self.reconnectAt = reconnectAt
        }
    }
}
