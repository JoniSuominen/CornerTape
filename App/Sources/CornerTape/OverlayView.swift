import CornerCore
import RealityKit
import simd
import SwiftUI
import UIKit

/// Where things sit, shared by the drawn overlay and the SwiftUI views over it.
enum Layout {
    static let side: CGFloat = 16
    static let belowTop: CGFloat = 8
    static let loupeSide: CGFloat = 96
    /// Height above the bottom safe area that the length label keeps clear.
    static let labelFloor: CGFloat = 190
}

/// The ARView with the overlay on top, both filling the same bounds, so projected points line up.
struct CameraView: UIViewRepresentable {
    let controller: ARController
    var loupeShown: Bool
    var controlsHeight: CGFloat
    /// Where the label of a finished length is drawn, or nil when there is none.
    let resultMoved: (CGRect?) -> Void

    func makeUIView(context: Context) -> CameraContainer {
        let container = CameraContainer(arView: controller.arView)
        controller.onFrame = { [weak overlay = container.overlay] in overlay?.draw($0) }
        container.overlay.resultMoved = resultMoved
        return container
    }

    func updateUIView(_ container: CameraContainer, context: Context) {
        container.overlay.loupeShown = loupeShown
        container.overlay.controlsHeight = controlsHeight
    }
}

final class CameraContainer: UIView {
    let overlay = OverlayView()

    init(arView: ARView) {
        super.init(frame: .zero)
        addSubview(arView)
        addSubview(overlay)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        subviews.forEach { $0.frame = bounds }
    }
}

/// Draws the measurement. Touches pass through and VoiceOver does not see it.
final class OverlayView: UIView {
    var loupeShown = false
    /// A tall message at large text sizes pushes the label further up.
    var controlsHeight: CGFloat = 0
    var resultMoved: ((CGRect?) -> Void)?
    private var reportedResult: CGRect?

    private let line = Mark(color: .white, width: 3, cap: .round)
    private let tether = Mark(color: .systemYellow, width: 1.5, cap: .round)
    private let dotA = Mark(color: .white, width: 0, filled: true, path: circle(12))
    private let dotB = Mark(color: .white, width: 0, filled: true, path: circle(12))
    private let cornerMarker = Mark(color: .systemYellow, width: 3, path: square(22))
    private let edgeMarker = Mark(color: .systemYellow, width: 3, path: diamond(26))
    private let surfaceMarker = Mark(color: .white, width: 3, path: circle(20))
    private let crosshair = Mark(color: .white, width: 2, path: plus(arm: 14, gap: 6))

    private let label = UILabel()
    private var labelLength: Float?
    private var labelSize: CGSize?
    private var labelSpotNow: LabelSpot?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        let marks = [line, tether, dotA, dotB, cornerMarker, edgeMarker, surfaceMarker, crosshair]
        marks.forEach { layer.addSublayer($0.layer) }
        // Everything but the crosshair waits for a scene.
        marks.dropLast().forEach { $0.layer.isHidden = true }
        setUpLabel()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func setUpLabel() {
        let font = UIFont.monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
        label.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: font, maximumPointSize: 34)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.textAlignment = .center
        label.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        label.clipsToBounds = true
        label.isHidden = true
        addSubview(label)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: OverlayView, _) in
            view.labelSize = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        withoutAnimation { crosshair.move(to: CGPoint(x: bounds.midX, y: bounds.midY)) }
    }

    func draw(_ scene: Scene3D) {
        withoutAnimation {
            // Room positions mean nothing while tracking is not normal.
            func onScreen(_ world: SIMD3<Float>?) -> CGPoint? {
                guard scene.trusted, let world else { return nil }
                return scene.projector.point(world).map(point)
            }
            var segment: (SIMD2<Float>, SIMD2<Float>)?
            if scene.trusted, let a = scene.a, let end = scene.b ?? scene.marker {
                segment = scene.projector.segment(a, end)
            }
            let marker = onScreen(scene.marker)

            line.join(segment.map { (point($0.0), point($0.1)) })
            drawTether(to: marker)
            dotA.move(to: onScreen(scene.a))
            dotB.move(to: onScreen(scene.b))
            drawMarker(at: marker, kind: scene.kind)
            drawLength(scene, line: segment, marker: marker)
            reportResult(scene.finished && !label.isHidden ? label.frame : nil)
        }
    }

    private func drawTether(to marker: CGPoint?) {
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        let far = marker.flatMap { hypot($0.x - centre.x, $0.y - centre.y) > 14 ? $0 : nil }
        tether.join(far.map { (centre, $0) })
    }

    private func drawMarker(at position: CGPoint?, kind: SnapKind?) {
        cornerMarker.move(to: kind == .corner ? position : nil)
        edgeMarker.move(to: kind == .edge ? position : nil)
        surfaceMarker.move(to: kind == .surface ? position : nil)
        let snapped = position != nil && (kind == .corner || kind == .edge)
        crosshair.layer.opacity = snapped ? 0.35 : 1
    }

    // MARK: Length

    private func drawLength(_ scene: Scene3D, line: (SIMD2<Float>, SIMD2<Float>)?, marker: CGPoint?) {
        guard let length = scene.length, scene.trusted || scene.finished else {
            label.isHidden = true
            labelSpotNow = nil
            return
        }
        // Text is formatted and measured only when it changes, not every frame.
        if length != labelLength {
            labelLength = length
            label.text = centimetres(length)
            labelSize = nil
        }
        let size = labelSize ?? measureLabel()
        var spot = labelSpot(line: line, size: SIMD2(Float(size.width), Float(size.height)),
                             safe: labelArea(), obstacles: obstacles(marker: marker), previous: labelSpotNow)
        // Small moves would make the label shimmer.
        if let old = labelSpotNow, simd_distance(old.center, spot.center) <= 2 { spot.center = old.center }
        labelSpotNow = spot
        label.center = point(spot.center)
        label.isHidden = false
    }

    /// Reports only real moves, so SwiftUI is not told of a change at every frame.
    private func reportResult(_ frame: CGRect?) {
        if let frame, let old = reportedResult, frame.size == old.size,
           hypot(frame.minX - old.minX, frame.minY - old.minY) <= 8 { return }
        guard frame != reportedResult else { return }
        reportedResult = frame
        resultMoved?(frame)
    }

    private func measureLabel() -> CGSize {
        let text = label.intrinsicContentSize
        let size = CGSize(width: ceil(text.width) + 24, height: ceil(text.height) + 12)
        label.bounds.size = size
        label.layer.cornerRadius = size.height / 2
        labelSize = size
        return size
    }

    /// The window's insets: this view ignores the safe area, and the window is the same size.
    private var insets: UIEdgeInsets { window?.safeAreaInsets ?? safeAreaInsets }

    private func labelArea() -> Box {
        let floor = max(Layout.labelFloor, controlsHeight + 8)
        return Box(min: vector(Layout.side, insets.top + Layout.belowTop),
                   max: vector(bounds.width - Layout.side, bounds.height - insets.bottom - floor))
    }

    private func obstacles(marker: CGPoint?) -> [Box] {
        var boxes = [Box(center: vector(bounds.midX, bounds.midY), size: SIMD2(72, 72))]
        if let marker { boxes.append(Box(center: vector(marker.x, marker.y), size: SIMD2(56, 56))) }
        if loupeShown {
            let right = bounds.width - Layout.side, top = insets.top + Layout.belowTop
            boxes.append(Box(min: vector(right - Layout.loupeSide, top), max: vector(right, top + Layout.loupeSide)))
        }
        return boxes
    }

    // MARK: Helpers

    private func withoutAnimation(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }

    private func point(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)) }

    private func vector(_ x: CGFloat, _ y: CGFloat) -> SIMD2<Float> { SIMD2(Float(x), Float(y)) }
}

/// One shape drawn twice, a wider dark one underneath, so it reads on any background.
private final class Mark {
    let layer = CALayer()
    private let under = CAShapeLayer()
    private let over = CAShapeLayer()

    /// A `path` is drawn around the origin, so moving the mark only moves its layer.
    init(color: UIColor, width: CGFloat, cap: CAShapeLayerLineCap = .butt, filled: Bool = false, path: CGPath? = nil) {
        let dark = UIColor.black.withAlphaComponent(0.6).cgColor
        for (shape, paint, extra) in [(under, dark, CGFloat(3)), (over, color.cgColor, 0)] {
            shape.strokeColor = paint
            shape.fillColor = filled ? paint : nil
            shape.lineWidth = width + extra
            shape.lineCap = cap
            shape.path = path
            layer.addSublayer(shape)
        }
    }

    func move(to position: CGPoint?) {
        layer.isHidden = position == nil
        if let position { layer.position = position }
    }

    /// A straight line in the overlay's own coordinates.
    func join(_ ends: (CGPoint, CGPoint)?) {
        layer.isHidden = ends == nil
        guard let ends else { return }
        let path = CGMutablePath()
        path.move(to: ends.0)
        path.addLine(to: ends.1)
        under.path = path
        over.path = path
    }
}

private func circle(_ side: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: -side / 2, y: -side / 2, width: side, height: side), transform: nil)
}

private func square(_ side: CGFloat) -> CGPath {
    CGPath(rect: CGRect(x: -side / 2, y: -side / 2, width: side, height: side), transform: nil)
}

private func diamond(_ across: CGFloat) -> CGPath {
    let r = across / 2, path = CGMutablePath()
    path.addLines(between: [CGPoint(x: 0, y: -r), CGPoint(x: r, y: 0), CGPoint(x: 0, y: r), CGPoint(x: -r, y: 0)])
    path.closeSubpath()
    return path
}

private func plus(arm: CGFloat, gap: CGFloat) -> CGPath {
    let path = CGMutablePath()
    for (x, y) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] as [(CGFloat, CGFloat)] {
        path.move(to: CGPoint(x: x * gap / 2, y: y * gap / 2))
        path.addLine(to: CGPoint(x: x * arm, y: y * arm))
    }
    return path
}
