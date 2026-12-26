# CornerTape v1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A live crosshair app that snaps to a corner or edge and measures between two taps.

**Architecture:** `Core` is a Linux-testable Swift package holding geometry, plane fitting, line finding, snapping, stabilising and tap state. `App` is a thin SwiftUI + ARKit shell that depends on `../Core`.

**Tech Stack:** Swift 6 toolchain (language mode 5), Swift Testing, ARKit, RealityKit, SwiftUI, xtool in WSL.

**Spec:** `docs/superpowers/specs/2026-12-27-cornertape-design.md`

## Global Constraints

- iOS 17+, LiDAR required. No third-party dependencies, no network use.
- `Core` imports Foundation only (no `simd` module; `SIMD2/3<Float>` are fine).
- Units: metres and pixels inside, centimetres with one decimal on screen.
- Camera frame is ARKit's: x right, y up, z backward. Image v points down.
- Never show a distance from bad depth. `±` stays hidden until Task 7.
- Functions marked **Exercise** are written by the owner. Provide the stub (`fatalError("exercise")`), test and a short explanation; do not fill in the body unless asked.

## Review Focus

1. Parallel lines such as wood grain: no corner is reported (Task 3).
2. Object edge with a far background: the near surface wins (Task 4).
3. Glass or black surface, all depth low-confidence: no candidate, + disabled (Task 4).
4. Aim swings to another corner: the old snap is dropped, not averaged with the new one (Task 5).
5. Tracking lost between tap A and tap B: B is refused with a message (Task 5).

---

### Task 1: Core package and geometry

**Files:** Create `Core/Package.swift`, `Core/Sources/CornerCore/Geometry.swift`, `Core/Tests/CornerCoreTests/GeometryTests.swift`, `.github/workflows/test.yml`

**Interfaces, produces:**
- `struct Intrinsics { var fx, fy, cx, cy: Float; func scaled(by s: Float) -> Intrinsics }`
- `struct Plane { var normal: SIMD3<Float>; var offset: Float }`, meaning `normal · P = offset`, unit normal
- `struct Line2 { var normal: SIMD2<Float>; var offset: Float }`, unit normal
- `func dot`, `func cross`, `func length` for `SIMD3<Float>`
- **Exercise 1** `func unproject(_ pixel: SIMD2<Float>, depth: Float, _ k: Intrinsics) -> SIMD3<Float>`
- **Exercise 2** `func plane(through a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Plane?`
- **Exercise 3** `func intersect(_ a: Line2, _ b: Line2) -> SIMD2<Float>?`
- `func hit(ray direction: SIMD3<Float>, _ plane: Plane) -> SIMD3<Float>?`, ray starts at the camera

- [ ] Write tests, tolerance 1e-4. With `k = (200, 200, 128, 96)`:
  - `unproject((128, 96), depth: 2) == (0, 0, -2)`; `unproject((228, 196), depth: 2) == (1, -1, -2)`
  - plane through (0,0,-2), (1,0,-2), (0,1,-2): `abs(normal.z) == 1`, and all three points satisfy it; three points on one line give `nil`
  - lines x = 3 and y = 4 cross at (3, 4); parallel lines give `nil`
  - ray (0,0,-1) hits plane z = -2 at (0,0,-2); a plane behind the camera or parallel to the ray gives `nil`
- [ ] Run `cd Core && swift test`. Expected: build passes, exercise tests stop at the stub.
- [ ] Implement everything except the exercises. Owner writes the exercises one at a time.
- [ ] Run `swift test`. Expected: all pass.
- [ ] Add the workflow: `swift test` in `Core` on `ubuntu-latest`, `swift:6.0` container, on push and pull request. Commit.

### Task 2: Plane fitting

**Files:** Create `Core/Sources/CornerCore/PlaneFit.swift`, `Core/Tests/CornerCoreTests/PlaneFitTests.swift`

**Interfaces, consumes:** `Plane`, `plane(through:_:_:)`, `unproject`
**Produces:**
- `struct DepthPatch { width, height: Int; depth: [Float]; confidence: [UInt8]; k: Intrinsics }`; `k` is already shifted to the patch origin; confidence 0 low, 1 medium, 2 high
- `struct FittedPlane { plane: Plane; inliers: [Int] }`
- `func fitPlanes(_ patch: DepthPatch, maxPlanes: Int = 3, tolerance: Float = 0.01, minInliers: Int = 60, seed: UInt64 = 1) -> [FittedPlane]`

RANSAC with 100 tries per plane, then least-squares refinement on the inliers; remove them and repeat. Ignore confidence 0, depth <= 0 and depth > 5.

- [ ] Write tests on synthetic 48x48 patches with 5 mm Gaussian noise (seeded): one wall at 2 m gives one plane within 3 mm and 1 degree; a wall and floor give two planes 90 ± 2 degrees apart; all confidence 0 gives `[]`; the same seed gives the same result.
- [ ] Run, see them fail. Implement. Run `swift test`, all pass. Commit.

### Task 3: Line finding

**Files:** Create `Core/Sources/CornerCore/Lines.swift`, `Core/Tests/CornerCoreTests/LinesTests.swift`

**Interfaces, consumes:** `Line2`, `intersect`
**Produces:**
- `struct GrayPatch { width, height: Int; pixels: [UInt8] }`
- `struct FoundLine { line: Line2; strength: Float }`
- `func findLines(_ patch: GrayPatch, maxLines: Int = 4) -> [FoundLine]`, strongest first
- `func corners(_ lines: [FoundLine], in patch: GrayPatch) -> [SIMD2<Float>]`

Sobel gradients, Hough voting restricted to each pixel's gradient direction, then a weighted least-squares refit. A corner needs two lines at least 25 degrees apart and strong gradient along both within 12 px of the crossing.

- [ ] Write tests on 240x240 patches: a bright rectangle corner at (120.0, 100.0) is found within 0.5 px; the same rotated by 20 degrees within 0.7 px; a flat patch gives no lines; parallel stripes give no corners; Gaussian noise of 8 grey levels still finds the corner within 1 px.
- [ ] Run, see them fail. Implement. Run `swift test`, all pass. Commit.

### Task 4: Snap

**Files:** Create `Core/Sources/CornerCore/Snap.swift`, `Core/Tests/CornerCoreTests/SnapTests.swift`

**Interfaces, consumes:** everything produced by Tasks 1 to 3
**Produces:**
- `enum SnapKind { case corner, edge, surface }`
- `struct Candidate { kind: SnapKind; pixel: SIMD2<Float>; position: SIMD3<Float> }`, position in camera frame
- `func snap(gray: GrayPatch, grayK: Intrinsics, depth: DepthPatch, aim: SIMD2<Float>, enabled: Bool) -> Candidate?`; pixel and aim are in gray patch pixels

Corner within 60 px of the aim, else edge within 30 px, else surface at the aim. A plane counts only with at least 5 inliers within 4 depth pixels of the snapped pixel; the nearest such plane along the ray wins. No plane gives `nil`.

- [ ] Write tests on a rendered box corner at 1.5 m before a wall at 3 m: aim 40 px off gives `.corner` within 5 mm of the true 3D corner; aim on the box side of the edge gives `.edge` at 1.5 m, not 3 m; aim mid-face gives `.surface`; `enabled: false` gives `.surface` at the aim; all depth low-confidence gives `nil`.
- [ ] Run, see them fail. Implement. Run `swift test`, all pass. Commit.

### Task 5: Steady snap and tap state

**Files:** Create `Core/Sources/CornerCore/Session.swift`, `Core/Tests/CornerCoreTests/SessionTests.swift`

**Interfaces, consumes:** `SnapKind`
**Produces:**
- `struct RoomPoint { kind: SnapKind; position: SIMD3<Float> }`
- `struct Stabilizer { mutating func add(_ p: RoomPoint?) -> RoomPoint? }`: keeps 5 frames, returns the per-axis median when at least 3 share a kind and lie within 15 mm of the newest; otherwise `nil`
- `enum Blocked: String { case tracking = "Move the phone slowly", tooFar = "Too far, come closer", surface = "Can't read this surface" }`
- `struct TapState { private(set) var a, b: SIMD3<Float>?; mutating func tap(_ p: RoomPoint?, blocked: Blocked?) -> Bool; mutating func undo(); func length(to live: SIMD3<Float>?) -> Float? }`
- `func centimetres(_ metres: Float) -> String`, for example `"82.4 cm"`

- [ ] Write tests: 5 equal points return that point; one outlier in 5 is ignored; a move to a point 30 cm away never returns a point between the two; tap, tap gives A and B; a third tap starts over with a new A; a blocked tap returns `false` and changes nothing; undo steps back B then A; `centimetres(0.8236) == "82.4 cm"`.
- [ ] Run, see them fail. Implement. Run `swift test`, all pass. Commit.

### Task 6: The app

**Files:** Create `App/Package.swift`, `App/xtool.yml`, `App/Info.plist`, `App/Sources/CornerTape/{CornerTapeApp,ARController,FrameReader,MeasureView}.swift`, `run.sh`

**Interfaces, consumes:** `snap`, `Stabilizer`, `TapState`, `Blocked`, `centimetres`
**Produces:** installable app, bundle ID `com.jonisuominen.cornertape`; `bash run.sh test | build | install`

- `FrameReader`: from `ARFrame`, a 240x240 luma patch and a 48x48 depth patch around the image centre, with intrinsics scaled and shifted for each. Copy pixels out at once; do not hold the frame.
- `ARController`: world tracking with `.sceneDepth`, one snap at a time on a background queue, at most 10 per second. Applies `camera.transform`, feeds `Stabilizer`, stores taps as `ARAnchor`s and reads their current positions.
- Blocked: tracking not `.normal` gives `.tracking`; median depth over 5 m gives `.tooFar`; no candidate gives `.surface`.
- `MeasureView`: the spec's screen, portrait. Marker shapes: square, diamond, circle. VoiceOver labels on all buttons. Without LiDAR, one full-screen message: "CornerTape needs an iPhone with LiDAR."

- [ ] `run.sh` copies the repo to `~/.cache/cornertape` in WSL and runs xtool there in release mode.
- [ ] Run `bash run.sh build`. Expected: build succeeds.
- [ ] Install on the phone. Check: the marker sits on a desk corner while the phone moves; tap, walk, tap shows a length; undo works; covering the LiDAR disables + with a message. Commit.

### Task 7: Tape test

**Files:** Create `docs/tape-test.md`; modify `Core/Sources/CornerCore/Session.swift`, `App/Sources/CornerTape/MeasureView.swift`, `README.md`

- [ ] Owner measures five things from 30 cm to 2 m, five times each, with a tape and the app. Record all 25 results, the misses too.
- [ ] Pass: every thing's mean is within 1 cm. If not, find the main cause before adding features.
- [ ] Add `func errorBand(length: Float) -> Float` that covers at least 95% of the recorded errors, with the table as its test data. Show it as `± 0.6 cm`.
- [ ] Put the real numbers in the README and remove the "no working app yet" line. Commit.
