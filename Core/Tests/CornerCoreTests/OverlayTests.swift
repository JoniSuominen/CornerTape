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
    @Test func labelSitsOnTheMiddleOfTheLine() {
        #expect(labelCenter(line: (SIMD2(200, 100), SIMD2(200, 400)), size: label, safe: safe, obstacles: [aim]) == SIMD2(200, 250))
    }
    @Test func labelNeverCoversTheAim() {
        for y: Float in [380, 330, 300, 200] {
            let c = labelCenter(line: (SIMD2(200, y), SIMD2(200, 400)), size: label, safe: safe, obstacles: [aim])
            #expect(!Box(center: c, size: label).intersects(aim))
        }
    }
    @Test func labelWithoutALineGoesTopLeft() {
        #expect(labelCenter(line: nil, size: label, safe: safe, obstacles: []) == SIMD2(71, 80))
    }
}
