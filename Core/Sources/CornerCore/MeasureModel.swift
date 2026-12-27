import Foundation

public func centimetres(_ metres: Float, locale: Locale = .current) -> String {
    String(format: "%.1f cm", locale: locale, Double(metres) * 100)
}

public enum CameraAccess: Sendable { case unknown, denied, allowed }

public enum Phase: Equatable, Sendable { case noLidar, askCamera, cameraDenied, failed, measuring }

public func phase(lidar: Bool, camera: CameraAccess, failed: Bool) -> Phase {
    if !lidar { return .noLidar }
    if camera == .unknown { return .askCamera }
    if camera == .denied { return .cameraDenied }
    return failed ? .failed : .measuring
}

/// Which haptic to play.
public enum Feedback: Equatable, Sendable { case snap, place, finish }

private let markerHold = 0.2
private let messageDelay = 0.5
private let doubleTapDistance: Float = 0.01
private let doubleTapTime = 0.5
private let sameCornerDistance: Float = 0.03
private let cornerAwayTime = 2.0
private let minBuzzGap = 0.4
private let lengthRest: Float = 0.0008

/// When to explain a missing point, without flickering between reasons.
private struct BlockedText {
    private(set) var message: Blocked?
    private var noPointSince: Double?
    private var streak: (reason: Blocked, since: Double)?

    /// `reason` is nil while a point is shown.
    mutating func update(_ reason: Blocked?, at time: Double) {
        guard let reason else {
            self = BlockedText()
            return
        }
        let start = noPointSince ?? time
        noPointSince = start
        let since = streak.flatMap { $0.reason == reason ? $0.since : nil } ?? time
        streak = (reason, since)
        // The first text waits only for the point to be gone; a change waits for a steady reason.
        if time - (message == nil ? start : since) >= messageDelay { message = reason }
    }
}

/// Everything the screen shows about measuring, fed by snap results and taps.
public struct MeasureModel {
    public private(set) var a: SIMD3<Float>?
    public private(set) var b: SIMD3<Float>?
    public private(set) var shown: RoomPoint?
    public private(set) var finalLength: Float?
    public private(set) var snapOn = true
    public private(set) var hintDone: Bool
    public private(set) var blockedNow: Blocked?

    private var stabilizer = Stabilizer()
    private var lastSteady = 0.0
    private var blockedText = BlockedText()
    /// Time of the latest `update`, the clock for taps.
    private var now = 0.0
    private var finishedAt = 0.0
    private var buzzedCorner: (position: SIMD3<Float>, seen: Double)?
    private var lastBuzz: Double?
    private var lastLive: Float?

    public init(hintDone: Bool = false) {
        self.hintDone = hintDone
    }

    public var blockedMessage: Blocked? { blockedText.message }
    public var canAdd: Bool { shown != nil }
    public var canUndo: Bool { a != nil }

    public var message: String? {
        if let blockedMessage { return blockedMessage.rawValue }
        return a == nil && shown != nil && !hintDone ? "Aim at a corner, then tap +" : nil
    }

    public var addLabel: String {
        if a == nil { return "Place first point" }
        return b == nil ? "Place second point" : "Start new measurement"
    }

    /// Relocalizing can run forever, so undo then drops the whole measurement.
    public var startsOver: Bool { a != nil && blockedNow == .relocalizing }

    public var undoLabel: String { startsOver ? "Start over" : "Undo" }

    /// Takes one snap result. `time` is in seconds.
    public mutating func update(_ p: RoomPoint?, blocked: Blocked?, at time: Double) -> Feedback? {
        let previous = shown
        now = time
        blockedNow = blocked
        updateMarker(stabilizer.add(blocked == nil ? p : nil), at: time)
        blockedText.update(shown == nil ? blocked ?? .tracking : nil, at: time)
        return snapFeedback(after: previous?.kind, at: time)
    }

    /// The + button. `p` is the point the marker stands for.
    public mutating func add(at p: SIMD3<Float>) -> Feedback? {
        switch blockedNow {
        case .tracking, .dark, .relocalizing: return nil
        default: break
        }
        guard canAdd else { return nil }
        if let b, length(p - b) <= doubleTapDistance, now - finishedAt < doubleTapTime { return nil }
        guard let start = a, b == nil else {
            (a, b, finalLength, lastLive) = (p, nil, nil, nil)
            return .place
        }
        let distance = length(p - start)
        guard distance > doubleTapDistance else { return nil }
        (b, finalLength, hintDone, finishedAt) = (p, resting(distance), true, now)
        return .finish
    }

    public mutating func undo() {
        if b != nil {
            (b, finalLength) = (nil, nil)
        } else {
            a = nil
        }
        lastLive = nil
    }

    public mutating func clear() {
        (a, b, finalLength, lastLive) = (nil, nil, nil, nil)
        forgetMarker()
        blockedNow = nil
        blockedText = BlockedText()
    }

    public mutating func toggleSnap() {
        snapOn.toggle()
        forgetMarker()
    }

    /// Drops the shown point at once, keeping the measurement: + waits for fresh frames to agree.
    public mutating func forgetMarker() {
        shown = nil
        stabilizer.reset()
    }

    /// Follows the room's anchors; a finished length stays as measured.
    public mutating func moveAnchors(a: SIMD3<Float>?, b: SIMD3<Float>?) {
        if self.a != nil, let a { self.a = a }
        if self.b != nil, let b { self.b = b }
    }

    /// The length to show while aiming at `p`.
    public mutating func liveLength(to p: SIMD3<Float>?) -> Float? {
        if let finalLength { return finalLength }
        guard let a, let p else {
            lastLive = nil
            return nil
        }
        let live = resting(length(p - a))
        lastLive = live
        return live
    }

    /// The length already on screen while `raw` is too close to it to matter.
    private func resting(_ raw: Float) -> Float {
        guard let lastLive, abs(raw - lastLive) < lengthRest else { return raw }
        return lastLive
    }

    private mutating func updateMarker(_ steady: RoomPoint?, at time: Double) {
        if let steady {
            shown = steady
            lastSteady = time
        } else if time - lastSteady > markerHold {
            shown = nil
        }
    }

    private mutating func snapFeedback(after previous: SnapKind?, at time: Double) -> Feedback? {
        guard let shown else { return nil }
        let rested = lastBuzz.map { time - $0 >= minBuzzGap } ?? true
        switch shown.kind {
        case .corner:
            if let corner = buzzedCorner, length(shown.position - corner.position) <= sameCornerDistance,
               time - corner.seen <= cornerAwayTime {
                buzzedCorner?.seen = time
                return nil
            }
            // `seen` stays old while a buzz has to wait, so it still happens on a later frame.
            guard rested else { return nil }
            buzzedCorner = (shown.position, time)
        case .edge:
            guard rested, previous == nil || previous == .surface else { return nil }
        case .surface:
            return nil
        }
        lastBuzz = time
        return .snap
    }
}
