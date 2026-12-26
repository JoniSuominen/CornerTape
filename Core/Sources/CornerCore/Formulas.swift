import Foundation

/// Camera point for pixel `pixel` at `depth` metres. Similar triangles:
/// offset from the principal point, divided by focal length, times depth.
/// Image v points down, camera y points up, z points backward.
public func unproject(_ pixel: SIMD2<Float>, depth: Float, _ k: Intrinsics) -> SIMD3<Float> {
    SIMD3((pixel.x - k.cx) / k.fx * depth, -(pixel.y - k.cy) / k.fy * depth, -depth)
}

/// Plane through three points. Its normal is the cross product of two edges,
/// normalised. Nil when the points lie on one line.
public func plane(through a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Plane? {
    let u = b - a
    let v = c - a
    let n = cross(u, v)
    guard length(n) > 1e-4 * length(u) * length(v) else { return nil }
    let unit = n / length(n)
    return Plane(normal: unit, offset: dot(unit, a))
}

/// Crossing point of two lines, by Cramer's rule on the 2x2 system.
/// Nil when the lines are parallel.
public func intersect(_ a: Line2, _ b: Line2) -> SIMD2<Float>? {
    let det = a.normal.x * b.normal.y - a.normal.y * b.normal.x
    guard abs(det) > 1e-4 else { return nil }
    let x = (a.offset * b.normal.y - a.normal.y * b.offset) / det
    let y = (a.normal.x * b.offset - a.offset * b.normal.x) / det
    return SIMD2(x, y)
}
