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
        #expect(m.message == nil)
        hold(&m, nil, blocked: .relocalizing, from: 2)
        hold(&m, nil, blocked: .relocalizing, from: 2.5)
        #expect(m.message == "Aim where you measured before" && m.undoLabel == "Start over")
        m.moveAnchors(a: V3(0.1, 0, 0), b: nil)
        #expect(m.a == V3(0.1, 0, 0) && m.finalLength == 1)
        m.clear()
        #expect(!m.canUndo && m.finalLength == nil && m.undoLabel == "Undo")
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
}
