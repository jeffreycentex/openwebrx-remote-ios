import Foundation
import Observation
import OwrxKit
import SwiftUI

/// The waterfall's picture and viewport. The server always sends the whole
/// profile, so zooming and panning happen on this device.
@MainActor
@Observable
final class WaterfallController {
    private(set) var frame: WaterfallFrame?
    private(set) var viewport = WaterfallViewport()

    @ObservationIgnored var onWantedChange: ((Bool) -> Void)?
    @ObservationIgnored var isInBackground = false { didSet { wantedMayHaveChanged() } }
    @ObservationIgnored private var visibleViews: Set<String> = []
    @ObservationIgnored private var lastWanted = false
    @ObservationIgnored private let renderer = WaterfallRenderer()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var viewportTask: Task<Void, Never>?

    var isWanted: Bool { !visibleViews.isEmpty && !isInBackground }

    func setVisible(_ visible: Bool, view: String) {
        if visible { visibleViews.insert(view) } else { visibleViews.remove(view) }
        wantedMayHaveChanged()
    }

    private func wantedMayHaveChanged() {
        guard isWanted != lastWanted else { return }
        lastWanted = isWanted
        onWantedChange?(isWanted)
    }

    func consume(_ stream: AsyncStream<FFTLine>) {
        task?.cancel()
        let renderer = renderer
        task = Task.detached { [weak self] in
            var last = ContinuousClock.now - .seconds(1)
            for await line in stream {
                // At most about 15 pictures per second; every line is kept.
                let now = ContinuousClock.now
                let draw = now - last >= .milliseconds(65)
                if draw { last = now }
                if let frame = await renderer.add(line, draw: draw) { await self?.show(frame) }
            }
        }
    }

    private func show(_ new: WaterfallFrame) {
        guard task != nil else { return }
        frame = new
    }

    func clear() {
        task?.cancel()
        task = nil
        frame = nil
        viewport = WaterfallViewport()
        Task { await renderer.clear(); _ = await renderer.setViewport(WaterfallViewport()) }
    }

    func apply(_ settings: WaterfallSettings) {
        Task {
            if let frame = await renderer.setLevels(auto: settings.autoLevels, floor: settings.floorDB,
                                                    ceiling: settings.ceilingDB) { show(frame) }
        }
    }

    func setViewport(_ new: WaterfallViewport) {
        let new = new.clamped()
        guard new != viewport else { return }
        viewport = new
        // Redrawing the history takes longer than a gesture update: always
        // render the latest one, never a queue of them.
        guard viewportTask == nil else { return }
        viewportTask = Task {
            var drawn: WaterfallViewport?
            while drawn != viewport {
                let target = viewport
                drawn = target
                if let frame = await renderer.setViewport(target) { show(frame) }
            }
            viewportTask = nil
        }
    }

    func zoom(by factor: Double, around fraction: Double? = nil) {
        var new = viewport
        new.zoom *= factor
        if let fraction { new.center = fraction }
        setViewport(new)
    }

    /// Keeps the tuned frequency in view when zoomed in.
    func follow(_ hz: Int, in span: Span) {
        guard viewport.zoom > 1, span.width > 0 else { return }
        let fraction = Double(hz - span.low) / Double(span.width)
        guard (0...1).contains(fraction) else { return }
        if fraction < viewport.start + viewport.width * 0.05 || fraction > viewport.start + viewport.width * 0.95 {
            var new = viewport
            new.center = fraction
            setViewport(new)
        }
    }
}
