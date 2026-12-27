import ARKit
import AVFoundation
import Combine
import CoreImage
import CornerCore
import RealityKit
import SwiftUI

/// What one drawing tick needs to put the measurement on screen.
struct Scene3D {
    var projector: Projector
    var a, b, marker: SIMD3<Float>?
    var kind: SnapKind?
    var length: Float?
    var finished: Bool
    /// False when room positions cannot be drawn: tracking is relocalizing or has been lost for some frames.
    var trusted: Bool
}

/// What the controls show.
struct UIState: Equatable {
    var canAdd, canUndo, snapOn, finished: Bool
    var kind: SnapKind?
    var message: String?
    var addLabel, undoLabel: String
    var startsOver: Bool
    var finalLength: Float?
}

extension UIState {
    init(_ model: MeasureModel) {
        self.init(canAdd: model.canAdd, canUndo: model.canUndo, snapOn: model.snapOn, finished: model.b != nil,
                  kind: model.shown?.kind, message: model.message, addLabel: model.addLabel,
                  undoLabel: model.undoLabel, startsOver: model.startsOver, finalLength: model.finalLength)
    }
}

/// The length as VoiceOver should say it.
func spokenLength(_ metres: Float) -> String {
    centimetres(metres).replacingOccurrences(of: " cm", with: " centimetres")
}

private let snapInterval = 1.0 / 15
/// Frame timestamps jitter; without this the fourth frame at 60 fps is sometimes too early.
private let snapTolerance = 0.005
private let hintDoneKey = "hintDone"
/// A message that comes back sooner than this is not read out again.
private let repeatQuiet = 5.0
/// Frames in a row without normal tracking before the overlay is blanked; fewer would make it flash.
private let lostLimit = 3

/// Runs the AR session, feeds Core with snaps and hands the screen what Core says.
/// Everything here runs on the main thread except `run(_:)`.
@MainActor
final class ARController: NSObject, ObservableObject, ARSessionDelegate {
    let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)

    @Published private(set) var ui: UIState
    @Published private(set) var phase: Phase
    @Published private(set) var loupe: CGImage?

    var reduceMotion = false
    var onFrame: ((Scene3D) -> Void)?

    private var model = MeasureModel(hintDone: UserDefaults.standard.bool(forKey: hintDoneKey))
    private let lidar = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    private var camera: CameraAccess
    private var failed = false
    /// When each message was last read out.
    private var spoken: [String: Double] = [:]

    private var trackingNormal = false
    private var lostFrames = lostLimit
    private var frameTime = 0.0
    private var lastSnap = 0.0
    private let snapQueue = DispatchQueue(label: "cornertape.snap", qos: .userInitiated, autoreleaseFrequency: .workItem)
    /// One job at a time, so at most one camera buffer is held for the loupe.
    private var snapping = false
    /// Raised when results still being worked on no longer apply.
    private var generation = 0

    private var glide = Glide()
    /// The followed point: what + places and what the length is measured to.
    private var target: SIMD3<Float>?
    private var anchorA: ARAnchor?
    private var anchorB: ARAnchor?
    private var updates: (any Cancellable)?

    private let snapHaptic = UIImpactFeedbackGenerator(style: .light)
    private let placeHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let finishHaptic = UINotificationFeedbackGenerator()

    override init() {
        let access: CameraAccess = switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .allowed
        case .notDetermined: .unknown
        default: .denied
        }
        camera = access
        phase = CornerCore.phase(lidar: lidar, camera: access, failed: false)
        ui = UIState(model)
        super.init()

        arView.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableGroundingShadows, .disablePersonOcclusion]
        arView.session.delegate = self
        arView.session.delegateQueue = .main
        updates = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            MainActor.assumeIsolated { self?.tick(dt: event.deltaTime) }
        }
    }

    // MARK: Session

    func start() async {
        guard lidar else { return }
        camera = await AVCaptureDevice.requestAccess(for: .video) ? .allowed : .denied
        updatePhase()
        guard camera == .allowed else { return }
        runSession()
        UIApplication.shared.isIdleTimerDisabled = true
        snapHaptic.prepare()
        placeHaptic.prepare()
        finishHaptic.prepare()
    }

    /// Forgets the measurement and starts tracking afresh.
    func retry() {
        guard lidar, camera == .allowed else { return }
        generation += 1
        model.clear()
        (anchorA, anchorB) = (nil, nil)
        forgetMarker()
        trackingNormal = false
        lostFrames = lostLimit
        failed = false
        updatePhase()
        publish()
        runSession(options: [.resetTracking, .removeExistingAnchors])
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func runSession(options: ARSession.RunOptions = []) {
        let configuration = ARWorldTrackingConfiguration()
        configuration.frameSemantics = .sceneDepth
        configuration.environmentTexturing = .none
        // The patch sizes assume this image size.
        let wanted = CGSize(width: 1920, height: 1440)
        if let format = ARWorldTrackingConfiguration.supportedVideoFormats.first(where: { $0.imageResolution == wanted }) {
            configuration.videoFormat = format
        }
        arView.session.run(configuration, options: options)
    }

    private func updatePhase() {
        phase = CornerCore.phase(lidar: lidar, camera: camera, failed: failed)
    }

    // The session calls these on `delegateQueue`, which is the main queue.

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        MainActor.assumeIsolated { take(frame) }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        MainActor.assumeIsolated { fail(error) }
    }

    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool {
        // Apple does not say which thread asks, so do not assume the main one.
        let ask = { MainActor.assumeIsolated { self.model.a != nil } }
        return Thread.isMainThread ? ask() : DispatchQueue.main.sync(execute: ask)
    }

    /// No handler for the end of an interruption: the session resumes and frames flow again.
    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        MainActor.assumeIsolated { interrupt() }
    }

    private func fail(_ error: Error) {
        if (error as? ARError)?.code == .cameraUnauthorized {
            camera = .denied
        } else {
            failed = true
        }
        generation += 1
        trackingNormal = false
        lostFrames = lostLimit
        show(loupe: nil)
        UIApplication.shared.isIdleTimerDisabled = false
        updatePhase()
    }

    private func interrupt() {
        generation += 1
        trackingNormal = false
        lostFrames = lostLimit
        // No frames arrive to time the marker out, so drop it now.
        model.forgetMarker()
        forgetMarker()
        receive(nil, blocked: model.a != nil ? .relocalizing : .tracking, at: frameTime)
        // Redraw now: rendering may pause, and old lines must not be there on return.
        tick(dt: 0)
    }

    // MARK: Buttons

    func add() {
        // The model only hears of lost tracking at the next snap interval.
        guard trackingNormal, let target, let feedback = model.add(at: target) else { return }
        place(at: target, startsMeasurement: feedback == .place)
        if feedback == .finish {
            UserDefaults.standard.set(true, forKey: hintDoneKey)
        }
        play(feedback)
        announce(feedback)
        publish()
    }

    func undo() {
        // Relocalizing can run forever; undo is then the way out.
        if model.blockedNow == .relocalizing {
            retry()
            return
        }
        if model.b != nil {
            remove(&anchorB)
        } else {
            remove(&anchorA)
        }
        model.undo()
        publish()
    }

    func toggleSnap() {
        generation += 1
        model.toggleSnap()
        forgetMarker()
        publish()
    }

    private func place(at position: SIMD3<Float>, startsMeasurement: Bool) {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(position, 1)
        let anchor = ARAnchor(transform: transform)
        if startsMeasurement {
            remove(&anchorA)
            remove(&anchorB)
            anchorA = anchor
        } else {
            anchorB = anchor
        }
        arView.session.add(anchor: anchor)
    }

    private func remove(_ anchor: inout ARAnchor?) {
        if let anchor { arView.session.remove(anchor: anchor) }
        anchor = nil
    }

    private func forgetMarker() {
        glide = Glide()
        target = nil
        show(loupe: nil)
    }

    private func publish() {
        let next = UIState(model)
        guard next != ui else { return }
        if let message = next.message, message != ui.message { speakOnce(message) }
        ui = next
    }

    private func speakOnce(_ message: String) {
        // Messages come and go with the point, sometimes two in turn; do not repeat them each time.
        if let time = spoken[message], frameTime - time < repeatQuiet { return }
        spoken[message] = frameTime
        speak(message)
    }

    private func announce(_ feedback: Feedback) {
        switch feedback {
        case .place: speak("First point set", priority: .high)
        case .finish: if let length = model.finalLength { speak(spokenLength(length), priority: .high) }
        case .snap: break
        }
    }

    /// High priority keeps VoiceOver reading the button's new label from cutting it off.
    private func speak(_ text: String,
                       priority: AttributeScopes.AccessibilityAttributes.AnnouncementPriorityAttribute.AnnouncementPriority = .default) {
        var announcement = AttributedString(text)
        announcement.accessibilitySpeechAnnouncementPriority = priority
        AccessibilityNotification.Announcement(announcement).post()
    }

    /// Leaves an empty loupe alone, so SwiftUI is not told of a change at every snap.
    private func show(loupe image: CGImage?) {
        if image != nil || loupe != nil { loupe = image }
    }

    private func play(_ feedback: Feedback) {
        switch feedback {
        case .snap:
            snapHaptic.impactOccurred()
            snapHaptic.prepare()
        case .place:
            placeHaptic.impactOccurred()
            placeHaptic.prepare()
        case .finish:
            finishHaptic.notificationOccurred(.success)
            finishHaptic.prepare()
        }
    }

    // MARK: Snapping

    private func take(_ frame: ARFrame) {
        let state = frame.camera.trackingState
        if case .normal = state { trackingNormal = true } else { trackingNormal = false }
        switch state {
        case .normal: lostFrames = 0
        // The room frame may be wrong while relocalizing: blank at once.
        case .limited(.relocalizing): lostFrames = lostLimit
        default: lostFrames += 1
        }
        frameTime = frame.timestamp
        guard frame.timestamp - lastSnap >= snapInterval - snapTolerance else { return }

        let reason: Blocked
        switch state {
        case .normal:
            startSnap(frame)
            return
        case .limited(.insufficientFeatures): reason = .dark
        case .limited(.relocalizing): reason = .relocalizing
        default: reason = .tracking
        }
        lastSnap = frame.timestamp
        receive(nil, blocked: reason, at: frame.timestamp)
    }

    private func startSnap(_ frame: ARFrame) {
        guard !snapping else { return }
        lastSnap = frame.timestamp
        guard let patches = FrameReader.read(frame) else {
            // Without depth an old point must not stay on screen.
            receive(nil, blocked: .surface, at: frame.timestamp)
            return
        }
        snapping = true
        let job = SnapJob(patches: patches, snapOn: model.snapOn, transform: frame.camera.transform,
                          loupe: loupeSource(frame), time: frame.timestamp, generation: generation)
        snapQueue.async { [weak self] in
            let result = run(job)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finish(result) }
            }
        }
    }

    private func finish(_ result: SnapResult) {
        snapping = false
        // A late result must not overwrite the reason tracking was lost.
        guard result.generation == generation, trackingNormal else { return }
        receive(result.point, blocked: result.blocked, at: result.time)
        show(loupe: model.shown != nil ? result.loupe : nil)
    }

    private func receive(_ point: RoomPoint?, blocked: Blocked?, at time: Double) {
        if let feedback = model.update(point, blocked: blocked, at: time) { play(feedback) }
        if model.shown == nil { show(loupe: nil) }
        publish()
    }

    /// Where the shown point is in this frame's image, or nil when no loupe is wanted.
    private func loupeSource(_ frame: ARFrame) -> LoupeSource? {
        guard let shown = model.shown else { return nil }
        let inCamera = transformed(frame.camera.transform.inverse, shown.position, w: 1)
        guard let pixel = project(inCamera, FrameReader.intrinsics(frame.camera)) else { return nil }
        return LoupeSource(image: frame.capturedImage, pixel: pixel)
    }

    // MARK: Drawing

    private func tick(dt: TimeInterval) {
        let size = arView.bounds.size
        guard let frame = arView.session.currentFrame, size.width > 0, size.height > 0 else { return }
        let camera = frame.camera

        // The centre of the image is also the centre of the view: the aspect-fill crop is symmetric.
        let centre = SIMD2(Float(camera.imageResolution.width), Float(camera.imageResolution.height)) / 2
        let ray = transformed(camera.transform, unproject(centre, depth: 1, FrameReader.intrinsics(camera)), w: 0)
        let eye = position(of: camera.transform)
        target = model.shown.map { follow($0, eye: eye, ray: ray) }
        let marker = glide.step(to: target, dt: max(0, Float(dt)), instant: reduceMotion)

        if trackingNormal { followAnchors(frame.anchors) }

        let matrix = camera.projectionMatrix(for: .portrait, viewportSize: size, zNear: 0.05, zFar: 20)
            * camera.viewMatrix(for: .portrait)
        let columns = matrix.columns
        let projector = Projector(columns: [columns.0, columns.1, columns.2, columns.3],
                                  size: SIMD2(Float(size.width), Float(size.height)))
        let length = model.liveLength(to: target)
        onFrame?(Scene3D(projector: projector, a: model.a, b: model.b, marker: marker, kind: model.shown?.kind,
                         length: length, finished: model.b != nil, trusted: lostFrames < lostLimit))
        publish()
    }

    private func followAnchors(_ anchors: [ARAnchor]) {
        func current(_ mine: ARAnchor?) -> SIMD3<Float>? {
            guard let mine, let found = anchors.first(where: { $0.identifier == mine.identifier }) else { return nil }
            return position(of: found.transform)
        }
        model.moveAnchors(a: current(anchorA), b: current(anchorB))
    }
}

private func position(of transform: simd_float4x4) -> SIMD3<Float> {
    SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
}

/// `w` is 1 for a point and 0 for a direction.
private func transformed(_ transform: simd_float4x4, _ v: SIMD3<Float>, w: Float) -> SIMD3<Float> {
    let moved = transform * SIMD4(v, w)
    return SIMD3(moved.x, moved.y, moved.z)
}

// MARK: - Work on the snap queue

private struct LoupeSource {
    var image: CVPixelBuffer
    var pixel: SIMD2<Float>
}

// Handed to the queue once; the camera buffer in it is only read.
private struct SnapJob: @unchecked Sendable {
    var patches: SensorPatches
    var snapOn: Bool
    var transform: simd_float4x4
    var loupe: LoupeSource?
    var time: Double
    var generation: Int
}

private struct SnapResult: @unchecked Sendable {
    var point: RoomPoint?
    var blocked: Blocked?
    var loupe: CGImage?
    var time: Double
    var generation: Int
}

private func run(_ job: SnapJob) -> SnapResult {
    let found = snap(gray: job.patches.gray, grayK: job.patches.grayK, depth: job.patches.depth, enabled: job.snapOn)
    let point = found.map {
        RoomPoint(kind: $0.kind, position: transformed(job.transform, $0.position, w: 1),
                  axis: transformed(job.transform, $0.axis, w: 0), range: simd_length($0.position))
    }
    return SnapResult(point: point, blocked: found == nil ? whyUnreadable(job.patches.depth) : nil,
                      loupe: job.loupe.flatMap(loupeImage), time: job.time, generation: job.generation)
}

private let loupeSide: CGFloat = 64
private let loupeContext = CIContext(options: [.cacheIntermediates: false])

/// The pixels around `source.pixel`, turned upright for portrait.
private func loupeImage(_ source: LoupeSource) -> CGImage? {
    let image = CIImage(cvPixelBuffer: source.image)
    let size = image.extent.size
    // Core Image counts y from the bottom.
    // Whole pixels, or the crop grows to 65 with soft edges.
    let x = (CGFloat(source.pixel.x) - loupeSide / 2).rounded()
    let y = (size.height - CGFloat(source.pixel.y) - loupeSide / 2).rounded()
    let crop = CGRect(x: min(max(x, 0), size.width - loupeSide), y: min(max(y, 0), size.height - loupeSide),
                      width: loupeSide, height: loupeSide)
    let upright = image.cropped(to: crop).oriented(.right)
    // Render now: a deferred image would hold on to the camera buffer.
    return loupeContext.createCGImage(upright, from: upright.extent, format: .BGRA8,
                                      colorSpace: CGColorSpaceCreateDeviceRGB(), deferred: false)
}
