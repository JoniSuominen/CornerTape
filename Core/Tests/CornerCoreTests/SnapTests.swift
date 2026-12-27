// file: SnapTests.swift
import Testing
@testable import CornerCore

@Suite struct SnapTests {
    let seeds = 1...10 as ClosedRange<UInt64>
    func aim(_ quads: [Quad], _ cam: Cam, at p: V3, offset: SIMD2<Float> = .zero, confidence: UInt8 = 2, enabled: Bool = true, seed: UInt64 = 1) -> Candidate? {
        let s = shoot(quads, cam, at: p, offset: offset, confidence: confidence, seed: seed)
        return snap(gray: s.gray, grayK: s.grayK, depth: s.depth, enabled: enabled)
    }
    let topCorner = V3(0.2, 0.8, 0)

    @Test func cornerFromFortyPixelsAway() throws {
        for seed in seeds {
            let c = try #require(aim(crate, crateCam, at: topCorner, offset: SIMD2(28, -28), seed: seed))
            #expect(c.kind == .corner)
            #expect(near(c.position, crateCam.toCamera(topCorner), 0.01))
        }
    }
    @Test func occludedCorner() {
        let p = V3(0.2, 0.4, 0)
        for seed in seeds {
            if let c = aim(crate, crateCam, at: p, seed: seed) { #expect(near(c.position, crateCam.toCamera(p), 0.012)) }
        }
    }
    @Test func edgeStaysOnTheBox() throws {
        for seed in seeds {
            let c = try #require(aim(crate, crateCam, at: V3(0, 0.8, 0), offset: SIMD2(12, -10), seed: seed))
            #expect(c.kind == .edge)
            let world = crateCam.eye + crateCam.toWorld(c.position)
            #expect(abs(world.y - 0.8) < 0.01 && abs(world.z) < 0.01)
            #expect(abs(crateCam.toWorld(c.axis).x) > 0.99)
        }
    }
    @Test func thinDeskCornerAtTwoMetres() throws {
        for seed in seeds {
            let c = try #require(aim(desk, deskCam, at: V3(0.6, 0.75, 0), seed: seed))
            #expect(c.kind == .corner)
            #expect(near(c.position, deskCam.toCamera(V3(0.6, 0.75, 0)), 0.015))
        }
    }
    /// The floor/wall line runs into the crate's outline: a crossing in the image, not a corner.
    @Test func backgroundLineMeetingTheOutlineIsNoCorner() {
        let junction = V3(-0.2, 0.6364, 0)
        var found = 0
        for seed in seeds {
            guard let c = aim(crate, crateCam, at: junction, seed: seed) else { continue }
            found += 1
            #expect(c.kind != .corner)
            let p = crateCam.eye + crateCam.toWorld(c.position)
            let onCrate = V3(min(max(p.x, -0.2), 0.2), min(max(p.y, 0.4), 0.8), min(max(p.z, -0.3), 0))
            #expect(near(p, onCrate, 0.012))
        }
        #expect(found > 0)
    }
    @Test func insideCornerOfARoom() throws {
        let side = Quad(o: V3(1, 0, -1), u: V3(0, 0, 3), v: V3(0, 3, 0), gray: 40), p = V3(1, 0, -1)
        let cam = Cam(eye: V3(0, 1.2, 0.5), target: p, rollDeg: 90)
        for seed in seeds {
            let c = try #require(aim([ground, wall, side], cam, at: p, seed: seed))
            #expect(c.kind == .corner)
            #expect(near(c.position, cam.toCamera(p), 0.015))
        }
    }
    @Test func middleOfAFace() throws {
        let c = try #require(aim(crate, crateCam, at: V3(0, 0.6, 0)))
        #expect(c.kind == .surface)
        #expect(near(c.position, crateCam.toCamera(V3(0, 0.6, 0)), 0.01))
    }
    @Test func posterDoesNotSnap() {
        let poster = Quad(o: V3(-0.3, 1, -0.999), u: V3(0.6, 0, 0), v: V3(0, 0.6, 0), gray: 20), p = V3(0.3, 1.6, -1)
        let cam = Cam(eye: V3(0.2, 1.5, 0.8), target: p, rollDeg: 90)
        for seed in seeds { #expect(aim([ground, wall, poster], cam, at: p, seed: seed)?.kind == .surface) }
    }
    @Test func snapOffStaysAtTheAim() throws {
        let c = try #require(aim(crate, crateCam, at: V3(0, 0.6, 0), offset: SIMD2(20, 0), enabled: false))
        #expect(c.kind == .surface && c.pixel == SIMD2(120, 120))
    }
    @Test func lowConfidence() {
        #expect(aim(crate, crateCam, at: topCorner, confidence: 0) == nil)
    }
    @Test func reasons() {
        var depth = shoot(crate, crateCam, at: topCorner, confidence: 0).depth
        #expect(whyUnreadable(depth) == .surface)
        depth.depth = depth.depth.map { _ in 6 }
        #expect(whyUnreadable(depth) == .tooFar)
    }
}
