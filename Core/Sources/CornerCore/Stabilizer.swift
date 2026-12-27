import Foundation

/// A snapped point in the room frame.
public struct RoomPoint: Equatable, Sendable {
    public var kind: SnapKind
    public var position: SIMD3<Float>
    /// Plane normal for a surface, unit direction for an edge, zero for a corner. The sign means nothing.
    public var axis: SIMD3<Float>
    /// Distance from the camera.
    public var range: Float

    public init(kind: SnapKind, position: SIMD3<Float>, axis: SIMD3<Float> = .zero, range: Float) {
        self.kind = kind
        self.position = position
        self.axis = axis
        self.range = range
    }
}

private let historyLength = 5
private let minAgreeing = 3
private let agreeBase: Float = 0.01
private let agreePerMetre: Float = 0.003
private let followReachPerMetre: Float = 0.05
private let glideTime: Float = 0.06

/// Shows a point only once several recent frames agree on it.
public struct Stabilizer {
    private var recent: [RoomPoint?] = []
    private var last: RoomPoint?

    public init() {}

    public mutating func reset() {
        recent = []
        last = nil
    }

    /// Takes this frame's snap, or nil if it had none, and returns the point to show.
    public mutating func add(_ p: RoomPoint?) -> RoomPoint? {
        recent.append(p)
        if recent.count > historyLength { recent.removeFirst() }
        // Falling back to the last point stops one outlier from blinking the marker.
        last = p.flatMap(settled) ?? last.flatMap(settled)
        return last
    }

    /// `c` moved to the median of the recent points that agree with it, or nil if too few do.
    private func settled(_ c: RoomPoint) -> RoomPoint? {
        let limit = agreeBase + agreePerMetre * c.range
        let offsets = recent.compactMap { $0 }
            .filter { $0.kind == c.kind }
            .map { offset(from: c, to: $0) }
            .filter { length($0) <= limit }
        guard offsets.count >= minAgreeing else { return nil }
        var moved = c
        moved.position += SIMD3(median(offsets.map { $0.x }), median(offsets.map { $0.y }), median(offsets.map { $0.z }))
        return moved
    }
}

/// The part of the step from `c` to `q` that hand movement does not explain:
/// a surface point may slide over its plane, an edge point along its edge.
private func offset(from c: RoomPoint, to q: RoomPoint) -> SIMD3<Float> {
    let d = q.position - c.position
    switch c.kind {
    case .corner: return d
    case .edge: return d - c.axis * dot(d, c.axis)
    case .surface: return c.axis * dot(d, c.axis)
    }
}

private func median(_ values: [Float]) -> Float {
    let sorted = values.sorted(), middle = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
}

/// Where `p` is now that the crosshair looks along `ray` from `eye`, between snaps.
public func follow(_ p: RoomPoint, eye: SIMD3<Float>, ray: SIMD3<Float>) -> SIMD3<Float> {
    let target: SIMD3<Float>?
    switch p.kind {
    case .corner: target = nil
    case .edge: target = closestOnLine(through: p.position, along: p.axis, eye: eye, ray: ray)
    case .surface:
        let plane = Plane(normal: p.axis, offset: dot(p.axis, p.position - eye))
        target = hit(ray: ray, plane).map { eye + $0 }
    }
    guard let target else { return p.position }
    let move = target - p.position, reach = followReachPerMetre * p.range
    return length(move) <= reach ? target : p.position + move * (reach / length(move))
}

/// The point on the line closest to the ray, or nil if they are nearly parallel.
private func closestOnLine(through point: SIMD3<Float>, along u: SIMD3<Float>,
                           eye: SIMD3<Float>, ray: SIMD3<Float>) -> SIMD3<Float>? {
    let r = ray / length(ray), w = point - eye
    let cosine = dot(u, r), sineSquared = 1 - cosine * cosine
    guard sineSquared > 1e-4 else { return nil }
    return point + u * ((cosine * dot(r, w) - dot(u, w)) / sineSquared)
}

/// Eases the marker towards its point in room space, so camera movement adds no lag.
public struct Glide {
    private var position: SIMD3<Float>?

    public init() {}

    /// `instant` skips the easing, for Reduce Motion.
    public mutating func step(to target: SIMD3<Float>?, dt: Float, instant: Bool) -> SIMD3<Float>? {
        if let target, let old = position, !instant {
            position = old + (target - old) * (1 - exp(-dt / glideTime))
        } else {
            position = target
        }
        return position
    }
}
