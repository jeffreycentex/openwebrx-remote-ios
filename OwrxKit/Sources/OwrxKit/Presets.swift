import Foundation

public struct Preset: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var frequencyHz: Int
    /// nil keeps the current mode.
    public var mode: OwrxMode?
    public init(id: UUID = UUID(), name: String, frequencyHz: Int, mode: OwrxMode? = nil) {
        self.id = id; self.name = name; self.frequencyHz = frequencyHz; self.mode = mode
    }
}

/// The desktop client's `quicktune.txt`: `name, MHz[, mode]` per line.
public enum PresetFile {
    public static let maxPresets = 30
    public static let maxNameLength = 10

    /// NOAA Weather Radio and FRS/GMRS. Leaves out the desktop client's FRS 8-14:
    /// they are 467 MHz simplex channels, outside the usual FRS/GMRS profile.
    public static var defaults: [Preset] {
        func list(_ name: (Int) -> String, _ first: Int, _ khz: [Double]) -> [Preset] {
            khz.enumerated().map { Preset(name: name(first + $0), frequencyHz: Int(($1 * 1000).rounded()), mode: .nfm) }
        }
        return list({ "WX\($0)" }, 1, [162_400, 162_425, 162_450, 162_475, 162_500, 162_525, 162_550])
            + list({ "FRS/GMRS \($0)" }, 1, (0..<7).map { 462_562.5 + Double($0) * 25 })
            + list({ "GMRS \($0)" }, 15, (0..<8).map { 462_550 + Double($0) * 25 })
    }

    public static func parse(_ text: String) -> (presets: [Preset], warnings: [String]) {
        var presets: [Preset] = []
        var warnings: [String] = []
        var extra = 0
        let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        for (index, raw) in body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let parts = line.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 2, !parts[0].isEmpty, let mhz = Double(parts[1]), mhz.isFinite,
                  mhz >= 0.001, mhz <= 2000 else {
                warnings.append("Line \(index + 1): expected a name and a frequency in MHz.")
                continue
            }
            var mode: OwrxMode?
            if parts.count >= 3, !parts[2].isEmpty {
                mode = OwrxMode(name: parts[2])
                if mode == nil {
                    warnings.append("Line \(index + 1): unknown mode “\(parts[2])”.")
                    continue
                }
            }
            guard presets.count < maxPresets else { extra += 1; continue }
            presets.append(Preset(name: String(parts[0].prefix(maxNameLength)),
                                  frequencyHz: Int((mhz * 1e6).rounded()), mode: mode))
        }
        if extra > 0 { warnings.append("Only the first \(maxPresets) presets were kept.") }
        return (presets, warnings)
    }

    public static func format(_ presets: [Preset]) -> String {
        "# OpenWebRX+ Remote quick-tune buttons: name, frequency in MHz[, mode]\n" + presets.map { p in
            let name = p.name.replacingOccurrences(of: ",", with: " ").split(whereSeparator: \.isNewline).joined(separator: " ")
            return "\(name), \(FrequencyText.mhz(p.frequencyHz))" + (p.mode.map { ", \($0.label)" } ?? "") + "\n"
        }.joined()
    }
}
