import OwrxKit
import SwiftUI

/// Tap to tune, drag to pan, pinch to zoom. Always drawn with the axis of the
/// frame on screen, so taps land where they look.
struct WaterfallCard: View {
    let height: CGFloat
    let isInnerDisplay: Bool

    @Environment(RadioController.self) private var radio
    @State private var showsLevels = false
    @State private var tapCount = 0
    @State private var pinchStart: WaterfallViewport?

    private var waterfall: WaterfallController { radio.waterfall }
    private var viewName: String { isInnerDisplay ? "inner" : "compact" }
    private var isShown: Bool {
        isInnerDisplay ? radio.waterfallSettings.showsOnInnerDisplay : radio.waterfallSettings.showsOnCompactScreen
    }
    private func setShown(_ shown: Bool) {
        if isInnerDisplay { radio.waterfallSettings.showsOnInnerDisplay = shown } else { radio.waterfallSettings.showsOnCompactScreen = shown }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            if isShown {
                GeometryReader { proxy in picture(width: proxy.size.width) }
                    .frame(height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                scale
            }
        }
        .sensoryFeedback(.selection, trigger: tapCount)
        .onChange(of: isShown, initial: true) { waterfall.setVisible(isShown, view: viewName) }
        .onDisappear { waterfall.setVisible(false, view: viewName) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Waterfall").font(.subheadline.weight(.semibold))
            if isShown {
                if let frame = waterfall.frame {
                    Text("\(Self.spanText(frame.widthHz)) · \(frame.viewport.zoom.formatted(.number.precision(.fractionLength(0...1))))×")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                zoomButton("minus", factor: 0.5, isEnabled: waterfall.viewport.zoom > 1)
                zoomButton("plus", factor: 2, isEnabled: waterfall.viewport.zoom < WaterfallViewport.maxZoom)
                menu
            } else {
                Spacer(minLength: 4)
                Button("Show") { setShown(true) }.buttonStyle(.bordered).controlSize(.small)
            }
        }
    }

    private func zoomButton(_ symbol: String, factor: Double, isEnabled: Bool) -> some View {
        Button {
            // Around the tuned frequency, if it's in this profile.
            let fraction = radio.span.map { Double(radio.tune.frequencyHz - $0.low) / Double($0.width) }
            waterfall.zoom(by: factor, around: fraction.flatMap { (0...1).contains($0) ? $0 : nil })
        } label: { Image(systemName: symbol).frame(width: 24, height: 20) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .disabled(!isEnabled || waterfall.frame == nil)
            .accessibilityLabel(factor > 1 ? "Zoom in" : "Zoom out")
    }

    private var menu: some View {
        @Bindable var radio = radio
        return Menu {
            Button("Hide waterfall", systemImage: "eye.slash") { setShown(false) }
            Button("Show whole profile", systemImage: "arrow.left.and.right") { waterfall.setViewport(WaterfallViewport()) }
            Toggle("Bookmarks and presets", isOn: $radio.waterfallSettings.showsMarkers)
            Toggle("Automatic levels", isOn: $radio.waterfallSettings.autoLevels)
            if !radio.waterfallSettings.autoLevels {
                Button("Levels…", systemImage: "slider.horizontal.3") { showsLevels = true }
            }
            if !radio.bookmarks.isEmpty {
                Menu("Receiver bookmarks") {
                    ForEach(radio.bookmarks) { bookmark in
                        Button("\(bookmark.name) – \(FrequencyText.mhz(bookmark.frequencyHz))") {
                            radio.tune(hz: bookmark.frequencyHz, mode: bookmark.mode, decoder: bookmark.decoder)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle").imageScale(.large)
        }
        .accessibilityLabel("Waterfall options")
        .popover(isPresented: $showsLevels) {
            WaterfallLevels().presentationCompactAdaptation(.popover)
        }
    }

    private func picture(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if let frame = waterfall.frame {
                Image(decorative: frame.image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .frame(width: width, height: height)
                tuningMarker(frame, width: width)
                if radio.waterfallSettings.showsMarkers { markers(frame, width: width) }
            } else {
                Text(radio.hasSession ? "Waiting for the waterfall…" : "Connect to see the waterfall")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .gesture(tap(width: width))
        .gesture(pan(width: width))
        .simultaneousGesture(pinch)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Waterfall")
        .accessibilityValue(waterfall.frame.map { "\(Self.mhz($0.hz(at: 0))) to \(Self.mhz($0.hz(at: 1)))" } ?? "No data")
    }

    private func tuningMarker(_ frame: WaterfallFrame, width: CGFloat) -> some View {
        let tune = radio.tune
        let x = frame.fraction(of: Double(tune.frequencyHz)) * width
        let low = frame.fraction(of: Double(tune.frequencyHz + tune.passband.low)) * width
        let high = frame.fraction(of: Double(tune.frequencyHz + tune.passband.high)) * width
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(.yellow.opacity(0.2)).frame(width: max(high - low, 2), height: height).offset(x: low)
            Rectangle().fill(.yellow.opacity(0.9)).frame(width: 1.5, height: height).offset(x: x - 0.75)
        }
        .allowsHitTesting(false)
        .opacity(high >= 0 && low <= width ? 1 : 0)
    }

    /// Names of bookmarks and presets in view, skipping any that would overlap.
    private func markers(_ frame: WaterfallFrame, width: CGFloat) -> some View {
        struct Marker: Identifiable { let id: String; let name: String; let hz: Int; let mode: OwrxMode?; let decoder: PacketDecoder?; let x: CGFloat }
        let all = radio.bookmarks.map { ("b\($0.id)", $0.name, $0.frequencyHz, $0.mode, $0.decoder) }
            + radio.settings.presets.map { ("p\($0.id)", $0.name, $0.frequencyHz, $0.mode, nil) }
        var shown: [Marker] = []
        for (id, name, hz, mode, decoder) in all.sorted(by: { $0.2 < $1.2 }) {
            let x = frame.fraction(of: Double(hz)) * width
            guard x >= 0, x <= width, x - (shown.last?.x ?? -100) >= 62 else { continue }
            shown.append(Marker(id: id, name: name, hz: hz, mode: mode, decoder: decoder, x: x))
        }
        return ZStack(alignment: .topLeading) {
            ForEach(shown) { marker in
                Rectangle().fill(.white.opacity(0.5)).frame(width: 1, height: 8).offset(x: marker.x, y: height - 8)
                Button { radio.tune(hz: marker.hz, mode: marker.mode, decoder: marker.decoder) } label: {
                    Text(marker.name)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule())
                        .frame(width: 60)
                }
                .buttonStyle(.plain)
                .offset(x: min(max(marker.x - 30, 0), width - 60), y: height - 26)
            }
        }
    }

    private var scale: some View {
        HStack {
            if let frame = waterfall.frame {
                Text(Self.mhz(frame.hz(at: 0)))
                Spacer()
                Text(Self.mhz(frame.hz(at: 0.5)))
                Spacer()
                Text(Self.mhz(frame.hz(at: 1)))
            } else {
                Text(" ")
            }
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    // MARK: Gestures

    private func tap(width: CGFloat) -> some Gesture {
        SpatialTapGesture().onEnded { value in
            guard let frame = waterfall.frame, width > 0 else { return }
            radio.tune(hz: FrequencyText.snap(frame.hz(at: value.location.x / width), to: radio.step.rawValue))
            tapCount += 1
        }
    }

    private func pan(width: CGFloat) -> HorizontalPan {
        HorizontalPan { distance in
            guard pinchStart == nil, width > 0 else { return }
            var new = waterfall.viewport
            new.center -= distance / width * new.width
            waterfall.setViewport(new)
        }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = pinchStart ?? waterfall.viewport
                pinchStart = start
                // The frequency under the fingers stays there.
                let anchor = start.start + value.startAnchor.x * start.width
                var new = start
                new.zoom = min(max(start.zoom * value.magnification, 1), WaterfallViewport.maxZoom)
                new.center = anchor + (0.5 - value.startAnchor.x) * new.width
                waterfall.setViewport(new)
            }
            .onEnded { _ in pinchStart = nil }
    }

    static func mhz(_ hz: Double) -> String { String(format: "%.3f MHz", hz / 1e6) }
    static func spanText(_ hz: Double) -> String {
        hz >= 1e6 ? String(format: "%.1f MHz", hz / 1e6) : String(format: "%.0f kHz", hz / 1e3)
    }
}

/// A sideways drag. Up and down drags fail at once, so the page around the
/// waterfall can scroll; a `DragGesture` would hold on to them.
private struct HorizontalPan: UIGestureRecognizerRepresentable {
    /// Called with the distance since the last call, in points.
    let onMove: (CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1 // two fingers zoom
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .began || pan.state == .changed else { return }
        let distance = pan.translation(in: pan.view).x
        pan.setTranslation(.zero, in: pan.view)
        onMove(distance)
    }
}

private struct WaterfallLevels: View {
    @Environment(RadioController.self) private var radio
    var body: some View {
        let settings = radio.waterfallSettings
        VStack(alignment: .leading, spacing: 12) {
            Text("Waterfall levels").font(.headline)
            LabeledContent("Floor", value: "\(Int(settings.floorDB)) dB")
            Slider(value: Binding(get: { settings.floorDB }, set: { value in
                radio.waterfallSettings.floorDB = value
                radio.waterfallSettings.ceilingDB = max(settings.ceilingDB, value + 10)
            }), in: -150 ... -30, step: 1) { Text("Floor") }
            LabeledContent("Ceiling", value: "\(Int(settings.ceilingDB)) dB")
            Slider(value: Binding(get: { settings.ceilingDB }, set: { value in
                radio.waterfallSettings.ceilingDB = value
                radio.waterfallSettings.floorDB = min(settings.floorDB, value - 10)
            }), in: -120...0, step: 1) { Text("Ceiling") }
        }
        .padding()
        .frame(width: 280)
    }
}
