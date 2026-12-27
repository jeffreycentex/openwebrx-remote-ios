import Foundation
import ImageIO
import Observation
import OwrxKit
import UIKit

enum RadioStatus: Equatable {
    case idle, connecting, streaming, reconnecting, failed
}

struct LogLine: Identifiable {
    let id = UUID()
    let date = Date()
    let text: String
}

/// The app's single radio model: settings, the current `OwrxSession`, audio,
/// waterfall, recording and decoded data. Audio goes from the session to the
/// player and recorder without touching the main actor.
@MainActor
@Observable
final class RadioController {
    // MARK: Settings

    private(set) var settings: AppSettings {
        didSet { if settings != oldValue { settings.save() } }
    }

    var tune: TuneState { settings.tune }
    var theme: Theme { Theme.named(settings.themeID) }

    var address: String {
        get { settings.address }
        set {
            guard newValue != settings.address else { return }
            settings.address = newValue
            settings.serverName = settings.servers.first { $0.address == newValue }?.name ?? ""
        }
    }
    var volume: Double {
        get { settings.volume }
        set { settings.volume = min(max(newValue, 0), 1); audio.setVolume(Float(settings.volume)) }
    }
    var step: TuningStep {
        get { settings.step }
        set { settings.step = newValue }
    }
    var recordingFormat: RecordingFormat {
        get { settings.recordingFormat }
        set { settings.recordingFormat = newValue }
    }
    var themeID: String {
        get { settings.themeID }
        set { settings.themeID = newValue }
    }
    var meshChannels: [String] {
        get { settings.meshChannels }
        set {
            settings.meshChannels = newValue
            if let session { Task { await session.setMeshChannels(newValue) } }
        }
    }
    var dsp: DSPSettings {
        get { settings.dsp }
        set {
            let old = settings.dsp
            guard newValue != old else { return }
            settings.dsp = newValue
            audio.setFilters(newValue)
            if newValue.noiseReduction != old.noiseReduction || newValue.noiseThreshold != old.noiseThreshold {
                nrDirty = true
                sendPending()
            }
        }
    }
    var waterfallSettings: WaterfallSettings {
        get { settings.waterfall }
        set {
            settings.waterfall = newValue
            waterfall.apply(newValue)
        }
    }

    // MARK: Published state

    private(set) var status = RadioStatus.idle
    private(set) var statusText = "Not connected"
    private(set) var notice: String?
    private(set) var serverVersion = ""
    private(set) var receiver: ReceiverDetails?
    private(set) var clients: Int?
    private(set) var profiles: [Profile] = []
    private(set) var profileID: String?
    private(set) var span: Span?
    private(set) var serverModes: Set<OwrxMode> = []
    private(set) var decoders: Set<PacketDecoder> = []
    private(set) var bookmarks: [Bookmark] = []
    private(set) var signalDB: Double?
    private(set) var squelchMargin = 10.0
    private(set) var audioFormatText: String?
    private(set) var isReceivingAudio = false
    private(set) var digital = DigitalTracker() {
        didSet { if digital.image != oldValue.image { hdArtwork = digital.image.flatMap { Self.decode($0.data) } } }
    }
    /// The song's art or the station's logo, on HD Radio.
    private(set) var hdArtwork: UIImage?
    private(set) var packets: [PacketMessage] = []
    private(set) var log: [LogLine] = []
    private(set) var isRecording = false
    private(set) var recordingStartedAt: Date?

    let waterfall = WaterfallController()

    var hasSession: Bool { session != nil }
    var canRecord: Bool { status == .streaming && recorder != nil }
    /// Not observed: read it from a `TimelineView`.
    var recordedSeconds: Double { recorder?.recordedSeconds ?? 0 }

    var analogModes: [OwrxMode] {
        serverModes.isEmpty ? OwrxMode.analog : OwrxMode.analog.filter(serverModes.contains)
    }
    var voiceModes: [OwrxMode] { OwrxMode.digitalVoice.filter(serverModes.contains) }
    /// Without the SDR's name when every profile starts with the same one.
    var profileName: String {
        guard let name = profiles.first(where: { $0.id == profileID })?.name else { return "Profile" }
        guard profiles.count > 1, let space = name.firstIndex(of: " ") else { return name }
        let prefix = name[...space]
        return profiles.allSatisfy { $0.name.hasPrefix(prefix) } ? String(name.dropFirst(prefix.count)) : name
    }

    var receiverTitle: String {
        if !settings.serverName.isEmpty { return settings.serverName }
        if let name = receiver?.name, !name.isEmpty { return name }
        return settings.address.isEmpty ? "OWRX+ Remote" : settings.address
    }

    // MARK: Plumbing

    private var session: OwrxSession?
    @ObservationIgnored private let audio = AudioOutput()
    @ObservationIgnored private let recorder = (try? Recorder.recordingsDirectory()).map(Recorder.init(directory:))
    @ObservationIgnored private let nowPlaying = NowPlayingController()
    @ObservationIgnored private let liveActivity = LiveActivityController()
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var serverKey = ""
    /// A frequency chosen while disconnected, applied once profiles are known.
    @ObservationIgnored private var offlineTune: TuneState?
    @ObservationIgnored private var tuneDirty = false
    @ObservationIgnored private var nrDirty = false
    @ObservationIgnored private var isSending = false
    @ObservationIgnored private var reconnectAt: Date?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var lastAudioAt = Date.distantPast
    @ObservationIgnored private var isActive = true

    init() {
        settings = AppSettings.load()
        audio.setVolume(Float(settings.volume))
        audio.setFilters(settings.dsp)
        waterfall.apply(settings.waterfall)
        waterfall.onWantedChange = { [weak self] wanted in
            guard let session = self?.session else { return }
            Task { await session.setWantsWaterfall(wanted) }
        }
        recorder?.onError = { [weak self] message in
            Task { @MainActor in
                self?.isRecording = false
                self?.recordingStartedAt = nil
                self?.show(message)
                self?.refreshSystemUI()
            }
        }
        nowPlaying.configure(
            isActive: { [weak self] in self?.hasSession ?? false },
            onPlay: { [weak self] in
                guard let self, !hasSession else { return }
                Task { await self.connect() }
            },
            onPause: { [weak self] in self?.disconnect() },
            onNext: { [weak self] in self?.selectAdjacentPreset(1) },
            onPrevious: { [weak self] in self?.selectAdjacentPreset(-1) }
        )
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stopRecording()
                self?.liveActivity.end()
            }
        }
    }

    // MARK: Connection

    func toggleConnection() async {
        if hasSession { disconnect() } else { await connect() }
    }

    func connect(to server: SavedServer) async {
        settings.address = server.address
        settings.serverName = server.name
        await connect()
    }

    func connect() async {
        disconnect()
        guard let server = OwrxServer(address: settings.address) else {
            status = .failed
            statusText = settings.address.isEmpty ? "Enter the receiver's address in Settings."
                : "“\(settings.address)” isn't a valid address."
            return
        }
        status = .connecting
        statusText = "Connecting…"
        serverKey = server.key
        let session = OwrxSession(
            server: server, key: magicKey(for: server), tune: settings.tune,
            noiseReduction: (settings.dsp.noiseReduction, settings.dsp.noiseThreshold),
            spans: settings.spans[server.key] ?? [:])
        self.session = session
        addLog("Connecting to \(server.host):\(server.port)")
        do {
            try await audio.start()
        } catch {
            guard self.session === session else { return }
            disconnect()
            status = .failed
            statusText = "Couldn't start audio: \(error.localizedDescription)"
            return
        }
        guard self.session === session else { return } // disconnected meanwhile
        startConsumers(session)
        await session.setWantsWaterfall(waterfall.isWanted)
        await session.setMeshChannels(settings.meshChannels)
        await session.connect()
        refreshSystemUI()
    }

    func disconnect() {
        guard let session else {
            dismissError()
            return
        }
        self.session = nil
        tasks.forEach { $0.cancel() }
        tasks = []
        Task { await session.disconnect() }
        stopRecording()
        audio.stop()
        liveActivity.end()
        liveActivityRequested = false
        status = .idle
        statusText = "Not connected"
        reconnectAt = nil
        resetServerState()
        addLog("Disconnected")
        refreshSystemUI()
    }

    /// Hides the error line; the log keeps the message.
    func dismissError() {
        if status == .failed { status = .idle; statusText = "Not connected" }
    }

    private func resetServerState() {
        receiver = nil; clients = nil; profiles = []; profileID = nil; span = nil
        serverModes = []; decoders = []; bookmarks = []
        signalDB = nil; audioFormatText = nil; isReceivingAudio = false
        digital.clearLive()
        waterfall.clear()
    }

    private func startConsumers(_ session: OwrxSession) {
        tasks.append(Task { [weak self] in
            for await event in session.events {
                guard let self, self.session === session else { return }
                self.handle(event)
            }
        })
        let audio = audio, recorder = recorder
        tasks.append(Task.detached { [weak self] in
            var lastReport = Date.distantPast
            var lastFormat = ""
            for await block in session.audio {
                audio.enqueue(block)
                recorder?.append(block)
                let format = "\(Int(block.sampleRate / 1000)) kHz \(block.channels == 2 ? "stereo" : "mono")"
                let now = Date()
                if format != lastFormat || now.timeIntervalSince(lastReport) > 0.5 {
                    lastFormat = format
                    lastReport = now
                    await self?.receivedAudio(format, at: now)
                }
            }
        })
        waterfall.consume(session.waterfall)
        // Notices when the audio pauses (squelch, or HD Radio without sync).
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                if self.isReceivingAudio, Date().timeIntervalSince(self.lastAudioAt) > 1.5 {
                    self.isReceivingAudio = false
                }
            }
        })
    }

    private func receivedAudio(_ format: String, at date: Date) {
        guard hasSession else { return }
        lastAudioAt = date
        if !isReceivingAudio { isReceivingAudio = true }
        if audioFormatText != format { audioFormatText = format }
    }

    // MARK: Events

    private func handle(_ event: SessionEvent) {
        switch event {
        case .state(let state): handle(state)
        case .server(let message): handle(message)
        case .tuned(let tune):
            // A choice made while this was on its way wins.
            guard !tuneDirty else { return }
            settings.tune = tune
            refreshSystemUI()
        case .profile(let id, let span):
            // The old profile's level says nothing about this one.
            if profileID != id { signalDB = nil }
            profileID = id
            self.span = span
            digital.clearLive()
            waterfall.follow(tune.frequencyHz, in: span)
        case .spans(let spans):
            settings.spans[serverKey] = spans
        case .notice(let text): show(text)
        }
    }

    private func handle(_ state: SessionState) {
        reconnectAt = nil
        switch state {
        case .connecting:
            status = .connecting
            statusText = "Connecting…"
        case .connected:
            status = .streaming
            statusText = "Connected"
            notice = nil
        case .reconnecting(let attempt, let at, let reason):
            status = .reconnecting
            statusText = "Reconnecting (attempt \(attempt))"
            reconnectAt = at
            signalDB = nil
            if attempt == 1 { show(reason) }
        case .busy(let at):
            status = .reconnecting
            statusText = "Receiver is full, trying again"
            reconnectAt = at
        case .failed(let message):
            disconnect()
            status = .failed
            statusText = message
        }
        addLog(statusText)
        refreshSystemUI()
    }

    private func handle(_ message: ServerMessage) {
        switch message {
        case .handshake(let version): serverVersion = version
        case .config(let config): if let margin = config.squelchMargin { squelchMargin = margin }
        case .profiles(let list):
            profiles = list
            if let wanted = offlineTune {
                offlineTune = nil
                apply(wanted)
            }
        case .modes(let modes, let decoders):
            serverModes = modes
            self.decoders = decoders
        case .bookmarks(let list): bookmarks = list
        case .details(let details): receiver = details
        case .clients(let count): clients = count
        case .sMeter(let dB):
            signalDB = dB
            refreshLiveActivity()
        case .metadata(let metadata):
            digital.update(metadata, frequencyHz: tune.frequencyHz)
            refreshSystemUI()
        case .hdImage(let image):
            // One for the previous station or program may still be on its way.
            guard tune.mode == .hdr, image.program ?? tune.hdProgram == tune.hdProgram,
                  abs((image.frequencyHz ?? tune.frequencyHz) - tune.frequencyHz) < 100_000 else { break }
            digital.update(image)
            refreshSystemUI()
        case .packet(let packet):
            // The receiver already drops Meshtastic's repeats.
            if packet.mode == PacketDecoder.meshcore.label, packets.prefix(20).contains(where: packet.isRepeat) { break }
            packets.insert(packet, at: 0)
            if packets.count > 500 { packets.removeLast() }
        case .log(let text): if !text.isEmpty { show(text) }
        case .backoff: break
        }
    }

    // MARK: Tuning

    /// Choosing a mode turns the decoder off, unless one is given.
    func tune(hz: Int, mode: OwrxMode? = nil, decoder: PacketDecoder? = nil) {
        var new = tune
        new.frequencyHz = min(max(hz, FrequencyText.validHz.lowerBound), FrequencyText.validHz.upperBound)
        if let mode = decoder?.mode ?? mode {
            new.setDecoder(decoder.flatMap { canUse($0) ? $0 : nil })
            new.setMode(mode)
        }
        if new.frequencyHz != tune.frequencyHz { new.hdProgram = 0 }
        apply(new)
    }

    func step(up: Bool) { tune(hz: FrequencyText.step(tune.frequencyHz, by: step.rawValue, up: up)) }

    func setMode(_ mode: OwrxMode) { tune(hz: tune.frequencyHz, mode: mode) }

    func update(_ change: (inout TuneState) -> Void) {
        var new = tune
        change(&new)
        apply(new)
    }

    /// The receiver has it, or we aren't connected and can't tell yet.
    func canUse(_ decoder: PacketDecoder) -> Bool { !hasSession || decoders.contains(decoder) }

    func autoSquelch() {
        guard let signalDB else { return }
        update { $0.squelch = min(max(Int((signalDB + squelchMargin).rounded()), -149), 0) }
    }

    private func apply(_ new: TuneState) {
        let old = tune
        guard new != old || offlineTune != nil || !hasSession else { return }
        settings.tune = new
        if new.frequencyHz != old.frequencyHz || new.mode != old.mode || new.hdProgram != old.hdProgram {
            digital.clearLive()
            if let span { waterfall.follow(new.frequencyHz, in: span) }
            if isRecording { recorder?.nameNextPart(recordingName) }
        }
        if status == .streaming, !profiles.isEmpty {
            tuneDirty = true
            sendPending()
        } else {
            offlineTune = new
        }
        refreshSystemUI()
    }

    /// One sender, so changes arrive in order and dragging a slider sends
    /// only the latest value.
    private func sendPending() {
        guard !isSending, let session else { tuneDirty = tuneDirty && session != nil; return }
        isSending = true
        Task {
            while self.session === session, tuneDirty || nrDirty {
                if tuneDirty {
                    let tune = settings.tune
                    tuneDirty = false
                    await session.setTune(tune)
                }
                if nrDirty {
                    nrDirty = false
                    await session.setNoiseReduction(enabled: dsp.noiseReduction, threshold: dsp.noiseThreshold)
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
            isSending = false
            if self.session !== session { tuneDirty = false; nrDirty = false }
        }
    }

    func selectProfile(_ id: String) {
        guard let session else { return }
        Task { await session.selectProfile(id) }
    }

    // MARK: Presets

    func select(_ preset: Preset) { tune(hz: preset.frequencyHz, mode: preset.mode) }
    func isCurrent(_ preset: Preset) -> Bool {
        preset.frequencyHz == tune.frequencyHz && (preset.mode == nil || preset.mode == tune.mode)
    }
    func setPresets(_ presets: [Preset]) { settings.presets = Array(presets.prefix(PresetFile.maxPresets)) }
    func updatePreset(_ preset: Preset) {
        guard let index = settings.presets.firstIndex(where: { $0.id == preset.id }) else { return }
        settings.presets[index] = preset
    }
    func removePreset(_ id: UUID) { settings.presets.removeAll { $0.id == id } }

    private func selectAdjacentPreset(_ offset: Int) {
        let presets = settings.presets
        guard !presets.isEmpty else { return }
        let index = presets.firstIndex(where: isCurrent).map { $0 + offset } ?? (offset > 0 ? 0 : presets.count - 1)
        select(presets[(index + presets.count) % presets.count])
    }

    // MARK: Servers and keys

    var isSavedServer: Bool { settings.servers.contains { $0.address == settings.address } }

    func saveServer(name: String) {
        guard OwrxServer(address: settings.address) != nil else { return }
        settings.serverName = name
        if let index = settings.servers.firstIndex(where: { $0.address == settings.address }) {
            settings.servers[index].name = name
        } else {
            settings.servers.append(SavedServer(name: name, address: settings.address))
        }
    }

    func removeServers(at offsets: IndexSet) { settings.servers.remove(atOffsets: offsets) }

    private func magicKey(for server: OwrxServer) -> String {
        Keychain.get(Keychain.magicKeyAccount(server: server.key)) ?? ""
    }

    var hasMagicKey: Bool { OwrxServer(address: settings.address).map { !magicKey(for: $0).isEmpty } ?? false }

    /// Saves (or with "" deletes) the key; used from the next connection.
    func setMagicKey(_ key: String) {
        guard let server = OwrxServer(address: settings.address) else { return }
        if !Keychain.set(key, for: Keychain.magicKeyAccount(server: server.key)) { show("Couldn't save the key.") }
    }

    // MARK: Recording

    func toggleRecording() { isRecording ? stopRecording() : startRecording() }

    private var recordingName: String {
        RecordingName.make(date: Date(), frequencyHz: tune.frequencyHz, mode: tune.mode, receiver: receiverTitle)
    }

    private func startRecording() {
        guard canRecord, let recorder else { return }
        recorder.start(format: settings.recordingFormat, baseName: recordingName)
        isRecording = true
        recordingStartedAt = Date()
        refreshSystemUI()
    }

    private func stopRecording() {
        guard isRecording else { return }
        recorder?.stop()
        isRecording = false
        recordingStartedAt = nil
        refreshSystemUI()
    }

    // MARK: Logs

    func clearDigitalLog() { digital.clearLog() }
    func clearPackets() { packets = [] }

    private func show(_ text: String) {
        addLog(text)
        notice = text
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { notice = nil }
        }
    }

    private func addLog(_ text: String) {
        guard log.last?.text != text else { return }
        log.append(LogLine(text: text))
        if log.count > 300 { log.removeFirst() }
    }

    // MARK: Lock Screen

    func sceneActivityChanged(isActive: Bool, isBackground: Bool) {
        self.isActive = isActive
        liveActivity.isAppActive = isActive
        waterfall.isInBackground = isBackground
        if isActive { audio.resumeIfNeeded() }
    }

    private func refreshSystemUI() {
        let song = digital.latest.flatMap { m -> String? in
            guard m.kind == "HDR" || m.kind == "RDS" else { return nil }
            let parts = [m.kind == "HDR" ? m.target : "", m.alias].filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: " – ")
        }
        let title = "\(FrequencyText.full(tune.frequencyHz)) MHz \(tune.mode.label)"
        nowPlaying.update(title: song ?? title, subtitle: song == nil ? receiverTitle : title,
                          isPlaying: status == .streaming, artwork: hdArtwork)
        refreshLiveActivity()
    }

    /// Images come from strangers over the air, so the decoded size is limited.
    private static func decode(_ data: Data) -> UIImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 600] as CFDictionary
        return CGImageSourceCreateWithData(data as CFData, nil)
            .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }.map { UIImage(cgImage: $0) }
    }

    private func refreshLiveActivity() {
        guard hasSession else { return }
        let state = RadioActivityAttributes.ContentState(
            frequencyText: FrequencyText.full(tune.frequencyHz), modeText: tune.mode.label, statusText: statusText,
            sMeterLabel: Signal.label(signalDB), sMeterFraction: Signal.fraction(signalDB), isRecording: isRecording,
            recordingStartedAt: recordingStartedAt, reconnectAt: reconnectAt)
        if liveActivity.isActive {
            liveActivity.update(state)
        } else if status == .streaming, isActive, !liveActivityRequested {
            liveActivityRequested = true
            liveActivity.start(receiverName: receiverTitle, state: state)
        }
    }
    /// One request per connection: the user may have dismissed it.
    @ObservationIgnored private var liveActivityRequested = false
}

enum Signal {
    static let range = -110.0...0.0
    static func fraction(_ dB: Double?) -> Double {
        guard let dB else { return 0 }
        return min(max((dB - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
    }
    static func label(_ dB: Double?) -> String { dB.map { "\(Int($0.rounded())) dB" } ?? "—" }
}
