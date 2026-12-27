import Testing
@testable import CornerCore

@Suite struct OverlayTests {
    /// Camera at the origin looking along -z, 400 x 800 screen.
    let projector = Projector(columns: [SIMD4(2, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, -1, -1), SIMD4(0, 0, -0.1, 0)], size: SIMD2(400, 800))
    let safe = Box(min: SIMD2(16, 60), max: SIMD2(384, 600)), aim = Box(center: SIMD2(200, 400), size: SIMD2(72, 72))
    let label = SIMD2<Float>(110, 40)

    @Test func points() {
        #expect(projector.point(SIMD3(0, 0, -1)) == SIMD2(200, 400))
        #expect(projector.point(SIMD3(0.5, 0.5, -1)) == SIMD2(400, 200))
        #expect(projector.point(SIMD3(0, 0, 1)) == nil)
    }
    @Test func lineToAPointBehindTheCameraRunsOffTheRightEdge() throws {
        let s = try #require(projector.segment(SIMD3(0, 0, -1), SIMD3(5, 0, 1)))
        #expect(s.0 == SIMD2(200, 400))
        #expect(abs(s.1.x - 400) < 0.01 && abs(s.1.y - 400) < 0.01)
    }
    @Test func invisibleLines() {
        #expect(projector.segment(SIMD3(0, 0, 1), SIMD3(1, 0, 1)) == nil)
        #expect(projector.segment(SIMD3(1, 0, -1), SIMD3(2, 0, -1)) == nil)
    }
    @Test func segmentFromBehindTheCameraStartsAtTheScreenEdge() throws {
        let s = try #require(projector.segment(SIMD3(5, 0, 1), SIMD3(0, 0, -1)))
        #expect(abs(s.0.x - 400) < 0.01 && abs(s.0.y - 400) < 0.01)
        #expect(s.1 == SIMD2(200, 400))
    }
    @Test func segmentAcrossTheScreenIsCutAtBothEdges() throws {
        let s = try #require(projector.segment(SIMD3(-5, 0, -1), SIMD3(5, 0, -1)))
        #expect(abs(s.0.x) < 0.01 && abs(s.1.x - 400) < 0.01)
        #expect(s.0.y == 400 && s.1.y == 400)
    }
    @Test func labelSitsOnTheMiddleOfTheLine() {
        #expect(labelCenter(line: (SIMD2(200, 100), SIMD2(200, 400)), size: label, safe: safe, obstacles: [aim]) == SIMD2(200, 250))
    }
    @Test func labelNeverCoversTheAim() {
        for y: Float in [380, 330, 300, 200] {
            let c = labelCenter(line: (SIMD2(200, y), SIMD2(200, 400)), size: label, safe: safe, obstacles: [aim])
            #expect(!Box(center: c, size: label).intersects(aim))
        }
    }
    let line = (SIMD2<Float>(200, 100), SIMD2<Float>(200, 400))
    let lower = LabelSpot(center: SIMD2(200, 190), t: 0.3)

    @Test func labelKeepsItsSpotWhenTheMiddleIsFree() {
        #expect(labelSpot(line: line, size: label, safe: safe, obstacles: [aim], previous: lower) == lower)
    }
    @Test func labelLeavesABlockedSpot() {
        let blocker = Box(center: SIMD2(200, 190), size: SIMD2(20, 20))
        #expect(labelSpot(line: line, size: label, safe: safe, obstacles: [blocker], previous: lower) == LabelSpot(center: SIMD2(200, 250), t: 0.5))
    }
    @Test func labelStaysTopLeftUnlessThereIsRoomToSpare() {
        let topLeft = LabelSpot(center: SIMD2(71, 80), t: nil)
        // 5 pt from the left edge of the safe area: fits, but not with 12 pt to spare.
        let tight = (SIMD2<Float>(76, 200), SIMD2<Float>(76, 500))
        #expect(labelSpot(line: tight, size: label, safe: safe, obstacles: []).t == 0.5)
        #expect(labelSpot(line: tight, size: label, safe: safe, obstacles: [], previous: topLeft) == topLeft)
        #expect(labelSpot(line: line, size: label, safe: safe, obstacles: [], previous: topLeft).t == 0.5)
    }
    @Test func labelWithoutALineGoesTopLeft() {
        #expect(labelCenter(line: nil, size: label, safe: safe, obstacles: []) == SIMD2(71, 80))
    }
}
