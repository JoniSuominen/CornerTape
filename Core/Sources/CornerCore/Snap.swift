import Foundation

public enum SnapKind: Sendable { case corner, edge, surface }

/// A point the aim can measure from.
public struct Candidate {
    public var kind: SnapKind
    /// In gray patch pixels.
    public var pixel: SIMD2<Float>
    /// In the camera frame.
    public var position: SIMD3<Float>
    /// Plane normal for a surface, unit direction for an edge, zero for a corner.
    public var axis: SIMD3<Float>
}

/// Why nothing can be measured, as shown on screen.
public enum Blocked: String, Sendable {
    case tracking = "Move the phone slowly"
    case dark = "Need more light or detail"
    case relocalizing = "Aim where you measured before"
    case tooFar = "Too far, come closer"
    case surface = "Can't read this surface"
}

// Radii and reaches are in depth pixels unless the name says gray.
private let cornerReachGray: Float = 60
private let edgeReachGray: Float = 30
private let axisStepGray: Float = 20
private let surfaceRadius: Float = 2.5
private let minSurfaceSamples = 8
private let behindRadius: Float = 3.5
private let minBehindSamples = 8
private let sectorRadius: Float = 12
private let lineMargin: Float = 1.5
/// cos 18°: a line this close in direction to a bounding line can end its surface.
private let minParallelCosine: Float = 0.95
private let endLineRangeGray: ClosedRange<Float> = 5...45
private let endLineMargin: Float = 1
private let minSectorSamples = 6
private let supportRadius: Float = 5
private let minSupport = 3
private let reliefAlong: ClosedRange<Float> = 1...8
private let reliefAside: ClosedRange<Float> = 2...7
private let minReliefSamples = 8
private let borderAlong: ClosedRange<Float> = 2...8
private let borderAside: Float = 4
private let minBorderSamples = 4
private let farLimit: Float = 4.5

/// The corner, edge or surface point for the aim at the centre of `gray`, or nil
/// when no point has trustworthy depth.
public func snap(gray: GrayPatch, grayK: Intrinsics, depth: DepthPatch, enabled: Bool) -> Candidate? {
    let scene = Scene(depth: depth, grayK: grayK)
    guard !scene.planes.isEmpty else { return nil }
    let aim = SIMD2(Float(gray.width), Float(gray.height)) / 2
    if enabled {
        let lines = findLines(gray)
        if let found = scene.corner(near: aim, lines) ?? scene.edge(near: aim, lines) { return found }
    }
    return scene.surfacePoint(at: aim)
}

public func whyUnreadable(_ depth: DepthPatch) -> Blocked {
    var central: [Float] = []
    for y in max(0, depth.height / 2 - 4)..<min(depth.height, depth.height / 2 + 5) {
        for x in max(0, depth.width / 2 - 4)..<min(depth.width, depth.width / 2 + 5) {
            let z = depth.depth[y * depth.width + x]
            if z.isFinite, z > 0 { central.append(z) }
        }
    }
    central.sort()
    return !central.isEmpty && central[central.count / 2] > farLimit ? .tooFar : .surface
}

/// A point on a plane, with the plane it lies on.
private struct Located {
    var position: SIMD3<Float>
    var plane: Int
}

/// Everything about one frame that all snap candidates share.
private struct Scene {
    let depth: DepthPatch
    let grayK: Intrinsics
    let usable: [Bool]
    let planes: [FittedPlane]
    /// Plane that has each sample as an inlier, or -1.
    let owner: [Int]

    init(depth: DepthPatch, grayK: Intrinsics) {
        self.depth = depth
        self.grayK = grayK
        usable = depth.usable()
        planes = fitPlanes(depth)
        var owner = [Int](repeating: -1, count: depth.depth.count)
        for (n, plane) in planes.enumerated() {
            for i in plane.inliers { owner[i] = n }
        }
        self.owner = owner
    }

    // MARK: Coordinates and samples

    /// Depth pixels per gray pixel.
    private var depthPerGray: Float { depth.k.fx / grayK.fx }

    private func toDepth(_ p: SIMD2<Float>) -> SIMD2<Float> {
        (p - SIMD2(grayK.cx, grayK.cy)) * SIMD2(depth.k.fx / grayK.fx, depth.k.fy / grayK.fy) + SIMD2(depth.k.cx, depth.k.cy)
    }

    private func toGray(_ p: SIMD2<Float>) -> SIMD2<Float> {
        (p - SIMD2(depth.k.cx, depth.k.cy)) * SIMD2(grayK.fx / depth.k.fx, grayK.fy / depth.k.fy) + SIMD2(grayK.cx, grayK.cy)
    }

    /// Samples whose centre is within `radius` of `centre`, in depth pixels.
    private func samples(within radius: Float, of centre: SIMD2<Float>) -> [Int] {
        let xs = span(around: centre.x, radius, count: depth.width)
        let ys = span(around: centre.y, radius, count: depth.height)
        var found: [Int] = []
        for y in ys {
            for x in xs {
                let i = y * depth.width + x
                if length(depth.center(i) - centre) <= radius { found.append(i) }
            }
        }
        return found
    }

    /// Pixels along one axis whose centres may be within `radius`; empty when `centre` is far outside.
    private func span(around centre: Float, _ radius: Float, count: Int) -> Range<Int> {
        let first = min(max(Int((centre - radius - 0.5).rounded(.up)), 0), count)
        let end = Int((centre + radius - 0.5).rounded(.down)) + 1
        return first..<min(max(end, first), count)
    }

    /// The plane owning the most of these samples, and how many it owns.
    private func topOwner(_ indices: [Int]) -> (plane: Int, count: Int)? {
        var counts = [Int](repeating: 0, count: planes.count)
        for i in indices where owner[i] >= 0 { counts[owner[i]] += 1 }
        guard let best = counts.indices.max(by: { counts[$0] < counts[$1] }), counts[best] > 0 else { return nil }
        return (best, counts[best])
    }

    // MARK: Checks

    /// Where the ray through gray pixel `p` meets a plane, unless it grazes it or lands too far.
    private func planeHit(_ p: SIMD2<Float>, _ n: Int) -> SIMD3<Float>? {
        let ray = unproject(p, depth: 1, grayK), plane = planes[n].plane
        guard abs(dot(plane.normal, ray)) / length(ray) > minFacing,
              let position = hit(ray: ray, plane), -position.z <= maxDepth else { return nil }
        return position
    }

    /// Sorted depths of the samples around gray pixel `p`.
    private func depthsAround(_ p: SIMD2<Float>) -> [Float] {
        samples(within: behindRadius, of: toDepth(p)).map { depth.depth[$0] }.filter { $0.isFinite && $0 > 0 }.sorted()
    }

    /// Stops a ray falling through to the background behind an object's edge.
    private func inFront(_ sorted: [Float], _ z: Float) -> Bool {
        sorted.count >= minBehindSamples && z <= sorted[sorted.count / 5] + 0.03 + 0.05 * z
    }

    // MARK: Surface

    func surfacePoint(at aim: SIMD2<Float>) -> Candidate? {
        guard let top = topOwner(samples(within: surfaceRadius, of: toDepth(aim))), top.count >= minSurfaceSamples,
              let position = planeHit(aim, top.plane), inFront(depthsAround(aim), -position.z) else { return nil }
        return Candidate(kind: .surface, pixel: aim, position: position, axis: planes[top.plane].plane.normal)
    }

    // MARK: Points on lines

    /// Signed distance in depth pixels from a sample to a gray line.
    private func distance(_ sample: Int, _ line: Line2) -> Float {
        (dot(line.normal, toGray(depth.center(sample))) - line.offset) * depthPerGray
    }

    /// Drops the samples beyond a roughly parallel line near `p`, which ends the surface there.
    /// Without this a desk top claims the desk's thin front.
    private func trim(_ indices: [Int], at p: SIMD2<Float>, bounds: [Line2], others: [Line2]) -> [Int] {
        var kept = indices
        for other in others where bounds.contains(where: { abs(dot($0.normal, other.normal)) > minParallelCosine }) {
            let side = dot(other.normal, p) - other.offset
            guard endLineRangeGray.contains(abs(side)) else { continue }
            let towardsP: Float = side > 0 ? 1 : -1
            kept = kept.filter { towardsP * distance($0, other) >= endLineMargin }
        }
        return kept
    }

    /// Depth for gray pixel `p` on the lines `bounds` (one, or two crossing there):
    /// the nearest surface among the sectors those lines cut around it.
    private func locate(_ p: SIMD2<Float>, bounds: [Line2], others: [Line2]) -> Located? {
        let near = samples(within: sectorRadius, of: toDepth(p)).filter { i in
            usable[i] && bounds.allSatisfy { abs(distance(i, $0)) >= lineMargin }
        }
        var sectors = [[Int]](repeating: [], count: 1 << bounds.count)
        for i in trim(near, at: p, bounds: bounds, others: others) {
            let sector = bounds.enumerated().reduce(0) { $0 | (distance(i, $1.element) > 0 ? 1 << $1.offset : 0) }
            sectors[sector].append(i)
        }

        var best: Located?
        for sector in sectors where sector.count >= minSectorSamples {
            guard let top = topOwner(sector), 2 * top.count >= sector.count,
                  let position = planeHit(p, top.plane) else { continue }
            if -position.z < best.map({ -$0.position.z }) ?? .infinity { best = Located(position: position, plane: top.plane) }
        }

        guard let found = best else { return nil }
        let z = -found.position.z, sorted = depthsAround(p)
        let support = samples(within: supportRadius, of: toDepth(p)).filter { owner[$0] == found.plane }.count
        // The last condition refuses a hit floating in front of everything measured there.
        guard inFront(sorted, z), support >= minSupport, z >= sorted[1] - 0.01 * (1 + z) else { return nil }
        return found
    }

    /// Whether depth steps off the chosen plane beside an arm; printed texture does not.
    private func hasRelief(at p: SIMD2<Float>, arm: SIMD2<Float>, _ found: Located) -> Bool {
        let centre = toDepth(p), aside = SIMD2(-arm.y, arm.x), plane = planes[found.plane].plane
        var sides: [[Float]] = [[], []]
        for i in samples(within: length(SIMD2(reliefAlong.upperBound, reliefAside.upperBound)), of: centre) {
            let z = depth.depth[i], r = depth.center(i) - centre, across = dot(r, aside)
            guard z.isFinite, z > 0, reliefAlong.contains(dot(r, arm)), reliefAside.contains(abs(across)) else { continue }
            sides[across > 0 ? 1 : 0].append(dot(plane.normal, unproject(depth.center(i), depth: z, depth.k)) - plane.offset)
        }
        let limit = 2 * tolerance(at: -found.position.z)
        return sides.contains { side in
            side.count >= minReliefSamples && abs(side.sorted()[side.count / 2]) > limit
        }
    }

    /// Whether the chosen plane lies beside an arm of the line. A background line ending
    /// at an object's outline does not, so that junction is no corner.
    private func borders(_ line: FoundLine, at p: SIMD2<Float>, _ found: Located) -> Bool {
        let centre = toDepth(p)
        let near = samples(within: length(SIMD2(borderAlong.upperBound, borderAside)), of: centre)
        return arms(of: line, at: p).contains { arm in
            near.filter { i in
                let r = depth.center(i) - centre
                return owner[i] == found.plane && borderAlong.contains(dot(r, arm))
                    && abs(dot(r, SIMD2(-arm.y, arm.x))) <= borderAside
            }.count >= minBorderSamples
        }
    }

    // MARK: Corner and edge

    func corner(near aim: SIMD2<Float>, _ lines: [FoundLine]) -> Candidate? {
        let near = crossings(lines)
            .filter { length($0.pixel - aim) <= cornerReachGray }
            .sorted { length($0.pixel - aim) < length($1.pixel - aim) }
        for crossing in near {
            let pair = [lines[crossing.first], lines[crossing.second]]
            let others = lines.indices.filter { $0 != crossing.first && $0 != crossing.second }.map { lines[$0].line }
            guard let found = locate(crossing.pixel, bounds: pair.map { $0.line }, others: others),
                  pair.allSatisfy({ borders($0, at: crossing.pixel, found) }),
                  pair.allSatisfy({ line in
                      arms(of: line, at: crossing.pixel).contains { hasRelief(at: crossing.pixel, arm: $0, found) }
                  }) else { continue }
            return Candidate(kind: .corner, pixel: crossing.pixel, position: found.position, axis: .zero)
        }
        return nil
    }

    func edge(near aim: SIMD2<Float>, _ lines: [FoundLine]) -> Candidate? {
        let feet = lines.indices
            .map { (index: $0, offset: dot(lines[$0].line.normal, aim) - lines[$0].line.offset) }
            .filter { abs($0.offset) <= edgeReachGray }
            .sorted { abs($0.offset) < abs($1.offset) }
        for (index, offset) in feet {
            let line = lines[index], foot = aim - offset * line.line.normal
            let directions = arms(of: line, at: foot)
            let others = lines.indices.filter { $0 != index }.map { lines[$0].line }
            guard !directions.isEmpty, let found = locate(foot, bounds: [line.line], others: others),
                  let arm = directions.first(where: { hasRelief(at: foot, arm: $0, found) }),
                  let further = planeHit(foot + axisStepGray * arm, found.plane) else { continue }
            let along = further - found.position
            return Candidate(kind: .edge, pixel: foot, position: found.position, axis: along / length(along))
        }
        return nil
    }
}
