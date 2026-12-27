import ARKit
import CornerCore

/// The crops around the aim that one snap needs, copied out of a frame.
struct SensorPatches {
    var gray: GrayPatch
    var grayK: Intrinsics
    var depth: DepthPatch
}

enum FrameReader {
    private static let graySide = 240
    private static let depthSide = 48

    /// Intrinsics of the full landscape camera image. ARKit's matrix is column-major.
    static func intrinsics(_ camera: ARCamera) -> Intrinsics {
        let m = camera.intrinsics
        return Intrinsics(fx: m[0][0], fy: m[1][1], cx: m[2][0], cy: m[2][1])
    }

    /// Nil when the frame has no depth or no confidence. Keeps no reference to the frame.
    static func read(_ frame: ARFrame) -> SensorPatches? {
        guard let sceneDepth = frame.sceneDepth, let confidenceMap = sceneDepth.confidenceMap else { return nil }
        let image = frame.capturedImage, depthMap = sceneDepth.depthMap
        let imageWidth = CVPixelBufferGetWidthOfPlane(image, 0), imageHeight = CVPixelBufferGetHeightOfPlane(image, 0)
        let depthWidth = CVPixelBufferGetWidth(depthMap), depthHeight = CVPixelBufferGetHeight(depthMap)
        let grayX = imageWidth / 2 - graySide / 2, grayY = imageHeight / 2 - graySide / 2
        let depthX = depthWidth / 2 - depthSide / 2, depthY = depthHeight / 2 - depthSide / 2

        guard let gray: [UInt8] = crop(image, x: grayX, y: grayY, side: graySide),
              let depth: [Float32] = crop(depthMap, x: depthX, y: depthY, side: depthSide),
              let confidence: [UInt8] = crop(confidenceMap, x: depthX, y: depthY, side: depthSide) else { return nil }

        let k = intrinsics(frame.camera)
        let depthK = k.scaled(by: Float(depthWidth) / Float(imageWidth))
            .shifted(to: SIMD2(Float(depthX), Float(depthY)))
        return SensorPatches(
            gray: GrayPatch(width: graySide, height: graySide, pixels: gray),
            grayK: k.shifted(to: SIMD2(Float(grayX), Float(grayY))),
            depth: DepthPatch(width: depthSide, height: depthSide, depth: depth, confidence: confidence, k: depthK))
    }

    /// Square crop of plane 0, row by row. Rows are stepped by their byte length, which may include padding.
    private static func crop<T>(_ buffer: CVPixelBuffer, x: Int, y: Int, side: Int) -> [T]? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let planar = CVPixelBufferIsPlanar(buffer)
        let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer)
        let rowBytes = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer)
        let width = planar ? CVPixelBufferGetWidthOfPlane(buffer, 0) : CVPixelBufferGetWidth(buffer)
        let height = planar ? CVPixelBufferGetHeightOfPlane(buffer, 0) : CVPixelBufferGetHeight(buffer)
        guard let base, x >= 0, y >= 0, x + side <= width, y + side <= height else { return nil }

        var values: [T] = []
        values.reserveCapacity(side * side)
        for row in y..<y + side {
            let start = (base + row * rowBytes).assumingMemoryBound(to: T.self) + x
            values.append(contentsOf: UnsafeBufferPointer(start: start, count: side))
        }
        return values
    }
}
