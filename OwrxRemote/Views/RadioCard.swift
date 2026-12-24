import OwrxKit
import SwiftUI

/// Frequency, step, width, modes, signal, squelch, recording and volume.
struct RadioCard: View {
    let isCompact: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: isCompact ? 8 : 14) {
            FrequencyDisplay(isCompact: isCompact)
            ModePicker(isCompact: isCompact)
            SignalView()
            SquelchControl()
            audioRow
        }
    }

    /// One line, or two at accessibility text sizes, where one can't fit.
    private var audioRow: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            RecordControl().fixedSize()
            VolumeSlider()
        }
    }
}

/// − frequency +, with the tuning step, bandwidth and message decoder underneath.
struct FrequencyDisplay: View {
    let isCompact: Bool
    @Environment(RadioController.self) private var radio
    @Environment(\.theme) private var theme
    @State private var showsKeypad = false
    @State private var showsBandwidth = false
    @State private var stepCount = 0
    @ScaledMetric private var digitSize: CGFloat

    init(isCompact: Bool) {
        self.isCompact = isCompact
        _digitSize = ScaledMetric(wrappedValue: isCompact ? 44 : 48, relativeTo: .largeTitle)
    }

    var body: some View {
        VStack(spacing: isCompact ? 5 : 7) {
            HStack(spacing: 10) {
                stepButton("minus", up: false)
                Button { showsKeypad = true } label: {
                    Text(FrequencyText.full(radio.tune.frequencyHz))
                        .font(.system(size: digitSize, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.3)
                        .contentTransition(.numericText())
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Frequency \(FrequencyText.mhz(radio.tune.frequencyHz)) megahertz")
                .accessibilityHint("Opens a keypad")
                .popover(isPresented: $showsKeypad) {
                    FrequencyKeypad { showsKeypad = false }
                        .themed(theme)
                        .presentationCompactAdaptation(.popover)
                }
                stepButton("plus", up: true)
            }
            HStack(spacing: 8) {
                stepMenu
                if radio.tune.decoder?.isRaw != true { bandwidthButton }
                if !radio.decoders.isEmpty { decoderMenu }
            }
        }
        .sensoryFeedback(.selection, trigger: stepCount)
    }

    private func stepButton(_ symbol: String, up: Bool) -> some View {
        Button {
            radio.step(up: up)
            stepCount += 1
        } label: {
            Image(systemName: symbol).font(.title3.weight(.semibold)).frame(width: 34, height: 34)
        }
        .buttonStyle(.bordered)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel("\(up ? "Up" : "Down") \(radio.step.label)")
    }

    private var stepMenu: some View {
        @Bindable var radio = radio
        return Menu {
            Picker("Tuning step", selection: $radio.step) {
                ForEach(TuningStep.allCases) { Text($0.label).tag($0) }
            }
        } label: {
            Text("Step \(radio.step.label)")
        }
        .menuStyle(.button)
        .buttonStyle(ChipStyle())
        .accessibilityLabel("Tuning step \(radio.step.label)")
    }

    private var bandwidthButton: some View {
        let text = BandwidthView.text(radio.tune.passband.width)
        return Button { showsBandwidth = true } label: {
            Text("Width \(text)").monospacedDigit()
        }
        .buttonStyle(ChipStyle())
        .disabled(radio.tune.mode.bandwidthRange == nil)
        .accessibilityLabel("Bandwidth \(text)")
        .popover(isPresented: $showsBandwidth) {
            BandwidthView().themed(theme).presentationCompactAdaptation(.popover)
        }
    }

    private var decoderMenu: some View {
        let current = radio.tune.decoder
        return Menu {
            Picker("Decode", selection: Binding(get: { current }, set: { new in radio.update { $0.setDecoder(new) } })) {
                Text("Off").tag(PacketDecoder?.none)
                ForEach(PacketDecoder.allCases.filter(radio.decoders.contains)) { Text($0.label).tag(Optional($0)) }
            }
        } label: {
            Text(current?.label ?? "Decode")
        }
        .menuStyle(.button)
        .buttonStyle(ChipStyle(isOn: current != nil))
        .accessibilityLabel("Decoder \(current?.label ?? "off")")
        .accessibilityHint("Decodes messages on this frequency")
    }
}

/// A keypad in a popover, so the system keyboard never covers the radio.
private struct FrequencyKeypad: View {
    let dismiss: () -> Void
    @Environment(RadioController.self) private var radio
    @State private var text = ""

    private func parsed(_ unit: String) -> Int? { FrequencyText.parse("\(text) \(unit)") }

    var body: some View {
        VStack(spacing: 8) {
            Text(text.isEmpty ? "Frequency" : text)
                .font(.system(.title, design: .monospaced).weight(.medium))
                .foregroundStyle(text.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 8)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(["123", "456", "789"], id: \.self) { row in
                    GridRow { ForEach(Array(row), id: \.self) { key(String($0)) } }
                }
                GridRow {
                    key(".").disabled(text.contains("."))
                    key("0")
                    Button { text = String(text.dropLast()) } label: { Image(systemName: "delete.left") }
                        .buttonStyle(TileStyle(minHeight: 42))
                        .disabled(text.isEmpty)
                        .accessibilityLabel("Delete")
                }
            }
            .font(.title3.weight(.medium))
            HStack(spacing: 6) { enter("kHz"); enter("MHz") }
        }
        .padding(12)
        .frame(width: 240)
    }

    private func key(_ character: String) -> some View {
        Button(character) { if text.count < 11 { text += character } }.buttonStyle(TileStyle(minHeight: 42))
    }

    private func enter(_ unit: String) -> some View {
        Button(unit) {
            guard let hz = parsed(unit) else { return }
            radio.tune(hz: hz)
            dismiss()
        }
        .buttonStyle(TileStyle(isOn: true, minHeight: 42))
        .disabled(parsed(unit) == nil)
    }
}

/// Segmented pickers for every mode the receiver offers, then the choices a
/// digital mode adds. The single column is too narrow for all the analog modes
/// in one row, so FM and HD Radio get their own.
struct ModePicker: View {
    let isCompact: Bool
    @Environment(RadioController.self) private var radio

    private static let fmModes: Set<OwrxMode> = [.nfm, .wfm, .bcfm, .hdr]

    private var rows: [(title: String, modes: [OwrxMode])] {
        let analog = radio.analogModes
        let analogRows = isCompact ? [("Mode", analog)] : [
            ("AM, sideband and CW modes", analog.filter { !Self.fmModes.contains($0) }),
            ("FM modes", analog.filter(Self.fmModes.contains)),
        ]
        return (analogRows + [("Digital voice modes", radio.voiceModes)]).filter { !$0.1.isEmpty }
    }

    var body: some View {
        VStack(spacing: 6) {
            ForEach(rows, id: \.title) { row in
                // No segment is selected when the mode is in another row, or
                // a decoder works without one.
                Picker(row.title, selection: Binding<OwrxMode?>(
                    get: { radio.tune.decoder?.isRaw != true && row.modes.contains(radio.tune.mode) ? radio.tune.mode : nil },
                    set: { if let mode = $0 { radio.setMode(mode) } }
                )) {
                    ForEach(row.modes) { mode in
                        Text(mode == .hdr ? "HD" : mode.label)
                            .accessibilityLabel(mode == .hdr ? "HD Radio" : mode == .bcfm ? "Stereo broadcast FM" : mode.label)
                            .tag(Optional(mode))
                    }
                }
            }
            if radio.tune.mode == .dmr { dmrSlots }
            if radio.tune.mode == .hdr { hdStatus }
        }
        .pickerStyle(.segmented)
    }

    private var dmrSlots: some View {
        Picker("DMR time slot", selection: Binding(
            get: { radio.tune.dmrFilter }, set: { value in radio.update { $0.dmrFilter = value } }
        )) {
            Text("TS1 + TS2").tag(3)
            Text("TS1").tag(1)
            Text("TS2").tag(2)
        }
    }

    /// Programs once the station has listed them; until then, HD1 only.
    @ViewBuilder
    private var hdStatus: some View {
        let latest = radio.digital.latest.flatMap { $0.kind == "HDR" ? $0 : nil }
        let programs = latest?.programs ?? []
        if programs.count > 1 {
            Picker("HD Radio program", selection: Binding(
                get: { radio.tune.hdProgram }, set: { value in radio.update { $0.hdProgram = value } }
            )) {
                ForEach(programs) { Text($0.label).tag($0.id) }
            }
        }
        if let latest, latest.active, radio.isReceivingAudio {
            HStack(spacing: 10) {
                HDArtwork(size: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(latest.alias.isEmpty ? latest.source : latest.alias).font(.subheadline.weight(.semibold))
                    Text(latest.target.isEmpty ? "HD\(radio.tune.hdProgram + 1) synced" : latest.target)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        } else {
            HDSyncLabel().frame(maxWidth: .infinity, minHeight: 24)
        }
    }
}

/// The song's art or the station's logo; nothing until one arrives, which can
/// take a minute.
struct HDArtwork: View {
    let size: CGFloat
    @Environment(RadioController.self) private var radio
    var body: some View {
        if let image = radio.hdArtwork {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                // Logos are often made for a white background.
                .background(.white)
                .clipShape(RoundedRectangle(cornerRadius: size / 8, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

/// HD Radio is silent until it locks, which can take 15 seconds or more.
struct HDSyncLabel: View {
    @Environment(RadioController.self) private var radio
    var body: some View {
        let latest = radio.digital.latest.flatMap { $0.kind == "HDR" ? $0 : nil }
        let hasSync = latest.map { $0.active || !$0.programs.isEmpty } ?? false
        HStack(spacing: 6) {
            if radio.status != .streaming {
                Text("HD Radio")
            } else if !hasSync {
                ProgressView().controlSize(.small)
                Text("Waiting for HD Radio sync…")
            } else if !radio.isReceivingAudio {
                ProgressView().controlSize(.small)
                Text("Synced, waiting for audio…")
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("HD\(radio.tune.hdProgram + 1) synced")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

private struct BandwidthView: View {
    @Environment(RadioController.self) private var radio

    static func text(_ hz: Int) -> String {
        hz < 1000 ? "\(hz) Hz" : "\((Double(hz) / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz"
    }

    var body: some View {
        let mode = radio.tune.mode
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Bandwidth", value: Self.text(radio.tune.passband.width)).font(.headline)
            if let (range, step) = mode.bandwidthRange {
                Slider(value: Binding(
                    get: { min(max(Double(radio.tune.passband.width), Double(range.lowerBound)), Double(range.upperBound)) },
                    set: { width in radio.update { $0.passband = mode.passband(width: Int(width)) } }
                ), in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step)) { Text("Bandwidth") }
            }
            Button("Default for \(mode.label)") { radio.update { $0.passband = mode.defaultPassband } }
        }
        .padding()
        .frame(width: 280)
    }
}

/// Signal bar with the squelch threshold marked on it.
struct SignalView: View {
    @Environment(RadioController.self) private var radio
    @Environment(\.theme) private var theme

    var body: some View {
        let fraction = Signal.fraction(radio.signalDB)
        let squelch = radio.tune.squelch
        let hasSquelch = squelch > TuneState.squelchOff && radio.tune.hasSquelch
        let isOpen = !hasSquelch || (radio.signalDB ?? -200) >= Double(squelch)
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(Signal.label(radio.signalDB)).font(.headline.monospacedDigit())
                Spacer()
                if radio.status == .streaming {
                    Text(radio.isReceivingAudio ? radio.audioFormatText ?? "" : hasSquelch && !isOpen ? "Squelched" : "No audio")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.control)
                    Capsule().fill(isOpen ? Color.green : Color.gray).frame(width: proxy.size.width * fraction)
                    if hasSquelch {
                        Capsule().fill(Color.orange).frame(width: 3, height: 14)
                            .offset(x: proxy.size.width * Signal.fraction(Double(squelch)) - 1.5)
                    }
                }
            }
            .frame(height: 8)
            .animation(.linear(duration: 0.15), value: fraction)
        }
        .accessibilityElement(children: .combine)
    }
}

struct SquelchControl: View {
    @Environment(RadioController.self) private var radio
    private static let lowest = -120

    var body: some View {
        let squelch = radio.tune.squelch
        HStack(spacing: 10) {
            Text("Squelch").font(.footnote.weight(.medium))
            Slider(value: Binding(
                get: { Double(max(squelch, Self.lowest)) },
                set: { value in radio.update { $0.squelch = Int(value) <= Self.lowest ? TuneState.squelchOff : Int(value) } }
            ), in: Double(Self.lowest)...0, step: 1) { Text("Squelch") }
            Text(squelch <= Self.lowest ? "Off" : "\(squelch) dB")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
            Button("Auto") { radio.autoSquelch() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(radio.signalDB == nil)
                .accessibilityHint("Sets the squelch just above the current signal")
        }
        .disabled(!radio.tune.hasSquelch)
        .opacity(radio.tune.hasSquelch ? 1 : 0.45)
    }
}
