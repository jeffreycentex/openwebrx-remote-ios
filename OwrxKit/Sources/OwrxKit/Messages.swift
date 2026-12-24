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
    case modes(Set<OwrxMode>, decoders: Set<PacketDecoder>)
    case bookmarks([Bookmark])
    case details(ReceiverDetails)
    case clients(Int)
    case sMeter(dB: Double)
    case metadata(DigitalMetadata)
    case hdImage(HDImage)
    case packet(PacketMessage)
    case log(String)
    case backoff(String)

    /// Parses a text frame; nil for messages the app doesn't use.
    public static func parse(_ text: String, meshChannels: [MeshChannel] = [], now: Date = Date()) -> ServerMessage? {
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
            return .modes(Set(ids.compactMap(OwrxMode.init(rawValue:))), decoders: Set(ids.compactMap(PacketDecoder.init(rawValue:))))
        case "bookmarks", "dial_frequencies":
            // Dial frequencies are the band plan's digimode markers; the app
            // shows only the server's bookmarks.
            guard type == "bookmarks" else { return nil }
            return .bookmarks(list.compactMap { item in
                guard let hz = integer(item["frequency"]) else { return nil }
                return Bookmark(name: text_(item["name"]), frequencyHz: hz,
                                mode: OwrxMode(name: text_(item["modulation"])),
                                decoder: PacketDecoder(rawValue: text_(item["modulation"])))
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
            return parseHDImage(dict).map(ServerMessage.hdImage) ?? parseMetadata(dict).map(ServerMessage.metadata)
        case "secondary_demod":
            return parsePacket(dict, meshChannels: meshChannels, now: now).map(ServerMessage.packet)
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

    /// Station logos have file names like "SLKCYY$$010001.jpg".
    static func parseHDImage(_ dict: [String: Any]) -> HDImage? {
        guard text_(dict["mode"]) == "HDR", dict["image"] != nil,
              let base64 = dict["data"] as? String, base64.utf8.count < 1_000_000,
              let data = Data(base64Encoded: base64), !data.isEmpty else { return nil }
        return HDImage(frequencyHz: integer(dict["frequency"]), program: integer(dict["program"]),
                       isLogo: text_(dict["file"]).hasPrefix("SL"), data: data)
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

    private static func timestamp(_ dict: [String: Any], now: Date) -> Date {
        guard let stamp = number(dict["timestamp"]), stamp > 0 else { return now }
        return Date(timeIntervalSince1970: stamp > 1e11 ? stamp / 1000 : stamp)
    }

    /// Leaves out acknowledgements and other link traffic, which carry neither
    /// text nor a position and would fill the log within minutes.
    private static func parseAircraft(_ dict: [String: Any], mode: String, now: Date) -> PacketMessage? {
        let text = text_(dict["message"]).replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let latitude = number(dict["lat"]), longitude = number(dict["lon"])
        guard !text.isEmpty || (latitude != nil && longitude != nil) else { return nil }
        let tail = text_(dict["aircraft"])
        var packet = PacketMessage(date: timestamp(dict, now: now), frequencyHz: integer(dict["freq"]) ?? 0, mode: mode,
                                   source: tail.isEmpty ? text_(dict["icao"]) : tail,
                                   latitude: latitude, longitude: longitude, comment: text)
        packet.flight = text_(dict["flight"])
        packet.kind = text_(dict["type"])
        return packet
    }

    private static func weather(_ dict: [String: Any]) -> String? {
        guard let wx = dict["weather"] as? [String: Any] else { return nil }
        var bits: [String] = []
        if let v = number(wx["temperature"]) { bits.append(String(format: "%.1f°C", v)) }
        if let v = number(wx["humidity"]) { bits.append(String(format: "%.0f%%", v)) }
        if let v = number(wx["barometricpressure"]) { bits.append(String(format: "%.1f hPa", v)) }
        return bits.isEmpty ? nil : "WX: " + bits.joined(separator: " ")
    }

    /// Fields from OpenWebRX+ `owrx/meshtastic.py`. Without a "type", the
    /// packet uses a private key; its header still says who sent it.
    private static func parseMeshtastic(_ dict: [String: Any], now: Date) -> PacketMessage? {
        func node(_ id: String, _ names: String...) -> String {
            for name in names { if case let text = text_(dict[name]), !text.isEmpty { return text } }
            guard let number = integer(dict[id]), number >= 0, number < 0xFFFF_FFFF else { return "" }
            return String(format: "!%08x", number)
        }
        let source = node("src", "longName", "nickName")
        guard !source.isEmpty else { return nil }
        let type = text_(dict["type"])
        var parts: [String] = []
        if case let text = text_(dict["message"]), !text.isEmpty { parts.append(text) }
        if type.hasPrefix("NODEINFO"), case let device = text_(dict["device"]), !device.isEmpty { parts.append(device) }
        if type.hasPrefix("POSITION"), let altitude = integer(dict["altitude"]) { parts.append("Altitude \(altitude) m") }
        if let volts = number(dict["battery"]) { parts.append(String(format: "Battery %.2f V", volts)) }
        if let use = number(dict["channelUse"]) { parts.append(String(format: "Channel use %.0f%%", use)) }
        if let weather = weather(dict) { parts.append(weather) }

        var packet = PacketMessage(date: timestamp(dict, now: now), frequencyHz: integer(dict["freq"]) ?? 0,
                                   mode: PacketDecoder.meshtastic.label, source: source,
                                   destination: node("dst", "dstLongName", "dstNickName"),
                                   path: text_(dict["comment"]),
                                   latitude: number(dict["lat"]), longitude: number(dict["lon"]),
                                   comment: parts.joined(separator: " | "))
        // "TEXT_MESSAGE_APP" → "Text message"
        packet.kind = type.isEmpty ? "Encrypted"
            : type.replacingOccurrences(of: "_APP", with: "").replacingOccurrences(of: "_", with: " ").lowercased().capitalizedFirst
        return packet
    }

    static func parsePacket(_ dict: [String: Any], meshChannels: [MeshChannel], now: Date) -> PacketMessage? {
        let mode = text_(dict["mode"]).uppercased()
        if mode == "ACARS" || mode == "VDL2" { return parseAircraft(dict, mode: mode, now: now) }
        if mode == "LORA" {
            // Without a good checksum, it's mostly noise.
            guard integer(dict["crc"]) == 1, let data = Data(base64Encoded: text_(dict["payload"])) else { return nil }
            return MeshCore.parse(data, frequencyHz: integer(dict["freq"]) ?? 0, channels: meshChannels, now: now)
        }
        if mode == "MESHTASTIC" { return parseMeshtastic(dict, now: now) }
        guard ["APRS", "AIS", "SONDE", "PACKET"].contains(mode) else { return nil }
        var msg = dict
        if text_(msg["type"]) == "thirdparty", let inner = msg["forwarded"] as? [String: Any] { msg = inner }
        let type = text_(msg["type"])
        if type == "nmea" { return nil }

        var source = text_(msg["source"])
        if type == "item" || type == "object", case let name = text_(msg[type]), !name.isEmpty { source = name }

        var parts: [String] = []
        if case let comment = text_(msg["comment"]), !comment.isEmpty { parts.append(comment) }
        if case let body = text_(msg["message"]), !body.isEmpty {
            let to = text_(msg["addressee"])
            parts.append(to.isEmpty ? body : "@\(to): \(body)")
        }
        if case let status = text_(msg["status"]), !status.isEmpty { parts.append(status) }
        if let weather = weather(msg) { parts.append(weather) }
        let path = (msg["path"] as? [Any])?.map(text_).joined(separator: ",") ?? text_(msg["path"])
        return PacketMessage(date: timestamp(msg, now: now), frequencyHz: integer(dict["freq"]) ?? 0, mode: mode, source: source,
                             destination: text_(msg["destination"]), path: path,
                             latitude: number(msg["lat"]), longitude: number(msg["lon"]),
                             comment: parts.joined(separator: " | "))
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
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
    case int(Int), bool(Bool), string(String), null
    var any: Any {
        switch self {
        case .int(let v): v
        case .bool(let v): v
        case .string(let v): v
        case .null: NSNull()
        }
    }
}
