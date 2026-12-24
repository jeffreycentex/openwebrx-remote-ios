import Foundation

/// Demodulators the app offers. Raw values are OpenWebRX+ modulation IDs.
public enum OwrxMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case am, sam, lsb, usb, cw, nfm, wfm, bcfm, hdr
    case dmr, ysf, dstar, nxdn, p25, m17

    public var id: String { rawValue }

    public static let analog: [OwrxMode] = [.am, .sam, .lsb, .usb, .cw, .nfm, .wfm, .bcfm, .hdr]
    /// Shown only when the server advertises them.
    public static let digitalVoice: [OwrxMode] = [.dmr, .ysf, .dstar, .nxdn, .p25, .m17]

    public var label: String { rawValue.uppercased() }
    public var isDigitalVoice: Bool { Self.digitalVoice.contains(self) }
    /// The server decides when to open the audio; squelch doesn't apply.
    public var hasSquelch: Bool { !isDigitalVoice && self != .hdr }

    /// Default passband in Hz, from OpenWebRX+ `owrx/modes.py`.
    public var defaultPassband: Passband {
        switch self {
        case .am, .sam, .nfm: Passband(low: -4000, high: 4000)
        case .lsb: Passband(low: -2750, high: -150)
        case .usb: Passband(low: 150, high: 2750)
        case .cw: Passband(low: 700, high: 900)
        case .wfm, .bcfm: Passband(low: -75_000, high: 75_000)
        case .hdr: Passband(low: -200_000, high: 200_000)
        case .dmr, .ysf, .p25, .m17: Passband(low: -6250, high: 6250)
        case .dstar, .nxdn: Passband(low: -3250, high: 3250)
        }
    }

    /// Bandwidths the user can choose, or nil when the mode fixes it.
    public var bandwidthRange: (range: ClosedRange<Int>, step: Int)? {
        switch self {
        case .cw: (50...1000, 50)
        case .lsb, .usb: (500...6000, 100)
        case .am, .sam, .nfm: (2000...20_000, 500)
        case .wfm, .bcfm: (50_000...250_000, 10_000)
        case .dmr, .ysf, .dstar, .nxdn, .p25, .m17: (3000...16_000, 500)
        case .hdr: nil
        }
    }

    /// Passband edges for a total width.
    public func passband(width: Int) -> Passband {
        let w = min(max(width, 50), 400_000)
        switch self {
        case .usb: return Passband(low: 150, high: 150 + w)
        case .lsb: return Passband(low: -(150 + w), high: -150)
        case .cw:
            let half = max(25, w / 2)
            return Passband(low: max(50, 800 - half), high: 800 + half)
        default: return Passband(low: -(w / 2), high: w / 2)
        }
    }

    private static let aliases: [String: OwrxMode] = [
        "fm": .nfm, "fmn": .nfm, "nnfm": .nfm, "amn": .am, "amw": .am, "ams": .sam,
        "pktusb": .usb, "pktlsb": .lsb, "usbd": .usb, "lsbd": .lsb, "pktam": .am,
        "pktfm": .nfm, "cwr": .cw, "d-star": .dstar, "c4fm": .ysf,
        "hd": .hdr, "hdradio": .hdr, "hd radio": .hdr, "nrsc5": .hdr,
    ]

    /// Reads a mode name or a common alias, ignoring case.
    public init?(name: String) {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let mode = Self.aliases[key] ?? OwrxMode(rawValue: key) { self = mode } else { return nil }
    }
}

/// Message decoders that run on the receiver, on top of a mode. Raw values are
/// OpenWebRX+ modulation IDs.
public enum PacketDecoder: String, Codable, Sendable, CaseIterable, Identifiable {
    case aprs = "packet", acars, vdl2, meshtastic, meshcore

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .aprs: "APRS"
        case .acars, .vdl2: rawValue.uppercased()
        case .meshtastic: "Meshtastic"
        case .meshcore: "MeshCore"
        }
    }
    /// Works on the raw signal: the server uses its "empty" mode, without audio or a passband.
    public var isRaw: Bool { self == .meshtastic || self == .meshcore }
    public var mode: OwrxMode { self == .acars ? .am : .nfm }

    /// What the decoder needs, from OpenWebRX+ `owrx/modes.py`; nil keeps the mode's own.
    var passband: Passband? {
        switch self {
        case .aprs: nil
        case .acars: Passband(low: -6000, high: 6000)
        case .vdl2: Passband(low: -12_500, high: 12_500)
        // Only to show the channel's width; these aren't sent.
        case .meshtastic: Passband(low: -125_000, high: 125_000)
        case .meshcore: Passband(low: -31_250, high: 31_250)
        }
    }

    /// Common channels in the US, busiest first.
    public var channels: [Int] {
        switch self {
        case .aprs: [144_390_000]
        case .acars: [131_550_000, 130_025_000, 129_125_000, 130_425_000, 130_450_000]
        case .vdl2: [136_650_000, 136_975_000, 136_700_000, 136_800_000]
        // LongFast, the default.
        case .meshtastic: [906_875_000]
        case .meshcore: [910_525_000]
        }
    }
}

/// Passband edges in Hz relative to the carrier.
public struct Passband: Codable, Sendable, Equatable {
    public var low: Int
    public var high: Int
    public init(low: Int, high: Int) { self.low = low; self.high = high }
    public var width: Int { max(0, high - low) }
}
