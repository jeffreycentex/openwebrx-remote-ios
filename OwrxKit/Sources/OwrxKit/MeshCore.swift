import CommonCrypto
import CryptoKit
import Foundation

/// A MeshCore group channel we can read.
public struct MeshChannel: Sendable, Equatable {
    public let name: String
    let key: Data
    let hash: UInt8

    init(name: String, key: Data) {
        self.name = name
        self.key = key
        hash = Data(SHA256.hash(data: key))[0]
    }

    /// A "#name" channel: its key comes from the name, which is case-sensitive.
    public init?(hashtag: String) {
        guard let name = Self.normalized(hashtag) else { return nil }
        self.init(name: name, key: Data(SHA256.hash(data: Data(name.utf8))).prefix(16))
    }

    /// Adds a missing "#"; nil when there's no name.
    public static func normalized(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "#" }
        return name.isEmpty ? nil : "#" + name
    }

    /// The channel every node starts with, and its published key.
    static let everyone = MeshChannel(name: "Public", key: Data([0x8b, 0x33, 0x87, 0xe9, 0xc5, 0xcd, 0xea, 0x6a,
                                                                 0xc9, 0xe5, 0xed, 0xba, 0xa1, 0x15, 0xcd, 0x72]))
    /// Statewide and regional channels in Texas.
    public static let defaultHashtags = ["#meshtexas", "#bot", "#weather", "#hamradio", "#jokes",
                                         "#satmesh", "#sanantonio", "#sabot", "#austin", "#newbraunfels",
                                         "#houston", "#sanangelo", "#dfw", "#ntxmesh"]
}

/// Reads MeshCore packets, which OpenWebRX+ passes on undecoded. Format:
/// `docs/packet_format.md` and `docs/payloads.md` in meshcore-dev/MeshCore.
enum MeshCore {
    /// Announcements, and messages on Public and `channels`; nil for everything else,
    /// which is encrypted or only keeps the network running.
    static func parse(_ data: Data, frequencyHz: Int, channels: [MeshChannel], now: Date) -> PacketMessage? {
        let bytes = [UInt8](data)
        guard bytes.count > 2, bytes[0] >> 6 == 0 else { return nil }
        let route = bytes[0] & 3
        var index = route == 0 || route == 3 ? 5 : 1
        guard bytes.count > index else { return nil }
        let hops = Int(bytes[index] & 63)
        index += 1 + hops * (Int(bytes[index] >> 6) + 1)
        guard bytes.count > index else { return nil }
        let payload = Array(bytes[index...])

        var packet = PacketMessage(date: now, frequencyHz: frequencyHz, mode: PacketDecoder.meshcore.label, source: "",
                                   path: hops == 1 ? "1 hop" : "\(hops) hops")
        switch bytes[0] >> 2 & 15 {
        case 4: return announcement(payload, &packet) ? packet : nil
        case 5:
            // The one-byte hash only narrows it down; the MAC tells.
            for channel in [.everyone] + channels where channelMessage(payload, channel, &packet) { return packet }
            return nil
        default: return nil
        }
    }

    /// Public key (32), time (4), signature (64), flags, then optional fields.
    private static func announcement(_ payload: [UInt8], _ packet: inout PacketMessage) -> Bool {
        guard payload.count > 100 else { return false }
        let flags = payload[100]
        var index = 101
        if flags & 0x10 != 0 {
            guard payload.count >= index + 8 else { return false }
            func degrees(_ at: Int) -> Double {
                Double(Int32(bitPattern: (0..<4).reduce(0) { $0 | UInt32(payload[at + $1]) << (8 * $1) })) / 1e6
            }
            packet.latitude = degrees(index)
            packet.longitude = degrees(index + 4)
            index += 8
        }
        if flags & 0x20 != 0 { index += 2 }
        if flags & 0x40 != 0 { index += 2 }
        if flags & 0x80 != 0, payload.count > index { packet.source = text(payload[index...]) }
        if packet.source.isEmpty { packet.source = "!" + payload.prefix(4).map { String(format: "%02x", $0) }.joined() }
        packet.kind = switch flags & 15 {
        case 1: "Chat node"
        case 2: "Repeater"
        case 3: "Room server"
        case 4: "Sensor"
        default: "Node"
        }
        return true
    }

    /// Channel hash (1), MAC (2), then time (4), type (1) and "name: text", encrypted.
    private static func channelMessage(_ payload: [UInt8], _ channel: MeshChannel, _ packet: inout PacketMessage) -> Bool {
        guard payload.count >= 19, (payload.count - 3) % 16 == 0, payload[0] == channel.hash else { return false }
        let encrypted = Data(payload[3...])
        let mac = HMAC<SHA256>.authenticationCode(for: encrypted, using: SymmetricKey(data: channel.key))
        guard Array(mac).prefix(2) == payload[1...2], let plain = decrypt(encrypted, key: channel.key), plain[4] >> 2 == 0 else { return false }
        let message = text(plain[5...])
        guard !message.isEmpty else { return false }
        if let colon = message.range(of: ": ") {
            packet.source = String(message[..<colon.lowerBound])
            packet.comment = String(message[colon.upperBound...])
        } else {
            packet.comment = message
        }
        packet.destination = channel.name
        packet.kind = "Text message"
        return true
    }

    private static func text(_ bytes: ArraySlice<UInt8>) -> String {
        String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decrypt(_ data: Data, key: Data) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: data.count)
        var count = 0
        let status = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                             Array(key), key.count, nil, Array(data), data.count, &out, out.count, &count)
        return status == kCCSuccess && count == data.count ? out : nil
    }
}
