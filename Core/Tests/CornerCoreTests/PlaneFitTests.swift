// file: PlaneFitTests.swift
import Testing
@testable import CornerCore

@Suite struct PlaneFitTests {
    let floorAndWall = Cam(eye: V3(0, 1.5, 1), target: V3(0, 0, -1))

    @Test(arguments: 1...5 as ClosedRange<UInt64>) func oneWall(seed: UInt64) throws {
        let quad = Quad(o: V3(-5, -5, -2), u: V3(10, 0, 0), v: V3(0, 10, 0), gray: 100)
        let found = fitPlanes(shoot([quad], Cam(eye: .zero, target: V3(0, 0, -2)), at: V3(0, 0, -2), seed: seed).depth)
        #expect(found.count == 1)
        let p = try #require(found.first).plane
        #expect(abs(p.offset - 2) < 0.005)
        #expect(abs(p.normal.z) > 0.9998)
    }
    @Test(arguments: 1...5 as ClosedRange<UInt64>) func floorMeetsWall(seed: UInt64) throws {
        let found = fitPlanes(shoot([ground, wall], floorAndWall, at: V3(0, 0, -1), seed: seed).depth)
        #expect(found.count == 2)
        try #require(found.count >= 2)
        #expect(abs(dot(found[0].plane.normal, found[1].plane.normal)) < 0.035)
    }
    @Test func lowConfidenceGivesNothing() {
        #expect(fitPlanes(shoot([ground, wall], floorAndWall, at: V3(0, 0, -1), confidence: 0).depth).isEmpty)
    }
    @Test func sameSeedSameResult() {
        let patch = shoot([ground, wall], floorAndWall, at: V3(0, 0, -1)).depth
        #expect(fitPlanes(patch).map(\.inliers) == fitPlanes(patch).map(\.inliers))
    }
    @Test func neighboursOfAMissingDepthAreNotUsable() {
        var depth = [Float](repeating: 1, count: 100)
        depth[55] = .nan
        let usable = DepthPatch(width: 10, height: 10, depth: depth, confidence: .init(repeating: 2, count: 100), k: k).usable()
        #expect([54, 56, 45, 65].allSatisfy { !usable[$0] })
        #expect(usable[53] && usable[35])
    }
    @Test func cliffPixelsAreNotUsable() {
        var depth = [Float](repeating: 1, count: 100)
        for i in 0..<100 where i % 10 >= 5 { depth[i] = 3 }
        let usable = DepthPatch(width: 10, height: 10, depth: depth, confidence: .init(repeating: 2, count: 100), k: k).usable()
        #expect((0..<10).map { usable[50 + $0] } == [true, true, true, true, false, false, true, true, true, true])
    }
}
