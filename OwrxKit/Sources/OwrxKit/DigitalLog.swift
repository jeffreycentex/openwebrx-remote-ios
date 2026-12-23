import Foundation

public struct DigitalLogEntry: Sendable, Equatable, Identifiable {
    public let id: UUID
    public var date: Date
    public var frequencyHz: Int
    public var metadata: DigitalMetadata
}

/// Live digital-voice state plus a log with one entry per transmission.
public struct DigitalTracker: Sendable {
    public static let maxEntries = 200
    public private(set) var latest: DigitalMetadata?
    public private(set) var slots: [Int: DigitalMetadata] = [:]
    public private(set) var log: [DigitalLogEntry] = []
    private var lastKey: [String: String] = [:]

    public init() {}

    public mutating func clearLive() { latest = nil; slots = [:]; lastKey = [:] }
    public mutating func clearLog() { log = []; lastKey = [:] }

    public mutating func update(_ meta: DigitalMetadata, frequencyHz: Int, date: Date = Date()) {
        var meta = meta
        if meta.kind == "HDR", meta.programs.isEmpty, let old = latest, old.kind == "HDR" { meta.programs = old.programs }
        latest = meta
        guard meta.kind != "HDR", meta.kind != "RDS" else { return }
        if meta.kind == "DMR", let slot = meta.slot { slots[slot] = meta }
        let key = "\(meta.kind)|\(meta.slot ?? -1)"
        guard meta.active, !(meta.source + meta.target).isEmpty else { lastKey[key] = nil; return }
        let signature = "\(meta.source)|\(meta.target)"
        guard lastKey[key] != signature else { return }
        lastKey[key] = signature
        log.insert(DigitalLogEntry(id: UUID(), date: date, frequencyHz: frequencyHz, metadata: meta), at: 0)
        if log.count > Self.maxEntries { log.removeLast() }
    }
}

public enum CSV {
    /// Quotes a field, and disarms text a spreadsheet would run as a formula:
    /// callsigns and comments come from strangers over the air.
    static func field(_ text: String) -> String {
        var value = text
        if let first = value.first, "=+-@\t\r".contains(first), Double(value) == nil { value = "'" + value }
        guard value.contains(where: { ",\"\n\r".contains($0) }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func rows(_ rows: [[String]]) -> String {
        rows.map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    public static func digital(_ log: [DigitalLogEntry]) -> String {
        rows([["timestamp_utc", "freq_hz", "protocol", "slot", "source", "target", "alias", "mode"]] + log.map { e in
            let m = e.metadata
            return [e.date.ISO8601Format(), "\(e.frequencyHz)", m.kind, m.slot.map { "TS\($0 + 1)" } ?? "",
                    m.source, m.target, m.alias, m.detail]
        })
    }

    public static func packets(_ log: [PacketMessage]) -> String {
        rows([["timestamp_utc", "freq_hz", "mode", "source", "destination", "path", "lat", "lon", "comment"]] + log.map { p in
            [p.date.ISO8601Format(), "\(p.frequencyHz)", p.mode, p.source, p.destination, p.path,
             p.latitude.map { "\($0)" } ?? "", p.longitude.map { "\($0)" } ?? "", p.comment]
        })
    }
}
