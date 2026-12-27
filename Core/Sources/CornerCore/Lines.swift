import Foundation

/// Grayscale crop, row by row.
public struct GrayPatch {
    public var width: Int
    public var height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

/// A straight edge in a gray patch, in patch pixels.
public struct FoundLine {
    public var line: Line2
    /// Its edge pixels, sub-pixel.
    public var points: [SIMD2<Float>]
}

struct Crossing {
    var pixel: SIMD2<Float>
    /// Indices into the lines given to `crossings`.
    var first: Int
    var second: Int
}

private let minGradient: Float = 2
private let medianFactor: Float = 3
private let border = 3
/// Only edges this close to the patch centre count: the centre is always the aim.
private let edgeReach: Float = 100
private let angleBins = 90
private let angleStep = Float.pi / Float(angleBins)
private let rhoStep: Float = 2
private let rhoBins = Int(2 * edgeReach / rhoStep) + 1
private let voteSpread = 2
private let maxWeight: Float = 20
private let minVotes: Float = 60
private let maxRounds = 20
/// Distance from the line within which a refit pass takes pixels, pass by pass.
private let fitReach: [Float] = [4, 2, 2, 2]
private let minAlignment: Float = 0.95
private let minFitPixels = 8
private let minLinePixels = 25
private let armStart: Float = 4
private let armSteps = 24
private let minArmShare: Float = 2.0 / 3
/// cos 25°: lines closer in direction than that do not make a corner.
private let maxCrossingCosine: Float = 0.9063078
/// Normal of every angle bin.
private let binNormals: [SIMD2<Float>] = (0..<angleBins).map {
    SIMD2(cos(Float($0) * angleStep), sin(Float($0) * angleStep))
}

private struct EdgePixel {
    var point: SIMD2<Float>
    /// Unit gradient direction.
    var direction: SIMD2<Float>
    var weight: Float
    /// Already claimed: its votes are withdrawn.
    var used = false
}

/// Straight edges in the patch, strongest first.
public func findLines(_ patch: GrayPatch, maxLines: Int = 6) -> [FoundLine] {
    var pixels = edgePixels(patch)
    let centre = SIMD2(Float(patch.width), Float(patch.height)) / 2
    var hough = Hough(centre: centre)
    for pixel in pixels { hough.vote(pixel, sign: 1) }

    var lines: [FoundLine] = []
    var members: [Int] = []
    members.reserveCapacity(pixels.count)
    for _ in 0..<maxRounds where lines.count < maxLines {
        guard let peak = hough.peak(above: minVotes) else { break }
        let line = refit(hough.line(at: peak), pixels, members: &members)
        if members.count >= minFitPixels {
            if members.count >= minLinePixels {
                lines.append(FoundLine(line: line, points: members.map { pixels[$0].point }))
            }
            for i in members {
                hough.vote(pixels[i], sign: -1)
                pixels[i].used = true
            }
        }
        hough.clear(peak)
    }
    return lines
}

/// Blur, Sobel, threshold, then thin to one sub-pixel point across each edge.
private func edgePixels(_ patch: GrayPatch) -> [EdgePixel] {
    let width = patch.width, height = patch.height
    guard width > 2 * border, height > 2 * border else { return [] }
    let smooth = blur(blur(patch.pixels.map { Float($0) }, width: width, alongX: true), width: width, alongX: false)

    var gradient = [SIMD2<Float>](repeating: .zero, count: smooth.count)
    var magnitude = [Float](repeating: 0, count: smooth.count)
    for y in 1..<height - 1 {
        for x in 1..<width - 1 {
            let i = y * width + x, up = i - width, down = i + width
            let right = smooth[up + 1] + 2 * smooth[i + 1] + smooth[down + 1]
            let left = smooth[up - 1] + 2 * smooth[i - 1] + smooth[down - 1]
            let below = smooth[down - 1] + 2 * smooth[down] + smooth[down + 1]
            let above = smooth[up - 1] + 2 * smooth[up] + smooth[up + 1]
            gradient[i] = SIMD2(right - left, below - above) / 8
            magnitude[i] = length(gradient[i])
        }
    }
    let threshold = max(minGradient, medianFactor * magnitude.sorted()[magnitude.count / 2])

    let centre = SIMD2(Float(width), Float(height)) / 2
    var found: [EdgePixel] = []
    for y in border..<height - border {
        for x in border..<width - border {
            let i = y * width + x, m = magnitude[i]
            guard m >= threshold else { continue }
            let alongX = abs(gradient[i].x) >= abs(gradient[i].y)
            let step = alongX ? 1 : width
            let l = magnitude[i - step], r = magnitude[i + step]
            guard m >= l, m > r else { continue }
            // Peak of the parabola through l, m, r.
            let shift = 0.5 * (l - r) / (l - 2 * m + r)
            var point = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
            if alongX { point.x += shift } else { point.y += shift }
            guard length(point - centre) <= edgeReach else { continue }
            found.append(EdgePixel(point: point, direction: gradient[i] / m, weight: min(m, maxWeight)))
        }
    }
    return found
}

/// One pass of `[1, 4, 6, 4, 1] / 16` along one axis, repeating the border pixel.
private func blur(_ v: [Float], width: Int, alongX: Bool) -> [Float] {
    let count = alongX ? width : v.count / width, step = alongX ? 1 : width
    return v.indices.map { i in
        let position = alongX ? i % width : i / width
        func at(_ k: Int) -> Float { v[i + (min(max(position + k, 0), count - 1) - position) * step] }
        return (at(-2) + 4 * at(-1) + 6 * at(0) + 4 * at(1) + at(2)) / 16
    }
}

/// Votes over (normal angle, distance from the patch centre).
private struct Hough {
    let centre: SIMD2<Float>
    /// `angleBins` rows of `rhoBins`.
    var votes = [Float](repeating: 0, count: angleBins * rhoBins)

    /// A pixel votes for its own gradient angle and a few bins either side.
    mutating func vote(_ pixel: EdgePixel, sign: Float) {
        var angle = atan2(pixel.direction.y, pixel.direction.x)
        if angle < 0 { angle += .pi }
        let own = Int((angle / angleStep).rounded())
        let p = pixel.point - centre
        for spread in -voteSpread...voteSpread {
            let a = (own + spread + angleBins) % angleBins
            let r = Int(((dot(binNormals[a], p) + edgeReach) / rhoStep).rounded())
            if r >= 0, r < rhoBins { votes[a * rhoBins + r] += sign * pixel.weight }
        }
    }

    /// Index of the highest bin, or nil when none is above `limit`.
    func peak(above limit: Float) -> Int? {
        var best: Int?
        var bestVotes = limit
        for i in votes.indices where votes[i] > bestVotes {
            best = i
            bestVotes = votes[i]
        }
        return best
    }

    mutating func clear(_ bin: Int) {
        votes[bin] = 0
    }

    /// The line a bin stands for, in patch pixels.
    func line(at bin: Int) -> Line2 {
        let normal = binNormals[bin / rhoBins]
        let rho = Float(bin % rhoBins) * rhoStep - edgeReach
        return Line2(normal: normal, offset: rho + dot(normal, centre))
    }
}

/// Weighted total least squares, re-collecting the pixels before every pass.
/// `members` ends up holding the indices behind the returned line; after an early stop
/// it holds the last selection, which was too small to fit.
private func refit(_ start: Line2, _ pixels: [EdgePixel], members: inout [Int]) -> Line2 {
    var line = start
    for reach in fitReach {
        members.removeAll(keepingCapacity: true)
        for (i, p) in pixels.enumerated() where !p.used
            && abs(dot(line.normal, p.point) - line.offset) <= reach
            && abs(dot(line.normal, p.direction)) > minAlignment {
            members.append(i)
        }
        if members.count < minFitPixels { break }
        line = leastSquares(members, pixels)
    }
    return line
}

/// The line through the weighted mean along the direction of largest spread.
private func leastSquares(_ members: [Int], _ pixels: [EdgePixel]) -> Line2 {
    var total: Float = 0
    var mean = SIMD2<Float>.zero
    for i in members {
        total += pixels[i].weight
        mean += pixels[i].weight * pixels[i].point
    }
    mean /= total
    var xx: Float = 0, xy: Float = 0, yy: Float = 0
    for i in members {
        let d = pixels[i].point - mean, w = pixels[i].weight
        xx += w * d.x * d.x
        xy += w * d.x * d.y
        yy += w * d.y * d.y
    }
    let angle = 0.5 * atan2(2 * xy, xx - yy)
    let normal = SIMD2(-sin(angle), cos(angle))
    return Line2(normal: normal, offset: dot(normal, mean))
}

/// Unit directions along the line in which it has edge pixels right next to `p`.
func arms(of line: FoundLine, at p: SIMD2<Float>) -> [SIMD2<Float>] {
    let along = SIMD2(-line.line.normal.y, line.line.normal.x)
    return [along, -along].filter { direction in
        // One edge pixel per pixel of the dominant axis: a diagonal cannot fill every step.
        let offered = Float(armSteps) * max(abs(direction.x), abs(direction.y))
        var covered: UInt32 = 0
        for point in line.points {
            let step = dot(point - p, direction) - armStart
            if step >= 0, step < Float(armSteps) { covered |= 1 << Int(step) }
        }
        return Float(covered.nonzeroBitCount) >= minArmShare * offered
    }
}

/// Every pair of lines that meet at a clear angle and both have edge pixels there.
func crossings(_ lines: [FoundLine]) -> [Crossing] {
    var found: [Crossing] = []
    for i in lines.indices {
        for j in lines.indices.dropFirst(i + 1) {
            guard abs(dot(lines[i].line.normal, lines[j].line.normal)) <= maxCrossingCosine,
                  let p = intersect(lines[i].line, lines[j].line),
                  !arms(of: lines[i], at: p).isEmpty, !arms(of: lines[j], at: p).isEmpty else { continue }
            found.append(Crossing(pixel: p, first: i, second: j))
        }
    }
    return found
}
