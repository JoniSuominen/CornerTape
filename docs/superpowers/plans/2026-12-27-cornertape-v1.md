# CornerTape v1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A live crosshair app that snaps to a corner or edge and measures between two taps.

**Architecture:** `Core` is a Linux-tested Swift package with all the math and all the UI state logic. `App` is a thin SwiftUI + ARKit shell that depends on `../Core`: it reads the sensors, calls Core, and draws what Core says.

**Tech Stack:** Swift 6.4 toolchain (language mode 5), Swift Testing, ARKit, RealityKit `ARView`, SwiftUI, xtool in WSL.

**Spec:** `docs/superpowers/specs/2026-12-27-cornertape-design.md`

## Global Constraints

- All code and docs live in this repository. Share no code with any other project and add no path dependency on one.
- `docs/tap-to-distance.html` belongs to someone else. Do not edit, stage or delete it. Stage files by name; never `git add -A` or `git add .`.
- Work on branch `v1`. Do not push. The repo-local git identity is already set; never change it, and never write a personal email address anywhere.
- Every commit message ends with a blank line and `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`.
- iOS 17+, iPhone, portrait, LiDAR required. No third-party dependencies, no network use, nothing saved except the "hint done" flag.
- `Core` imports Foundation only: no `simd` module (`SIMD2/3/4<Float>` are fine). Its `dot`, `cross`, `length` stay **internal**; made public they clash with simd's in the app.
- Units: metres and pixels inside, centimetres with one decimal on screen.
- Camera frame is ARKit's: x right, y up, z backward, relative to the **landscape** sensor image. Image v points down. Nothing in Core rotates for portrait.
- Pixel coordinates are continuous: pixel `i` covers `[i, i+1)` and its centre is `i + 0.5`, in gray and depth patches alike.
- Never show a distance from bad depth. No `±` and no accuracy claim anywhere in this plan.
- Constants in this plan were tuned on synthetic scenes (see "What was tried"). Do not loosen a test tolerance or change a constant to make a test pass; the tests are known to be passable. Find the bug.

## Commands

From Git Bash on Windows (first test build about 40 s, tests about 35 s):

- Test: `wsl -e bash -lc 'bash /mnt/d/code/CornerTape/run.sh test'`
- One suite: `wsl -e bash -lc 'bash /mnt/d/code/CornerTape/run.sh test --filter PlaneFitTests'`
- Build the app: `wsl -e bash -lc 'bash /mnt/d/code/CornerTape/run.sh build'`, passes when it prints `Wrote to ... CornerTape.app`.

There is no Mac and no simulator. **Agents never run `run.sh install`, `xtool dev run` or `xtool devices`**: without an iPhone they wait forever.

## What was tried (2026-12-27, throwaway prototype, deleted)

- `swift test` with Swift Testing works in this WSL. `xtool dev build -c release` builds an `App` package with `.package(path: "../Core")` that imports ARKit, RealityKit, SwiftUI, CoreImage and AVFoundation, in under 10 s.
- Importing SwiftUI and RealityKit in one file makes `Scene` ambiguous: keep `@main` in a file without RealityKit.
- xtool replaces `UIRequiredDeviceCapabilities` with `arm64`, so LiDAR must be checked at run time. It also marks the app for iPad unless Info.plist sets `UIDeviceFamily` to `[1]`.
- The first draft picked "the nearest plane with 5 inliers within 4 px". On a synthetic 4 cm desk edge or an occluded corner this fell through to the floor: errors up to 1.1 m. Task 4 replaces it.
- Mixed foreground/background depth pixels form a false "veil" plane. Task 2 removes them before fitting.
- With Task 4's rules, on 1200 random aims with 5 to 10 mm noise and blurred depth edges: median error 2 mm, 95% under 7 mm, 10 above 20 mm (2 of them above 50 mm), 124 refused. This is synthetic; it says nothing about a real iPhone.
- With depth edges blurred twice as wide, an occluded corner was refused nearly every time. If a phone does that, corners will fall back to edge or surface; the phone checklist will show it.
- Depth steps under about 2 cm (paper, a thin frame, a door in its frame) look the same as printed texture, so they do not snap. That is the price of the spec's "never snap to printed texture".
- One snap took 8 ms on this PC, unoptimised. Not measured on a phone.

## Review Focus

1. Occluded corner in front of a far background: the near surface or nothing, never the background (Task 4, `occludedCorner`).
2. Printed poster on a wall: no corner or edge snap (Task 4, `posterDoesNotSnap`).
3. Glass or black surface, all depth low-confidence: no candidate, + disabled (Task 4, `lowConfidence`; Task 6, `holdThenDisable`).
4. Aim swings to another corner: the old point or the new one, never a blend (Task 5, `swing`).
5. Tracking lost between tap A and tap B: B is refused (Task 6, `trackingLostRefusesB`).

## Files

| File | Holds | Task |
|---|---|---|
| `Core/Sources/CornerCore/Formulas.swift` | the three learning formulas, nothing else | 1 |
| `Core/Sources/CornerCore/Geometry.swift` | types, vector helpers, `hit`, `project`, seeded random | 1 |
| `Core/Sources/CornerCore/PlaneFit.swift` | depth patch, planes | 2 |
| `Core/Sources/CornerCore/Lines.swift` | gray patch, lines, crossings | 3 |
| `Core/Sources/CornerCore/Snap.swift` | the snap, reasons it cannot measure | 4 |
| `Core/Sources/CornerCore/Stabilizer.swift` | agreement over frames, follow, glide | 5 |
| `Core/Sources/CornerCore/MeasureModel.swift` | taps, messages, buttons, haptics, phases | 6 |
| `Core/Sources/CornerCore/Overlay.swift` | world to screen, label placement | 7 |
| `App/Sources/CornerTape/*.swift` | sensors and drawing | 8, 9 |

---

### Task 1: Core package, formulas, run.sh, CI  (model: haiku)

**Files:**
- Create: `Core/Package.swift`, `Core/Sources/CornerCore/Formulas.swift`, `Core/Sources/CornerCore/Geometry.swift`, `run.sh`, `.github/workflows/test.yml`
- Modify: `.gitignore` (add `.bsp/`)
- Test: `Core/Tests/CornerCoreTests/GeometryTests.swift`

**Interfaces, produces** (public unless marked):
- `struct Intrinsics { fx, fy, cx, cy: Float; init(fx:fy:cx:cy:); func scaled(by s: Float) -> Intrinsics; func shifted(to origin: SIMD2<Float>) -> Intrinsics }`. `scaled` multiplies all four; `shifted` subtracts the origin from cx, cy.
- `struct Plane { normal: SIMD3<Float>; offset: Float }`: `normal · P = offset`, unit normal
- `struct Line2 { normal: SIMD2<Float>; offset: Float }`: same, in pixels
- `func unproject(_ pixel: SIMD2<Float>, depth: Float, _ k: Intrinsics) -> SIMD3<Float>`
- `func plane(through a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Plane?`
- `func intersect(_ a: Line2, _ b: Line2) -> SIMD2<Float>?`
- `func hit(ray direction: SIMD3<Float>, _ plane: Plane) -> SIMD3<Float>?`, ray starts at the origin
- `func project(_ p: SIMD3<Float>, _ k: Intrinsics) -> SIMD2<Float>?`, inverse of `unproject`; `nil` when `p.z >= -0.001`
- internal: `dot`, `length` for `SIMD2<Float>` and `SIMD3<Float>`; `cross` for `SIMD3<Float>`; `struct SeededRandom: RandomNumberGenerator { init(seed: UInt64) }` (SplitMix64)

- [ ] **Step 1: Package.** `Core/Package.swift`: tools version 6.0, name `"Core"`, platforms `.iOS(.v17), .macOS(.v14)`, library product `CornerCore`, target `CornerCore`, test target `CornerCoreTests`, both with `.swiftLanguageMode(.v5)`.

- [ ] **Step 2: run.sh**

```bash
#!/usr/bin/env bash
# In WSL:  bash run.sh test [swift test args] | build | install
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
work="$HOME/.cache/cornertape"
mkdir -p "$work"
# Build on the Linux disk: much faster than /mnt/d.
rsync -a --delete --exclude .git --exclude .build --exclude xtool --exclude docs "$here/" "$work/"
case "${1:-}" in
  test) shift; cd "$work/Core"; swift test "$@" ;;
  build) cd "$work/App"; xtool dev build -c release ;;
  install)
    grep -qs 05ac /sys/bus/usb/devices/*/idVendor || { echo "No iPhone attached to WSL."; exit 1; }
    cd "$work/App"; xtool dev run -c release ;;
  *) echo "usage: bash run.sh test|build|install"; exit 2 ;;
esac
```

- [ ] **Step 3: Failing tests**

```swift
// file: GeometryTests.swift
import Testing
@testable import CornerCore

let k = Intrinsics(fx: 200, fy: 200, cx: 128, cy: 96)
func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ tolerance: Float = 1e-4) -> Bool { length(a - b) <= tolerance }

@Suite struct GeometryTests {
    @Test func unprojects() {
        #expect(near(unproject(SIMD2(128, 96), depth: 2, k), SIMD3(0, 0, -2)))
        #expect(near(unproject(SIMD2(228, 196), depth: 2, k), SIMD3(1, -1, -2)))
    }
    @Test func projectIsTheInverse() {
        let p = project(SIMD3(1, -1, -2), k)
        #expect(p == SIMD2(228, 196))
        #expect(project(SIMD3(0, 0, 1), k) == nil)
    }
    @Test func planeThroughThreePoints() throws {
        let points: [SIMD3<Float>] = [SIMD3(0, 0, -2), SIMD3(1, 0, -2), SIMD3(0, 1, -2)]
        let p = try #require(plane(through: points[0], points[1], points[2]))
        #expect(abs(abs(p.normal.z) - 1) < 1e-4)
        for q in points { #expect(abs(dot(p.normal, q) - p.offset) < 1e-4) }
        #expect(plane(through: SIMD3(0, 0, -2), SIMD3(1, 0, -2), SIMD3(2, 0, -2)) == nil)
    }
    @Test func linesCross() throws {
        let p = try #require(intersect(Line2(normal: SIMD2(1, 0), offset: 3), Line2(normal: SIMD2(0, 1), offset: 4)))
        #expect(length(p - SIMD2(3, 4)) < 1e-4)
        #expect(intersect(Line2(normal: SIMD2(1, 0), offset: 3), Line2(normal: SIMD2(1, 0), offset: 5)) == nil)
    }
    @Test func rayHitsPlane() throws {
        let wall = Plane(normal: SIMD3(0, 0, 1), offset: -2)
        #expect(near(try #require(hit(ray: SIMD3(0, 0, -1), wall)), SIMD3(0, 0, -2)))
        #expect(hit(ray: SIMD3(0, 0, 1), wall) == nil)
        #expect(hit(ray: SIMD3(1, 0, 0), wall) == nil)
    }
    @Test func intrinsicsFollowTheCrop() {
        let s = k.scaled(by: 0.5).shifted(to: SIMD2(10, 20))
        #expect(s.fx == 100 && s.cx == 54 && s.cy == 28)
    }
}
```

- [ ] **Step 4:** Run the test command. Expected: compile errors for missing names.
- [ ] **Step 5: Implement.** `Formulas.swift` holds only `unproject`, `plane(through:_:_:)` and `intersect`. The owner reads this file to learn, so keep each function short, with a comment of at most three lines giving the formula in plain words (similar triangles; cross product of two edges; Cramer's rule). Return `nil` for points on a line (`length(cross) <= 1e-4 * length(u) * length(v)`) and for parallel lines (`abs(det) <= 1e-4`).
- [ ] **Step 6:** Run the tests. Expected: all pass.
- [ ] **Step 7: CI.** `.github/workflows/test.yml`: on `push` and `pull_request`; one job on `ubuntu-latest` in container `swift:6.4-bookworm`; `permissions: contents: read`; steps `actions/checkout@v4`, then `swift test` with `working-directory: Core`.
- [ ] **Step 8: Commit** `Add Core package with geometry, run.sh and CI`.

---

### Task 2: Plane fitting  (model: sonnet)

**Files:**
- Create: `Core/Sources/CornerCore/PlaneFit.swift`
- Test: `Core/Tests/CornerCoreTests/SyntheticScene.swift`, `Core/Tests/CornerCoreTests/PlaneFitTests.swift`

**Interfaces, consumes** (Task 1): `Plane`, `Intrinsics`, `plane(through:_:_:)`, `unproject`, `dot`, `length`, `SeededRandom(seed:)`

**Produces:**
- `public struct DepthPatch { width, height: Int; depth: [Float]; confidence: [UInt8]; k: Intrinsics }` with a public memberwise init. Row by row; `k` already scaled and shifted to the patch; confidence 0 low, 1 medium, 2 high.
- internal on `DepthPatch`: `func center(_ i: Int) -> SIMD2<Float>` (column + 0.5, row + 0.5), `func usable() -> [Bool]`
- `public struct FittedPlane { plane: Plane; inliers: [Int] }`
- internal `let maxDepth: Float = 5`, `let minFacing: Float = 0.2`, `func tolerance(at z: Float) -> Float` = `0.004 + 0.003 * z`
- `public func fitPlanes(_ patch: DepthPatch, maxPlanes: Int = 4, minInliers: Int = 40, tries: Int = 100, seed: UInt64 = 1) -> [FittedPlane]`

**Algorithm** (the choices matter; follow them):
1. `usable`: confidence > 0, finite, 0 < depth <= 5, and not on a depth cliff. Cliff: the difference between the left and right neighbour, or the upper and lower one, divided by their distance in pixels (1 at the patch border, else 2), is more than `0.027 * depth`.
2. RANSAC on the usable points that no plane owns yet. First point random; the other two random within ±12 px of it in x and y, skipping the try if one is outside or not free. Score a plane by the sum of `1 - (distance / tolerance(at: z))²` over points within tolerance, not by a plain count: a count lets one tilted plane swallow two shallow steps.
3. Refine the best plane four times by least squares on its inliers, re-collecting inliers each time. For a plane, `1/z = m · r` with `r = P/z` (z = depth) and `m = normal/offset`. So solve the 3x3 normal equations for `m` in `Double`; then `normal = m/|m|`, `offset = 1/|m|`.
4. Fewer than `minInliers`: stop. Otherwise add it, remove its inliers, repeat. Same seed, same result.

- [ ] **Step 1: Scene renderer.** Tasks 2 to 4 all use it. Copy as is.

```swift
// file: SyntheticScene.swift
import Foundation
@testable import CornerCore

typealias V3 = SIMD3<Float>

/// A flat rectangle: corner `o`, edges `u` and `v` at right angles.
struct Quad { var o: V3, u: V3, v: V3; var gray: Float }

/// World is y up. Camera axes follow ARKit. `rollDeg: 90` is a phone held in portrait.
struct Cam {
    var eye: V3, x: V3, y: V3, z: V3
    let k = Intrinsics(fx: 1400, fy: 1400, cx: 960, cy: 720)
    init(eye: V3, target: V3, rollDeg: Float = 0) {
        self.eye = eye
        z = (eye - target) / length(eye - target)
        let right = cross(V3(0, 1, 0), z) / length(cross(V3(0, 1, 0), z)), up = cross(z, right)
        let c = cos(rollDeg * .pi / 180), s = sin(rollDeg * .pi / 180)
        x = right * c + up * s
        y = up * c - right * s
    }
    func toCamera(_ p: V3) -> V3 { let d = p - eye; return V3(dot(d, x), dot(d, y), dot(d, z)) }
    func toWorld(_ v: V3) -> V3 { x * v.x + y * v.y + z * v.z }
}

/// Nearest surface along a ray: ray parameter and gray level.
func cast(_ quads: [Quad], _ eye: V3, _ d: V3) -> (t: Float, gray: Float)? {
    var best: (t: Float, gray: Float)?
    for q in quads {
        let n = cross(q.u, q.v), den = dot(n, d)
        if abs(den) < 1e-9 { continue }
        let t = dot(n, q.o - eye) / den
        if t <= 0 || t >= (best?.t ?? .infinity) { continue }
        let p = eye + d * t - q.o, a = dot(p, q.u) / dot(q.u, q.u), b = dot(p, q.v) / dot(q.v, q.v)
        if a < 0 || a > 1 || b < 0 || b > 1 { continue }
        best = (t, q.gray)
    }
    return best
}

struct Gauss {
    var random: SeededRandom
    init(seed: UInt64) { random = SeededRandom(seed: seed) }
    mutating func next() -> Float {
        let u = Float.random(in: 1e-7..<1, using: &random), v = Float.random(in: 0..<1, using: &random)
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}

struct Shot { var gray: GrayPatch, grayK: Intrinsics, depth: DepthPatch }

/// Renders what the app would crop: 240x240 gray and 48x48 depth, with `target` at the
/// patch centre plus `-offset`. Depth has noise, a slow warp, and 3x3 blur across edges like a LiDAR map.
func shoot(_ quads: [Quad], _ cam: Cam, at target: V3, offset: SIMD2<Float> = .zero, confidence: UInt8 = 2, seed: UInt64 = 1) -> Shot {
    var g = Gauss(seed: seed)
    let aim = project(cam.toCamera(target), cam.k)! + offset
    let origin = SIMD2<Float>((aim.x - 120).rounded(), (aim.y - 120).rounded()), grayK = cam.k.shifted(to: origin)
    func look(_ p: SIMD2<Float>, _ k: Intrinsics) -> (t: Float, gray: Float)? { cast(quads, cam.eye, cam.toWorld(unproject(p, depth: 1, k))) }
    var pixels = [UInt8]()
    for y in 0..<240 { for x in 0..<240 {
        var sum: Float = 0
        for a in 0..<3 { for b in 0..<3 { sum += look(SIMD2(Float(x) + (Float(a) + 0.5) / 3, Float(y) + (Float(b) + 0.5) / 3), grayK)?.gray ?? 0 } }
        pixels.append(UInt8(max(0, min(255, sum / 9 + 3 * g.next()))))
    } }
    let depthOrigin = SIMD2<Float>(((origin.x + 120) / 7.5).rounded() - 24, ((origin.y + 120) / 7.5).rounded() - 24)
    let depthK = cam.k.scaled(by: 1 / 7.5).shifted(to: depthOrigin)
    var z = [Float]()
    for y in 0..<50 { for x in 0..<50 { z.append(look(SIMD2(Float(x) - 0.5, Float(y) - 0.5), depthK)?.t ?? 8) } }
    var depth = [Float]()
    let phase = g.next() * 3
    for y in 0..<48 { for x in 0..<48 {
        var s: Float = 0
        for a in 0...2 { for b in 0...2 { s += z[(y + a) * 50 + x + b] } }
        s /= 9
        depth.append(s + (0.001 + 0.002 * s) * g.next() + 0.0014 * s * sin(Float(x) / 9 + phase) * cos(Float(y) / 11 + phase))
    } }
    let patch = DepthPatch(width: 48, height: 48, depth: depth, confidence: .init(repeating: confidence, count: 48 * 48), k: depthK)
    return Shot(gray: GrayPatch(width: 240, height: 240, pixels: pixels), grayK: grayK, depth: patch)
}

func box(_ o: V3, _ s: V3, top: Float, front: Float, side: Float) -> [Quad] {
    let x = V3(s.x, 0, 0), y = V3(0, s.y, 0), z = V3(0, 0, s.z)
    return [Quad(o: o + y, u: x, v: z, gray: top), Quad(o: o, u: x, v: z, gray: side),
            Quad(o: o + z, u: x, v: y, gray: front), Quad(o: o, u: x, v: y, gray: front),
            Quad(o: o, u: z, v: y, gray: side), Quad(o: o + x, u: z, v: y, gray: side)]
}

let ground = Quad(o: V3(-5, 0, -5), u: V3(10, 0, 0), v: V3(0, 0, 10), gray: 90)
let wall = Quad(o: V3(-5, 0, -1), u: V3(10, 0, 0), v: V3(0, 3, 0), gray: 170)
/// 40 x 40 x 30 cm box floating 40 cm above the floor, seen from about 1.4 m.
let crate = box(V3(-0.2, 0.4, -0.3), V3(0.4, 0.4, 0.3), top: 220, front: 130, side: 60) + [ground, wall]
let crateCam = Cam(eye: V3(0.6, 1.4, 1.2), target: V3(0.2, 0.8, 0), rollDeg: 90)
/// 4 cm thick desk top, seen from 2 m.
let desk = box(V3(-0.6, 0.71, -0.6), V3(1.2, 0.04, 0.6), top: 200, front: 120, side: 100) + [ground, wall]
let deskCam = Cam(eye: V3(0.4, 1.9, 1.6), target: V3(0.6, 0.75, 0), rollDeg: 90)
```

`GrayPatch` belongs to Task 3, but the renderer needs it now: create `Core/Sources/CornerCore/Lines.swift` with only `public struct GrayPatch { width, height: Int; pixels: [UInt8] }` and a public memberwise init.

- [ ] **Step 2: Failing tests**

```swift
// file: PlaneFitTests.swift
import Testing
@testable import CornerCore

@Suite struct PlaneFitTests {
    let floorAndWall = Cam(eye: V3(0, 1.5, 1), target: V3(0, 0, -1))

    @Test(arguments: 1...5 as ClosedRange<UInt64>) func oneWall(seed: UInt64) throws {
        let quad = Quad(o: V3(-5, -5, -2), u: V3(10, 0, 0), v: V3(0, 10, 0), gray: 100)
        let found = fitPlanes(shoot([quad], Cam(eye: .zero, target: V3(0, 0, -2)), at: V3(0, 0, -2), seed: seed).depth)
        #expect(found.count == 1)
        let p = try #require(found.first).plane
        #expect(abs(p.offset - 2) < 0.005)
        #expect(abs(p.normal.z) > 0.9998)
    }
    @Test(arguments: 1...5 as ClosedRange<UInt64>) func floorMeetsWall(seed: UInt64) throws {
        let found = fitPlanes(shoot([ground, wall], floorAndWall, at: V3(0, 0, -1), seed: seed).depth)
        #expect(found.count == 2)
        try #require(found.count >= 2)
        #expect(abs(dot(found[0].plane.normal, found[1].plane.normal)) < 0.035)
    }
    @Test func lowConfidenceGivesNothing() {
        #expect(fitPlanes(shoot([ground, wall], floorAndWall, at: V3(0, 0, -1), confidence: 0).depth).isEmpty)
    }
    @Test func sameSeedSameResult() {
        let patch = shoot([ground, wall], floorAndWall, at: V3(0, 0, -1)).depth
        #expect(fitPlanes(patch).map(\.inliers) == fitPlanes(patch).map(\.inliers))
    }
    @Test func cliffPixelsAreNotUsable() {
        var depth = [Float](repeating: 1, count: 100)
        for i in 0..<100 where i % 10 >= 5 { depth[i] = 3 }
        let usable = DepthPatch(width: 10, height: 10, depth: depth, confidence: .init(repeating: 2, count: 100), k: k).usable()
        #expect((0..<10).map { usable[50 + $0] } == [true, true, true, true, false, false, true, true, true, true])
    }
}
```

- [ ] **Step 3:** Run `run.sh test --filter PlaneFitTests`. Expected: compile errors.
- [ ] **Step 4:** Implement `PlaneFit.swift`. Avoid `Set` and per-try allocation in the RANSAC loop: this runs up to 15 times a second.
- [ ] **Step 5:** Run all tests. Expected: pass.
- [ ] **Step 6: Commit** `Fit planes to depth patches`.

---

### Task 3: Line finding  (model: sonnet)

**Files:**
- Modify: `Core/Sources/CornerCore/Lines.swift` (already holds `GrayPatch`)
- Test: `Core/Tests/CornerCoreTests/LinesTests.swift`

**Interfaces, consumes** (Task 1): `Line2`, `intersect`, `dot`, `length`; from the test files `Gauss(seed:)` with `mutating next() -> Float`

**Produces:**
- `public struct FoundLine { line: Line2; points: [SIMD2<Float>] }`, `points` = its edge pixels, sub-pixel
- `public func findLines(_ patch: GrayPatch, maxLines: Int = 6) -> [FoundLine]`, strongest first
- internal `func arms(of line: FoundLine, at p: SIMD2<Float>) -> [SIMD2<Float>]`: the unit directions along the line (0, 1 or 2) in which the line really has edge pixels next to `p`
- internal `struct Crossing { pixel: SIMD2<Float>; first, second: Int }`, indices into the array given to `func crossings(_ lines: [FoundLine]) -> [Crossing]`

**Algorithm:**
1. Blur with `[1, 4, 6, 4, 1] / 16` in x then y (clamp at the border). Sobel, divided by 8. Keep pixels with gradient magnitude >= max(2, 3 × the patch's median magnitude), at least 3 px from the border.
2. Thin the edges: compare with the two neighbours along the gradient's dominant axis (x or y), keep the maximum (`>=` one side, `>` the other), and shift the point on that axis by the parabola offset `0.5 (l - r) / (l - 2m + r)`. Add 0.5 to both indices (pixel centre).
3. Use only edge pixels within 100 px of the patch centre: the centre is always the aim.
4. Hough: 90 angle bins of 2°, distance bins of 2 px measured from the patch centre. Each edge pixel votes with weight `min(magnitude, 20)` in its own gradient angle and 2 bins either side (angles wrap at 180°).
5. Take the highest bin; stop when it is <= 60. Refit four times by weighted total least squares: first pass uses pixels within 4 px of the line, later passes 2 px, always with |gradient · normal| > 0.95. Under 8 pixels: clear the bin, go on. At least 25 pixels: it is a line. Either way withdraw those pixels' votes, clear the bin, repeat. Give up after 20 rounds.
6. `arms`: for each of the two directions, look at the line's points 4 to 28 px from `p`; the arm exists when at least 16 of the 24 one-pixel steps contain a point.
7. `crossings`: every pair at least 25° apart where each line has at least one arm at the crossing.

- [ ] **Step 1: Failing tests**

```swift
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
```

- [ ] **Step 2:** Run with `--filter LinesTests`, see it fail to compile. Implement. Run all tests. Expected: pass.
- [ ] **Step 3: Commit** `Find lines and crossings in the camera image`.

---

### Task 4: Snap  (model: sonnet, the hardest task)

**Files:**
- Create: `Core/Sources/CornerCore/Snap.swift`
- Test: `Core/Tests/CornerCoreTests/SnapTests.swift`

**Interfaces, consumes:** Task 1 geometry; Task 2 `DepthPatch` (`center(_:)`, `usable()`), `FittedPlane`, `fitPlanes`, `tolerance(at:)`, `minFacing`, `maxDepth`; Task 3 `GrayPatch`, `FoundLine`, `findLines`, `arms(of:at:)`, `crossings`

**Produces:**
- `public enum SnapKind: Sendable { case corner, edge, surface }`
- `public struct Candidate { kind: SnapKind; pixel: SIMD2<Float>; position: SIMD3<Float>; axis: SIMD3<Float> }`: pixel in gray patch pixels, position in the camera frame. `axis` is the plane normal for a surface, the edge's unit direction for an edge, `.zero` for a corner.
- `public func snap(gray: GrayPatch, grayK: Intrinsics, depth: DepthPatch, enabled: Bool) -> Candidate?`. The aim is the centre of the gray patch.
- `public enum Blocked: String, Sendable`: `tracking = "Move the phone slowly"`, `dark = "Need more light or detail"`, `relocalizing = "Aim where you measured before"`, `tooFar = "Too far, come closer"`, `surface = "Can't read this surface"`
- `public func whyUnreadable(_ depth: DepthPatch) -> Blocked`: `.tooFar` when the median of the finite, positive depths in the central 9x9 pixels, **whatever their confidence**, is over 4.5 m; else `.surface`

**Algorithm.** Gray to depth pixels: `(p - grayK.c) * (depth.k.f / grayK.f) + depth.k.c`. "Samples" are depth pixels; distances below are in depth pixels unless marked gray. "Owner" of a sample is the plane that has it as an inlier.

*Plane hit:* shoot `unproject(p, depth: 1, grayK)` at a plane. Reject when `|normal · ray| / |ray| <= minFacing` or the hit is beyond `maxDepth`.

*Not-behind check* `inFront(p, z)`: sort the depths of all samples with positive depth within 3.5 of `p`; need at least 8; pass when `z <= sorted[count / 5] + 0.03 + 0.05 * z`. This stops the ray falling through to the background.

*Surface point:* the plane owning most samples within 2.5 of the aim (at least 8), hit, not-behind check.

*Point on a line or crossing* `locate(p, lines)`:
1. The one or two lines through `p` cut the surroundings into 2 or 4 sectors. Take usable samples within 12 of `p` and at least 1.5 away from each of those lines.
2. Another found line within about 18° of a bounding line (|n·n'| > 0.95) and 5 to 45 **gray** px from `p` ends the surface on that side: drop samples beyond it, less 1 depth px. This keeps a desk top from claiming the desk's thin front.
3. In each sector with at least 6 samples, take the plane owning the most, if it owns at least half. Among those planes' hits at `p`, the nearest wins.
4. Refuse unless all hold: not-behind check; the winner owns at least 3 samples within 5 of `p`; and the hit is not floating in front, `z >= sorted[1] - 0.01 * (1 + z)` with the same sorted list.

*Relief*, so that print does not snap: along one arm direction from `p`, take samples (any confidence) 1 to 8 along the arm and 2 to 7 to either side. Relief exists when, on at least one side with 8 or more samples, the median signed distance to the chosen plane exceeds `2 * tolerance(at: z)`.

*Order:* nearest crossing within 60 gray px of the aim that locates and has relief on at least one arm of **both** lines gives `.corner`. Else the nearest line within 30 gray px whose foot point has an arm, locates, and has relief on an arm gives `.edge`; its axis comes from hitting the same plane 20 gray px along the arm. Else the surface point. `enabled == false`: the surface point only, and skip line finding.

- [ ] **Step 1: Failing tests**

```swift
// file: SnapTests.swift
import Testing
@testable import CornerCore

@Suite struct SnapTests {
    let seeds = 1...10 as ClosedRange<UInt64>
    func aim(_ quads: [Quad], _ cam: Cam, at p: V3, offset: SIMD2<Float> = .zero, confidence: UInt8 = 2, enabled: Bool = true, seed: UInt64 = 1) -> Candidate? {
        let s = shoot(quads, cam, at: p, offset: offset, confidence: confidence, seed: seed)
        return snap(gray: s.gray, grayK: s.grayK, depth: s.depth, enabled: enabled)
    }
    let topCorner = V3(0.2, 0.8, 0)

    @Test func cornerFromFortyPixelsAway() throws {
        for seed in seeds {
            let c = try #require(aim(crate, crateCam, at: topCorner, offset: SIMD2(28, -28), seed: seed))
            #expect(c.kind == .corner)
            #expect(near(c.position, crateCam.toCamera(topCorner), 0.01))
        }
    }
    @Test func occludedCorner() {
        let p = V3(0.2, 0.4, 0)
        for seed in seeds {
            if let c = aim(crate, crateCam, at: p, seed: seed) { #expect(near(c.position, crateCam.toCamera(p), 0.012)) }
        }
    }
    @Test func edgeStaysOnTheBox() throws {
        for seed in seeds {
            let c = try #require(aim(crate, crateCam, at: V3(0, 0.8, 0), offset: SIMD2(12, -10), seed: seed))
            #expect(c.kind == .edge)
            let world = crateCam.eye + crateCam.toWorld(c.position)
            #expect(abs(world.y - 0.8) < 0.01 && abs(world.z) < 0.01)
            #expect(abs(crateCam.toWorld(c.axis).x) > 0.99)
        }
    }
    @Test func thinDeskCornerAtTwoMetres() throws {
        for seed in seeds {
            let c = try #require(aim(desk, deskCam, at: V3(0.6, 0.75, 0), seed: seed))
            #expect(c.kind == .corner)
            #expect(near(c.position, deskCam.toCamera(V3(0.6, 0.75, 0)), 0.015))
        }
    }
    @Test func middleOfAFace() throws {
        let c = try #require(aim(crate, crateCam, at: V3(0, 0.6, 0)))
        #expect(c.kind == .surface)
        #expect(near(c.position, crateCam.toCamera(V3(0, 0.6, 0)), 0.01))
    }
    @Test func posterDoesNotSnap() {
        let poster = Quad(o: V3(-0.3, 1, -0.999), u: V3(0.6, 0, 0), v: V3(0, 0.6, 0), gray: 20), p = V3(0.3, 1.6, -1)
        let cam = Cam(eye: V3(0.2, 1.5, 0.8), target: p, rollDeg: 90)
        for seed in seeds { #expect(aim([ground, wall, poster], cam, at: p, seed: seed)?.kind == .surface) }
    }
    @Test func snapOffStaysAtTheAim() throws {
        let c = try #require(aim(crate, crateCam, at: V3(0, 0.6, 0), offset: SIMD2(20, 0), enabled: false))
        #expect(c.kind == .surface && c.pixel == SIMD2(120, 120))
    }
    @Test func lowConfidence() {
        #expect(aim(crate, crateCam, at: topCorner, confidence: 0) == nil)
    }
    @Test func reasons() {
        var depth = shoot(crate, crateCam, at: topCorner, confidence: 0).depth
        #expect(whyUnreadable(depth) == .surface)
        depth.depth = depth.depth.map { _ in 6 }
        #expect(whyUnreadable(depth) == .tooFar)
    }
}
```

- [ ] **Step 2:** Run with `--filter SnapTests`, see it fail to compile. Implement as small functions, one per italic name above. Run all tests. Expected: pass.
- [ ] **Step 3: Commit** `Snap to corners and edges with real depth behind them`.

---

### Task 5: Steady point  (model: sonnet)

**Files:**
- Create: `Core/Sources/CornerCore/Stabilizer.swift`
- Test: `Core/Tests/CornerCoreTests/StabilizerTests.swift`

**Interfaces, consumes:** `SnapKind` (Task 4), `dot`, `length` (Task 1)

**Produces** (all public):
- `struct RoomPoint: Equatable, Sendable { kind: SnapKind; position, axis: SIMD3<Float>; range: Float }`, room frame; `range` = distance from the camera; init with `axis` defaulting to `.zero`
- `struct Stabilizer { init(); mutating func reset(); mutating func add(_ p: RoomPoint?) -> RoomPoint? }`
- `func follow(_ p: RoomPoint, eye: SIMD3<Float>, ray: SIMD3<Float>) -> SIMD3<Float>`
- `struct Glide { init(); mutating func step(to target: SIMD3<Float>?, dt: Float, instant: Bool) -> SIMD3<Float>? }`

**Why:** while the hand moves, a surface point slides over its plane and an edge point along its edge. Comparing raw positions would hide the marker during every movement. So compare only the part that should not change.

- *Offset* from c to an older point q, `d = q.position - c.position`: corner `d`; edge `d - axis (d · axis)`; surface `axis (d · axis)`, with c's axis.
- *Settled(c):* among the last 5 entries (`nil` counts as an entry), take those of c's kind whose offset is at most `0.01 + 0.003 * range` long. With 3 or more, return c moved by the per-axis median of the offsets (even count: mean of the middle two).
- `add`: store; try `settled(new point)`; otherwise try `settled(last returned point)`, so a single outlier does not blink; otherwise return `nil` and forget the last point.
- `follow` puts the point where the crosshair is *now*, 60 times a second between snaps: surface = the ray's hit on the plane through `position` with normal `axis`; edge = the point on the edge line closest to the ray; corner = `position`. If nearly parallel, return `position`. Move at most `0.05 * range` from `position`.
- `Glide` smooths in room space, so camera movement adds no lag: `position += (target - position) * (1 - exp(-dt / 0.06))`. First point, `instant` (Reduce Motion) or `nil`: take the target as it is.

- [ ] **Step 1: Failing tests**

```swift
// file: StabilizerTests.swift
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
```

- [ ] **Step 2:** Run with `--filter StabilizerTests`, see it fail to compile. Implement. Run all tests. Expected: pass.
- [ ] **Step 3: Commit** `Steady the snapped point over frames`.

---

### Task 6: Measuring state  (model: sonnet)

**Files:**
- Create: `Core/Sources/CornerCore/MeasureModel.swift`
- Test: `Core/Tests/CornerCoreTests/MeasureModelTests.swift`

**Interfaces, consumes:** `RoomPoint`, `Stabilizer` (Task 5), `Blocked` with its texts as raw values (Task 4), `length` (Task 1)

**Produces** (all public):
- `func centimetres(_ metres: Float, locale: Locale = .current) -> String`
- `enum CameraAccess: Sendable { case unknown, denied, allowed }`, `enum Phase: Equatable, Sendable { case noLidar, askCamera, cameraDenied, failed, measuring }`, `func phase(lidar: Bool, camera: CameraAccess, failed: Bool) -> Phase` (first match in that order)
- `enum Feedback: Equatable, Sendable { case snap, place, finish }`, which haptic to play
- `struct MeasureModel`:
  - `init(hintDone: Bool = false)`
  - read-only: `a`, `b: SIMD3<Float>?`; `shown: RoomPoint?`; `finalLength: Float?`; `snapOn: Bool` (starts true); `hintDone: Bool`; `blockedNow`, `blockedMessage: Blocked?`; `canAdd`, `canUndo: Bool`; `message: String?`; `addLabel`, `undoLabel: String`
  - `mutating func update(_ p: RoomPoint?, blocked: Blocked?, at time: Double) -> Feedback?`, once per snap result
  - `mutating func add(at p: SIMD3<Float>) -> Feedback?`, the + button; `p` is the point the marker stands for
  - `mutating func undo()`, `clear()`, `toggleSnap()`, `moveAnchors(a: SIMD3<Float>?, b: SIMD3<Float>?)`
  - `mutating func liveLength(to p: SIMD3<Float>?) -> Float?`

**Rules:**
- *Marker:* feed the stabilizer `p`, or `nil` while blocked. A steady point becomes `shown`. Without one, keep the old `shown` until more than 0.2 s after the last steady point, so + does not flicker. `canAdd` is `shown != nil`; `canUndo` is `a != nil`.
- *Message:* `blockedMessage` appears after the same reason has lasted 0.5 s without a shown point, and clears as soon as a point is shown. No point and no reason counts as `.tracking`.
- *`message`:* finished (`b` set): only the relocalizing text. Else the blocked text. Else, with no points, a shown point and `hintDone` false: `"Aim at a corner, then tap +"`. Else `nil`.
- *Add:* `nil` and no change when `canAdd` is false or `blockedNow` is `.tracking`, `.dark` or `.relocalizing`. First tap, or a tap after a finished measurement: set A, clear B, `.place`. Second tap: ignored within 1 cm of A (double tap); else set B, freeze `finalLength`, set `hintDone`, `.finish`.
- *Undo* removes B, then A. *Clear* removes both points, `shown` and the stabilizer's memory. *Toggle snap* flips and forgets `shown` and the stabilizer's memory, keeps the points. *moveAnchors* only moves points that exist; `finalLength` stays.
- *Snap haptic:* `.snap` for a corner more than 3 cm from the last corner that buzzed, or for that one after over 2 s away; for an edge only when nothing or a surface was shown before. Never twice within 0.4 s.
- *Live length:* `finalLength` if finished; `nil` without A or `p`; otherwise |p − A|, but keep the previous value while the change is under 0.8 mm, so the last digit rests.
- *Labels:* add: "Place first point", "Place second point", "Start new measurement". Undo: "Start over" when `a` is set and `blockedNow` is `.relocalizing`, else "Undo".

- [ ] **Step 1: Failing tests**

```swift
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
```

- [ ] **Step 2:** Run with `--filter MeasureModelTests`, see it fail to compile. Implement. Run all tests. Expected: pass.
- [ ] **Step 3: Commit** `Add measuring state with messages and haptic rules`.

---

### Task 7: Screen geometry  (model: haiku)

**Files:**
- Create: `Core/Sources/CornerCore/Overlay.swift`
- Test: `Core/Tests/CornerCoreTests/OverlayTests.swift`

**Interfaces, produces** (all public):
- `struct Box: Equatable, Sendable { min, max: SIMD2<Float>; init(min:max:); init(center:size:); func intersects(_:) -> Bool; func contains(_:) -> Bool }`. Touching boxes do not intersect.
- `struct Projector { init(columns: [SIMD4<Float>], size: SIMD2<Float>); func point(_ p: SIMD3<Float>) -> SIMD2<Float>?; func segment(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> (SIMD2<Float>, SIMD2<Float>)? }`
- `func labelCenter(line: (SIMD2<Float>, SIMD2<Float>)?, size: SIMD2<Float>, safe: Box, obstacles: [Box]) -> SIMD2<Float>`

**Formulas:**
- `columns` are those of projection × view. `c = columns[0]*x + columns[1]*y + columns[2]*z + columns[3]`. Screen point, y down: `((c.x/c.w + 1)/2 * width, (1 - c.y/c.w)/2 * height)`. `point` is `nil` when `c.w < 0.05` (behind the camera).
- `segment` returns the visible part, first end towards `a`. Both ends `w < 0.05`: `nil`. One end: move it along the 4D segment to `w = 0.05` **before** dividing by w; dividing first draws the line in the wrong direction. Then clip to the screen rectangle (Liang–Barsky); `nil` if nothing is left. An end that is inside must come back unchanged.
- `labelCenter`: try the points at t = 0.5, 0.4, 0.3, 0.6, 0.2, 0.7, 0.1, 0.8 from the line's first to second end. The first whose box is inside `safe` and hits no obstacle wins. None, or no line: `safe.min + size / 2` (top left).

- [ ] **Step 1: Failing tests**

```swift
// file: OverlayTests.swift
import Testing
@testable import CornerCore

@Suite struct OverlayTests {
    /// Camera at the origin looking along -z, 400 x 800 screen.
    let projector = Projector(columns: [SIMD4(2, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, -1, -1), SIMD4(0, 0, -0.1, 0)], size: SIMD2(400, 800))
    let safe = Box(min: SIMD2(16, 60), max: SIMD2(384, 600)), aim = Box(center: SIMD2(200, 400), size: SIMD2(72, 72))
    let label = SIMD2<Float>(110, 40)

    @Test func points() {
        #expect(projector.point(SIMD3(0, 0, -1)) == SIMD2(200, 400))
        #expect(projector.point(SIMD3(0.5, 0.5, -1)) == SIMD2(400, 200))
        #expect(projector.point(SIMD3(0, 0, 1)) == nil)
    }
    @Test func lineToAPointBehindTheCameraRunsOffTheRightEdge() throws {
        let s = try #require(projector.segment(SIMD3(0, 0, -1), SIMD3(5, 0, 1)))
        #expect(s.0 == SIMD2(200, 400))
        #expect(abs(s.1.x - 400) < 0.01 && abs(s.1.y - 400) < 0.01)
    }
    @Test func invisibleLines() {
        #expect(projector.segment(SIMD3(0, 0, 1), SIMD3(1, 0, 1)) == nil)
        #expect(projector.segment(SIMD3(1, 0, -1), SIMD3(2, 0, -1)) == nil)
    }
    @Test func labelSitsOnTheMiddleOfTheLine() {
        #expect(labelCenter(line: (SIMD2(200, 100), SIMD2(200, 400)), size: label, safe: safe, obstacles: [aim]) == SIMD2(200, 250))
    }
    @Test func labelNeverCoversTheAim() {
        for y: Float in [380, 330, 300, 200] {
            let c = labelCenter(line: (SIMD2(200, y), SIMD2(200, 400)), size: label, safe: safe, obstacles: [aim])
            #expect(!Box(center: c, size: label).intersects(aim))
        }
    }
    @Test func labelWithoutALineGoesTopLeft() {
        #expect(labelCenter(line: nil, size: label, safe: safe, obstacles: []) == SIMD2(71, 80))
    }
}
```

- [ ] **Step 2:** Run with `--filter OverlayTests`, see it fail to compile. Implement. Run all tests. Expected: pass.
- [ ] **Step 3: Commit** `Add screen projection and label placement`.

---

### Task 8: App shell and sensor pipeline  (model: sonnet)

**Files:**
- Create: `App/Package.swift`, `App/xtool.yml`, `App/Info.plist`, `App/Sources/CornerTape/CornerTapeApp.swift`, `App/Sources/CornerTape/FrameReader.swift`, `App/Sources/CornerTape/ARController.swift`

**Interfaces, consumes** (`import CornerCore`): `Intrinsics.scaled(by:)/.shifted(to:)`, `unproject`, `project`, `GrayPatch`, `DepthPatch`, `snap`, `whyUnreadable`, `Blocked`, `Candidate`, `RoomPoint`, `follow`, `Glide`, `MeasureModel`, `Feedback`, `phase`, `CameraAccess`, `Projector`. Read their declarations in `Core/Sources/CornerCore`.

**Produces, for Task 9:**
- `struct SensorPatches { gray: GrayPatch; grayK: Intrinsics; depth: DepthPatch }`, `enum FrameReader { static func read(_ frame: ARFrame) -> SensorPatches? }`
- `struct Scene3D { projector: Projector; a, b, marker: SIMD3<Float>?; kind: SnapKind?; length: Float?; finished: Bool; trusted: Bool }`; `trusted` is false unless tracking is normal
- `struct UIState: Equatable { canAdd, canUndo, snapOn, finished: Bool; kind: SnapKind?; message: String?; addLabel, undoLabel: String; finalLength: Float? }`
- `@MainActor final class ARController: NSObject, ObservableObject, ARSessionDelegate` with `let arView: ARView`; `@Published private(set) var ui: UIState`, `phase: Phase`, `loupe: CGImage?`; `var reduceMotion = false`; `var onFrame: ((Scene3D) -> Void)?`; methods `start() async`, `add()`, `undo()`, `toggleSnap()`, `retry()`

- [ ] **Step 1: Package files.** `App/Package.swift`: tools 6.0, name `CornerTape`, `.iOS(.v17)`, library product `CornerTape`, dependency `.package(path: "../Core")`, target dependency `.product(name: "CornerCore", package: "Core")`, language mode 5. `xtool.yml`: `version: 1`, `bundleID: com.jonisuominen.cornertape`, `infoPath: Info.plist`. `Info.plist` keys: `CFBundleDisplayName` CornerTape; `CFBundleShortVersionString` 0.1.0; `NSCameraUsageDescription` "CornerTape uses the camera and LiDAR to measure. Nothing is saved or sent."; `UILaunchScreen` empty dict; `UIDeviceFamily` `[1]`; `UISupportedInterfaceOrientations` and `UISupportedInterfaceOrientations~ipad` portrait only; `ITSAppUsesNonExemptEncryption` false.

- [ ] **Step 2: FrameReader.** Gray: 240x240 from plane 0 (luma) of `capturedImage`, origin `(width/2 - 120, height/2 - 120)`. Depth: 48x48 from `sceneDepth.depthMap` (Float32) and `confidenceMap` (UInt8), origin `(width/2 - 24, height/2 - 24)`. Intrinsics: `camera.intrinsics` is column-major: `fx = [0][0]`, `fy = [1][1]`, `cx = [2][0]`, `cy = [2][1]`, for the full image. Gray `k.shifted(to: origin)`; depth `k.scaled(by: depthWidth / imageWidth).shifted(to: depthOrigin)`. Lock each buffer read-only and unlock with `defer`; step by bytes per row, never by width. Return `nil` without depth or confidence. Copy everything out; never keep an `ARFrame`, or ARKit stops delivering frames.

- [ ] **Step 3: ARController, session.**
  - `ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)`; render options `.disableMotionBlur, .disableDepthOfField, .disableGroundingShadows, .disablePersonOcclusion`; session delegate self, `delegateQueue = .main`.
  - `ARWorldTrackingConfiguration` with `frameSemantics = .sceneDepth`, `environmentTexturing = .none`, and the first supported video format of 1920x1440: patch sizes assume it.
  - `start()`: check `supportsFrameSemantics(.sceneDepth)` first and touch no camera without it; then `AVCaptureDevice.requestAccess(for: .video)`; run the session; set `UIApplication.shared.isIdleTimerDisabled = true`. Phases through Core's function, written `CornerCore.phase(...)` because the controller's own `phase` property hides it. Create the model with `UserDefaults` bool `hintDone` and write it back after `.finish`.
  - `didFailWithError`: phase `.failed`, except `ARError.cameraUnauthorized`, which is `.cameraDenied`. `retry()`: clear the model, run with `[.resetTracking, .removeExistingAnchors]`.
  - `sessionShouldAttemptRelocalization` returns `model.a != nil`. With `true` ARKit may relocalize forever, so the user needs a way out: `undo()` while `model.blockedNow == .relocalizing` calls `retry()`. `sessionWasInterrupted`: send the model `(nil, .relocalizing)` if `a` is set, else `(nil, .tracking)`.

- [ ] **Step 4: ARController, snapping.** In `session(_:didUpdate:)`:
  - Every 1/15 s at most, by `frame.timestamp`. Tracking not normal: update the model with `nil` and the reason (`.insufficientFeatures` → `.dark`, `.relocalizing` → `.relocalizing`, everything else → `.tracking`).
  - Otherwise, if no snap is running: read patches, copy `camera.transform`, run `snap` on one serial `.userInitiated` queue, come back to main. Candidate to room: position by the full transform, axis by its rotation only, `range = length(position in camera frame)`. No candidate: `whyUnreadable`.
  - Use a counter raised by `add`, `undo`, `toggleSnap` and `retry`; drop results that started under an older count for `toggleSnap` and `retry`.
  - Play the returned `Feedback`: `.snap` light impact, `.place` medium impact, `.finish` notification success. Keep the generators and call `prepare()`.
  - Loupe: `project(shown point in this frame's camera, k)` gives the full-image pixel. Crop 64x64 px around it from `CIImage(cvPixelBuffer:)` (its origin is bottom-left, so y = height − v − 32), keep the crop inside the image, `.oriented(.right)`, render with one shared `CIContext` on the snap queue. `nil` when nothing is shown or the measurement is finished.

- [ ] **Step 5: ARController, drawing tick.** On `SceneEvents.Update` (keep the subscription), from `session.currentFrame`:
  - `size = arView.bounds.size`; projector columns from `camera.projectionMatrix(for: .portrait, viewportSize: size, zNear: 0.05, zFar: 20) * camera.viewMatrix(for: .portrait)`. This matrix already contains the aspect-fill crop.
  - Centre ray: `unproject` the full image's centre pixel at depth 1 and rotate it to the room. The crop is symmetric, so this is also the view's centre.
  - `target = shown.map { follow($0, eye:, ray:) }`; `marker = glide.step(to: target, dt:, instant: reduceMotion)`. Keep `target`: **`add()` passes `target` to the model**, not the gliding marker.
  - Anchors: `add()` creates an `ARAnchor` at the tapped position and removes old ones when a new measurement starts; `undo()` removes the matching one. While tracking is normal, find both in `frame.anchors` by identifier and call `moveAnchors`.
  - Call `onFrame`. Assign `ui` only when it changed, so SwiftUI does not redraw at 60 Hz.

- [ ] **Step 6: Temporary screen.** `CornerTapeApp.swift` (no RealityKit import): the `ARView` full screen in a `UIViewRepresentable` in its own file-private type inside `ARController.swift`, plus a plain + button. Task 9 replaces it.
- [ ] **Step 7:** Run the build command. Expected: `Wrote to ... CornerTape.app`, no warnings from `App/Sources`. Run the Core tests: still pass.
- [ ] **Step 8: Commit** `Add app shell with ARKit pipeline`.

---

### Task 9: The screen  (model: sonnet)

**Files:**
- Create: `App/Sources/CornerTape/OverlayView.swift`, `App/Sources/CornerTape/MeasureScreen.swift`, `App/Sources/CornerTape/Controls.swift`
- Modify: `App/Sources/CornerTape/CornerTapeApp.swift` (show `MeasureScreen`, drop the temporary button)

**Interfaces, consumes:** Task 8's `ARController`, `Scene3D`, `UIState`; Core's `Phase`, `labelCenter`, `Box`, `centimetres`, `SnapKind`

**Each state:**

| State | Screen |
|---|---|
| `askCamera` | black; the system's permission question on top |
| `cameraDenied` | `ContentUnavailableView`, symbol `camera`: "Camera access is off", "CornerTape measures with the camera and LiDAR.", button "Open Settings" |
| `noLidar` | `ContentUnavailableView`, symbol `ruler`: "CornerTape needs an iPhone with LiDAR." |
| `failed` | `ContentUnavailableView`, symbol `camera`: "The camera stopped", button "Try again" (`retry`) |
| starting up | camera, crosshair, + disabled, "Move the phone slowly" |
| ready | crosshair, marker, loupe, + enabled; hint until the first finished measurement |
| blocked | crosshair, no marker, + disabled, one line says why |
| A placed | dot at A, line and length to the marker |
| finished | dots at A and B, line, fixed length; crosshair and marker stay live for the next tap |
| interrupted / back from background | no line or dots until tracking is back; a finished length stays, top left; "Aim where you measured before"; undo reads "Start over" |

- [ ] **Step 1: OverlayView** (`UIView` over the `ARView`, same bounds, both ignoring safe areas; touches pass through; hidden from VoiceOver). Draws `Scene3D` with `CAShapeLayer`s, implicit animations off. Everything is drawn twice, first black at 60% and 3 pt wider, so it reads on any background. From back to front:
  - line A to B, or A to marker: white, 3 pt, round caps, from `projector.segment`; when A is off-screen it simply runs off that edge
  - tether from the screen centre to the marker: yellow, 1.5 pt, only when they are more than 14 pt apart. With the marker it shows where the tap will land.
  - A and B: white discs, 12 pt
  - marker, 3 pt stroke: corner = yellow square 22 pt; edge = yellow diamond 26 pt across; surface = white circle 20 pt
  - crosshair at the exact view centre: white plus, 28 pt, 2 pt stroke, 6 pt gap in the middle; 35% opacity while the marker is a corner or edge
  - length: a `UILabel`, 22 pt semibold with monospaced digits scaled by `UIFontMetrics` up to 34 pt, white on a black 75% capsule with 12 x 6 pt padding. Centre from `labelCenter`. `safe`: 16 pt from the sides, 8 pt below the top safe area, 190 pt above the bottom safe area. Obstacles: 72x72 at the centre, 56x56 at the marker, and the loupe's frame. Move it only when the new centre is over 2 pt away, or it shimmers.
  - `trusted == false`: hide line, tether, dots and marker; keep a finished length, with `line: nil`.

- [ ] **Step 2: Controls.** One row, centred, 32 pt apart, 24 pt above the bottom safe area: Undo 56 pt, + 76 pt, Snap 56 pt. The row is 252 pt wide, so it fits a zoomed 320 pt display; + is under either thumb.
  - \+ : white disc, black `plus` symbol, 32 pt semibold. Disabled: 35% opacity.
  - Undo: black 60% disc, white `arrow.uturn.backward`; `arrow.counterclockwise` when `undoLabel` is "Start over". Disabled: 35% opacity.
  - Snap: text "Snap on" / "Snap off" in two lines, caption bold. On: yellow disc, black text. Off: black 60% disc, white text.
  - Opacity changes over 0.15 s, not at all with Reduce Motion. A pressed button shrinks to 0.94, not with Reduce Motion.
  - Message: 12 pt above the row, `.callout` medium, white on a black 75% capsule, at most two lines, centred, 16 pt from the sides, up to `.accessibility2`.

- [ ] **Step 3: Loupe.** `ui.loupe` as a 96 pt circle at the top right, 16 pt from the side and 8 pt below the safe area, white 2 pt border, `.interpolation(.high)`, a thin yellow plus with a gap at its centre. It is included because 1 cm at 2 m is only about 3 pt on screen: without it nobody can see whether the marker is on the corner. It magnifies about 3.4 times and costs one small crop per snap. It never takes touches.

- [ ] **Step 4: MeasureScreen.** Shows the state table by `phase`. `persistentSystemOverlays(.hidden)`, status bar hidden. Passes `accessibilityReduceMotion` to the controller. `.task { await controller.start() }`.

- [ ] **Step 5: VoiceOver.** + : label `addLabel`, value "Corner", "Edge", "Surface" or "No point". Undo: `undoLabel`. Snap: label "Snap", value "On"/"Off", toggle trait. Announce with `AccessibilityNotification.Announcement`: "First point set" on `.place`, the length as "82.4 centimetres" on `.finish`, and each new `message`. A finished length is also a static text element "Distance, 82.4 centimetres".

- [ ] **Step 6:** Run the build command. Expected: `Wrote to ... CornerTape.app`, no warnings from `App/Sources`. Then check by reading: every row of the state table has code; no text or colour is the only sign of a state; no view covers the screen centre.
- [ ] **Step 7: Commit** `Build the measuring screen`.

---

### Task 10: README, phone checklist, tape test  (model: haiku)

**Files:**
- Modify: `README.md`
- Create: `docs/phone-checklist.md`, `docs/tape-test.md`

- [ ] **Step 1: README.** Replace the status line with: `**Status: builds, but not yet tested on a phone. Accuracy is not measured yet.**` Keep the description, the bullets, the requirements and the links. Add "Build": needs WSL or Linux with Swift 6.4 and xtool; `bash run.sh test`, `bash run.sh build`, `bash run.sh install` (iPhone attached). Add "Limits": distances up to 5 m; steps thinner than about 2 cm (paper, thin frames) do not snap; glass, mirrors and very dark surfaces may not measure. Link both new documents. No accuracy number anywhere.
- [ ] **Step 2: `docs/phone-checklist.md`.** Title "Phone checklist", first line "Not yet verified. Nobody has run these on a phone." Unticked boxes: first launch asks for the camera; refusing shows Open Settings, and it opens Settings; + stays off until tracking is ready; the crosshair sits at the screen centre and the marker on a box corner, checked in the loupe; the marker stays on the corner while the phone moves; one light buzz per new corner, a firmer one per tap; aiming at a poster does not snap; walk between taps, the line runs off-screen towards A; the label never covers the crosshair; undo, third tap, Snap off; a covered LiDAR disables + with a message and without flicker; switch app and back, both with A placed and with a finished length; "Start over" works; white wall and dark room readable; VoiceOver, largest text, Reduce Motion; 5 minutes of use, note heat and smoothness.
- [ ] **Step 3: `docs/tape-test.md`.** Title "Tape test", first line "Not done yet. The table is empty on purpose." Method: five things from 30 cm to 2 m; five measurements each with the app and one with a tape; walk between taps; write down every result, misses too. Goal from the spec: each thing's mean within 1 cm. Table with columns Thing, Tape (cm), 1, 2, 3, 4, 5, Mean, Error, and five empty rows. Last line: the app shows no ± until this table is filled.
- [ ] **Step 4:** Run `grep -nE '±|accura' README.md docs/phone-checklist.md docs/tape-test.md`. Expected: only the status line and the last line of the tape test. Run the test and build commands once more: both pass.
- [ ] **Step 5: Commit** `Document build, limits, phone checklist and tape test`.

## Not in this plan

The `±` band (needs the tape test), an app icon, TestFlight, pushing or merging branch `v1`.
