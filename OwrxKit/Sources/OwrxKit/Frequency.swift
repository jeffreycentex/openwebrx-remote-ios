import Foundation

public enum FrequencyText {
    public static let validHz = 1_000...2_000_000_000

    /// "100.300000": always six decimals.
    public static func full(_ hz: Int) -> String {
        "\(hz / 1_000_000).\(pad(abs(hz % 1_000_000), 6))"
    }

    /// "100.3", "7.074": no trailing zeros.
    public static func mhz(_ hz: Int) -> String {
        var text = full(hz)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Reads MHz by default, or a number with a Hz / kHz / MHz suffix. A bare
    /// number too large for MHz ("7074") is taken as kHz.
    public static func parse(_ text: String) -> Int? {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var scale: Double?
        for (suffix, value) in [("mhz", 1e6), ("khz", 1e3), ("hz", 1.0)] where body.hasSuffix(suffix) {
            body.removeLast(suffix.count)
            scale = value
            break
        }
        body = body.trimmingCharacters(in: .whitespaces)
        // A lone comma is a decimal separator in many locales.
        if !body.contains("."), body.filter({ $0 == "," }).count == 1 {
            body = body.replacingOccurrences(of: ",", with: ".")
        }
        body = body.replacingOccurrences(of: ",", with: "")
        guard !body.isEmpty, body.allSatisfy({ "0123456789.".contains($0) }), let number = Double(body) else { return nil }
        let hz = (number * (scale ?? (number > 2000 ? 1e3 : 1e6))).rounded()
        guard hz >= Double(validHz.lowerBound), hz <= Double(validHz.upperBound) else { return nil }
        return Int(hz)
    }

    /// The next multiple of `step` above or below `hz`.
    public static func step(_ hz: Int, by step: Int, up: Bool) -> Int {
        let next = up ? (hz / step) * step + step : ((hz + step - 1) / step) * step - step
        return min(max(next, validHz.lowerBound), validHz.upperBound)
    }

    public static func snap(_ hz: Double, to step: Int) -> Int {
        Int((hz / Double(step)).rounded()) * step
    }

    static func pad(_ value: Int, _ width: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, width - text.count)) + text
    }
}

public enum TuningStep: Int, Codable, Sendable, CaseIterable, Identifiable {
    case hz10 = 10, hz100 = 100, hz500 = 500, khz1 = 1000, khz5 = 5000, khz6_25 = 6250, khz9 = 9000
    case khz10 = 10_000, khz12_5 = 12_500, khz25 = 25_000, khz50 = 50_000
    case khz100 = 100_000, khz200 = 200_000, mhz1 = 1_000_000

    public var id: Int { rawValue }
    public var label: String {
        switch rawValue {
        case ..<1000: "\(rawValue) Hz"
        case ..<1_000_000: "\((Double(rawValue) / 1000).formatted(.number.locale(Locale(identifier: "en_US")))) kHz"
        default: "\((Double(rawValue) / 1e6).formatted(.number.locale(Locale(identifier: "en_US")))) MHz"
        }
    }
}
