import CoreTransferable
import OwrxKit
import SwiftUI

struct PresetGrid: View {
    let isCompact: Bool
    let onEditAll: () -> Void
    let onEdit: (Preset) -> Void
    @Environment(RadioController.self) private var radio

    var body: some View {
        let presets = radio.settings.presets
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Quick Tune").font(.subheadline.weight(.semibold))
                Spacer()
                Button("Edit", action: onEditAll).font(.subheadline)
            }
            if presets.isEmpty { Text("No presets. Tap Edit to add some.").font(.footnote).foregroundStyle(.secondary) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                ForEach(presets) { preset in
                    Button { radio.select(preset) } label: {
                        VStack(spacing: 1) {
                            Text(preset.name).font(.footnote.weight(.semibold))
                            Text(FrequencyText.mhz(preset.frequencyHz) + (preset.mode.map { " · \($0.label)" } ?? ""))
                                .font(.caption2.monospacedDigit())
                                .opacity(0.75)
                        }
                    }
                    .buttonStyle(TileStyle(isOn: radio.isCurrent(preset), minHeight: isCompact ? 40 : 46))
                    .contextMenu {
                        Button("Edit Preset…", systemImage: "pencil") { onEdit(preset) }
                        Button("Save Current Frequency & Mode", systemImage: "bookmark.fill") {
                            var new = preset
                            new.frequencyHz = radio.tune.frequencyHz
                            new.mode = radio.tune.mode
                            radio.updatePreset(new)
                        }
                        Button("Delete Preset", systemImage: "trash", role: .destructive) { radio.removePreset(preset.id) }
                    }
                }
            }
        }
    }
}

struct CSVFile: Transferable {
    let name: String
    let text: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.text.utf8) }
            .suggestedFileName { "\($0.name).csv" }
    }
}

private struct LogHeader: View {
    let title: String
    let file: CSVFile
    let isEmpty: Bool
    let clear: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            ShareLink(item: file, preview: SharePreview("\(file.name).csv")) { Image(systemName: "square.and.arrow.up") }
                .accessibilityLabel("Export as CSV")
            Button("Clear", action: clear)
        }
        .font(.subheadline)
        .disabled(isEmpty)
    }
}

/// Live digital voice, HD Radio or RDS information, and the call log.
struct DigitalView: View {
    @Environment(RadioController.self) private var radio
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            live
            Divider()
            LogHeader(title: "Calls", file: CSVFile(name: "digital-log", text: CSV.digital(radio.digital.log)),
                      isEmpty: radio.digital.log.isEmpty) { radio.clearDigitalLog() }
            if radio.digital.log.isEmpty {
                Text("Digital voice calls appear here.").font(.footnote).foregroundStyle(.secondary)
            }
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(radio.digital.log) { entry in
                    let m = entry.metadata
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(m.source.isEmpty ? "?" : m.source) → \(m.target.isEmpty ? "?" : m.target)")
                            .font(.footnote.weight(.semibold))
                        Text([entry.date.formatted(date: .omitted, time: .standard), m.kind, m.slot.map { "TS\($0 + 1)" } ?? "",
                              FrequencyText.mhz(entry.frequencyHz), m.alias, m.detail].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var live: some View {
        if radio.tune.mode == .dmr {
            HStack(spacing: 8) { slot(0); slot(1) }
        } else if radio.tune.mode == .hdr {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 12) {
                    HDArtwork(size: 96)
                    if let m = radio.digital.latest, m.active { details(m, kind: "HD Radio") }
                }
                HDSyncLabel()
            }
        } else if let m = radio.digital.latest {
            details(m, kind: m.kind)
        } else {
            Text("Station and caller details appear here in digital modes, HD Radio and broadcast FM.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func details(_ m: DigitalMetadata, kind: String) -> some View {
        let isBroadcast = m.kind == "HDR" || m.kind == "RDS"
        return VStack(alignment: .leading, spacing: 3) {
            Text([kind, m.detail].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            Text(m.source.isEmpty ? "—" : m.source).font(.title2.weight(.semibold))
            if !m.alias.isEmpty { Text(m.alias).font(.headline) }
            if !m.target.isEmpty { Text(isBroadcast ? (m.kind == "RDS" ? "PI \(m.target)" : m.target) : "→ \(m.target)").foregroundStyle(.secondary) }
        }
    }

    private func slot(_ index: Int) -> some View {
        let m = radio.digital.slots[index]
        let active = m?.active == true
        return VStack(alignment: .leading, spacing: 2) {
            Label("TS\(index + 1)", systemImage: active ? "waveform" : "minus").font(.caption.weight(.semibold))
            Text(active ? m?.source ?? "" : "Idle").font(.headline).lineLimit(1)
            Text(active ? "→ \(m?.target ?? "") \(m?.alias ?? "")" : " ").font(.caption).lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(active ? Color.green.opacity(0.25) : theme.control, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Channels to decode, and the messages from them.
struct PacketView: View {
    @Environment(RadioController.self) private var radio
    @Environment(\.openURL) private var openURL
    @State private var choice = PacketDecoder.aprs
    @State private var expanded: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LogHeader(title: "Messages", file: CSVFile(name: "packet-log", text: CSV.packets(radio.packets)),
                      isEmpty: radio.packets.isEmpty) { radio.clearPackets() }
            VStack(spacing: 6) {
                decoderRow("Packet and aircraft decoders", [.aprs, .acars, .vdl2])
                decoderRow("Mesh decoders", [.meshtastic, .meshcore])
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                ForEach(choice.channels, id: \.self) { hz in
                    let isOn = radio.tune.decoder == choice && radio.tune.frequencyHz == hz
                    Button {
                        if isOn { radio.update { $0.setDecoder(nil) } } else { radio.tune(hz: hz, decoder: choice) }
                    } label: { Text(Self.channel(hz)).font(.footnote.weight(.semibold).monospacedDigit()) }
                        .buttonStyle(TileStyle(isOn: isOn, minHeight: 36))
                        .accessibilityLabel("\(choice.label) on \(Self.channel(hz)) megahertz")
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .disabled(!radio.canUse(choice))
            Text(hint).font(.footnote).foregroundStyle(.secondary)
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(radio.packets) { packet in row(packet) }
            }
        }
        .onChange(of: radio.tune.decoder, initial: true) { _, new in if let new { choice = new } }
    }

    /// No segment is selected when the choice is in the other row.
    private func decoderRow(_ title: String, _ decoders: [PacketDecoder]) -> some View {
        Picker(title, selection: Binding<PacketDecoder?>(
            get: { decoders.contains(choice) ? choice : nil }, set: { if let new = $0 { choice = new } }
        )) {
            ForEach(decoders) { Text($0.label).tag(Optional($0)) }
        }
        .pickerStyle(.segmented)
    }

    private static func channel(_ hz: Int) -> String { String(format: "%.3f", Double(hz) / 1e6) }

    private var hint: String {
        if !radio.canUse(choice) { return "This receiver doesn't decode \(choice.label)." }
        if let decoder = radio.tune.decoder {
            return "Decoding \(decoder.label) on \(FrequencyText.mhz(radio.tune.frequencyHz)) MHz. Tap the channel again to stop."
        }
        return "For another frequency, tune to it and choose \(choice.label) under the frequency."
    }

    private func row(_ packet: PacketMessage) -> some View {
        let title = [packet.flight, packet.source].filter { !$0.isEmpty }.joined(separator: " · ")
            + (packet.isMesh && !packet.destination.isEmpty ? " → \(packet.destination)" : "")
        let details = [packet.date.formatted(date: .omitted, time: .standard), packet.mode,
                       packet.isAircraft ? FrequencyText.mhz(packet.frequencyHz) : "", packet.kind, packet.path]
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title.isEmpty ? packet.mode : title).font(.footnote.weight(.semibold))
                if !packet.comment.isEmpty {
                    // Aircraft messages can run to dozens of lines: tap for the rest.
                    Text(packet.comment)
                        .font(packet.isAircraft ? .caption.monospaced() : .footnote)
                        .lineLimit(expanded.contains(packet.id) ? nil : 4)
                }
                Text(details.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture { expanded.formSymmetricDifference([packet.id]) }
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = "\(title)\n\(packet.comment)" }
            }
            Spacer(minLength: 0)
            if let url = mapURL(packet) {
                Button { openURL(url) } label: { Image(systemName: "map") }
                    .accessibilityLabel("Show \(packet.source) in Maps")
            }
        }
    }

    private func mapURL(_ packet: PacketMessage) -> URL? {
        guard let lat = packet.latitude, let lon = packet.longitude, abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        var parts = URLComponents(string: "https://maps.apple.com/")
        parts?.queryItems = [URLQueryItem(name: "ll", value: "\(lat),\(lon)"), URLQueryItem(name: "q", value: packet.source)]
        return parts?.url
    }
}

struct DSPControls: View {
    @Environment(RadioController.self) private var radio

    var body: some View {
        @Bindable var radio = radio
        let dsp = radio.dsp
        VStack(alignment: .leading, spacing: 12) {
            Text("On the receiver").font(.subheadline.weight(.semibold))
            Toggle("Noise reduction", isOn: $radio.dsp.noiseReduction)
            if dsp.noiseReduction {
                slider("Threshold", value: Binding(get: { Double(radio.dsp.noiseThreshold) }, set: { radio.dsp.noiseThreshold = Int($0) }),
                       range: -20...20, step: 1, unit: "dB")
            }
            Divider()
            Text("On this device").font(.subheadline.weight(.semibold))
            Toggle("Bandpass", isOn: $radio.dsp.bandpassEnabled)
            if dsp.bandpassEnabled {
                slider("Low", value: Binding(get: { dsp.bandpassLowHz }, set: { value in
                    var new = radio.dsp
                    new.bandpassLowHz = value
                    new.bandpassHighHz = max(new.bandpassHighHz, value + 100)
                    radio.dsp = new
                }), range: 50...3000, step: 50, unit: "Hz")
                slider("High", value: Binding(get: { dsp.bandpassHighHz }, set: { value in
                    var new = radio.dsp
                    new.bandpassHighHz = value
                    new.bandpassLowHz = min(new.bandpassLowHz, value - 100)
                    radio.dsp = new
                }), range: 150...5950, step: 50, unit: "Hz")
            }
            Toggle("Notch", isOn: $radio.dsp.notchEnabled)
            if dsp.notchEnabled {
                slider("Center", value: $radio.dsp.notchHz, range: 100...5000, step: 10, unit: "Hz")
                slider("Width", value: $radio.dsp.notchWidthHz, range: 10...1000, step: 10, unit: "Hz")
            }
            Text("Filters on this device change what you hear, not what is recorded.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, unit: String) -> some View {
        HStack {
            Text(title).frame(width: 72, alignment: .leading)
            Slider(value: value, in: range, step: step) { Text(title) }
            Text("\(Int(value.wrappedValue)) \(unit)").monospacedDigit().foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
        }
        .font(.footnote)
    }
}
