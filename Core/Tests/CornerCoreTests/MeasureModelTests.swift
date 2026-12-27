// file: MeasureModelTests.swift
import Foundation
import Testing
@testable import CornerCore

@Suite struct MeasureModelTests {
    /// Five equal results, 0.1 s apart.
    @discardableResult func hold(_ m: inout MeasureModel, _ p: RoomPoint?, blocked: Blocked? = nil, from t: Double) -> [Feedback] {
        (0..<5).compactMap { m.update(p, blocked: blocked, at: t + Double($0) * 0.1) }
    }
    @Test func twoTapsMeasure() throws {
        var m = MeasureModel()
        #expect(!m.canAdd && m.add(at: .zero) == nil)
        hold(&m, point(.corner, x: 0), from: 0)
        #expect(m.message == "Aim at a corner, then tap +" && m.addLabel == "Place first point")
        #expect(m.add(at: V3(0, 0, -2)) == .place)
        #expect(m.message == nil && m.addLabel == "Place second point")
        #expect(m.add(at: V3(0.001, 0, -2)) == nil)
        #expect(m.add(at: V3(0.8236, 0, -2)) == .finish)
        #expect(centimetres(try #require(m.finalLength), locale: Locale(identifier: "en_US")) == "82.4 cm")
        #expect(centimetres(0.8236, locale: Locale(identifier: "fi_FI")) == "82,4 cm")
        #expect(m.hintDone && m.addLabel == "Start new measurement")
    }
    @Test func thirdTapStartsOverAndUndoStepsBack() {
        var m = MeasureModel()
        hold(&m, point(.corner, x: 0), from: 0)
        for x: Float in [0, 1, 2] { _ = m.add(at: V3(x, 0, -2)) }
        #expect(m.a == V3(2, 0, -2) && m.b == nil && m.finalLength == nil)
        _ = m.add(at: V3(3, 0, -2))
        m.undo()
        #expect(m.a != nil && m.b == nil && m.finalLength == nil)
        m.undo()
        #expect(!m.canUndo)
    }
    @Test func holdThenDisable() {
        var m = MeasureModel()
        hold(&m, point(.corner, x: 0), from: 0)
        _ = m.update(nil, blocked: .surface, at: 0.5)
        #expect(m.canAdd && m.message == "Aim at a corner, then tap +")
        hold(&m, nil, blocked: .surface, from: 0.6)
        hold(&m, nil, blocked: .surface, from: 1.1)
        #expect(!m.canAdd)
        hold(&m, nil, blocked: .surface, from: 1.6)
        #expect(m.message == "Can't read this surface")
        hold(&m, point(.corner, x: 0), from: 2.1)
        #expect(m.canAdd && m.blockedMessage == nil)
    }
    @Test func trackingLostRefusesB() {
        var m = MeasureModel()
        hold(&m, point(.corner, x: 0), from: 0)
        _ = m.add(at: V3(0, 0, -2))
        _ = m.update(nil, blocked: .tracking, at: 0.5)
        #expect(m.add(at: V3(1, 0, -2)) == nil && m.b == nil)
    }
    @Test func buzzesOncePerCorner() {
        var m = MeasureModel()
        #expect(hold(&m, point(.corner, x: 0), from: 0) == [.snap])
        #expect(hold(&m, point(.corner, x: 0.002), from: 0.5) == [])
        #expect(hold(&m, point(.corner, x: 0.4), from: 1) == [.snap])
        #expect(hold(&m, point(.surface, x: 0.4, axis: V3(0, 0, 1)), from: 1.5) == [])
        #expect(hold(&m, point(.edge, x: 0.4, axis: V3(1, 0, 0)), from: 2) == [.snap])
    }
    @Test func lastDigitRests() {
        var m = MeasureModel()
        #expect(m.liveLength(to: .zero) == nil)
        hold(&m, point(.corner, x: 0), from: 0)
        _ = m.add(at: .zero)
        #expect(m.liveLength(to: V3(0.5, 0, 0)) == 0.5)
        #expect(m.liveLength(to: V3(0.5005, 0, 0)) == 0.5)
        #expect(m.liveLength(to: V3(0.502, 0, 0)) == 0.502)
    }
    @Test func resultSurvivesAnInterruption() {
        var m = MeasureModel()
        hold(&m, point(.corner, x: 0), from: 0)
        _ = m.add(at: .zero)
        _ = m.add(at: V3(1, 0, 0))
        hold(&m, nil, blocked: .surface, from: 1)
        hold(&m, nil, blocked: .surface, from: 1.5)
        #expect(m.message == "Can't read this surface")
        var readable = m
        hold(&readable, point(.corner, x: 0), from: 2)
        #expect(readable.message == nil && readable.finalLength == 1)
        hold(&m, nil, blocked: .relocalizing, from: 2)
        hold(&m, nil, blocked: .relocalizing, from: 2.5)
        #expect(m.message == "Aim where you measured before" && m.undoLabel == "Start over")
        m.moveAnchors(a: V3(0.1, 0, 0), b: nil)
        #expect(m.a == V3(0.1, 0, 0) && m.finalLength == 1)
        m.clear()
        #expect(!m.canUndo && m.finalLength == nil && m.undoLabel == "Undo")
    }
    @Test func startsOverOnlyWhileRelocalizingWithAPoint() {
        var m = MeasureModel()
        hold(&m, point(.corner, x: 0), from: 0)
        _ = m.update(nil, blocked: .relocalizing, at: 0.5)
        #expect(!m.startsOver)
        hold(&m, point(.corner, x: 0), from: 1)
        _ = m.add(at: .zero)
        #expect(!m.startsOver)
        _ = m.update(nil, blocked: .relocalizing, at: 1.5)
        #expect(m.startsOver)
        m.clear()
        #expect(!m.startsOver)
    }
    @Test func snapToggleForgetsThePoint() {
        var m = MeasureModel()
        hold(&m, point(.corner, x: 0), from: 0)
        _ = m.add(at: .zero)
        m.toggleSnap()
        #expect(!m.snapOn && !m.canAdd && m.a != nil)
    }
    @Test func phases() {
        #expect(phase(lidar: false, camera: .denied, failed: true) == .noLidar)
        #expect(phase(lidar: true, camera: .unknown, failed: false) == .askCamera)
        #expect(phase(lidar: true, camera: .denied, failed: true) == .cameraDenied)
        #expect(phase(lidar: true, camera: .allowed, failed: true) == .failed)
        #expect(phase(lidar: true, camera: .allowed, failed: false) == .measuring)
    }
    @Test func alternatingReasonsStillExplain() {
        var m = MeasureModel(), t = 0.0, i = 0
        hold(&m, point(.corner, x: 0), from: 0)
        func alternate() {
            t = 0.5 + Double(i) * 0.1
            _ = m.update(nil, blocked: i % 2 == 0 ? .surface : .tooFar, at: t)
            i += 1
        }
        while m.shown != nil { alternate() }
        for _ in 0..<6 { alternate() }
        let first = m.blockedMessage
        #expect(first != nil)
        for _ in 0..<10 {
            alternate()
            #expect(m.blockedMessage == first)
        }
        for k in 1...7 { _ = m.update(nil, blocked: .dark, at: t + Double(k) * 0.1) }
        #expect(m.blockedMessage == .dark)
    }
    @Test func neverTwoBuzzesClose() {
        var m = MeasureModel()
        for t in [0, 0.1] { _ = m.update(point(.corner, x: 0), blocked: nil, at: t) }
        #expect(m.update(point(.corner, x: 0), blocked: nil, at: 0.2) == .snap)
        for t in [0.25, 0.3, 0.35, 0.55] { #expect(m.update(point(.corner, x: 0.4), blocked: nil, at: t) == nil) }
        #expect(m.update(point(.corner, x: 0.4), blocked: nil, at: 0.65) == .snap)
    }
    @Test func sameCornerBuzzesAgainAfterTimeAway() {
        var m = MeasureModel()
        let surface = point(.surface, x: 0.4, axis: V3(0, 0, 1))
        #expect(hold(&m, point(.corner, x: 0), from: 0) == [.snap])
        hold(&m, surface, from: 1)
        #expect(hold(&m, point(.corner, x: 0), from: 2) == [])
        hold(&m, surface, from: 3)
        #expect(hold(&m, point(.corner, x: 0), from: 5) == [.snap])
    }
    @Test func returningCornerBuzzIsDelayedNotLost() {
        var m = MeasureModel()
        hold(&m, point(.corner, x: 0), from: 0)
        hold(&m, point(.surface, x: 0.4, axis: V3(0, 0, 1)), from: 1)
        hold(&m, point(.surface, x: 0.4, axis: V3(0, 0, 1)), from: 3)
        #expect(hold(&m, point(.edge, x: 0.4, axis: V3(1, 0, 0)), from: 3.5) == [.snap])
        for t in [3.75, 3.8, 3.85] { #expect(m.update(point(.corner, x: 0), blocked: nil, at: t) == nil) }
        #expect(m.shown?.kind == .corner)
        #expect(m.update(point(.corner, x: 0), blocked: nil, at: 4.2) == .snap)
    }
    @Test func clearForgetsTheMessage() {
        var m = MeasureModel()
        hold(&m, point(.corner, x: 0), from: 0)
        _ = m.add(at: .zero)
        hold(&m, nil, blocked: .relocalizing, from: 1)
        hold(&m, nil, blocked: .relocalizing, from: 1.5)
        #expect(m.message == "Aim where you measured before")
        m.clear()
        #expect(m.message == nil && m.undoLabel == "Undo" && m.blockedNow == nil)
        _ = m.update(nil, blocked: .relocalizing, at: 2.1)
        #expect(m.message == nil)
    }
    @Test func frozenLengthIsTheOneOnScreen() {
        for (tap, expected): (Float, Float) in [(0.5005, 0.5), (0.502, 0.502)] {
            var m = MeasureModel()
            hold(&m, point(.corner, x: 0), from: 0)
            _ = m.add(at: .zero)
            _ = m.liveLength(to: V3(0.5, 0, 0))
            _ = m.add(at: V3(tap, 0, 0))
            #expect(m.finalLength == expected)
        }
    }
    @Test func doubleTapKeepsTheResult() {
        var m = MeasureModel()
        hold(&m, point(.corner, x: 0), from: 0)
        _ = m.add(at: .zero)
        _ = m.add(at: V3(1, 0, 0))
        #expect(m.add(at: V3(1.005, 0, 0)) == nil && m.finalLength == 1)
        _ = m.update(point(.corner, x: 0), blocked: nil, at: 0.85)
        #expect(m.add(at: V3(1, 0, 0)) == nil && m.b == V3(1, 0, 0))
        _ = m.update(point(.corner, x: 0), blocked: nil, at: 1)
        #expect(m.add(at: V3(1, 0, 0)) == .place)
        #expect(m.a == V3(1, 0, 0) && m.b == nil && m.finalLength == nil)
    }
    @Test func darkAndRelocalizingRefuseTaps() {
        for reason in [Blocked.dark, .relocalizing] {
            var m = MeasureModel()
            hold(&m, point(.corner, x: 0), from: 0)
            _ = m.update(nil, blocked: reason, at: 0.5)
            #expect(m.canAdd && m.add(at: .zero) == nil && m.a == nil)
        }
    }
    @Test func forgettingTheMarkerKeepsTheMeasurement() {
        var m = MeasureModel()
        hold(&m, point(.corner, x: 0), from: 0)
        _ = m.add(at: .zero)
        m.forgetMarker()
        #expect(!m.canAdd && m.shown == nil && m.a == .zero)
        _ = m.update(point(.corner, x: 0), blocked: nil, at: 0.5)
        #expect(!m.canAdd)
    }
    @Test func anchorsMoveOnlyExistingPoints() {
        var m = MeasureModel()
        m.moveAnchors(a: .zero, b: .zero)
        #expect(m.a == nil && m.b == nil)
        hold(&m, point(.corner, x: 0), from: 0)
        _ = m.add(at: .zero)
        m.moveAnchors(a: nil, b: V3(1, 0, 0))
        #expect(m.a == .zero && m.b == nil)
    }
}
