// file: LinesTests.swift
import Foundation
import Testing
@testable import CornerCore

/// 240x240 patch, `bright` decides per point in coordinates centred at (120, 100) and rotated by `degrees`.
func drawing(degrees: Float = 0, dark: Float = 60, light: Float = 180, noise: Float, bright: (SIMD2<Float>) -> Bool) -> GrayPatch {
    var g = Gauss(seed: 1), pixels = [UInt8]()
    let c = cos(degrees * .pi / 180), s = sin(degrees * .pi / 180)
    for y in 0..<240 { for x in 0..<240 {
        var sum: Float = 0
        for a in 0..<4 { for b in 0..<4 {
            let q = SIMD2(Float(x) + (Float(a) + 0.5) / 4 - 120, Float(y) + (Float(b) + 0.5) / 4 - 100)
            sum += bright(SIMD2(q.x * c + q.y * s, q.y * c - q.x * s)) ? light : dark
        } }
        pixels.append(UInt8(max(0, min(255, sum / 16 + noise * g.next()))))
    } }
    return GrayPatch(width: 240, height: 240, pixels: pixels)
}

@Suite struct LinesTests {
    func cornerError(_ patch: GrayPatch) -> Float {
        crossings(findLines(patch)).map { length($0.pixel - SIMD2(120, 100)) }.min() ?? .infinity
    }
    @Test(arguments: [(0, 0, 0.3), (20, 0, 0.3), (0, 8, 0.5), (20, 8, 0.5), (45, 3, 0.5)] as [(Float, Float, Float)])
    func findsACorner(degrees: Float, noise: Float, tolerance: Float) {
        #expect(cornerError(drawing(degrees: degrees, noise: noise) { $0.x >= 0 && $0.y >= 0 }) < tolerance)
    }
    @Test func findsAFaintCorner() {
        #expect(cornerError(drawing(dark: 100, light: 115, noise: 2) { $0.x >= 0 && $0.y >= 0 }) < 0.7)
    }
    @Test func flatPatchHasNoLines() {
        #expect(findLines(drawing(noise: 3) { _ in false }).isEmpty)
    }
    @Test func stripesHaveLinesButNoCorners() {
        let lines = findLines(drawing(noise: 3) { Int(($0.x + 400) / 16) % 2 == 0 })
        #expect(!lines.isEmpty)
        #expect(crossings(lines).isEmpty)
    }
}
