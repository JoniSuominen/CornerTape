// file: SyntheticScene.swift
import Foundation
@testable import CornerCore

typealias V3 = SIMD3<Float>

/// A flat rectangle: corner `o`, edges `u` and `v` at right angles.
struct Quad { var o: V3, u: V3, v: V3; var gray: Float }

/// World is y up. Camera axes follow ARKit. `rollDeg: 90` is a phone held in portrait.
struct Cam {
    var eye: V3, x: V3, y: V3, z: V3
    let k = Intrinsics(fx: 1400, fy: 1400, cx: 960, cy: 720)
    init(eye: V3, target: V3, rollDeg: Float = 0) {
        self.eye = eye
        z = (eye - target) / length(eye - target)
        let right = cross(V3(0, 1, 0), z) / length(cross(V3(0, 1, 0), z)), up = cross(z, right)
        let c = cos(rollDeg * .pi / 180), s = sin(rollDeg * .pi / 180)
        x = right * c + up * s
        y = up * c - right * s
    }
    func toCamera(_ p: V3) -> V3 { let d = p - eye; return V3(dot(d, x), dot(d, y), dot(d, z)) }
    func toWorld(_ v: V3) -> V3 { x * v.x + y * v.y + z * v.z }
}

/// Nearest surface along a ray: ray parameter and gray level.
func cast(_ quads: [Quad], _ eye: V3, _ d: V3) -> (t: Float, gray: Float)? {
    var best: (t: Float, gray: Float)?
    for q in quads {
        let n = cross(q.u, q.v), den = dot(n, d)
        if abs(den) < 1e-9 { continue }
        let t = dot(n, q.o - eye) / den
        if t <= 0 || t >= (best?.t ?? .infinity) { continue }
        let p = eye + d * t - q.o, a = dot(p, q.u) / dot(q.u, q.u), b = dot(p, q.v) / dot(q.v, q.v)
        if a < 0 || a > 1 || b < 0 || b > 1 { continue }
        best = (t, q.gray)
    }
    return best
}

struct Gauss {
    var random: SeededRandom
    init(seed: UInt64) { random = SeededRandom(seed: seed) }
    mutating func next() -> Float {
        let u = Float.random(in: 1e-7..<1, using: &random), v = Float.random(in: 0..<1, using: &random)
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}

struct Shot { var gray: GrayPatch, grayK: Intrinsics, depth: DepthPatch }

/// Renders what the app would crop: 240x240 gray and 48x48 depth, with `target` at the
/// patch centre plus `-offset`. Depth has noise, a slow warp, and 3x3 blur across edges like a LiDAR map.
func shoot(_ quads: [Quad], _ cam: Cam, at target: V3, offset: SIMD2<Float> = .zero, confidence: UInt8 = 2, seed: UInt64 = 1) -> Shot {
    var g = Gauss(seed: seed)
    let aim = project(cam.toCamera(target), cam.k)! + offset
    let origin = SIMD2<Float>((aim.x - 120).rounded(), (aim.y - 120).rounded()), grayK = cam.k.shifted(to: origin)
    func look(_ p: SIMD2<Float>, _ k: Intrinsics) -> (t: Float, gray: Float)? { cast(quads, cam.eye, cam.toWorld(unproject(p, depth: 1, k))) }
    var pixels = [UInt8]()
    for y in 0..<240 { for x in 0..<240 {
        var sum: Float = 0
        for a in 0..<3 { for b in 0..<3 { sum += look(SIMD2(Float(x) + (Float(a) + 0.5) / 3, Float(y) + (Float(b) + 0.5) / 3), grayK)?.gray ?? 0 } }
        pixels.append(UInt8(max(0, min(255, sum / 9 + 3 * g.next()))))
    } }
    let depthOrigin = SIMD2<Float>(((origin.x + 120) / 7.5).rounded() - 24, ((origin.y + 120) / 7.5).rounded() - 24)
    let depthK = cam.k.scaled(by: 1 / 7.5).shifted(to: depthOrigin)
    var z = [Float]()
    for y in 0..<50 { for x in 0..<50 { z.append(look(SIMD2(Float(x) - 0.5, Float(y) - 0.5), depthK)?.t ?? 8) } }
    var depth = [Float]()
    let phase = g.next() * 3
    for y in 0..<48 { for x in 0..<48 {
        var s: Float = 0
        for a in 0...2 { for b in 0...2 { s += z[(y + a) * 50 + x + b] } }
        s /= 9
        depth.append(s + (0.001 + 0.002 * s) * g.next() + 0.0014 * s * sin(Float(x) / 9 + phase) * cos(Float(y) / 11 + phase))
    } }
    let patch = DepthPatch(width: 48, height: 48, depth: depth, confidence: .init(repeating: confidence, count: 48 * 48), k: depthK)
    return Shot(gray: GrayPatch(width: 240, height: 240, pixels: pixels), grayK: grayK, depth: patch)
}

func box(_ o: V3, _ s: V3, top: Float, front: Float, side: Float) -> [Quad] {
    let x = V3(s.x, 0, 0), y = V3(0, s.y, 0), z = V3(0, 0, s.z)
    return [Quad(o: o + y, u: x, v: z, gray: top), Quad(o: o, u: x, v: z, gray: side),
            Quad(o: o + z, u: x, v: y, gray: front), Quad(o: o, u: x, v: y, gray: front),
            Quad(o: o, u: z, v: y, gray: side), Quad(o: o + x, u: z, v: y, gray: side)]
}

let ground = Quad(o: V3(-5, 0, -5), u: V3(10, 0, 0), v: V3(0, 0, 10), gray: 90)
let wall = Quad(o: V3(-5, 0, -1), u: V3(10, 0, 0), v: V3(0, 3, 0), gray: 170)
/// 40 x 40 x 30 cm box floating 40 cm above the floor, seen from about 1.4 m.
let crate = box(V3(-0.2, 0.4, -0.3), V3(0.4, 0.4, 0.3), top: 220, front: 130, side: 60) + [ground, wall]
let crateCam = Cam(eye: V3(0.6, 1.4, 1.2), target: V3(0.2, 0.8, 0), rollDeg: 90)
/// 4 cm thick desk top, seen from 2 m.
let desk = box(V3(-0.6, 0.71, -0.6), V3(1.2, 0.04, 0.6), top: 200, front: 120, side: 100) + [ground, wall]
let deskCam = Cam(eye: V3(0.4, 1.9, 1.6), target: V3(0.6, 0.75, 0), rollDeg: 90)
