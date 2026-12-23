import Foundation

/// The parts of the server's `config` messages the app uses. Fields missing
/// from a message are nil: the server sends partial updates.
public struct ServerConfig: Sendable, Equatable {
    public var sdrID: String?
    public var profileID: String?
    public var centerHz: Int?
    public var sampleRate: Int?
    public var startHz: Int?
    public var startMode: OwrxMode?
    /// The profile's default mode as sent, which may be one we can't play.
    public var startModeName: String?
    public var audioCompression: String?
    public var fftCompression: String?
    public var allowCenterChanges: Bool?
    public var squelchMargin: Double?
    public init() {}

    mutating func merge(_ new: ServerConfig) {
        sdrID = new.sdrID ?? sdrID
        profileID = new.profileID ?? profileID
        centerHz = new.centerHz ?? centerHz
        sampleRate = new.sampleRate ?? sampleRate
        startHz = new.startHz ?? startHz
        if new.startModeName != nil { startMode = new.startMode; startModeName = new.startModeName }
        audioCompression = new.audioCompression ?? audioCompression
        fftCompression = new.fftCompression ?? fftCompression
        allowCenterChanges = new.allowCenterChanges ?? allowCenterChanges
        squelchMargin = new.squelchMargin ?? squelchMargin
    }

    var fullProfileID: String? {
        guard let sdrID, let profileID else { return nil }
        return "\(sdrID)|\(profileID)"
    }

    var span: Span? {
        guard let centerHz, let sampleRate, sampleRate > 0 else { return nil }
        return Span(center: centerHz, rate: sampleRate)
    }
}

public enum ServerMessage: Sendable, Equatable {
    case handshake(version: String)
    case config(ServerConfig)
    case profiles([Profile])
    case modes(Set<OwrxMode>, hasPacket: Bool)
    case bookmarks([Bookmark])
    case details(ReceiverDetails)
    case clients(Int)
    case sMeter(dB: Double)
    case metadata(DigitalMetadata)
    case packet(PacketMessage)
    case log(String)
    case backoff(String)

    /// Parses a text frame; nil for messages the app doesn't use.
    public static func parse(_ text: String, now: Date = Date()) -> ServerMessage? {
        if text.hasPrefix("CLIENT DE SERVER") {
            let version = text.split(separator: " ").first { $0.hasPrefix("version=") }
            return .handshake(version: version.map { String($0.dropFirst(8)) } ?? "")
        }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        let value = object["value"]
        let dict = value as? [String: Any] ?? [:]
        let list = value as? [[String: Any]] ?? []

        switch type {
        case "backoff":
            return .backoff(object["reason"] as? String ?? "The server refused the connection")
        case "config":
            return .config(parseConfig(dict))
        case "profiles":
            return .profiles(list.compactMap { item in
                guard let id = item["id"] as? String, !id.isEmpty else { return nil }
                return Profile(id: id, name: item["name"] as? String ?? id)
            })
        case "modes":
            let ids = list.compactMap { $0["modulation"] as? String }
            return .modes(Set(ids.compactMap(OwrxMode.init(rawValue:))), hasPacket: ids.contains("packet"))
        case "bookmarks", "dial_frequencies":
            // Dial frequencies are the band plan's digimode markers; the app
            // shows only the server's bookmarks.
            guard type == "bookmarks" else { return nil }
            return .bookmarks(list.compactMap { item in
                guard let hz = integer(item["frequency"]) else { return nil }
                return Bookmark(name: text_(item["name"]), frequencyHz: hz,
                                mode: OwrxMode(name: text_(item["modulation"])))
            })
        case "receiver_details":
            return .details(ReceiverDetails(name: text_(dict["receiver_name"]),
                                            location: text_(dict["receiver_location"])))
        case "clients":
            return integer(value).map(ServerMessage.clients)
        case "smeter":
            guard let linear = number(value) else { return nil }
            return .sMeter(dB: linear > 0 ? max(-150, 10 * log10(linear)) : -150)
        case "metadata":
            return parseMetadata(dict).map(ServerMessage.metadata)
        case "secondary_demod":
            return parsePacket(dict, now: now).map(ServerMessage.packet)
        case "log_message", "sdr_error", "demodulator_error":
            return .log(text_(value))
        default:
            return nil
        }
    }

    // MARK: Value helpers

    static func number(_ value: Any?) -> Double? {
        guard let double = (value as? NSNumber)?.doubleValue, double.isFinite else { return nil }
        return double
    }

    static func integer(_ value: Any?) -> Int? {
        guard let double = number(value), abs(double) < 1e15 else { return nil }
        return Int(double.rounded())
    }

    /// Text of a string or number; "" for anything else, including null.
    static func text_(_ value: Any?) -> String {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    private static func parseConfig(_ dict: [String: Any]) -> ServerConfig {
        var config = ServerConfig()
        config.sdrID = dict["sdr_id"] as? String
        config.profileID = dict["profile_id"] as? String
        config.centerHz = integer(dict["center_freq"])
        config.sampleRate = integer(dict["samp_rate"])
        config.startHz = integer(dict["start_freq"])
        config.startModeName = dict["start_mod"] as? String
        config.startMode = config.startModeName.flatMap(OwrxMode.init(name:))
        config.audioCompression = dict["audio_compression"] as? String
        config.fftCompression = dict["fft_compression"] as? String
        config.allowCenterChanges = dict["allow_center_freq_changes"] as? Bool
        config.squelchMargin = number(dict["squelch_auto_margin"])
        return config
    }

    static func parseMetadata(_ dict: [String: Any]) -> DigitalMetadata? {
        func t(_ keys: String...) -> String {
            for key in keys {
                let value = text_(dict[key]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
            return ""
        }
        let kind = t("protocol", "mode").uppercased()
        switch kind {
        case "":
            return nil
        case "HDR":
            // Logos and artwork come as separate messages without the text.
            guard dict["image"] == nil else { return nil }
            let programs = (dict["audio_services"] as? [[String: Any]] ?? []).compactMap { item -> HDProgram? in
                guard let id = integer(item["id"]) else { return nil }
                let name = text_(item["name"]).trimmingCharacters(in: .whitespaces)
                return HDProgram(id: id, name: ["none", "null", "unknown"].contains(name.lowercased()) ? "" : name)
            }
            let title = t("title", "alert", "message", "slogan")
            let station = t("station"), artist = t("artist")
            return DigitalMetadata(kind: "HDR", active: !(station + title + artist).isEmpty,
                                   slot: integer(dict["program"]), source: station, target: artist,
                                   alias: title, detail: t("genre"), programs: programs)
        case "DMR":
            let extra = dict["additional"] as? [String: Any] ?? [:]
            let call = text_(extra["callsign"])
            let name = text_(extra["fname"])
            return DigitalMetadata(kind: kind, active: t("sync") == "voice", slot: integer(dict["slot"]),
                                   source: call.isEmpty ? t("talkeralias", "source") : call,
                                   target: t("target"), alias: name.isEmpty ? t("talkeralias") : name,
                                   detail: t("type"))
        case "YSF":
            let mode = t("mode")
            return DigitalMetadata(kind: kind, active: !mode.isEmpty && !mode.lowercased().contains("data"),
                                   source: t("source"), target: t("down", "up"), detail: mode)
        case "DSTAR":
            return DigitalMetadata(kind: kind, active: t("sync") == "voice", source: t("ourcall"),
                                   target: t("yourcall", "destination"), alias: t("message"))
        case "RDS", "WFM":
            return DigitalMetadata(kind: "RDS", active: true, source: t("ps", "prog_service"),
                                   target: t("pi"), alias: t("radiotext", "rt"), detail: t("prog_type", "pty"))
        default:
            // M17, NXDN and P25.
            return DigitalMetadata(kind: kind, active: t("sync") == "voice", source: t("source"),
                                   target: t("destination", "target"), detail: t("type"))
        }
    }

    static func parsePacket(_ dict: [String: Any], now: Date) -> PacketMessage? {
        let mode = text_(dict["mode"]).uppercased()
        guard ["APRS", "AIS", "SONDE", "PACKET"].contains(mode) else { return nil }
        var msg = dict
        if text_(msg["type"]) == "thirdparty", let inner = msg["forwarded"] as? [String: Any] { msg = inner }
        let type = text_(msg["type"])
        if type == "nmea" { return nil }

        var source = text_(msg["source"])
        if type == "item" || type == "object", case let name = text_(msg[type]), !name.isEmpty { source = name }

        var date = now
        if let stamp = number(msg["timestamp"]), stamp > 0 {
            date = Date(timeIntervalSince1970: stamp > 1e11 ? stamp / 1000 : stamp)
        }
        var parts: [String] = []
        if case let comment = text_(msg["comment"]), !comment.isEmpty { parts.append(comment) }
        if case let body = text_(msg["message"]), !body.isEmpty {
            let to = text_(msg["addressee"])
            parts.append(to.isEmpty ? body : "@\(to): \(body)")
        }
        if case let status = text_(msg["status"]), !status.isEmpty { parts.append(status) }
        if let wx = msg["weather"] as? [String: Any] {
            var bits: [String] = []
            if let v = number(wx["temperature"]) { bits.append(String(format: "%.1f°C", v)) }
            if let v = number(wx["humidity"]) { bits.append(String(format: "%.0f%%", v)) }
            if let v = number(wx["barometricpressure"]) { bits.append(String(format: "%.1f hPa", v)) }
            if !bits.isEmpty { parts.append("WX: " + bits.joined(separator: " ")) }
        }
        let path = (msg["path"] as? [Any])?.map(text_).joined(separator: ",") ?? text_(msg["path"])
        return PacketMessage(date: date, frequencyHz: 0, mode: mode, source: source,
                             destination: text_(msg["destination"]), path: path,
                             latitude: number(msg["lat"]), longitude: number(msg["lon"]),
                             comment: parts.joined(separator: " | "))
    }
}

/// Client → server messages.
public enum ClientMessage {
    public static let handshake = "SERVER DE CLIENT client=owrxremote-ios type=receiver"

    static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    public static func connectionProperties(rate: Int, hdRate: Int) -> String {
        json(["type": "connectionproperties", "params": ["output_rate": rate, "hd_output_rate": hdRate]])
    }

    public static let startDSP = json(["type": "dspcontrol", "action": "start"])

    static func dsp(_ params: [String: DSPValue]) -> String {
        json(["type": "dspcontrol", "params": params.mapValues(\.any)])
    }

    static func selectProfile(_ id: String, key: String) -> String {
        var params = ["profile": id]
        if !key.isEmpty { params["key"] = key }
        return json(["type": "selectprofile", "params": params])
    }

    static func setCenter(_ hz: Int, key: String) -> String {
        var params: [String: Any] = ["frequency": hz]
        if !key.isEmpty { params["key"] = key }
        return json(["type": "setfrequency", "params": params])
    }
}

enum DSPValue: Sendable, Equatable {
    case int(Int), bool(Bool), string(String)
    var any: Any {
        switch self {
        case .int(let v): v
        case .bool(let v): v
        case .string(let v): v
        }
    }
}
