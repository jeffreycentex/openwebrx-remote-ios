import CoreGraphics
import Foundation
import OwrxKit

/// The visible part of the profile's span.
struct WaterfallViewport: Equatable, Sendable {
    static let maxZoom = 32.0
    /// 1 shows the whole profile.
    var zoom = 1.0
    /// Center as a fraction of the profile's span.
    var center = 0.5

    var width: Double { 1 / zoom }
    var start: Double { center - width / 2 }

    func clamped() -> WaterfallViewport {
        var v = self
        v.zoom = min(max(zoom, 1), Self.maxZoom)
        v.center = min(max(center, v.width / 2), 1 - v.width / 2)
        return v
    }
}

struct WaterfallFrame: @unchecked Sendable {
    // CGImage is immutable.
    let image: CGImage
    let span: Span
    let viewport: WaterfallViewport

    var lowHz: Double { Double(span.low) + viewport.start * Double(span.width) }
    var widthHz: Double { viewport.width * Double(span.width) }
    func hz(at fraction: Double) -> Double { lowHz + fraction * widthHz }
    func fraction(of hz: Double) -> Double { (hz - lowHz) / widthHz }
}

/// Turns waterfall lines into an image, off the main actor. Keeps the raw
/// lines, so zooming redraws the whole history sharply.
actor WaterfallRenderer {
    static let width = 1024
    static let height = 288

    private var lines: [[Int16]] = [] // newest last
    private var span: Span?
    private var viewport = WaterfallViewport()
    private var pixels = [UInt32](repeating: 0xFF00_0000, count: width * height)
    private var auto = true
    private var floorDB = -100.0
    private var ceilingDB = -25.0
    private var smoothed: (low: Double, high: Double)?
    private let palette = WaterfallRenderer.makePalette()

    func clear() {
        lines = []
        smoothed = nil
        span = nil
        pixels = [UInt32](repeating: 0xFF00_0000, count: Self.width * Self.height)
    }

    func setLevels(auto: Bool, floor: Double, ceiling: Double) -> WaterfallFrame? {
        self.auto = auto
        floorDB = floor
        ceilingDB = ceiling
        redraw()
        return frame()
    }

    func setViewport(_ new: WaterfallViewport) -> WaterfallFrame? {
        guard new != viewport else { return nil }
        viewport = new
        redraw()
        return frame()
    }

    /// Adds a line. Returns nil when `draw` is false.
    func add(_ line: FFTLine, draw: Bool) -> WaterfallFrame? {
        if line.span != span || lines.last?.count != line.bins.count {
            clear()
            span = line.span
        }
        lines.append(line.bins)
        if lines.count > Self.height { lines.removeFirst(lines.count - Self.height) }

        let row = resample(line.bins)
        updateLevels(row)
        // Newest at the top.
        pixels.withUnsafeMutableBufferPointer { p in
            guard let base = p.baseAddress else { return }
            memmove(base + Self.width, base, (Self.height - 1) * Self.width * 4)
        }
        paint(row, at: 0)
        return draw ? frame() : nil
    }

    private func redraw() {
        for index in 0..<Self.height {
            let line = lines.count - 1 - index
            if line >= 0 {
                paint(resample(lines[line]), at: index)
            } else {
                for x in 0..<Self.width { pixels[index * Self.width + x] = 0xFF00_0000 }
            }
        }
    }

    /// One value per pixel, keeping the peak so narrow signals stay visible.
    private func resample(_ bins: [Int16]) -> [Int16] {
        let first = viewport.start * Double(bins.count)
        let scale = viewport.width * Double(bins.count) / Double(Self.width)
        return bins.withUnsafeBufferPointer { b in
            (0..<Self.width).map { x in
                let from = min(max(Int(first + Double(x) * scale), 0), b.count - 1)
                let to = min(max(Int(first + Double(x + 1) * scale), from + 1), b.count)
                var peak = b[from]
                var i = from + 1
                while i < to { peak = max(peak, b[i]); i += 1 }
                return peak
            }
        }
    }

    private func updateLevels(_ row: [Int16]) {
        guard auto else { return }
        let sorted = stride(from: 0, to: row.count, by: 4).map { row[$0] }.sorted()
        let low = Double(sorted[sorted.count / 10]) / 100 - 5
        let high = max(low + 25, Double(sorted[sorted.count * 199 / 200]) / 100 + 10)
        if let old = smoothed {
            smoothed = (old.low * 0.85 + low * 0.15, old.high * 0.85 + high * 0.15)
        } else {
            smoothed = (low, high)
        }
    }

    private func paint(_ row: [Int16], at y: Int) {
        let levels = auto ? smoothed ?? (floorDB, ceilingDB) : (floorDB, ceilingDB)
        let low = Float(levels.0 * 100)
        let scale = 255 / max(Float(levels.1 * 100) - low, 1)
        let offset = y * Self.width
        for x in 0..<Self.width {
            pixels[offset + x] = palette[min(max(Int((Float(row[x]) - low) * scale), 0), 255)]
        }
    }

    private func frame() -> WaterfallFrame? {
        guard let span, !lines.isEmpty else { return nil }
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: Self.width, height: Self.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: Self.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return WaterfallFrame(image: image, span: span, viewport: viewport)
    }

    /// The desktop client's colors, as little-endian RGBX.
    private static func makePalette() -> [UInt32] {
        let stops: [(Double, Double, Double, Double)] = [
            (0, 8, 12, 32), (0.20, 16, 48, 128), (0.42, 16, 156, 204), (0.62, 64, 212, 96),
            (0.80, 245, 220, 40), (0.93, 232, 60, 24), (1, 255, 255, 255),
        ]
        return (0..<256).map { i in
            let t = Double(i) / 255
            let upper = stops.firstIndex { $0.0 >= t } ?? stops.count - 1
            let b = stops[upper], a = stops[max(upper - 1, 0)]
            let f = b.0 > a.0 ? (t - a.0) / (b.0 - a.0) : 0
            func mix(_ x: Double, _ y: Double) -> UInt32 { UInt32(x + (y - x) * f) }
            return mix(a.1, b.1) | mix(a.2, b.2) << 8 | mix(a.3, b.3) << 16 | 0xFF00_0000
        }
    }
}
