import Foundation
import OwrxKit

// owrx-probe <address> <MHz> <mode> [seconds] [HD program, from 0]
// Connects, tunes, and prints what arrives. The profile key, if any, comes
// from the OWRX_KEY environment variable so it stays out of shell history.
let args = CommandLine.arguments
guard args.count >= 4, let server = OwrxServer(address: args[1]), let hz = FrequencyText.parse(args[2]),
      let mode = OwrxMode(name: args[3]) else {
    print("usage: owrx-probe <address> <MHz> <mode> [seconds]")
    exit(2)
}
let seconds = args.count > 4 ? Double(args[4]) ?? 10 : 10
let program = args.count > 5 ? Int(args[5]) ?? 0 : 0
let session = OwrxSession(server: server, key: ProcessInfo.processInfo.environment["OWRX_KEY"] ?? "",
                          tune: TuneState(frequencyHz: hz, mode: mode, hdProgram: program))
let start = Date()
@Sendable func stamp() -> String { String(format: "%5.1f", Date().timeIntervalSince(start)) }

let events = Task {
    var tuned = false
    var meter = 0
    for await event in session.events {
        switch event {
        case .server(.sMeter(let dB)):
            meter += 1
            if meter % 40 == 1 { print(stamp(), "smeter", String(format: "%.1f dB", dB)) }
        case .server(.config), .server(.modes): break
        case .server(.profiles(let list)):
            print(stamp(), "profiles", list.count)
            // The session keeps a stored frequency only if the current
            // profile covers it, so ask again now that profiles are known.
            if !tuned { tuned = true; await session.setTune(TuneState(frequencyHz: hz, mode: mode, hdProgram: program)) }
        case .spans: break
        default: print(stamp(), event)
        }
    }
}
let audio = Task {
    var totals: [String: (frames: Int, peak: Float, difference: Float)] = [:]
    for await block in session.audio {
        let key = "\(Int(block.sampleRate)) Hz x\(block.channels)"
        var t = totals[key] ?? (0, 0, 0)
        t.frames += block.frames
        t.peak = max(t.peak, block.samples.reduce(0) { max($0, abs($1)) })
        if block.channels == 2 {
            for i in stride(from: 0, to: block.samples.count - 1, by: 2) {
                t.difference = max(t.difference, abs(block.samples[i] - block.samples[i + 1]))
            }
        }
        totals[key] = t
    }
    return totals
}
let fft = Task {
    var count = 0, bins = 0
    for await line in session.waterfall { count += 1; bins = line.bins.count }
    return (count, bins)
}
await session.connect()
try await Task.sleep(for: .seconds(seconds))
await session.disconnect()
for (key, t) in await audio.value {
    print("audio \(key): \(t.frames) frames, peak \(t.peak), max L-R \(t.difference)")
}
let lines = await fft.value
print("waterfall: \(lines.0) lines of \(lines.1) bins")
_ = await events.value
