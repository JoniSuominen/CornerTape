# CornerTape design

Status: approach and screen approved 2026-12-27. Lines marked *(call)* are the builder's choice.

## Why

Measuring apps put the point where the crosshair is, not on the corner the person means. CornerTape finds the corner first and shows it before the tap.

## Goals

- Measure one straight distance between two points. The phone may move between taps.
- Snap to the nearest corner or edge. Snap can be turned off.
- Target: five real things, 30 cm to 2 m, each within 1 cm of a tape measure. Unproven until tested.
- Free, MIT, no ads, account, subscription, tracking or network use.

## Not in version 1

Room scans, floor plans, area, saved history, measuring on photos, phones without LiDAR, inches *(call)*.

## Failure even if it runs

Showing a number when the depth is bad. Snapping to printed texture. A snap dot that jitters.

## Screen

    +--------------------+
    |   o== 82.4 cm ==@  |   @ snapped point
    |   A                |
    |          +         |   + aim, fixed at screen centre
    |                    |
    | [undo]  (+) [snap] |
    +--------------------+

- Snapped point: square = corner, diamond = edge, circle = plain surface *(call)*.
- First tap sets A. A live line and length follow the aim. Second tap sets B. The next tap starts over.
- Undo removes the last point.
- When it cannot measure, + is disabled and one line says why: "Move the phone slowly", "Too far, come closer", "Can't read this surface".
- `±` stays hidden until the tape test gives real error numbers.

## Approaches

| | For | Against |
|---|---|---|
| **Live crosshair (chosen)** | Any size, the phone can move between taps | Tracking drift, shaky hands |
| Freeze a photo, tap on it | No drift, calm aiming | Both points must fit in one photo; other apps do it |

## How a point is found

About 10 times a second, on a patch around the aim:

1. Fit planes to the LiDAR depth points. Drop low-confidence points.
2. Find straight lines in the sharp camera image.
3. Corner: cross two lines to get a pixel. Edge: nearest pixel on the best line. Otherwise: the aim itself.
4. Shoot a ray through that pixel and hit the fitted plane. This avoids raw LiDAR depth at an object's edge, where front and background mix. If several planes fit, take the nearest one that has depth points beside the pixel.
5. Move the point to the room frame with ARKit's camera pose.
6. Show it only when recent frames agree. Use the median.

A tapped point becomes an ARKit anchor, so it follows ARKit's own map corrections. Distance is the length of B − A.

Later, if the tape test calls for it: corners from three planes, and merging one corner across several views.

## Structure

- `Core/`: plain Swift package with all the math. No Apple frameworks, so it is tested on Linux.
- `App/`: SwiftUI + ARKit. Reads the sensors, draws, calls Core.
- Built and installed from WSL with xtool. iOS 17+. No third-party dependencies.

The owner is learning the math, so three small functions are written by the owner as exercises: pixel to 3D, plane through three points, and crossing two lines.

## Release

GitHub source first. TestFlight and the App Store come after the tape test passes, as a separate piece of work.
