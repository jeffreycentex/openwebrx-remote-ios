import AVFAudio
import Foundation
import OwrxKit

/// Plays the receiver's Float32 audio (mono or stereo) through `AVAudioEngine`.
/// Adapted from KiwiSDR Remote.
///
/// Graph: `AVAudioPlayerNode` → `mainMixerNode` → `AVAudioUnitEQ` (local
/// bandpass and notch) → `outputNode`. The player runs at the stream's rate
/// (12 kHz, or 48 kHz for broadcast FM and HD Radio) and the main mixer
/// converts it to the hardware format.
///
/// EQ bands: 0 = high-pass at the bandpass low edge, 1 = low-pass at the
/// high edge, 2 = parametric notch (−40 dB). Disabled filters are bypassed
/// per band.
///
/// ## Thread safety
///
/// `AudioOutput` is `@unchecked Sendable`. All of its mutable state, and every
/// call into `AVAudioEngine`, `AVAudioPlayerNode` and `AVAudioSession`, is
/// confined to one private serial `DispatchQueue` (`queue`):
///
/// - `enqueue(_:)` may be called from any thread or task. It only hops onto
///   the queue with `async`, so the caller (the audio consumer task) never
///   blocks and never touches the main actor.
/// - `start()` (async) and `stop()` hop onto the queue with `async`, so the
///   audio-session calls (`setCategory`, `setActive`), which can block for a
///   long time, never run on the main thread. Order is kept by the serial
///   queue: a `stop()` followed by a `start()` runs in that order.
/// - Notification handlers (interruption, media-services reset, engine
///   configuration change) copy the values they need out of the
///   `Notification` and hop onto the queue with `async`.
/// - Buffer completion handlers run on an internal AVFoundation thread. They
///   touch nothing but `QueuedFrames`, which has its own lock. They never touch
///   main-actor state.
/// - `queuedSeconds` reads `QueuedFrames` under its lock, from any thread.
final class AudioOutput: @unchecked Sendable {

    // MARK: Any-thread state

    private let queue = DispatchQueue(label: "org.jeffreyrandow.OwrxRemote.audio", qos: .userInitiated)
    private let queued = QueuedFrames()
    private let policy: PlaybackBufferPolicy
    private var observers: [any NSObjectProtocol] = []

    // MARK: Queue-confined state (only touched on `queue`)

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var eq: AVAudioUnitEQ?
    /// The local filter settings (only the bandpass / notch fields are used).
    private var filters = DSPSettings()
    private var format: AVAudioFormat?
    /// Rate of the last stream, used to build the next graph before the first block.
    private var lastSampleRate: Double = 12_000
    private var lastChannels = 1
    /// Bumped per block, so the idle check knows whether more audio came.
    private var blockCount = 0
    /// Between `start()` and `stop()`.
    private var isRunning = false
    /// An audio-session interruption (call, Siri, alarm) is in progress.
    private var isInterrupted = false
    /// The player node has been told to play (primed).
    private var isPlaying = false
    /// Over the maximum: dropping incoming blocks until back under target.
    private var isDropping = false
    private var volume: Float = 1

    init(policy: PlaybackBufferPolicy = PlaybackBufferPolicy()) {
        self.policy = policy
        registerObservers()
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Public API

    /// Seconds of audio scheduled on the player but not yet consumed. Any thread.
    var queuedSeconds: Double { queued.seconds }

    /// Activates the audio session and starts the engine on the audio queue,
    /// off the main thread (Xcode's "AVAudioSession hang risk"). Does nothing
    /// if already started.
    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                do {
                    try startOnQueue()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Stops playback, tears the engine down and deactivates the session
    /// (letting other apps' audio resume). Returns at once; the work runs on
    /// the audio queue.
    func stop() {
        queue.async { [self] in
            guard isRunning else { return }
            isRunning = false
            isInterrupted = false
            teardownEngine(stopNodes: true)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func startOnQueue() throws {
        guard !isRunning else { return }
        try configureAndActivateSession()
        isRunning = true
        isInterrupted = false
        buildEngine(sampleRate: lastSampleRate)
        try startEngineIfNeeded()
    }

    /// Queues one block for playback. Any thread; never blocks.
    func enqueue(_ block: AudioBlock) {
        queue.async { [self] in
            schedule(block)
        }
    }

    /// Output gain, 0...1 (mixer output volume).
    func setVolume(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        queue.async { [self] in
            volume = clamped
            engine?.mainMixerNode.outputVolume = clamped
        }
    }

    /// Applies the local bandpass / notch from `dsp`. Any thread; the change
    /// is applied live on the audio queue.
    func setFilters(_ dsp: DSPSettings) {
        queue.async { [self] in
            filters = dsp
            applyFilters()
        }
    }

    /// Restarts the engine if an interruption ended without `.shouldResume`
    /// (or the engine stopped for another reason). Call when the app becomes
    /// active again.
    func resumeIfNeeded() {
        queue.async { [self] in
            guard isRunning else { return }
            let engineStopped = !(engine?.isRunning ?? false)
            guard isInterrupted || engineStopped else { return }
            do {
                try configureAndActivateSession()
                if engine == nil { buildEngine(sampleRate: lastSampleRate) }
                try startEngineIfNeeded()
                isInterrupted = false
            } catch {
                // Still interrupted (e.g. a call is active); try again later.
            }
        }
    }

    // MARK: - Scheduling (queue)

    private func schedule(_ block: AudioBlock) {
        guard isRunning, !isInterrupted, !block.samples.isEmpty,
              block.sampleRate.isFinite, block.sampleRate > 0,
              let engine, engine.isRunning else { return }

        if let format, abs(format.sampleRate - block.sampleRate) > 1 || Int(format.channelCount) != block.channels {
            reconnectPlayer(sampleRate: block.sampleRate, channels: block.channels)
        }
        guard let player, let format else { return }

        let queuedBefore = queued.seconds
        switch policy.action(queuedSeconds: queuedBefore, isPlaying: isPlaying) {
        case .keepBuffering:
            if isPlaying {
                // Underrun: stop the clock and re-prime up to the target.
                player.pause()
                isPlaying = false
            }
        case .drop:
            // Too much queued (clock drift or a burst after a stall). Rather
            // than unscheduling queued buffers, skip new blocks until the
            // queue drains back under the target.
            isDropping = true
        case .play:
            break
        }
        if isDropping {
            if queuedBefore > policy.targetSeconds { return }
            isDropping = false
        }

        guard let buffer = Self.makeBuffer(block, format: format) else { return }
        let frames = Int(buffer.frameLength)
        let generation = queued.add(frames)
        let counter = queued
        player.scheduleBuffer(buffer, completionCallbackType: .dataConsumed) { _ in
            // Internal AVFoundation thread: only the locked counter.
            counter.complete(frames, generation: generation)
        }

        // Start only with a running engine (a configuration change may have
        // stopped it). playAudio() is the iOS 27 throwing replacement for
        // play(); on failure stay primed and retry with the next block.
        if !isPlaying, engine.isRunning,
           policy.action(queuedSeconds: queued.seconds, isPlaying: false) == .play {
            startPlayer()
        }
        // A transmission shorter than the jitter buffer would never start:
        // play what is queued when no more audio follows.
        blockCount &+= 1
        if !isPlaying {
            let count = blockCount
            queue.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, isRunning, !isInterrupted, !isPlaying, count == blockCount,
                      queued.seconds > 0, self.engine?.isRunning == true else { return }
                startPlayer()
            }
        }
    }

    private func startPlayer() {
        guard let player else { return }
        do {
            try player.playAudio()
            isPlaying = true
        } catch {
            isPlaying = false
        }
    }

    /// Deinterleaves a block into a player buffer.
    private static func makeBuffer(_ block: AudioBlock, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = block.frames
        let count = block.channels
        guard frames > 0, count == Int(format.channelCount),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channels = buffer.floatChannelData else { return nil }
        block.samples.withUnsafeBufferPointer { source in
            for channel in 0..<count {
                let destination = channels[channel]
                for frame in 0..<frames { destination[frame] = source[frame * count + channel] }
            }
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        return buffer
    }

    // MARK: - Engine (queue)

    private func configureAndActivateSession() throws {
        let session = AVAudioSession.sharedInstance()
        // Receive-only: .playback never asks for the microphone, so Bluetooth
        // stays in A2DP and route changes keep playing.
        try session.setCategory(.playback, mode: .default, options: [])
        try session.setActive(true)
    }

    private func buildEngine(sampleRate: Double) {
        teardownEngine(stopNodes: true)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(lastChannels)) else { return }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let eq = AVAudioUnitEQ(numberOfBands: 3)
        engine.attach(player)
        engine.attach(eq)
        let mixer = engine.mainMixerNode
        let hardware = engine.outputNode.inputFormat(forBus: 0)
        let outputFormat: AVAudioFormat? = hardware.sampleRate > 0 && hardware.channelCount > 0 ? hardware : nil
        do {
            // connectNode(_:to:format:) is the iOS 27 throwing replacement
            // for connect(_:to:format:). Player → mixer at the stream rate (the
            // mixer converts); mixer → EQ → output at the hardware format.
            try engine.connectNode(player, to: mixer, format: format)
            engine.disconnectNodeOutput(mixer)
            try engine.connectNode(mixer, to: eq, format: outputFormat)
            try engine.connectNode(eq, to: engine.outputNode, format: outputFormat)
        } catch {
            // Leave no half-built graph; the next start() or reset rebuilds.
            engine.stop()
            return
        }
        mixer.outputVolume = volume
        self.engine = engine
        self.player = player
        self.eq = eq
        self.format = format
        applyFilters()
        // No engine.prepare(): it raises an uncatchable Objective-C exception
        // on a graph error, while engine.start() throws a Swift error.
        lastSampleRate = sampleRate
        isPlaying = false
        isDropping = false
        queued.reset(sampleRate: sampleRate)
    }

    /// Drops the engine. With `stopNodes == false` (after a media-services
    /// reset) the old objects are released without being called.
    private func teardownEngine(stopNodes: Bool) {
        if stopNodes {
            player?.stop()
            engine?.stop()
            if let engine, let player {
                engine.detach(player)
            }
            if let engine, let eq {
                engine.detach(eq)
            }
        }
        engine = nil
        player = nil
        eq = nil
        format = nil
        isPlaying = false
        isDropping = false
        queued.reset(sampleRate: lastSampleRate)
    }

    private func startEngineIfNeeded() throws {
        guard let engine, !engine.isRunning else { return }
        try engine.start()
    }

    /// The stream changed between 12 and 48 kHz or mono and stereo: reconnect
    /// the player with the new format and re-prime.
    private func reconnectPlayer(sampleRate: Double, channels: Int) {
        lastChannels = channels
        guard let engine, let player,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(lastChannels)) else { return }
        player.stop()
        queued.reset(sampleRate: sampleRate)
        engine.disconnectNodeOutput(player)
        do {
            // Only the player's input to the mixer changes; mixer → EQ →
            // output stay at the hardware format.
            try engine.connectNode(player, to: engine.mainMixerNode, format: format)
        } catch {
            // Can't connect at the new rate: rebuild the whole graph instead.
            buildEngine(sampleRate: sampleRate)
            try? startEngineIfNeeded()
            return
        }
        self.format = format
        lastSampleRate = sampleRate
        isPlaying = false
        isDropping = false
        applyFilters() // re-clamp to the new Nyquist limit
    }

    /// Writes `filters` into the EQ bands (queue).
    private func applyFilters() {
        guard let eq, eq.bands.count >= 3 else { return }
        let rate = format?.sampleRate ?? lastSampleRate
        let nyquistMargin = max(rate / 2 - 50, 100)

        let bandpass = EQMath.clampedBandpass(
            lowHz: filters.bandpassLowHz,
            highHz: filters.bandpassHighHz,
            sampleRate: rate
        )
        let highPass = eq.bands[0]
        highPass.filterType = .highPass
        highPass.frequency = Float(bandpass.low)
        highPass.gain = 0
        highPass.bypass = !filters.bandpassEnabled

        let lowPass = eq.bands[1]
        lowPass.filterType = .lowPass
        lowPass.frequency = Float(bandpass.high)
        lowPass.gain = 0
        lowPass.bypass = !filters.bandpassEnabled

        let center = min(max(filters.notchHz, 20), nyquistMargin)
        let notch = eq.bands[2]
        notch.filterType = .parametric
        notch.frequency = Float(center)
        notch.bandwidth = Float(EQMath.octaves(centerHz: center, widthHz: filters.notchWidthHz))
        notch.gain = -40
        notch.bypass = !filters.notchEnabled

        eq.globalGain = 0
        eq.bypass = !(filters.bandpassEnabled || filters.notchEnabled)
    }

    // MARK: - Notifications

    private func registerObservers() {
        let center = NotificationCenter.default

        // iOS 27 lifecycle notifications (they replace the deprecated
        // interruptionNotification / InterruptionType / InterruptionOptions).
        // A system deactivation is an interruption; a resumption
        // recommendation ends it. Copy plain values out: the notification
        // and its context objects are not Sendable.
        observers.append(center.addObserver(
            forName: AVAudioSession.didBecomeInactiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let context = note.userInfo?[AVAudioSession.deactivationContextKey]
                    as? AVAudioSession.DeactivationContext,
                  context.source == .system else { return }
            self?.queue.async { [weak self] in
                self?.handleInterruption(began: true, shouldResume: false)
            }
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.resumptionRecommendationNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let context = note.userInfo?[AVAudioSession.resumptionContextKey]
                    as? AVAudioSession.ResumptionContext else { return }
            let shouldResume = context.recommendation == .shouldResume
            self?.queue.async { [weak self] in
                self?.handleInterruption(began: false, shouldResume: shouldResume)
            }
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.queue.async { [weak self] in
                self?.handleMediaServicesReset()
            }
        })

        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let source = (note.object as AnyObject?).map { ObjectIdentifier($0) }
            self?.queue.async { [weak self] in
                self?.handleConfigurationChange(engineID: source)
            }
        })
    }

    private func handleInterruption(began: Bool, shouldResume: Bool) {
        guard isRunning else { return }
        if began {
            // The system has already stopped the engine.
            isInterrupted = true
            player?.stop()
            isPlaying = false
            isDropping = false
            queued.reset(sampleRate: lastSampleRate)
        } else if shouldResume {
            do {
                try AVAudioSession.sharedInstance().setActive(true)
                try startEngineIfNeeded()
                isInterrupted = false
            } catch {
                // Stay interrupted; resumeIfNeeded() retries when the app is active.
            }
        }
        // Ended without .shouldResume: stay silent until resumeIfNeeded().
    }

    private func handleMediaServicesReset() {
        guard isRunning else { return }
        // All AVFoundation audio objects are invalid now: rebuild everything.
        teardownEngine(stopNodes: false)
        do {
            try configureAndActivateSession()
            buildEngine(sampleRate: lastSampleRate)
            try startEngineIfNeeded()
            isInterrupted = false
        } catch {
            isInterrupted = true // retried by resumeIfNeeded()
        }
    }

    private func handleConfigurationChange(engineID: ObjectIdentifier?) {
        guard isRunning, let engine else { return }
        if let engineID, engineID != ObjectIdentifier(engine) { return }
        // The engine stopped itself (output hardware changed, e.g. AirPods
        // with a different sample rate). The mixer → EQ → output links were
        // made at the old hardware format, so rebuild the graph and re-prime.
        guard !isInterrupted else {
            player?.stop()
            isPlaying = false
            isDropping = false
            queued.reset(sampleRate: lastSampleRate)
            return
        }
        buildEngine(sampleRate: format?.sampleRate ?? lastSampleRate)
        try? startEngineIfNeeded()
    }
}

/// Frames scheduled on the player but not yet consumed. Thread-safe (own
/// lock): written on the audio queue and from AVFoundation's completion
/// thread, read from anywhere. A generation number makes completions of
/// buffers flushed by `stop()` / a reset harmless.
final class QueuedFrames: @unchecked Sendable {
    private let lock = NSLock()
    private var frames = 0
    private var sampleRate: Double = 12_000
    private var generation = 0

    var seconds: Double {
        lock.lock()
        defer { lock.unlock() }
        return sampleRate > 0 ? Double(frames) / sampleRate : 0
    }

    /// Clears the count and starts a new generation.
    func reset(sampleRate: Double) {
        lock.lock()
        defer { lock.unlock() }
        frames = 0
        if sampleRate > 0 { self.sampleRate = sampleRate }
        generation &+= 1
    }

    /// Adds scheduled frames; returns the generation to pass to `complete`.
    func add(_ count: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        frames += count
        return generation
    }

    func complete(_ count: Int, generation: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard generation == self.generation else { return }
        frames = max(0, frames - count)
    }
}
