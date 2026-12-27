import Testing
@testable import CornerCore

let k = Intrinsics(fx: 200, fy: 200, cx: 128, cy: 96)
func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ tolerance: Float = 1e-4) -> Bool { length(a - b) <= tolerance }

@Suite struct GeometryTests {
    @Test func unprojects() {
        #expect(near(unproject(SIMD2(128, 96), depth: 2, k), SIMD3(0, 0, -2)))
        #expect(near(unproject(SIMD2(228, 196), depth: 2, k), SIMD3(1, -1, -2)))
    }
    @Test func projectIsTheInverse() {
        let p = project(SIMD3(1, -1, -2), k)
        #expect(p == SIMD2(228, 196))
        #expect(project(SIMD3(0, 0, 1), k) == nil)
    }
    @Test func planeThroughThreePoints() throws {
        let points: [SIMD3<Float>] = [SIMD3(0, 0, -2), SIMD3(1, 0, -2), SIMD3(0, 1, -2)]
        let p = try #require(plane(through: points[0], points[1], points[2]))
        #expect(abs(abs(p.normal.z) - 1) < 1e-4)
        for q in points { #expect(abs(dot(p.normal, q) - p.offset) < 1e-4) }
        #expect(plane(through: SIMD3(0, 0, -2), SIMD3(1, 0, -2), SIMD3(2, 0, -2)) == nil)
    }
    @Test func linesCross() throws {
        let p = try #require(intersect(Line2(normal: SIMD2(1, 0), offset: 3), Line2(normal: SIMD2(0, 1), offset: 4)))
        #expect(length(p - SIMD2(3, 4)) < 1e-4)
        #expect(intersect(Line2(normal: SIMD2(1, 0), offset: 3), Line2(normal: SIMD2(1, 0), offset: 5)) == nil)
    }
    @Test func obliqueLinesCross() throws {
        let h = Float(0.5).squareRoot()
        let sum = Line2(normal: SIMD2(h, h), offset: 3 * h), difference = Line2(normal: SIMD2(h, -h), offset: h)
        #expect(length(try #require(intersect(sum, difference)) - SIMD2(2, 1)) < 1e-4)
    }
    @Test func rayHitsPlane() throws {
        let wall = Plane(normal: SIMD3(0, 0, 1), offset: -2)
        #expect(near(try #require(hit(ray: SIMD3(0, 0, -1), wall)), SIMD3(0, 0, -2)))
        #expect(hit(ray: SIMD3(0, 0, 1), wall) == nil)
        #expect(hit(ray: SIMD3(1, 0, 0), wall) == nil)
    }
    @Test func intrinsicsFollowTheCrop() {
        let s = k.scaled(by: 0.5).shifted(to: SIMD2(10, 20))
        #expect(s.fx == 100 && s.cx == 54 && s.cy == 28)
    }
}
