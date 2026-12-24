import Foundation

/// Keeps automatic and manual profile switches below OpenWebRX+'s bot
/// detector, which bans an address for 12 hours when switches come too fast:
/// each switch adds (10 - seconds since the last one), and 30 is a ban.
struct ProfileSwitchLimiter: Sendable {
    static let window = 10.0
    static let ceiling = 24.0
    static let minimumInterval = 1.0
    private var last = -Double.infinity
    private var score = 0.0

    private func projected(_ now: Double) -> Double {
        let dt = now - last
        guard dt.isFinite else { return 0 }
        return max(0, score - max(0, dt - Self.window)) + max(0, Self.window - dt)
    }

    /// Records and allows a switch at `now`, or returns false.
    mutating func allow(at now: Double) -> Bool {
        guard now - last >= Self.minimumInterval else { return false }
        let next = projected(now)
        guard next < Self.ceiling else { return false }
        score = next
        last = now
        return true
    }
}

/// The tuning rules, free of networking and clocks so they can be tested:
/// which profile covers a frequency, when `dspcontrol` may be sent, and what
/// to do when the profile changes.
public struct TuningEngine: Sendable {
    public enum Output: Sendable, Equatable {
        case send(String)
        /// The engine changed the tuning itself (not sent for `setTune`).
        case tuned(TuneState)
        case profile(id: String, span: Span)
        case notice(String)
        case resetAudio
    }

    /// Why we are waiting for a profile's configuration.
    private enum Reason: Sendable { case tuning, chosen, foreign }
    private struct Awaiting: Sendable { var id: String; var reason: Reason; var since: Double }

    static let switchTimeout = 5.0

    public private(set) var config = ServerConfig()
    public private(set) var profiles: [Profile] = []
    /// Real spans seen on this server, by profile ID.
    public private(set) var spans: [String: Span]
    public private(set) var tune: TuneState
    private var noiseReduction: (enabled: Bool, threshold: Int)
    private let key: String

    private var limiter = ProfileSwitchLimiter()
    private var pending: (id: String, reason: Reason)?
    private var pendingCenter: Int?
    private var awaiting: Awaiting?
    private var tried: Set<String> = []
    /// Tuned while the span was unknown: honor it over the profile's start.
    private var requested = false
    private var warnedDelay = false
    private var tuneDirty = false
    private var nrDirty = false
    private var sent: [String: DSPValue] = [:]
    private var started = false
    /// The profile we were on, to return to after a reconnect.
    private var settledID: String?
    private var isReconnect = false

    public init(tune: TuneState, noiseReduction: (enabled: Bool, threshold: Int) = (false, 0),
                spans: [String: Span] = [:], key: String = "") {
        self.tune = tune
        self.noiseReduction = noiseReduction
        self.spans = spans
        self.key = key
    }

    public var currentProfileID: String? { settledID }
    /// False while the profile is changing: the stream's frequencies are unknown.
    public var isSettled: Bool { settledID != nil && awaiting == nil }
    /// True while a switch waits (for the rate limit or the server), so the
    /// owner should call `tick` regularly.
    public var needsTick: Bool { pending != nil || awaiting != nil }

    // MARK: Connection

    public mutating func connectionOpened() {
        isReconnect = settledID != nil
        started = false
        awaiting = nil
        sent = [:]
        config = ServerConfig()
    }

    // MARK: Requests

    public mutating func setTune(_ new: TuneState, now: Double) -> [Output] {
        let old = tune
        guard let span = config.span, awaiting == nil else {
            tune = new
            tuneDirty = true
            tried = []
            requested = true
            return []
        }
        let isNewChannel = new.decoder != nil && (new.decoder != old.decoder || new.frequencyHz != old.frequencyHz)
        if isNewChannel, !span.containsWell(new.frequencyHz), let id = profile(coveringWell: new.frequencyHz) {
            tried = [settledID ?? ""]
            pending = (id, .tuning)
            warnedDelay = false
        } else if span.contains(new.frequencyHz) {
            if pending?.reason == .tuning { pending = nil }
        } else if let id = profile(covering: new.frequencyHz, excluding: [settledID ?? ""]) {
            tried = [settledID ?? ""]
            pending = (id, .tuning)
            warnedDelay = false
        } else if config.allowCenterChanges == true {
            pendingCenter = new.frequencyHz
        } else {
            tune = old
            return [.tuned(old), .notice("No profile on this receiver covers \(FrequencyText.mhz(new.frequencyHz)) MHz.")]
        }
        tune = new
        tuneDirty = true
        return flush(now: now)
    }

    public mutating func selectProfile(_ id: String, now: Double) -> [Output] {
        guard id != settledID || awaiting != nil else { pending = nil; return [] }
        pending = (id, .chosen)
        warnedDelay = false
        return flush(now: now)
    }

    public mutating func setNoiseReduction(enabled: Bool, threshold: Int, now: Double) -> [Output] {
        noiseReduction = (enabled, threshold)
        nrDirty = true
        return flush(now: now)
    }

    // MARK: Server messages

    public mutating func received(profiles new: [Profile]) { profiles = new }

    /// The server refused a locked profile: stop waiting for it.
    public mutating func profileRefused(now: Double) -> [Output] {
        guard awaiting != nil else { return [] }
        awaiting = nil
        return settle(reason: .foreign, now: now)
    }

    public mutating func received(config new: ServerConfig, rate: Int, hdRate: Int, now: Double) -> [Output] {
        let oldID = config.fullProfileID
        config.merge(new)
        var out: [Output] = []
        if !started {
            started = true
            nrDirty = noiseReduction.enabled
            out += [.send(ClientMessage.connectionProperties(rate: rate, hdRate: hdRate)), .send(ClientMessage.startDSP)]
        }
        guard let id = config.fullProfileID, config.span != nil else { return out }
        let hasCenter = new.centerHz != nil

        if let waiting = awaiting {
            // A switch arrives as two messages; the second has the new center.
            guard id == waiting.id else {
                awaiting = Awaiting(id: id, reason: .foreign, since: now)
                return hasCenter ? out + finishSwitch(now: now) : out
            }
            return hasCenter ? out + finishSwitch(now: now) : out
        }
        if id != oldID, !hasCenter {
            awaiting = Awaiting(id: id, reason: .foreign, since: now)
            return out
        }
        guard hasCenter || new.sampleRate != nil || id != oldID else { return out + flush(now: now) }
        return out + settle(reason: .foreign, now: now)
    }

    /// Call about four times a second while `needsTick`.
    public mutating func tick(now: Double) -> [Output] {
        if let waiting = awaiting, now - waiting.since > Self.switchTimeout {
            // The server only sends what changed, so profiles that share a
            // center frequency never send one.
            if config.fullProfileID == waiting.id { return finishSwitch(now: now) }
            awaiting = nil
            return [.notice("The receiver didn't switch profiles.")] + settle(reason: .foreign, now: now)
        }
        return flush(now: now)
    }

    // MARK: Rules

    private mutating func finishSwitch(now: Double) -> [Output] {
        let reason = awaiting?.reason ?? .foreign
        awaiting = nil
        return settle(reason: reason, now: now)
    }

    private mutating func settle(reason: Reason, now: Double) -> [Output] {
        guard let id = config.fullProfileID, let span = config.span else { return [] }
        spans[id] = span
        let isRequested = requested && !profiles.isEmpty
        requested = false
        let reason = isRequested ? .tuning : reason
        let previous = settledID
        let reconnected = isReconnect
        isReconnect = false
        settledID = id
        sent = [:]
        tuneDirty = true
        let before = tune
        var out: [Output] = [.profile(id: id, span: span), .resetAudio]

        let inSpan = span.contains(tune.frequencyHz)
        if reason == .chosen {
            useStartFrequency()
        } else if !inSpan {
            if reconnected, !isRequested, let previous, previous != id, profiles.contains(where: { $0.id == previous }) {
                pending = (previous, .tuning)
                tried = [id]
            } else if reason == .tuning {
                tried.insert(id)
                if let next = profile(covering: tune.frequencyHz, excluding: tried) {
                    pending = (next, .tuning)
                } else {
                    out.append(.notice("No profile on this receiver covers \(FrequencyText.mhz(tune.frequencyHz)) MHz."))
                    useStartFrequency()
                }
            } else if pending == nil {
                if previous != nil, previous != id {
                    out.append(.notice("Another listener changed the receiver's profile."))
                }
                useStartFrequency()
            }
        }
        if tune != before {
            out.append(.tuned(tune))
            if let name = config.startModeName, config.startMode == nil, tune.decoder == nil {
                out.append(.notice("This profile uses \(name.uppercased()), which this app can't decode. Playing it as \(tune.mode.label)."))
            }
        }
        return out + flush(now: now)
    }

    private mutating func useStartFrequency() {
        guard let span = config.span else { return }
        let start = config.startHz ?? (span.low + span.high) / 2
        tune.frequencyHz = span.contains(start) ? start : (span.low + span.high) / 2
        tune.setDecoder(config.startModeName.flatMap(PacketDecoder.init(rawValue:)))
        if let mode = config.startMode { tune.setMode(mode) }
    }

    /// The narrowest profile covering `hz`: real spans first, then the ones
    /// suggested by profile names (with some slack at the edges).
    func profile(covering hz: Int, excluding: Set<String>) -> String? {
        let candidates = profiles.filter { !excluding.contains($0.id) }
        let known = candidates.compactMap { p in spans[p.id].map { (p.id, $0) } }
            .filter { $0.1.contains(hz) }.min { $0.1.width < $1.1.width }
        if let known { return known.0 }
        let guesses = candidates.filter { spans[$0.id] == nil }.compactMap { p in p.estimatedSpan.map { (p.id, $0) } }
        if let inside = guesses.filter({ $0.1.contains(hz) }).min(by: { $0.1.width < $1.1.width }) { return inside.0 }
        let slack = 1_000_000
        return guesses.filter { $0.1.width > slack && Span(low: $0.1.low - slack, high: $0.1.high + slack).contains(hz) }
            .min { distance($0.1, hz) < distance($1.1, hz) }?.0
    }

    /// The narrowest other profile with `hz` away from its edges, for decoders,
    /// which need a clean signal.
    private func profile(coveringWell hz: Int) -> String? {
        profiles.filter { $0.id != settledID }.compactMap { p in (spans[p.id] ?? p.estimatedSpan).map { (p.id, $0) } }
            .filter { $0.1.containsWell(hz) }.min { $0.1.width < $1.1.width }?.0
    }

    private func distance(_ span: Span, _ hz: Int) -> Int { max(span.low - hz, hz - span.high, 0) }

    private mutating func flush(now: Double) -> [Output] {
        guard started, let center = config.centerHz, let span = config.span else { return [] }
        if awaiting != nil { return [] }
        if let next = pending {
            if next.id == settledID {
                pending = nil
            } else if limiter.allow(at: now) {
                pending = nil
                warnedDelay = false
                awaiting = Awaiting(id: next.id, reason: next.reason, since: now)
                return [.send(ClientMessage.selectProfile(next.id, key: key))]
            } else {
                defer { warnedDelay = true }
                return warnedDelay ? [] : [.notice("Waiting a moment before switching profiles, so the receiver doesn't ban us.")]
            }
        }
        if let hz = pendingCenter {
            pendingCenter = nil
            return [.send(ClientMessage.setCenter(hz, key: key))]
        }
        var out: [Output] = []
        if tuneDirty {
            tuneDirty = false
            let hz = min(max(tune.frequencyHz, span.low), span.high)
            var params: [String: DSPValue] = [
                "offset_freq": .int(hz - center),
                "mod": .string(tune.mode.rawValue),
                "low_cut": .int(tune.passband.low),
                "high_cut": .int(tune.passband.high),
                "squelch_level": .int(tune.hasSquelch ? tune.squelch : TuneState.squelchOff),
                "secondary_mod": tune.decoder.map { .string($0.rawValue) } ?? .bool(false),
            ]
            if tune.decoder?.isRaw == true {
                params["mod"] = .string("empty")
                params["low_cut"] = .null
                params["high_cut"] = .null
            }
            if tune.mode == .dmr { params["dmr_filter"] = .int(tune.dmrFilter) }
            if tune.mode == .hdr { params["audio_service_id"] = .int(tune.hdProgram) }
            let modeChanged = sent["mod"] != params["mod"]
            // A mode change sends everything, so the server can't keep an old edge.
            let delta = modeChanged ? params : params.filter { sent[$0.key] != $0.value }
            sent.merge(params) { $1 }
            if !delta.isEmpty { out.append(.send(ClientMessage.dsp(delta))) }
            if modeChanged { out.append(.resetAudio) }
        }
        if nrDirty {
            nrDirty = false
            out.append(.send(ClientMessage.dsp(["nr_enabled": .bool(noiseReduction.enabled),
                                                "nr_threshold": .int(noiseReduction.threshold)])))
        }
        return out
    }
}
