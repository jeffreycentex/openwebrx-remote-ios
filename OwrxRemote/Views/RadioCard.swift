import OwrxKit
import SwiftUI

/// Frequency, modes, signal, squelch, recording and volume.
struct RadioCard: View {
    let isCompact: Bool
    var body: some View {
        VStack(spacing: isCompact ? 8 : 14) {
            FrequencyDisplay(isCompact: isCompact)
            ModeGrid(isCompact: isCompact)
            SignalView()
            SquelchControl()
            if isCompact {
                HStack(spacing: 12) { RecordControl(isCompact: true).fixedSize(); VolumeSlider(isCompact: true) }
            } else {
                RecordControl()
                VolumeSlider()
            }
        }
    }
}

struct FrequencyDisplay: View {
    let isCompact: Bool
    @Environment(RadioController.self) private var radio
    @Environment(\.theme) private var theme
    @State private var showsKeypad = false
    @State private var stepCount = 0
    @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 40

    var body: some View {
        HStack(spacing: 10) {
            stepButton("minus", up: false)
            Button { showsKeypad = true } label: {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(FrequencyText.full(radio.tune.frequencyHz))
                        .font(.system(size: digitSize, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .contentTransition(.numericText())
                    Text("MHz").font(.headline).foregroundStyle(.secondary)
                }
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
        .overlay(alignment: .bottom) { stepMenu.offset(y: isCompact ? 12 : 16) }
        .padding(.bottom, isCompact ? 14 : 18)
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
            Label("Step \(radio.step.label)", systemImage: "ruler").font(.caption.weight(.medium)).lineLimit(1)
        }
        .accessibilityLabel("Tuning step \(radio.step.label)")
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
                        .buttonStyle(ChipStyle(minHeight: 42))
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
        Button(character) { if text.count < 11 { text += character } }.buttonStyle(ChipStyle(minHeight: 42))
    }

    private func enter(_ unit: String) -> some View {
        Button(unit) {
            guard let hz = parsed(unit) else { return }
            radio.tune(hz: hz)
            dismiss()
        }
        .buttonStyle(ChipStyle(isOn: true, minHeight: 42))
        .disabled(parsed(unit) == nil)
    }
}

/// Every mode the receiver offers, the bandwidth, and mode-specific choices.
struct ModeGrid: View {
    let isCompact: Bool
    @Environment(RadioController.self) private var radio
    @State private var showsBandwidth = false

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 5), count: isCompact ? 9 : 5)
    }

    var body: some View {
        VStack(spacing: 5) {
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(radio.analogModes, content: chip)
                if !isCompact { digitalRow }
            }
            if isCompact { HStack(spacing: 5) { digitalRow } }
            if radio.tune.mode == .dmr { dmrSlots }
            if radio.tune.mode == .hdr { hdStatus }
        }
        .font(.footnote.weight(.semibold))
    }

    @ViewBuilder
    private var digitalRow: some View {
        ForEach(radio.voiceModes, content: chip)
        if radio.hasPacketDecoder {
            Button("APRS") { radio.togglePacket() }
                .buttonStyle(ChipStyle(isOn: radio.tune.packet))
                .accessibilityHint("Decodes packets on this frequency")
        }
        Button { showsBandwidth = true } label: {
            Text(Self.bandwidth(radio.tune.passband.width))
        }
        .buttonStyle(ChipStyle())
        .disabled(radio.tune.mode.bandwidthRange == nil)
        .accessibilityLabel("Bandwidth \(Self.bandwidth(radio.tune.passband.width))")
        .popover(isPresented: $showsBandwidth) {
            BandwidthView().presentationCompactAdaptation(.popover)
        }
    }

    private func chip(_ mode: OwrxMode) -> some View {
        Button(Self.label(mode)) { radio.setMode(mode) }
            .buttonStyle(ChipStyle(isOn: radio.tune.mode == mode))
            .accessibilityAddTraits(radio.tune.mode == mode ? .isSelected : [])
            .accessibilityLabel(mode == .hdr ? "HD Radio" : mode == .bcfm ? "Stereo broadcast FM" : mode.label)
    }

    private static func label(_ mode: OwrxMode) -> String { mode == .hdr ? "HD" : mode.label }

    static func bandwidth(_ hz: Int) -> String {
        hz < 1000 ? "\(hz) Hz" : "\((Double(hz) / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz"
    }

    private var dmrSlots: some View {
        HStack(spacing: 5) {
            ForEach([(3, "TS1 + TS2"), (1, "TS1"), (2, "TS2")], id: \.0) { value, label in
                Button(label) { radio.update { $0.dmrFilter = value } }
                    .buttonStyle(ChipStyle(isOn: radio.tune.dmrFilter == value))
            }
        }
    }

    /// Programs once the station has listed them; until then, HD1 only.
    private var hdStatus: some View {
        let latest = radio.digital.latest.flatMap { $0.kind == "HDR" ? $0 : nil }
        let programs = latest?.programs ?? []
        return HStack(spacing: 5) {
            if programs.count > 1 {
                ForEach(programs) { program in
                    Button(program.label) { radio.update { $0.hdProgram = program.id } }
                        .buttonStyle(ChipStyle(isOn: radio.tune.hdProgram == program.id))
                }
            } else {
                HDSyncLabel().frame(maxWidth: .infinity, minHeight: 24)
            }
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
    var body: some View {
        let mode = radio.tune.mode
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Bandwidth", value: ModeGrid.bandwidth(radio.tune.passband.width)).font(.headline)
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
        let hasSquelch = squelch > TuneState.squelchOff && radio.tune.mode.hasSquelch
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
        .disabled(!radio.tune.mode.hasSquelch)
        .opacity(radio.tune.mode.hasSquelch ? 1 : 0.45)
    }
}
