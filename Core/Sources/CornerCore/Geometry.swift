import Foundation

/// Pinhole camera intrinsics, in pixels.
public struct Intrinsics {
    public var fx: Float
    public var fy: Float
    public var cx: Float
    public var cy: Float

    public init(fx: Float, fy: Float, cx: Float, cy: Float) {
        self.fx = fx
        self.fy = fy
        self.cx = cx
        self.cy = cy
    }

    /// Intrinsics for an image resized by `s`.
    public func scaled(by s: Float) -> Intrinsics {
        Intrinsics(fx: fx * s, fy: fy * s, cx: cx * s, cy: cy * s)
    }

    /// Intrinsics for a crop whose top-left corner is `origin`.
    public func shifted(to origin: SIMD2<Float>) -> Intrinsics {
        Intrinsics(fx: fx, fy: fy, cx: cx - origin.x, cy: cy - origin.y)
    }
}

/// Plane where `normal · P = offset`; `normal` is a unit vector.
public struct Plane {
    public var normal: SIMD3<Float>
    public var offset: Float

    public init(normal: SIMD3<Float>, offset: Float) {
        self.normal = normal
        self.offset = offset
    }
}

/// Line in pixels where `normal · p = offset`.
public struct Line2 {
    public var normal: SIMD2<Float>
    public var offset: Float

    public init(normal: SIMD2<Float>, offset: Float) {
        self.normal = normal
        self.offset = offset
    }
}

/// Ray from the origin along `direction` meets `plane`, or nil if it does not
/// hit in front of the origin.
public func hit(ray direction: SIMD3<Float>, _ plane: Plane) -> SIMD3<Float>? {
    let denominator = dot(plane.normal, direction)
    guard abs(denominator) > 1e-6 else { return nil }
    let t = plane.offset / denominator
    guard t > 0 else { return nil }
    return t * direction
}

/// Pixel where camera point `p` lands. Nil when `p` is not in front of the camera.
public func project(_ p: SIMD3<Float>, _ k: Intrinsics) -> SIMD2<Float>? {
    guard p.z < -0.001 else { return nil }
    let depth = -p.z
    return SIMD2(k.fx * p.x / depth + k.cx, k.cy - k.fy * p.y / depth)
}

internal func dot(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x * b.x + a.y * b.y }

internal func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { a.x * b.x + a.y * b.y + a.z * b.z }

internal func length(_ v: SIMD2<Float>) -> Float { dot(v, v).squareRoot() }

internal func length(_ v: SIMD3<Float>) -> Float { dot(v, v).squareRoot() }

internal func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

/// SplitMix64: a small deterministic generator for synthetic test scenes.
internal struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
