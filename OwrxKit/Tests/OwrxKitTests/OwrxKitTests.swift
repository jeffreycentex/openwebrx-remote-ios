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
        #expect(message(#"{"type":"modes","value":[{"modulation":"usb"},{"modulation":"packet"},{"modulation":"acars"},{"modulation":"ft8"}]}"#) == .modes([.usb], decoders: [.aprs, .acars]))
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

    /// Real messages, shortened.
    @Test func aircraftMessages() throws {
        guard case .packet(let p)? = message(#"{"type":"secondary_demod","value":{"mode":"VDL2","timestamp":1798138159292,"icao":"A5CC12","aircraft":"N47281","type":"General Message","flight":"UA1798","message":"POSN30525\r\nW097554","lat":30.875,"lon":-97.92,"altitude":27000,"freq":136650000}}"#) else {
            Issue.record("not a packet"); return
        }
        #expect(p.source == "N47281" && p.flight == "UA1798" && p.kind == "General Message")
        #expect(p.comment == "POSN30525\nW097554")
        #expect(p.frequencyHz == 136_650_000 && p.latitude == 30.875)
        #expect(CSV.packets([p]).contains(",UA1798,General Message"))
        #expect(message(#"{"type":"secondary_demod","value":{"mode":"ACARS","type":"Acknowledgement","aircraft":"N436UA","flight":"UA2135","freq":130025000}}"#) == nil)
        #expect(message(#"{"type":"bookmarks","value":[{"name":"A","frequency":131550000,"modulation":"acars"}]}"#)
            == .bookmarks([Bookmark(name: "A", frequencyHz: 131_550_000, mode: nil, decoder: .acars)]))
    }

    @Test func meshtastic() {
        func packet(_ fields: String) -> PacketMessage? {
            guard case .packet(let p)? = message(#"{"type":"secondary_demod","value":{"mode":"Meshtastic","freq":906875000,"comment":"40 bytes, hop 1/3","src":305419896,\#(fields)}}"#) else { return nil }
            return p
        }
        let text = packet(#""dst":4294967295,"type":"TEXT_MESSAGE_APP","port":1,"message":"hello","longName":"Base","nickName":"BS","lat":29.5,"lon":-98.1"#)
        #expect(text?.source == "Base" && text?.destination == "" && text?.kind == "Text message")
        #expect(text?.comment == "hello" && text?.path == "40 bytes, hop 1/3" && text?.latitude == 29.5)
        let secret = packet(#""dst":1"#)
        #expect(secret?.source == "!12345678" && secret?.destination == "!00000001" && secret?.kind == "Encrypted")
        #expect(packet(#""dst":1,"type":"TELEMETRY_APP","battery":4.1,"weather":{"temperature":21}"#)?.comment == "Battery 4.10 V | WX: 21.0°C")
    }

    @Test func meshCore() {
        func packet(_ payload: String, crc: Int = 1) -> PacketMessage? {
            guard case .packet(let p)? = message(#"{"type":"secondary_demod","value":{"mode":"LORA","freq":910525000,"crc":\#(crc),"payload":"\#(payload)"}}"#) else { return nil }
            return p
        }
        let chat = "FUIBAgMEEayFnThvAh6MIVcAK2rDt2HAjFvk4nYcYrJGT9nd9CLNP9M="
        let p = packet(chat)
        #expect(p?.source == "Alice" && p?.comment == "hello mesh" && p?.destination == "Public" && p?.path == "2 hops")
        #expect(packet(chat, crc: 0) == nil)
        let node = packet("EQEJAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJJgIsIB4Bwn+khpbGx0b3A=")
        #expect(node?.source == "Hilltop" && node?.kind == "Repeater" && node?.path == "1 hop")
        #expect(node?.latitude == 29.5 && node?.longitude == -98.1)
        if let p, let again = packet(chat), let node { #expect(again.isRepeat(of: p) && !node.isRepeat(of: p)) }
        // Cut short anywhere, or changed: no crash, and no message with a wrong MAC.
        var bytes = Data(base64Encoded: chat) ?? Data()
        for n in 0..<bytes.count { #expect(packet(bytes.prefix(n).base64EncodedString()) == nil) }
        bytes[bytes.count - 1] ^= 1
        #expect(packet(bytes.base64EncodedString()) == nil)
    }

    @Test func meshCoreHashtags() {
        let text = #"{"type":"secondary_demod","value":{"mode":"LORA","crc":1,"payload":"FQDZY4XwhMY17HYx83umLoDu1/sV"}}"#
        #expect(ServerMessage.parse(text) == nil)
        #expect(ServerMessage.parse(text, meshChannels: ["#Test", "#bot"].compactMap(MeshChannel.init(hashtag:))) == nil)
        guard case .packet(let p)? = ServerMessage.parse(text, meshChannels: ["#bot", "test"].compactMap(MeshChannel.init(hashtag:))) else {
            Issue.record("not read"); return
        }
        #expect(p.source == "Bob" && p.comment == "hi" && p.destination == "#test")
        #expect(MeshChannel(hashtag: "#") == nil)
    }

    @Test func decodersSetTheirMode() throws {
        var tune = TuneState(frequencyHz: 131_550_000, mode: .usb, squelch: -80)
        tune.setDecoder(.acars)
        #expect(tune.mode == .am && tune.passband.width == 12_000 && !tune.hasSquelch)
        tune.setDecoder(.vdl2)
        #expect(tune.mode == .nfm && tune.passband.width == 25_000)
        tune.setDecoder(nil)
        #expect(tune.mode == .nfm && tune.passband == OwrxMode.nfm.defaultPassband && tune.hasSquelch)
        tune.setDecoder(.acars)
        tune.setMode(.usb)
        #expect(tune.decoder == nil && tune.passband == OwrxMode.usb.defaultPassband)
        // Settings saved before decoders had a "packet" flag instead.
        let old = #"{"frequencyHz":1,"mode":"am","passband":{"low":-1,"high":1},"squelch":-150,"dmrFilter":3,"hdProgram":0,"packet":true}"#
        #expect(try JSONDecoder().decode(TuneState.self, from: Data(old.utf8)).decoder == nil)
    }

    @Test func csvDisarmsFormulas() {
        #expect(CSV.field("=HYPERLINK(\"x\")") == "\"'=HYPERLINK(\"\"x\"\")\"")
        #expect(CSV.field("-98.1") == "-98.1")
        #expect(CSV.field("a,b") == "\"a,b\"")
    }

    @Test func hdImages() {
        let text = #"{"type":"metadata","value":{"mode":"HDR","frequency":100300000,"program":0,"image":30925,"file":"SLKCYY$$010001.jpg","data":"/9j/"}}"#
        let data = Data([0xff, 0xd8, 0xff])
        let logo = HDImage(frequencyHz: 100_300_000, program: 0, isLogo: true, data: data)
        #expect(ServerMessage.parse(text) == .hdImage(logo))

        let art = HDImage(frequencyHz: 100_300_000, program: 0, isLogo: false, data: data)
        func song(_ title: String) -> DigitalMetadata { DigitalMetadata(kind: "HDR", active: true, alias: title) }
        let start = Date()
        var tracker = DigitalTracker()
        tracker.update(logo)
        tracker.update(song("A"), frequencyHz: 0, date: start)
        #expect(tracker.image == logo)
        tracker.update(art, date: start + 100)
        tracker.update(song("B"), frequencyHz: 0, date: start + 105) // art came just ahead of its title
        #expect(tracker.image == art)
        let next = HDImage(frequencyHz: 100_300_000, program: 0, isLogo: false, data: Data([1]))
        tracker.update(next, date: start + 200)
        #expect(tracker.image == art)
        tracker.update(song("C"), frequencyHz: 0, date: start + 300)
        #expect(tracker.image == next)
        tracker.update(song("D"), frequencyHz: 0, date: start + 500)
        #expect(tracker.image == logo)
        tracker.clearLive()
        #expect(tracker.image == nil)
    }

    @Test func presets() {
        #expect(PresetFile.defaults.count == 22)
        #expect(!PresetFile.defaults.contains { $0.frequencyHz > 467_000_000 })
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

    @Test func rawDecodersSendNoPassband() {
        var e = TuningEngine(tune: TuneState(frequencyHz: 906_875_000, mode: .nfm))
        e.connectionOpened()
        _ = e.received(config: Self.config("mesh", center: 908_700_000, mode: .nfm), rate: 12_000, hdRate: 48_000, now: 0)
        var tune = e.tune
        tune.frequencyHz = 906_875_000
        tune.setDecoder(.meshtastic)
        let on = Self.sends(e.setTune(tune, now: 1)).joined()
        #expect(on.contains(#""mod":"empty""#) && on.contains(#""low_cut":null"#) && on.contains(#""secondary_mod":"meshtastic""#))
        tune.setDecoder(nil)
        let off = Self.sends(e.setTune(tune, now: 2)).joined()
        #expect(off.contains(#""mod":"nfm""#) && off.contains(#""low_cut":-4000"#) && off.contains(#""secondary_mod":false"#))
    }

    @Test func decodersAvoidBandEdges() {
        var e = TuningEngine(tune: TuneState(frequencyHz: 134_000_000, mode: .am))
        e.connectionOpened()
        e.received(profiles: [Profile(id: "s|low", name: "Airband 128-133 ACARS"), Profile(id: "s|high", name: "Airband 132-137")])
        _ = e.received(config: Self.config("high", center: 134_312_500, mode: .am), rate: 12_000, hdRate: 48_000, now: 0)
        // Listening there is fine; decoding moves to the profile that has it well inside.
        var tune = e.tune
        tune.frequencyHz = 131_550_000
        #expect(Self.sends(e.setTune(tune, now: 20)).allSatisfy { !$0.contains("selectprofile") })
        tune.setDecoder(.acars)
        #expect(Self.sends(e.setTune(tune, now: 40)).first?.contains("s|low") == true)
        let out = Self.sends(e.received(config: Self.config("low", center: 130_912_500, mode: .am), rate: 12_000, hdRate: 48_000, now: 41))
        #expect(out.joined().contains(#""secondary_mod":"acars""#))
        #expect(e.tune.frequencyHz == 131_550_000 && !e.needsTick)
    }

    @Test func decoderIsSentAndCleared() {
        var e = TuningEngine(tune: TuneState(frequencyHz: 131_550_000, mode: .am, squelch: -80))
        e.connectionOpened()
        _ = e.received(config: Self.config("air", center: 130_912_500, mode: .am), rate: 12_000, hdRate: 48_000, now: 0)
        var tune = e.tune
        tune.setDecoder(.acars)
        let on = Self.sends(e.setTune(tune, now: 1)).joined()
        #expect(on.contains(#""secondary_mod":"acars""#) && on.contains(#""squelch_level":-150"#) && on.contains(#""high_cut":6000"#))
        tune.setDecoder(nil)
        #expect(Self.sends(e.setTune(tune, now: 2)).joined().contains(#""secondary_mod":false"#))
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
