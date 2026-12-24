import Foundation
import OwrxKit

struct SavedServer: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var address: String
    var title: String { name.isEmpty ? address : name }
}

struct WaterfallSettings: Codable, Equatable, Sendable {
    var showsOnInnerDisplay = true
    var showsOnCompactScreen = true
    var autoLevels = true
    var floorDB = -100.0
    var ceilingDB = -25.0
    var showsMarkers = true
}

/// Everything saved between launches, except magic keys (Keychain).
struct AppSettings: Codable, Equatable {
    var address = ""
    var serverName = ""
    var servers: [SavedServer] = []
    var tune = TuneState()
    var step = TuningStep.khz100
    var presets = PresetFile.defaults
    var dsp = DSPSettings()
    var waterfall = WaterfallSettings()
    var recordingFormat = RecordingFormat.wav
    var volume = 1.0
    var themeID = Theme.system.id
    /// MeshCore "#name" channels to read, besides Public.
    var meshChannels = MeshChannel.defaultHashtags
    /// Profile spans learned per server, so presets can switch profiles.
    var spans: [String: [String: Span]] = [:]

    init() {}

    /// A field that is missing or unreadable takes its default.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
            if let decoded = try? c.decodeIfPresent(T.self, forKey: key) { value = decoded }
        }
        read(.address, &address); read(.serverName, &serverName); read(.servers, &servers)
        read(.tune, &tune); read(.step, &step); read(.presets, &presets); read(.dsp, &dsp)
        read(.waterfall, &waterfall); read(.recordingFormat, &recordingFormat); read(.volume, &volume)
        read(.themeID, &themeID); read(.spans, &spans); read(.meshChannels, &meshChannels)
        volume = min(max(volume, 0), 1)
    }

    private static let key = "settings"

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return settings
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
