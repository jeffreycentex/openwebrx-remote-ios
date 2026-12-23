import Foundation

/// Noise reduction runs on the server; the filters run on this device.
public struct DSPSettings: Sendable, Equatable, Codable {
    public var noiseReduction = false
    /// dB, as OpenWebRX+'s NR threshold.
    public var noiseThreshold = 0
    public var bandpassEnabled = false
    public var bandpassLowHz = 300.0
    public var bandpassHighHz = 2700.0
    public var notchEnabled = false
    public var notchHz = 1000.0
    public var notchWidthHz = 100.0
    public init() {}
}

public enum EQMath {
    /// AVAudioUnitEQ's bandwidth limits, in octaves.
    static let minimumOctaves = 0.05
    static let maximumOctaves = 5.0

    /// Bandwidth in octaves for a band of `widthHz` centred on `centerHz`:
    /// log2((c + w/2) / (c − w/2)), with w clamped so c − w/2 ≥ 1 Hz;
    /// result clamped to 0.05 ... 5.0 (AVAudioUnitEQ's limits).
    /// Non-finite input or a centre at or below 1 Hz gives the minimum.
    public static func octaves(centerHz: Double, widthHz: Double) -> Double {
        guard centerHz.isFinite, widthHz.isFinite, centerHz > 1 else {
            return minimumOctaves
        }
        let width = min(max(widthHz, 0), 2 * (centerHz - 1))
        let value = log2((centerHz + width / 2) / (centerHz - width / 2))
        guard value.isFinite else {
            return minimumOctaves
        }
        return min(max(value, minimumOctaves), maximumOctaves)
    }

    /// Clamps the local bandpass to 50 ... (sampleRate / 2 − 50) Hz with
    /// low < high − 100; returns (low, high). The edges end up at least
    /// 100 Hz apart: `low` is kept where possible and `high` moves up; at the
    /// top edge `low` moves down. A sample rate too low for that range (or
    /// non-finite) gives (50, 150).
    public static func clampedBandpass(lowHz: Double, highHz: Double, sampleRate: Double) -> (low: Double, high: Double) {
        let minimumEdge = 50.0
        let minimumGap = 100.0
        guard sampleRate.isFinite else {
            return (minimumEdge, minimumEdge + minimumGap)
        }
        let maximumEdge = sampleRate / 2 - 50
        guard maximumEdge - minimumEdge >= minimumGap else {
            return (minimumEdge, minimumEdge + minimumGap)
        }

        var low = lowHz.isFinite ? lowHz : minimumEdge
        var high = highHz.isFinite ? highHz : maximumEdge
        low = min(max(low, minimumEdge), maximumEdge - minimumGap)
        high = min(max(high, minimumEdge + minimumGap), maximumEdge)
        if high - low < minimumGap {
            high = low + minimumGap
            if high > maximumEdge {
                high = maximumEdge
                low = high - minimumGap
            }
        }
        return (low, high)
    }
}
