import Foundation
import Testing
@testable import OwrxKit

private func message(_ json: String) -> ServerMessage? { ServerMessage.parse(json) }

/// IMA-ADPCM encoder matching the desktop test server.
private func encode(_ samples: [Int], index: inout Int, predictor: inout Int, step: inout Int) -> [UInt8] {
    var nibbles: [Int] = []
    for sample in samples {
        var diff = sample - predictor
        var nibble = 0
        if diff < 0 { nibble = 8; diff = -diff }
        var delta = step >> 3
        if step > 0 {
            if diff >= step { nibble |= 4; diff -= step; delta += step }
            if diff >= step >> 1 { nibble |= 2; diff -= step >> 1; delta += step >> 1 }
            if diff >= step >> 2 { nibble |= 1; delta += step >> 2 }
        }
        predictor = min(max(predictor + (nibble & 8 != 0 ? -delta : delta), -32768), 32767)
        index = min(max(index + ADPCMDecoder.indexTable[nibble], 0), 88)
        step = ADPCMDecoder.stepTable[index]
        nibbles.append(nibble)
    }
    return stride(from: 0, to: nibbles.count - 1, by: 2).map { UInt8(nibbles[$0] | nibbles[$0 + 1] << 4) }
}

private func sine(_ count: Int, hz: Double) -> [Int] {
    (0..<count).map { Int(sin(2 * .pi * hz * Double($0) / 12000) * 10000) }
}

private func error(_ a: [Int], _ b: [Int]) -> Double {
    let skip = 100 // the encoder needs a moment to ramp up
    let n = Double(a.count - skip)
    return (zip(a, b).dropFirst(skip).reduce(0.0) { $0 + pow(Double($1.0 - $1.1), 2) } / n).squareRoot()
}

@Suite struct CodecTests {
    @Test func monoFramedAcrossOddChunks() {
        var i = 0, p = 0, s = 0
        let source = sine(2002, hz: 600)
        let bytes: [UInt8] = [1, 2, 0x53] + Array("SYNC".utf8) + [0, 0, 0, 0] + encode(source, index: &i, predictor: &p, step: &s)
        var decoder = ADPCMDecoder()
        var out: [Int16] = []
        for start in stride(from: 0, to: bytes.count, by: 7) {
            out += decoder.decodeFramed(bytes[start..<min(start + 7, bytes.count)], stereo: false)
        }
        #expect(out.count == 2002)
        #expect(error(source, out.map(Int.init)) < 700)
    }

    @Test func stereoKeepsChannelsApartWhenPairsAreSplit() {
        var li = 0, lp = 0, ls = 0, ri = 0, rp = 0, rs = 0
        let left = sine(2002, hz: 600), right = sine(2002, hz: 250)
        let l = encode(left, index: &li, predictor: &lp, step: &ls)
        let r = encode(right, index: &ri, predictor: &rp, step: &rs)
        let bytes = Array("SYNC".utf8) + [UInt8](repeating: 0, count: 8) + zip(l, r).flatMap { [$0, $1] }
        var decoder = ADPCMDecoder()
        var out: [Int16] = []
        for start in stride(from: 0, to: bytes.count, by: 13) {
            out += decoder.decodeFramed(bytes[start..<min(start + 13, bytes.count)], stereo: true)
        }
        #expect(out.count == 4004)
        #expect(error(left, stride(from: 0, to: 4004, by: 2).map { Int(out[$0]) }) < 700)
        #expect(error(right, stride(from: 1, to: 4004, by: 2).map { Int(out[$0]) }) < 700)
    }

    @Test func fftFormats() {
        let values = (0..<138).map { $0 < 10 ? -9000 : -9000 + ($0 - 10) * 40 }
        var i = 0, p = 0, s = 0
        let packed = encode(values, index: &i, predictor: &p, step: &s)
        #expect(StreamDecoder.fft(packed[...], compressed: true).count == 128)
        let floats: [UInt8] = [Float(-72.5), -30].flatMap { v in withUnsafeBytes(of: v.bitPattern.littleEndian) { Array($0) } }
        // An offset slice, as after the stream-type byte.
        #expect(StreamDecoder.fft(([1] + floats)[1...], compressed: false) == [-7250, -3000])
    }

    @Test func pcmIsLittleEndianAndKeepsStereoPairs() {
        #expect(StreamDecoder.pcm([0x01, 0x00, 0xFF, 0xFF, 0x05, 0x00][...], stereo: false) == [1, -1, 5])
        #expect(StreamDecoder.pcm([0x01, 0x00, 0xFF, 0xFF, 0x05, 0x00][...], stereo: true) == [1, -1])
    }
}

@Suite struct ParsingTests {
    @Test func addresses() throws {
        #expect(try #require(OwrxServer(address: "192.168.1.50")).url?.absoluteString == "ws://192.168.1.50:8073/ws/")
        #expect(try #require(OwrxServer(address: "https://sdr.example.com/owrx")).url?.absoluteString == "wss://sdr.example.com:443/owrx/ws/")
        #expect(try #require(OwrxServer(address: "wss://[::1]:8443/ws/")).url?.absoluteString == "wss://[::1]:8443/ws/")
        for bad in ["", "host:99999", "host:abc", "a b", "[::1"] { #expect(OwrxServer(address: bad) == nil) }
    }

    @Test func frequencies() {
        #expect(FrequencyText.parse("100.3") == 100_300_000)
        #expect(FrequencyText.parse("7074") == 7_074_000)
        #expect(FrequencyText.parse("7,074") == 7_074_000)
        #expect(FrequencyText.parse("530 kHz") == 530_000)
        #expect(FrequencyText.parse("-5") == nil)
        #expect(FrequencyText.parse("") == nil)
        #expect(FrequencyText.full(7_074_000) == "7.074000")
        #expect(FrequencyText.mhz(462_562_500) == "462.5625")
        #expect(FrequencyText.step(100_300_000, by: 200_000, up: true) == 100_400_000)
        #expect(FrequencyText.step(100_300_000, by: 200_000, up: false) == 100_200_000)
        #expect(FrequencyText.step(100_400_000, by: 200_000, up: false) == 100_200_000)
    }

    @Test func messages() {
        #expect(message("CLIENT DE SERVER server=openwebrx version=v1.2.134") == .handshake(version: "v1.2.134"))
        #expect(message(#"{"type":"backoff","reason":"Too many clients"}"#) == .backoff("Too many clients"))
        #expect(message(#"{"type":"smeter","value":0}"#) == .sMeter(dB: -150))
        if case .sMeter(let dB)? = message(#"{"type":"smeter","value":1e-6}"#) { #expect(abs(dB + 60) < 0.001) } else { Issue.record("smeter") }
        #expect(message("not json") == nil)
        #expect(message(#"{"type":"modes","value":[{"modulation":"usb"},{"modulation":"packet"},{"modulation":"ft8"}]}"#) == .modes([.usb], hasPacket: true))
    }

    @Test func metadata() {
        #expect(message(#"{"type":"metadata","value":{"protocol":"DMR","slot":1,"sync":"voice","source":3148001,"talkeralias":"W5TEST","type":"group","target":"3100"}}"#)
            == .metadata(DigitalMetadata(kind: "DMR", active: true, slot: 1, source: "W5TEST", target: "3100", alias: "W5TEST", detail: "group")))
        #expect(message(#"{"type":"metadata","value":{"mode":"HDR","station":"KCYY","title":"Song","artist":"Band","program":0,"audio_services":[{"id":0,"name":"MPS"},{"id":1,"name":"None"}]}}"#)
            == .metadata(DigitalMetadata(kind: "HDR", active: true, slot: 0, source: "KCYY", target: "Band", alias: "Song",
                                         programs: [HDProgram(id: 0, name: "MPS"), HDProgram(id: 1, name: "")])))
    }

    @Test func hdPlaceholderIsNotSyncAndArtworkIsIgnored() {
        guard case .metadata(let m)? = message(#"{"type":"metadata","value":{"mode":"HDR","program":0,"frequency":99500000}}"#) else {
            Issue.record("no metadata"); return
        }
        #expect(!m.active)
        #expect(m.programs.isEmpty)
        #expect(message(#"{"type":"metadata","value":{"mode":"HDR","program":0,"image":"x.png"}}"#) == nil)
    }

    @Test func packets() throws {
        guard case .packet(let p)? = message(#"{"type":"secondary_demod","value":{"mode":"APRS","type":"object","object":"WX-1","source":"N5X","destination":"APRS","path":["WIDE1-1","WIDE2-1"],"lat":29.5,"lon":-98.1,"timestamp":1700000000000,"comment":"hi","weather":{"temperature":21.04,"humidity":50}}}"#) else {
            Issue.record("not a packet"); return
        }
        #expect(p.source == "WX-1")
        #expect(p.path == "WIDE1-1,WIDE2-1")
        #expect(p.comment == "hi | WX: 21.0°C 50%")
        #expect(p.date == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func csvDisarmsFormulas() {
        #expect(CSV.field("=HYPERLINK(\"x\")") == "\"'=HYPERLINK(\"\"x\"\")\"")
        #expect(CSV.field("-98.1") == "-98.1")
        #expect(CSV.field("a,b") == "\"a,b\"")
    }

    @Test func presets() {
        #expect(PresetFile.defaults.count == 29)
        let parsed = PresetFile.parse(PresetFile.format(PresetFile.defaults))
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.presets.map(\.frequencyHz) == PresetFile.defaults.map(\.frequencyHz))
        #expect(parsed.presets.map(\.name) == PresetFile.defaults.map(\.name))
        let odd = PresetFile.parse("# c\r\nWX, 162.4, FM\r\nbad\r\nX, 1, zzz\r\n")
        #expect(odd.presets.map(\.mode) == [.nfm])
        #expect(odd.warnings.count == 2)
    }

    @Test func profileNames() {
        func span(_ name: String) -> Span? { Profile(id: "a|b", name: name).estimatedSpan }
        #expect(span("SDRPlay FM Broadcast 98-103") == Span(low: 98_000_000, high: 103_000_000))
        #expect(span("SDRPlay AM Broadcast 530-1700") == Span(low: 530_000, high: 1_700_000))
        #expect(span("SDRPlay 1.25m Ham 222-225") == Span(low: 222_000_000, high: 225_000_000))
        #expect(span("SDRPlay NOAA Weather only")?.contains(162_550_000) == true)
        #expect(span("SDRPlay 1090 MHz ADS-B")?.contains(1_090_000_000) == true)
        #expect(span("Shortwave") == nil)
    }
}

@Suite struct DigitalTrackerTests {
    @Test func oneEntryPerTransmission() {
        var tracker = DigitalTracker()
        let one = DigitalMetadata(kind: "DMR", active: true, slot: 0, source: "W5AAA", target: "3100")
        let two = DigitalMetadata(kind: "DMR", active: true, slot: 1, source: "K5BBB", target: "91")
        for m in [one, one, two, one] { tracker.update(m, frequencyHz: 444_100_000) }
        #expect(tracker.log.count == 2)
        #expect(tracker.slots[1]?.source == "K5BBB")
        tracker.update(DigitalMetadata(kind: "DMR", active: false, slot: 0), frequencyHz: 1)
        tracker.update(one, frequencyHz: 1)
        #expect(tracker.log.count == 3)
    }
}

@Suite struct EngineTests {
    static let profiles = [Profile(id: "s|fm", name: "FM Broadcast 98-103"), Profile(id: "s|wx", name: "NOAA Weather only"),
                           Profile(id: "s|vhf", name: "VHF 159-163 Rail + NOAA"), Profile(id: "s|gmrs", name: "FRS/GMRS 462-467")]

    static func config(_ id: String, center: Int?, rate: Int? = 6_000_000, start: Int? = nil, mode: OwrxMode? = .wfm) -> ServerConfig {
        var c = ServerConfig()
        c.sdrID = "s"; c.profileID = id; c.centerHz = center; c.sampleRate = rate; c.startHz = start; c.startMode = mode; c.startModeName = mode?.rawValue
        return c
    }

    static func engine(at hz: Int, _ mode: OwrxMode = .wfm) -> (TuningEngine, [TuningEngine.Output]) {
        var e = TuningEngine(tune: TuneState(frequencyHz: hz, mode: mode), key: "k")
        e.connectionOpened()
        e.received(profiles: profiles)
        let out = e.received(config: config("fm", center: 100_600_000, start: 100_300_000), rate: 12000, hdRate: 48000, now: 0)
        return (e, out)
    }

    static func sends(_ out: [TuningEngine.Output]) -> [String] {
        out.compactMap { if case .send(let s) = $0 { s } else { nil } }
    }

    @Test func firstConfigStartsAndKeepsAFrequencyInSpan() {
        let (e, out) = Self.engine(at: 99_500_000)
        let sent = Self.sends(out)
        #expect(sent.count == 3)
        #expect(sent[2].contains(#""offset_freq":-1100000"#))
        #expect(e.tune.frequencyHz == 99_500_000)
    }

    @Test func firstConfigUsesTheStartFrequencyWhenOutOfSpan() {
        let (e, out) = Self.engine(at: 7_074_000, .usb)
        #expect(e.tune.frequencyHz == 100_300_000)
        #expect(e.tune.mode == .wfm)
        // Connecting never switches a shared receiver's profile.
        #expect(!Self.sends(out).contains { $0.contains("selectprofile") })
    }

    @Test func aRequestBeforeTheFirstConfigIsHonored() {
        var e = TuningEngine(tune: TuneState())
        e.connectionOpened()
        e.received(profiles: Self.profiles)
        _ = e.setTune(TuneState(frequencyHz: 162_550_000, mode: .nfm), now: 0)
        let out = e.received(config: Self.config("fm", center: 100_600_000, start: 100_300_000), rate: 1, hdRate: 1, now: 0)
        #expect(Self.sends(out).contains { $0.contains("s|wx") })
        #expect(e.tune.frequencyHz == 162_550_000)
    }

    @Test func tuningDuringAProfileSwitchWins() {
        var (e, _) = Self.engine(at: 100_300_000)
        _ = e.selectProfile("s|gmrs", now: 50)
        _ = e.setTune(TuneState(frequencyHz: 463_000_000, mode: .nfm), now: 50.05)
        _ = e.received(config: Self.config("gmrs", center: 465_000_000, start: 462_562_500, mode: .nfm), rate: 1, hdRate: 1, now: 50.1)
        #expect(e.tune.frequencyHz == 463_000_000)
    }

    @Test func onlyChangesAreSent() {
        var (e, _) = Self.engine(at: 100_300_000)
        var t = e.tune
        t.frequencyHz = 100_700_000
        #expect(Self.sends(e.setTune(t, now: 1)) == [#"{"params":{"offset_freq":100000},"type":"dspcontrol"}"#])
        #expect(Self.sends(e.setTune(t, now: 1)).isEmpty)
    }

    @Test func crossProfileTuneWaitsForTheNewCenter() {
        var (e, _) = Self.engine(at: 100_300_000)
        let wx = TuneState(frequencyHz: 162_550_000, mode: .nfm)
        let sent = Self.sends(e.setTune(wx, now: 100))
        #expect(sent.count == 1)
        #expect(sent[0].contains("s|wx"))
        #expect(sent[0].contains(#""key":"k""#))
        #expect(!e.isSettled)
        // First message: new IDs only. Nothing may be tuned yet.
        #expect(Self.sends(e.received(config: Self.config("wx", center: nil, rate: nil), rate: 1, hdRate: 1, now: 100.1)).isEmpty)
        let done = Self.sends(e.received(config: Self.config("wx", center: 162_475_000, rate: 1_000_000, start: 162_400_000), rate: 1, hdRate: 1, now: 100.2))
        #expect(done.count == 1)
        #expect(done[0].contains(#""offset_freq":75000"#))
        #expect(e.tune == wx)
        #expect(e.spans["s|wx"] == Span(low: 161_975_000, high: 162_975_000))
    }

    @Test func aWrongGuessTriesTheNextProfileThenGivesUp() {
        var (e, _) = Self.engine(at: 100_300_000)
        _ = e.setTune(TuneState(frequencyHz: 162_400_000, mode: .nfm), now: 100)
        var out = e.received(config: Self.config("wx", center: 170_000_000, rate: 1_000_000), rate: 1, hdRate: 1, now: 100.2)
        #expect(!Self.sends(out).contains { $0.contains("selectprofile") }) // rate limited
        out = e.tick(now: 102)
        #expect(Self.sends(out).first?.contains("s|vhf") == true)
        out = e.received(config: Self.config("vhf", center: 180_000_000, rate: 1_000_000, start: 180_100_000, mode: .nfm), rate: 1, hdRate: 1, now: 103)
        #expect(out.contains { if case .notice = $0 { true } else { false } })
        #expect(e.tune.frequencyHz == 180_100_000)
        #expect(!e.needsTick)
    }

    @Test func edgeOfANamedRangeStillMatches() {
        var (e, _) = Self.engine(at: 100_300_000)
        #expect(Self.sends(e.setTune(TuneState(frequencyHz: 467_712_500, mode: .nfm), now: 50)).first?.contains("s|gmrs") == true)
    }

    @Test func uncoveredFrequencyIsRefused() {
        var (e, _) = Self.engine(at: 100_300_000)
        let out = e.setTune(TuneState(frequencyHz: 7_074_000, mode: .usb), now: 1)
        #expect(Self.sends(out).isEmpty)
        #expect(e.tune.frequencyHz == 100_300_000)
    }

    @Test func choosingAProfileUsesItsStart() {
        var (e, _) = Self.engine(at: 100_300_000)
        #expect(Self.sends(e.selectProfile("s|gmrs", now: 50)).count == 1)
        _ = e.received(config: Self.config("gmrs", center: 465_000_000, start: 462_562_500, mode: .nfm), rate: 1, hdRate: 1, now: 50.1)
        #expect(e.tune.frequencyHz == 462_562_500)
        #expect(e.tune.mode == .nfm)
    }

    @Test func unsupportedProfileModeIsExplained() {
        var (e, _) = Self.engine(at: 100_300_000)
        _ = e.selectProfile("s|vhf", now: 50)
        var c = Self.config("vhf", center: 1_090_000_000, start: 1_090_000_000, mode: nil)
        c.startModeName = "adsb"
        let out = e.received(config: c, rate: 1, hdRate: 1, now: 50.1)
        #expect(out.contains { if case .notice(let text) = $0 { text.contains("ADSB") } else { false } })
    }

    @Test func anotherListenersSwitchIsFollowedNotFought() {
        var (e, _) = Self.engine(at: 100_300_000)
        _ = e.setTune(TuneState(frequencyHz: 100_700_000), now: 5)
        _ = e.received(config: Self.config("gmrs", center: nil, rate: nil, mode: .nfm), rate: 1, hdRate: 1, now: 60)
        let out = e.received(config: Self.config("gmrs", center: 465_000_000, start: 462_562_500, mode: .nfm), rate: 1, hdRate: 1, now: 60.1)
        #expect(!Self.sends(out).contains { $0.contains("selectprofile") })
        #expect(e.tune.frequencyHz == 462_562_500)
    }

    @Test func reconnectReturnsToOurProfile() {
        var (e, _) = Self.engine(at: 100_300_000)
        e.connectionOpened()
        let out = e.received(config: Self.config("gmrs", center: 465_000_000, start: 462_562_500, mode: .nfm), rate: 1, hdRate: 1, now: 60)
        #expect(Self.sends(out).contains { $0.contains("s|fm") })
        _ = e.received(config: Self.config("fm", center: 100_600_000, start: 100_300_000), rate: 1, hdRate: 1, now: 61)
        #expect(e.tune.frequencyHz == 100_300_000)
        #expect(e.isSettled)
    }

    @Test func profilesSharingACenterStillSettle() {
        var (e, _) = Self.engine(at: 100_300_000)
        _ = e.selectProfile("s|vhf", now: 50)
        _ = e.received(config: Self.config("vhf", center: nil, rate: nil), rate: 1, hdRate: 1, now: 50.1)
        #expect(!e.isSettled)
        _ = e.tick(now: 56)
        #expect(e.isSettled)
        #expect(e.currentProfileID == "s|vhf")
    }

    /// Replays the server's own penalty formula against the limiter.
    @Test func limiterStaysUnderTheBanThreshold() {
        var limiter = ProfileSwitchLimiter()
        var alert = 0.0, last = -100.0, now = 0.0, switches = 0
        while now < 300 {
            if limiter.allow(at: now) {
                let dt = now - last
                alert = dt < 10 ? alert + 10 - dt : max(0, alert - (dt - 10))
                last = now
                switches += 1
                #expect(alert < 30)
            }
            now += 0.25
        }
        #expect(switches > 10)
    }
}
