/// IMA-ADPCM as OpenWebRX+ sends it: low nibble first, and for audio, blocks
/// that start with "SYNC" and the decoder state.
public struct ADPCMDecoder: Sendable {
    static let indexTable = [-1, -1, -1, -1, 2, 4, 6, 8, -1, -1, -1, -1, 2, 4, 6, 8]
    static let stepTable = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45,
        50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307,
        337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066,
        2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487,
        12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
    ]
    /// Bytes (per channel) after each SYNC header.
    static let blockBytes = 1001

    struct Channel: Sendable {
        var index = 0
        var predictor = 0
        var step = 0

        mutating func decode(_ nibble: Int) -> Int16 {
            index = min(max(index + ADPCMDecoder.indexTable[nibble], 0), 88)
            var diff = step >> 3
            if nibble & 1 != 0 { diff += step >> 2 }
            if nibble & 2 != 0 { diff += step >> 1 }
            if nibble & 4 != 0 { diff += step }
            if nibble & 8 != 0 { diff = -diff }
            predictor = min(max(predictor + diff, -32768), 32767)
            step = ADPCMDecoder.stepTable[index]
            return Int16(predictor)
        }
    }

    private enum Phase: Sendable { case sync, header, data }

    private var left = Channel()
    private var right = Channel()
    private var phase = Phase.sync
    private var matched = 0
    private var header: [UInt8] = []
    private var remaining = 0
    /// The left byte of a pair whose right byte is in the next message.
    private var pendingLeft: UInt8?

    public init() {}

    public mutating func reset() { self = ADPCMDecoder() }

    /// Decodes bytes without SYNC framing (waterfall lines).
    public mutating func decodeRaw(_ data: ArraySlice<UInt8>) -> [Int16] {
        var out: [Int16] = []
        out.reserveCapacity(data.count * 2)
        for byte in data {
            out.append(left.decode(Int(byte & 15)))
            out.append(left.decode(Int(byte >> 4)))
        }
        return out
    }

    /// Decodes SYNC-framed audio; stereo output is interleaved. State carries
    /// over between messages.
    public mutating func decodeFramed(_ data: ArraySlice<UInt8>, stereo: Bool) -> [Int16] {
        let sync: [UInt8] = [0x53, 0x59, 0x4E, 0x43]
        var out: [Int16] = []
        out.reserveCapacity(data.count * 2)
        for byte in data {
            switch phase {
            case .sync:
                if byte == sync[matched] {
                    matched += 1
                    if matched == 4 { matched = 0; header.removeAll(keepingCapacity: true); phase = .header }
                } else {
                    matched = byte == sync[0] ? 1 : 0
                }
            case .header:
                header.append(byte)
                guard header.count == (stereo ? 8 : 4) else { continue }
                // Like the web client, `step` keeps its value for the first nibble.
                left.index = min(max(headerValue(0), 0), 88)
                left.predictor = headerValue(2)
                if stereo {
                    right.index = min(max(headerValue(4), 0), 88)
                    right.predictor = headerValue(6)
                }
                remaining = Self.blockBytes
                pendingLeft = nil
                phase = .data
            case .data:
                if stereo {
                    guard let first = pendingLeft else { pendingLeft = byte; continue }
                    pendingLeft = nil
                    out.append(left.decode(Int(first & 15)))
                    out.append(right.decode(Int(byte & 15)))
                    out.append(left.decode(Int(first >> 4)))
                    out.append(right.decode(Int(byte >> 4)))
                } else {
                    out.append(left.decode(Int(byte & 15)))
                    out.append(left.decode(Int(byte >> 4)))
                }
                remaining -= 1
                if remaining == 0 { phase = .sync }
            }
        }
        return out
    }

    private func headerValue(_ offset: Int) -> Int {
        Int(Int16(bitPattern: UInt16(header[offset]) | UInt16(header[offset + 1]) << 8))
    }
}
