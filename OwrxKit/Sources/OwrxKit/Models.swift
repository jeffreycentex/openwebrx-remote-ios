import Foundation

/// Everything `dspcontrol` needs to know about what we listen to.
public struct TuneState: Codable, Sendable, Equatable {
    public static let squelchOff = -150

    public var frequencyHz: Int
    public var mode: OwrxMode
    public var passband: Passband
    /// dB; -150 is off.
    public var squelch: Int
    /// Bit 0 = TS1, bit 1 = TS2.
    public var dmrFilter: Int
    /// HD Radio program, 0 = HD1.
    public var hdProgram: Int
    /// Change it with `setDecoder`, which also sets the mode it needs.
    public private(set) var decoder: PacketDecoder?

    public init(frequencyHz: Int = 100_300_000, mode: OwrxMode = .wfm, passband: Passband? = nil,
                squelch: Int = TuneState.squelchOff, dmrFilter: Int = 3, hdProgram: Int = 0) {
        self.frequencyHz = frequencyHz
        self.mode = mode
        self.passband = passband ?? mode.defaultPassband
        self.squelch = squelch
        self.dmrFilter = dmrFilter
        self.hdProgram = hdProgram
    }

    /// Squelch would starve a decoder of weak signals.
    public var hasSquelch: Bool { mode.hasSquelch && decoder == nil }

    public mutating func setMode(_ new: OwrxMode) {
        guard new != mode else { return }
        mode = new
        passband = new.defaultPassband
        hdProgram = 0
        decoder = nil
    }

    public mutating func setDecoder(_ new: PacketDecoder?) {
        guard new != decoder else { return }
        if decoder?.passband != nil { passband = mode.defaultPassband }
        if let new {
            setMode(new.mode)
            if let needed = new.passband { passband = needed }
        }
        decoder = new
    }
}

/// An inclusive frequency span in Hz.
public struct Span: Codable, Sendable, Equatable {
    public var low: Int
    public var high: Int
    public init(low: Int, high: Int) { self.low = low; self.high = high }
    public init(center: Int, rate: Int) { low = center - rate / 2; high = center + rate / 2 }
    public func contains(_ hz: Int) -> Bool { hz >= low && hz <= high }
    public var width: Int { high - low }
    /// Inside, but not in the outer 5%, where receivers' filters fade signals.
    func containsWell(_ hz: Int) -> Bool { hz >= low + width / 20 && hz <= high - width / 20 }
}

public struct Profile: Sendable, Equatable, Identifiable {
    /// `<sdr_id>|<profile_id>`
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }

    /// The span suggested by the name, such as "FM Broadcast 98-103" or
    /// "NOAA Weather". Used until the profile's real span has been seen.
    public var estimatedSpan: Span? {
        if let match = name.firstMatch(of: /(\d+(?:\.\d+)?)\s*[-–]\s*(\d+(?:\.\d+)?)/),
           let low = Double(match.1), let high = Double(match.2), high > low, high < 1_000_000 {
            // "AM Broadcast 530-1700" is in kHz, everything else in MHz.
            let lower = name.lowercased()
            let isKHz = lower.contains("khz")
                || (lower.contains(/\b(am|mw)\b/) && low >= 100 && high <= 1800)
            let scale = isKHz ? 1000.0 : 1_000_000.0
            return Span(low: Int(low * scale), high: Int(high * scale))
        }
        if name.localizedCaseInsensitiveContains("NOAA") {
            return Span(low: 162_400_000, high: 162_550_000)
        }
        if let match = name.firstMatch(of: /(\d+(?:\.\d+)?)\s*MHz/.ignoresCase()), let mhz = Double(match.1),
           mhz < 100_000 {
            return Span(low: Int((mhz - 1) * 1e6), high: Int((mhz + 1) * 1e6))
        }
        return nil
    }
}

public struct Bookmark: Sendable, Equatable, Identifiable {
    public let name: String
    public let frequencyHz: Int
    public let mode: OwrxMode?
    public let decoder: PacketDecoder?
    public var id: String { "\(frequencyHz)|\(name)" }
    public init(name: String, frequencyHz: Int, mode: OwrxMode?, decoder: PacketDecoder? = nil) {
        self.name = name; self.frequencyHz = frequencyHz; self.mode = mode; self.decoder = decoder
    }
}

public struct ReceiverDetails: Sendable, Equatable {
    public var name: String
    public var location: String
    public init(name: String, location: String) { self.name = name; self.location = location }
}

public struct HDProgram: Sendable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    public init(id: Int, name: String) { self.id = id; self.name = name }
    public var label: String { name.isEmpty ? "HD\(id + 1)" : "HD\(id + 1) · \(name)" }
}

/// A picture sent over HD Radio: the station's logo or the current song's art.
public struct HDImage: Sendable, Equatable {
    public let frequencyHz: Int?
    public let program: Int?
    public let isLogo: Bool
    public let data: Data
    public init(frequencyHz: Int?, program: Int?, isLogo: Bool, data: Data) {
        self.frequencyHz = frequencyHz; self.program = program; self.isLogo = isLogo; self.data = data
    }
}

/// Normalized digital voice, HD Radio or RDS metadata.
public struct DigitalMetadata: Sendable, Equatable {
    /// "DMR", "YSF", "DSTAR", "NXDN", "P25", "M17", "HDR" or "RDS".
    public var kind: String
    public var active: Bool
    /// DMR timeslot index, or HD Radio program index.
    public var slot: Int?
    /// Callsign, radio ID or station.
    public var source = ""
    /// Talkgroup, destination or artist.
    public var target = ""
    /// Talker alias, title or radio text.
    public var alias = ""
    /// Call type or genre.
    public var detail = ""
    public var programs: [HDProgram] = []

    public init(kind: String, active: Bool, slot: Int? = nil, source: String = "", target: String = "",
                alias: String = "", detail: String = "", programs: [HDProgram] = []) {
        self.kind = kind; self.active = active; self.slot = slot; self.source = source
        self.target = target; self.alias = alias; self.detail = detail; self.programs = programs
    }
}

/// A decoded APRS, AIS, radiosonde, ACARS, VDL2,
/// Meshtastic or MeshCore message.
public struct PacketMessage: Sendable, Equatable, Identifiable {
    public let id: UUID
    public var date: Date
    /// 0 when the message didn't say.
    public var frequencyHz: Int
    public var mode: String
    /// Callsign, or an aircraft's tail number.
    public var source: String
    public var destination: String
    public var path: String
    public var latitude: Double?
    public var longitude: Double?
    public var comment: String
    /// ACARS and VDL2 only.
    public var flight = ""
    /// Not for APRS.
    public var kind = ""
    public var isAircraft: Bool { mode == "ACARS" || mode == "VDL2" }
    public var isMesh: Bool { mode == PacketDecoder.meshtastic.label || mode == PacketDecoder.meshcore.label }

    /// Mesh nodes repeat each other's packets, so the same one arrives by several routes.
    public func isRepeat(of other: PacketMessage) -> Bool {
        isMesh && mode == other.mode && kind == other.kind && source == other.source && !source.isEmpty
            && comment == other.comment && destination == other.destination && abs(date.timeIntervalSince(other.date)) < 60
    }

    public init(id: UUID = UUID(), date: Date, frequencyHz: Int, mode: String, source: String,
                destination: String = "", path: String = "", latitude: Double? = nil,
                longitude: Double? = nil, comment: String = "") {
        self.id = id; self.date = date; self.frequencyHz = frequencyHz; self.mode = mode
        self.source = source; self.destination = destination; self.path = path
        self.latitude = latitude; self.longitude = longitude; self.comment = comment
    }
}

/// Decoded audio: Float32, interleaved when stereo.
public struct AudioBlock: Sendable {
    public let samples: [Float]
    public let channels: Int
    public let sampleRate: Double
    public init(samples: [Float], channels: Int, sampleRate: Double) {
        self.samples = samples; self.channels = channels; self.sampleRate = sampleRate
    }
    public var frames: Int { samples.count / max(channels, 1) }
}

/// One waterfall line across the whole profile, in hundredths of a dB.
public struct FFTLine: Sendable {
    public let bins: [Int16]
    public let span: Span
    public init(bins: [Int16], span: Span) { self.bins = bins; self.span = span }
}
