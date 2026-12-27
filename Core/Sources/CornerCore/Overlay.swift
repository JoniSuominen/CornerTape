import Foundation

/// Axis-aligned rectangle in screen pixels, y down.
public struct Box: Equatable, Sendable {
    public var min: SIMD2<Float>
    public var max: SIMD2<Float>

    public init(min: SIMD2<Float>, max: SIMD2<Float>) {
        self.min = min
        self.max = max
    }

    public init(center: SIMD2<Float>, size: SIMD2<Float>) {
        let half = size / 2
        self.init(min: center - half, max: center + half)
    }

    /// Touching edges do not count as overlap.
    public func intersects(_ other: Box) -> Bool {
        min.x < other.max.x && other.min.x < max.x && min.y < other.max.y && other.min.y < max.y
    }

    /// True when `other` lies entirely inside this box.
    public func contains(_ other: Box) -> Bool {
        other.min.x >= min.x && other.max.x <= max.x && other.min.y >= min.y && other.max.y <= max.y
    }
}

/// Maps camera-space world points to screen pixels with a projection × view matrix.
public struct Projector {
    /// Points with clip-space w below this are behind the camera.
    private static let nearW: Float = 0.05

    private let columns: [SIMD4<Float>]
    private let size: SIMD2<Float>

    public init(columns: [SIMD4<Float>], size: SIMD2<Float>) {
        self.columns = columns
        self.size = size
    }

    public func point(_ p: SIMD3<Float>) -> SIMD2<Float>? {
        let c = clip(p)
        guard c.w >= Projector.nearW else { return nil }
        return screen(c)
    }

    /// Visible part of the segment `a`–`b`, first end towards `a`. Nil when nothing is on screen.
    public func segment(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> (SIMD2<Float>, SIMD2<Float>)? {
        var ca = clip(a)
        var cb = clip(b)
        guard ca.w >= Projector.nearW || cb.w >= Projector.nearW else { return nil }
        // Slide the end behind the camera onto w = nearW before dividing by w.
        if ca.w < Projector.nearW {
            ca += (cb - ca) * ((Projector.nearW - ca.w) / (cb.w - ca.w))
        } else if cb.w < Projector.nearW {
            cb += (ca - cb) * ((Projector.nearW - cb.w) / (ca.w - cb.w))
        }
        return clipToScreen(screen(ca), screen(cb))
    }

    private func clip(_ p: SIMD3<Float>) -> SIMD4<Float> {
        columns[0] * p.x + columns[1] * p.y + columns[2] * p.z + columns[3]
    }

    private func screen(_ c: SIMD4<Float>) -> SIMD2<Float> {
        SIMD2((c.x / c.w + 1) / 2 * size.x, (1 - c.y / c.w) / 2 * size.y)
    }

    /// Liang–Barsky. An end that stays inside keeps its exact value.
    private func clipToScreen(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>) -> (SIMD2<Float>, SIMD2<Float>)? {
        let d = p1 - p0
        var t0: Float = 0
        var t1: Float = 1
        guard Projector.clipTest(-d.x, p0.x, &t0, &t1),
              Projector.clipTest(d.x, size.x - p0.x, &t0, &t1),
              Projector.clipTest(-d.y, p0.y, &t0, &t1),
              Projector.clipTest(d.y, size.y - p0.y, &t0, &t1) else { return nil }
        let start = t0 > 0 ? p0 + t0 * d : p0
        let end = t1 < 1 ? p0 + t1 * d : p1
        return (start, end)
    }

    /// One Liang–Barsky boundary test. `p == 0` means parallel to that edge: no division.
    private static func clipTest(_ p: Float, _ q: Float, _ t0: inout Float, _ t1: inout Float) -> Bool {
        if p == 0 { return q >= 0 }
        let r = q / p
        if p < 0 {
            if r > t1 { return false }
            if r > t0 { t0 = r }
        } else {
            if r < t0 { return false }
            if r < t1 { t1 = r }
        }
        return true
    }
}

/// Where a length label sits; `t` is its place along the line, nil for the top left.
public struct LabelSpot: Equatable, Sendable {
    public var center: SIMD2<Float>
    public var t: Float?

    public init(center: SIMD2<Float>, t: Float?) {
        self.center = center
        self.t = t
    }
}

/// Room to spare, per side, before the label leaves the top left for the line.
private let returnMargin: Float = 12

/// Where to draw a length label: middle of the line first, then along it, inside `safe` and off `obstacles`.
/// `previous` is where it was last, so that it stays there while it can.
public func labelSpot(line: (SIMD2<Float>, SIMD2<Float>)?, size: SIMD2<Float>, safe: Box, obstacles: [Box],
                      previous: LabelSpot? = nil) -> LabelSpot {
    let topLeft = LabelSpot(center: safe.min + size / 2, t: nil)
    guard let line else { return topLeft }
    let wasTopLeft = previous != nil && previous?.t == nil
    let needed = wasTopLeft ? size + SIMD2(repeating: 2 * returnMargin) : size
    var places: [Float] = [0.5, 0.4, 0.3, 0.6, 0.2, 0.7, 0.1, 0.8]
    if let t = previous?.t { places.insert(t, at: 0) }
    for t in places {
        let center = line.0 + (line.1 - line.0) * t
        let box = Box(center: center, size: needed)
        if safe.contains(box), !obstacles.contains(where: box.intersects) {
            return LabelSpot(center: center, t: t)
        }
    }
    return topLeft
}

/// The spot for a label that has not been anywhere yet.
public func labelCenter(line: (SIMD2<Float>, SIMD2<Float>)?, size: SIMD2<Float>, safe: Box, obstacles: [Box]) -> SIMD2<Float> {
    labelSpot(line: line, size: size, safe: safe, obstacles: obstacles).center
}
