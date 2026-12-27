import Foundation

/// Depth crop, row by row. `k` is already scaled and shifted to the patch.
/// Confidence: 0 low, 1 medium, 2 high.
public struct DepthPatch {
    public var width: Int
    public var height: Int
    public var depth: [Float]
    public var confidence: [UInt8]
    public var k: Intrinsics

    public init(width: Int, height: Int, depth: [Float], confidence: [UInt8], k: Intrinsics) {
        self.width = width
        self.height = height
        self.depth = depth
        self.confidence = confidence
        self.k = k
    }
}

public struct FittedPlane {
    public var plane: Plane
    /// Pixel indices into the patch, ascending.
    public var inliers: [Int]
}

let maxDepth: Float = 5
let minFacing: Float = 0.2

/// How far a point at depth `z` may sit from its plane.
func tolerance(at z: Float) -> Float { 0.004 + 0.003 * z }

/// Depth step per pixel, as a share of depth, above which a pixel is on a cliff.
private let maxSlope: Float = 0.027
/// The second and third RANSAC point are drawn this close to the first, in pixels.
private let sampleReach = 12
private let refinements = 4

extension DepthPatch {
    func center(_ i: Int) -> SIMD2<Float> {
        SIMD2(Float(i % width) + 0.5, Float(i / width) + 0.5)
    }

    /// Confident, in range, and not on a depth cliff: mixed pixels there would fit a false plane.
    func usable() -> [Bool] {
        depth.indices.map { i in
            let z = depth[i]
            guard confidence[i] > 0, z.isFinite, z > 0, z <= maxDepth else { return false }
            let x = i % width, y = i / width, limit = maxSlope * z
            return !isCliff(i, step: 1, position: x, count: width, limit: limit)
                && !isCliff(i, step: width, position: y, count: height, limit: limit)
        }
    }

    /// Compares the two neighbours of `i` along one axis; at the border `i` stands in for the missing one.
    private func isCliff(_ i: Int, step: Int, position: Int, count: Int, limit: Float) -> Bool {
        let before = position > 0 ? 1 : 0, after = position < count - 1 ? 1 : 0
        let difference = abs(depth[i + after * step] - depth[i - before * step])
        // Written this way round so that a NaN neighbour counts as a cliff.
        return !(difference / Float(before + after) <= limit)
    }
}

/// Finds up to `maxPlanes` planes, best first; each pixel belongs to at most one.
public func fitPlanes(_ patch: DepthPatch, maxPlanes: Int = 4, minInliers: Int = 40, tries: Int = 100, seed: UInt64 = 1) -> [FittedPlane] {
    var fitter = PlaneFitter(patch, seed: seed)
    var found: [FittedPlane] = []
    while found.count < maxPlanes, let start = fitter.sample(tries: tries) {
        let fitted = fitter.refine(start)
        if fitted.inliers.count < minInliers { break }
        found.append(fitted)
        fitter.claim(fitted.inliers)
    }
    return found
}

private struct PlaneFitter {
    let width: Int
    let height: Int
    /// Camera point and tolerance of every pixel; only read where the pixel is free.
    let points: [SIMD3<Float>]
    let tolerances: [Float]
    /// Usable pixels that no plane owns yet, as a mask and as a list.
    var free: [Bool]
    var candidates: [Int]
    var random: SeededRandom

    init(_ patch: DepthPatch, seed: UInt64) {
        width = patch.width
        height = patch.height
        points = patch.depth.indices.map { unproject(patch.center($0), depth: patch.depth[$0], patch.k) }
        tolerances = patch.depth.map { tolerance(at: $0) }
        let usable = patch.usable()
        free = usable
        candidates = usable.indices.filter { usable[$0] }
        random = SeededRandom(seed: seed)
    }

    mutating func claim(_ inliers: [Int]) {
        for i in inliers { free[i] = false }
        candidates.removeAll { !free[$0] }
    }

    /// RANSAC: the best scoring plane through three nearby free points.
    mutating func sample(tries: Int) -> Plane? {
        guard !candidates.isEmpty else { return nil }
        var best: Plane?
        var bestScore: Float = 0
        for _ in 0..<tries {
            let a = candidates[Int.random(in: 0..<candidates.count, using: &random)]
            guard let b = neighbour(of: a), let c = neighbour(of: a),
                  let candidate = plane(through: points[a], points[b], points[c]) else { continue }
            let score = score(candidate)
            if score > bestScore {
                best = candidate
                bestScore = score
            }
        }
        return best
    }

    private mutating func neighbour(of i: Int) -> Int? {
        let x = i % width + Int.random(in: -sampleReach...sampleReach, using: &random)
        let y = i / width + Int.random(in: -sampleReach...sampleReach, using: &random)
        guard x >= 0, x < width, y >= 0, y < height, free[y * width + x] else { return nil }
        return y * width + x
    }

    /// Distance of pixel `i` from `plane`, in tolerances.
    private func error(_ i: Int, _ plane: Plane) -> Float {
        (dot(plane.normal, points[i]) - plane.offset) / tolerances[i]
    }

    /// Weighted by closeness, not a count: a count lets one tilted plane swallow two shallow steps.
    private func score(_ plane: Plane) -> Float {
        var sum: Float = 0
        for i in candidates {
            let e = error(i, plane)
            if abs(e) <= 1 { sum += 1 - e * e }
        }
        return sum
    }

    private func inliers(of plane: Plane) -> [Int] {
        candidates.filter { abs(error($0, plane)) <= 1 }
    }

    /// Alternates least squares and re-collecting the inliers.
    func refine(_ start: Plane) -> FittedPlane {
        var fitted = FittedPlane(plane: start, inliers: inliers(of: start))
        for _ in 0..<refinements {
            guard let better = leastSquares(fitted.inliers) else { break }
            fitted = FittedPlane(plane: better, inliers: inliers(of: better))
        }
        return fitted
    }

    /// For a plane, `1/z = m · r` with `r = P/z` and `m = normal/offset`.
    /// Solves the 3x3 normal equations for `m` by Cramer's rule.
    private func leastSquares(_ indices: [Int]) -> Plane? {
        // Columns of the symmetric matrix `sum r rᵀ`, and the right side `sum r/z`.
        var a = SIMD3<Double>.zero, b = SIMD3<Double>.zero, c = SIMD3<Double>.zero, v = SIMD3<Double>.zero
        for i in indices {
            let p = SIMD3<Double>(points[i])
            let inverseDepth = -1 / p.z
            let r = p * inverseDepth
            a += r * r.x
            b += r * r.y
            c += r * r.z
            v += r * inverseDepth
        }
        let bc = cross(b, c)
        let det = dot(a, bc)
        guard abs(det) > 1e-12 else { return nil }
        let m = SIMD3(dot(v, bc), dot(v, cross(c, a)), dot(v, cross(a, b))) / det
        let size = dot(m, m).squareRoot()
        guard size > 0 else { return nil }
        return Plane(normal: SIMD3<Float>(m / size), offset: Float(1 / size))
    }
}

private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }

private func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
