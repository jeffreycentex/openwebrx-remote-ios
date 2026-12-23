import AVFoundation
import CoreMedia
import Foundation
import OwrxKit

enum RecordingFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case wav, m4a
    var id: String { rawValue }
    var fileExtension: String { rawValue }
    var label: String { self == .wav ? "WAV (lossless)" : "M4A (AAC)" }
}

enum RecordingName {
    /// "2026-12-23_143012Z_162.550000MHz_NFM_<receiver>", in UTC.
    static func make(date: Date, frequencyHz: Int, mode: OwrxMode, receiver: String) -> String {
        let stamp = date.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)_\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)Z",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt, calendar: Calendar(identifier: .gregorian)))
        let name = receiver.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "-").prefix(32)
        return "\(stamp)_\(FrequencyText.full(frequencyHz))MHz_\(mode.label)" + (name.isEmpty ? "" : "_\(name)")
    }
}

/// Records the stream to WAV (16-bit PCM) or fragmented M4A (AAC), before the
/// local filters. Adapted from KiwiSDR Remote.
///
/// The stream switches between 12 kHz mono, 48 kHz mono and 48 kHz stereo
/// with the mode; a file has one format, so a change starts a new part. WAV
/// parts are also split at 1 GiB, well below the format's 4 GiB limit.
///
/// `append` may be called from any thread and never blocks. All file work is
/// confined to one serial queue.
final class Recorder: @unchecked Sendable {
    private static let maxWAVBytes = 1 << 30

    private let queue = DispatchQueue(label: "org.jeffreyrandow.OwrxRemote.recorder", qos: .userInitiated)
    private let directory: URL
    private let lock = NSLock()
    // Lock-protected snapshot.
    private var recording = false
    private var seconds = 0.0
    private var errorHandler: (@Sendable (String) -> Void)?
    // Queue-confined.
    private var format = RecordingFormat.wav
    private var baseName = ""
    private var part: Part?
    private var partCount = 0

    /// Documents/Recordings, visible in the Files app.
    static func recordingsDirectory() throws -> URL {
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
        let directory = documents.appendingPathComponent("Recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    init(directory: URL) { self.directory = directory }

    var isRecording: Bool { lock.withLock { recording } }
    var recordedSeconds: Double { lock.withLock { seconds } }
    /// Called on the recorder's queue when writing fails; what was written is kept.
    var onError: (@Sendable (String) -> Void)? {
        get { lock.withLock { errorHandler } }
        set { lock.withLock { errorHandler = newValue } }
    }

    /// Starts a recording; the file is created with the first audio.
    func start(format: RecordingFormat, baseName: String) {
        queue.sync {
            guard !isRecording else { return }
            self.format = format
            self.baseName = baseName
            partCount = 0
            lock.withLock { recording = true; seconds = 0 }
        }
    }

    /// Names the next part after what is tuned now.
    func nameNextPart(_ name: String) {
        queue.async { [self] in
            baseName = name
            partCount = 0
        }
    }

    func append(_ block: AudioBlock) {
        guard block.frames > 0 else { return }
        queue.async { [self] in write(block) }
    }

    /// Finishes the file. Blocks until everything appended is written.
    func stop() {
        queue.sync {
            guard isRecording else { return }
            lock.withLock { recording = false }
            do { try closePart() } catch { onError?("Couldn't finish the recording: \(error.localizedDescription)") }
        }
    }

    private func write(_ block: AudioBlock) {
        guard isRecording else { return }
        do {
            if let part, !part.matches(block) || (format == .wav && part.bytes >= Self.maxWAVBytes) {
                try closePart()
            }
            if part == nil {
                partCount += 1
                let suffix = partCount > 1 ? "_part\(partCount)" : ""
                part = try Part(url: uniqueURL("\(baseName)\(suffix)"), format: format,
                                sampleRate: block.sampleRate, channels: block.channels)
            }
            try part?.write(block)
            lock.withLock { seconds += Double(block.frames) / block.sampleRate }
        } catch {
            lock.withLock { recording = false }
            try? closePart()
            onError?("Recording stopped: \(error.localizedDescription)")
        }
    }

    private func closePart() throws {
        defer { part = nil }
        try part?.finish()
    }

    private func uniqueURL(_ name: String) -> URL {
        var url = directory.appendingPathComponent("\(name).\(format.fileExtension)")
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(name)-\(counter).\(format.fileExtension)")
            counter += 1
        }
        return url
    }
}

private enum RecorderError: LocalizedError {
    case unsupportedFormat, writerFailed
    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "The audio format isn't supported for recording."
        case .writerFailed: "The file couldn't be written."
        }
    }
}

/// One open file. Only used on the recorder's queue.
private final class Part {
    private enum Sink { case wav(AVAudioFile), m4a(FragmentedM4AWriter) }
    private let sink: Sink
    private let audioFormat: AVAudioFormat
    private(set) var bytes = 0

    init(url: URL, format: RecordingFormat, sampleRate: Double, channels: Int) throws {
        guard let audioFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                              channels: AVAudioChannelCount(channels), interleaved: true) else {
            throw RecorderError.unsupportedFormat
        }
        self.audioFormat = audioFormat
        switch format {
        case .wav:
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            sink = .wav(try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32,
                                        interleaved: true))
        case .m4a:
            sink = .m4a(try FragmentedM4AWriter(url: url, format: audioFormat))
        }
    }

    func matches(_ block: AudioBlock) -> Bool {
        block.channels == Int(audioFormat.channelCount) && block.sampleRate == audioFormat.sampleRate
    }

    func write(_ block: AudioBlock) throws {
        switch sink {
        case .wav(let file):
            guard let buffer = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: AVAudioFrameCount(block.frames)),
                  let data = buffer.floatChannelData else { throw RecorderError.unsupportedFormat }
            block.samples.withUnsafeBufferPointer { source in
                if let base = source.baseAddress { data[0].update(from: base, count: block.frames * block.channels) }
            }
            buffer.frameLength = AVAudioFrameCount(block.frames)
            try file.write(from: buffer)
        case .m4a(let writer):
            try writer.write(block)
        }
        bytes += block.frames * block.channels * 2
    }

    func finish() throws {
        switch sink {
        case .wav(let file): file.close()
        case .m4a(let writer): try writer.finish()
        }
    }
}

/// AAC in a fragmented M4A: completed 10-second fragments stay playable even
/// if iOS ends the app while recording.
private final class FragmentedM4AWriter {
    private let writer: AVAssetWriter
    private let receiver: AVAssetWriterInput.SampleBufferReceiver
    private let format: AVAudioFormat
    private var framesWritten: Int64 = 0

    init(url: URL, format: AVAudioFormat) throws {
        let channels = Int(format.channelCount)
        let bitRate = format.sampleRate < 16_000 ? 32_000 : 64_000
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: bitRate * channels,
        ]
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        writer.movieFragmentInterval = CMTime(seconds: 10, preferredTimescale: 600)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings,
                                       sourceFormatHint: format.formatDescription)
        guard writer.canAdd(input) else { throw RecorderError.unsupportedFormat }
        let receiver = writer.inputReceiver(for: input)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.receiver = receiver
        self.format = format
    }

    func write(_ block: AudioBlock) throws {
        if writer.status == .failed { throw writer.error ?? RecorderError.writerFailed }
        let data = block.samples.withUnsafeBytes { Data($0) }
        let buffer = CMReadySampleBuffer(CMReadySampleBuffer(
            audioDataBuffer: CMReadOnlyDataBlockBuffer(data),
            formatDescription: format.formatDescription,
            sampleCount: block.frames,
            presentationTimeStamp: CMTime(value: framesWritten, timescale: CMTimeScale(format.sampleRate))
        ))
        // Wait briefly if a fragment flush holds up the input.
        var appended = try receiver.appendImmediately(buffer)
        var tries = 0
        while !appended, writer.status == .writing, tries < 100 {
            Thread.sleep(forTimeInterval: 0.002)
            tries += 1
            appended = try receiver.appendImmediately(buffer)
        }
        guard appended else { throw writer.error ?? RecorderError.writerFailed }
        framesWritten += Int64(block.frames)
    }

    func finish() throws {
        guard writer.status == .writing else {
            if writer.status == .failed { throw writer.error ?? RecorderError.writerFailed }
            return
        }
        receiver.finish()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status == .failed { throw writer.error ?? RecorderError.writerFailed }
    }
}
