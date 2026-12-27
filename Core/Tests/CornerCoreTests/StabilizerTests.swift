import Testing
@testable import CornerCore

func point(_ kind: SnapKind, x: Float, axis: V3 = .zero) -> RoomPoint { RoomPoint(kind: kind, position: V3(x, 0, -2), axis: axis, range: 2) }

@Suite struct StabilizerTests {
    @Test func needsThreeFrames() {
        var s = Stabilizer()
        #expect(s.add(point(.corner, x: 0)) == nil)
        #expect(s.add(point(.corner, x: 0)) == nil)
        #expect(s.add(point(.corner, x: 0)) == point(.corner, x: 0))
    }
    @Test func ignoresOneOutlier() {
        var s = Stabilizer()
        for _ in 0..<4 { _ = s.add(point(.corner, x: 0)) }
        #expect(s.add(point(.corner, x: 0.5)) == point(.corner, x: 0))
        #expect(s.add(nil) == point(.corner, x: 0))
    }
    @Test func swing() {
        var s = Stabilizer(), seen = [Float]()
        for _ in 0..<5 { _ = s.add(point(.corner, x: 0)) }
        for _ in 0..<5 { if let r = s.add(point(.corner, x: 0.3)) { seen.append(r.position.x) } }
        #expect(seen.allSatisfy { $0 == 0 || $0 == 0.3 })
        #expect(seen.last == 0.3)
    }
    @Test func surfaceKeepsUpWithTheHand() {
        var s = Stabilizer()
        for i in 0..<10 {
            let r = s.add(point(.surface, x: Float(i) * 0.1, axis: V3(0, 0, 1)))
            if i >= 2 { #expect(r?.position.x == Float(i) * 0.1) }
        }
    }
    @Test func edgeAxisMayFlipEveryFrame() {
        var s = Stabilizer()
        for i in 0..<10 {
            let x = Float(i) * 0.1
            let r = s.add(point(.edge, x: x, axis: V3(i % 2 == 0 ? 1 : -1, 0, 0)))
            #expect(r?.position == (i < 2 ? nil : V3(x, 0, -2)))
        }
    }
    @Test func follows() {
        let surface = point(.surface, x: 0, axis: V3(0, 0, 1)), edge = point(.edge, x: 0, axis: V3(1, 0, 0))
        #expect(near(follow(surface, eye: .zero, ray: V3(0.02, 0, -1)), V3(0.04, 0, -2)))
        #expect(near(follow(surface, eye: .zero, ray: V3(1, 0, -1)), V3(0.1, 0, -2)))
        #expect(near(follow(edge, eye: .zero, ray: V3(0.02, 0.01, -1)), V3(0.04, 0, -2), 1e-3))
        #expect(follow(point(.corner, x: 0), eye: .zero, ray: V3(0.1, 0, -1)) == V3(0, 0, -2))
    }
    @Test func glides() {
        var g = Glide()
        #expect(g.step(to: .zero, dt: 0.016, instant: false) == V3.zero)
        let halfway = g.step(to: V3(1, 0, 0), dt: 0.06, instant: false)
        #expect(abs((halfway?.x ?? 0) - 0.632) < 0.01)
        #expect(g.step(to: V3(2, 0, 0), dt: 0.016, instant: true) == V3(2, 0, 0))
        #expect(g.step(to: nil, dt: 0.016, instant: false) == nil)
    }
}
