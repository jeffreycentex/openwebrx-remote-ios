import Foundation

public enum SessionState: Sendable, Equatable {
    case connecting
    case connected
    case reconnecting(attempt: Int, at: Date, reason: String)
    /// The server has no free slot; retried every 15 s.
    case busy(retryAt: Date)
    case failed(String)
}

public enum SessionEvent: Sendable {
    case state(SessionState)
    case server(ServerMessage)
    case tuned(TuneState)
    case profile(id: String, span: Span)
    case spans([String: Span])
    case notice(String)
}

/// One OpenWebRX+ connection: a single WebSocket carrying control messages,
/// waterfall and audio, with reconnects. Create a new session per connection.
public actor OwrxSession {
    public struct Configuration: Sendable {
        public var outputRate = 12_000
        public var hdOutputRate = 48_000
        public var deadAfter = 15.0
        public init() {}
    }

    public nonisolated let events: AsyncStream<SessionEvent>
    public nonisolated let audio: AsyncStream<AudioBlock>
    public nonisolated let waterfall: AsyncStream<FFTLine>
    private let eventSink: AsyncStream<SessionEvent>.Continuation
    private let audioSink: AsyncStream<AudioBlock>.Continuation
    private let waterfallSink: AsyncStream<FFTLine>.Continuation

    private let server: OwrxServer
    private var meshChannels: [MeshChannel] = []
    private let configuration: Configuration
    private var engine: TuningEngine
    private var socket: URLSessionWebSocketTask?
    private var runTask: Task<Void, Never>?
    private var lastReceived = 0.0
    private var outbox: [String] = []
    private var isSending = false
    private var wantsWaterfall = true

    private var mono = ADPCMDecoder()
    private var hdMono = ADPCMDecoder()
    private var hdStereo = ADPCMDecoder()

    private enum End: Error { case busy, banned, badHandshake, silent }

    public init(server: OwrxServer, key: String = "", tune: TuneState,
                noiseReduction: (enabled: Bool, threshold: Int) = (false, 0),
                spans: [String: Span] = [:], configuration: Configuration = Configuration()) {
        self.server = server
        self.configuration = configuration
        engine = TuningEngine(tune: tune, noiseReduction: noiseReduction, spans: spans, key: key)
        (events, eventSink) = AsyncStream.makeStream()
        (audio, audioSink) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(200))
        (waterfall, waterfallSink) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(4))
    }

    // MARK: Control

    public func connect() {
        guard runTask == nil else { return }
        runTask = Task { await run() }
    }

    public func disconnect() {
        runTask?.cancel()
        runTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        eventSink.finish()
        audioSink.finish()
        waterfallSink.finish()
    }

    public func setTune(_ tune: TuneState) { apply(engine.setTune(tune, now: Self.now)) }
    public func selectProfile(_ id: String) { apply(engine.selectProfile(id, now: Self.now)) }
    public func setNoiseReduction(enabled: Bool, threshold: Int) {
        apply(engine.setNoiseReduction(enabled: enabled, threshold: threshold, now: Self.now))
    }
    /// Skips decoding waterfall lines while nothing shows them.
    public func setMeshChannels(_ hashtags: [String]) { meshChannels = hashtags.compactMap(MeshChannel.init(hashtag:)) }

    public func setWantsWaterfall(_ wanted: Bool) { wantsWaterfall = wanted }

    // MARK: Connection loop

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private func run() async {
        var failures = 0
        while !Task.isCancelled {
            if failures == 0 { eventSink.yield(.state(.connecting)) }
            var wasConnected = false
            do {
                try await runConnection { wasConnected = true }
            } catch let failure {
                // Our own watchdog cancels a silent socket; say why.
                let isSilent = Self.now - lastReceived >= configuration.deadAfter && !(failure is End)
                let error: any Error = isSilent ? End.silent : failure
                closeSocket()
                if Task.isCancelled { return }
                if wasConnected { failures = 0 }
                switch error {
                case End.banned:
                    eventSink.yield(.state(.failed("This receiver has banned our address. Bans usually last 12 hours.")))
                    return
                case End.busy:
                    let retry = 15.0
                    eventSink.yield(.state(.busy(retryAt: Date().addingTimeInterval(retry))))
                    try? await Task.sleep(for: .seconds(retry))
                    continue
                case let error as URLError where Self.isTLSFailure(error):
                    eventSink.yield(.state(.failed("Secure connection failed: \(error.localizedDescription)")))
                    return
                default:
                    break
                }
                let delay = min(30, pow(2, Double(min(failures, 5))))
                failures += 1
                eventSink.yield(.state(.reconnecting(attempt: failures, at: Date().addingTimeInterval(delay),
                                                     reason: Self.describe(error))))
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func runConnection(onConnected: () -> Void) async throws {
        guard let url = server.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.maximumMessageSize = 16 * 1024 * 1024
        self.socket = socket
        outbox = []
        isSending = false
        lastReceived = Self.now
        engine.connectionOpened()
        resetDecoders()
        socket.resume()

        // Cancels the socket after silence (which also covers a connect that
        // never completes) and drives delayed profile switches.
        let watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                await self.tick(socket)
            }
        }
        defer { watchdog.cancel() }

        try await socket.send(.string(ClientMessage.handshake))
        var greeted = false
        var connected = false
        while !Task.isCancelled {
            let message = try await socket.receive()
            lastReceived = Self.now
            switch message {
            case .data(let data):
                guard greeted else { throw End.badHandshake }
                handle(binary: data)
            case .string(let text):
                let parsed = ServerMessage.parse(text, meshChannels: meshChannels)
                if !greeted {
                    if case .backoff(let reason)? = parsed { throw Self.end(for: reason) }
                    guard case .handshake? = parsed else { throw End.badHandshake }
                    greeted = true
                }
                guard let parsed else { continue }
                if case .config = parsed, !connected {
                    connected = true
                    onConnected()
                    eventSink.yield(.state(.connected))
                }
                try handle(parsed)
            @unknown default:
                break
            }
        }
    }

    private func tick(_ current: URLSessionWebSocketTask) {
        guard current === socket else { return }
        if Self.now - lastReceived >= configuration.deadAfter {
            current.cancel(with: .goingAway, reason: nil)
        } else if engine.needsTick {
            apply(engine.tick(now: Self.now))
        }
    }

    private func closeSocket() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    private static func end(for reason: String) -> End {
        reason.lowercased().contains("banned") ? .banned : .busy
    }

    private static func isTLSFailure(_ error: URLError) -> Bool {
        [.secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
         .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
         .appTransportSecurityRequiresSecureConnection].contains(error.code)
    }

    private static func describe(_ error: any Error) -> String {
        switch error {
        case End.silent: "The receiver isn't responding."
        case End.badHandshake: "That address isn't an OpenWebRX receiver."
        default: (error as NSError).domain == NSPOSIXErrorDomain ? "The connection was lost." : error.localizedDescription
        }
    }

    // MARK: Messages

    private func handle(_ message: ServerMessage) throws {
        switch message {
        case .backoff(let reason):
            throw Self.end(for: reason)
        case .config(let config):
            eventSink.yield(.server(message))
            apply(engine.received(config: config, rate: configuration.outputRate,
                                  hdRate: configuration.hdOutputRate, now: Self.now))
        case .profiles(let profiles):
            engine.received(profiles: profiles)
            eventSink.yield(.server(message))
        case .packet(var packet):
            if packet.frequencyHz == 0 { packet.frequencyHz = engine.tune.frequencyHz }
            eventSink.yield(.server(.packet(packet)))
        case .log(let text):
            eventSink.yield(.server(message))
            if text.lowercased().contains("locked") { apply(engine.profileRefused(now: Self.now)) }
        default:
            eventSink.yield(.server(message))
        }
    }

    private func apply(_ outputs: [TuningEngine.Output]) {
        for output in outputs {
            switch output {
            case .send(let text): send(text)
            case .tuned(let tune): eventSink.yield(.tuned(tune))
            case .profile(let id, let span):
                eventSink.yield(.profile(id: id, span: span))
                eventSink.yield(.spans(engine.spans))
            case .notice(let text): eventSink.yield(.notice(text))
            case .resetAudio: resetDecoders()
            }
        }
    }

    /// Queues a message; one sender keeps them in order.
    private func send(_ text: String) {
        guard socket != nil else { return }
        outbox.append(text)
        guard !isSending else { return }
        isSending = true
        Task { await drainOutbox() }
    }

    private func drainOutbox() async {
        while let socket, !outbox.isEmpty {
            let next = outbox.removeFirst()
            // A failed send also ends the receive loop, which reconnects.
            try? await socket.send(.string(next))
        }
        isSending = false
    }

    private func resetDecoders() {
        mono.reset(); hdMono.reset(); hdStereo.reset()
    }

    private func handle(binary data: Data) {
        guard let type = data.first else { return }
        let bytes = [UInt8](data)
        let body = bytes[1...]
        switch type {
        case 0x01:
            guard wantsWaterfall, engine.isSettled, let span = engine.config.span else { return }
            let bins = StreamDecoder.fft(body, compressed: engine.config.fftCompression == "adpcm")
            if !bins.isEmpty { waterfallSink.yield(FFTLine(bins: bins, span: span)) }
        case 0x02:
            yieldAudio(body, &mono, stereo: false, rate: configuration.outputRate)
        case 0x04:
            yieldAudio(body, &hdMono, stereo: false, rate: configuration.hdOutputRate)
        case 0x06:
            yieldAudio(body, &hdStereo, stereo: true, rate: configuration.hdOutputRate)
        default:
            break
        }
    }

    private func yieldAudio(_ body: ArraySlice<UInt8>, _ decoder: inout ADPCMDecoder, stereo: Bool, rate: Int) {
        let compressed = engine.config.audioCompression == "adpcm"
        let pcm = compressed ? decoder.decodeFramed(body, stereo: stereo) : StreamDecoder.pcm(body, stereo: stereo)
        guard !pcm.isEmpty else { return }
        audioSink.yield(AudioBlock(samples: pcm.map { Float($0) / 32768 }, channels: stereo ? 2 : 1,
                                   sampleRate: Double(rate)))
    }
}

/// Stateless payload decoding.
public enum StreamDecoder {
    /// Samples the server pads compressed waterfall lines with.
    static let fftPadding = 10

    /// Waterfall bins in hundredths of a dB.
    public static func fft(_ body: ArraySlice<UInt8>, compressed: Bool) -> [Int16] {
        if compressed {
            var decoder = ADPCMDecoder()
            return Array(decoder.decodeRaw(body).dropFirst(fftPadding))
        }
        return body.withUnsafeBytes { raw in
            (0..<raw.count / 4).map { i in
                let bits = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self))
                let dB = Float(bitPattern: bits)
                return dB.isFinite ? Int16(min(max(dB, -300), 300) * 100) : -30_000
            }
        }
    }

    public static func pcm(_ body: ArraySlice<UInt8>, stereo: Bool) -> [Int16] {
        let samples = body.withUnsafeBytes { raw in
            (0..<raw.count / 2).map { Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) }
        }
        return stereo ? Array(samples.prefix(samples.count / 2 * 2)) : samples
    }
}
