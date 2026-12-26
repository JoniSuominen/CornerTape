# CornerTape design

Status: approach and screen approved 2026-12-27. Lines marked *(call)* are the builder's choice. Point-finding rules and screen details were filled in the same day, after trying them on synthetic scenes.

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
    |             (loupe)|   magnified snapped point
    |   o== 82.4 cm ==@  |   @ snapped point
    |   A                |
    |          +         |   + aim, fixed at screen centre
    |                    |
    | [undo]  (+) [snap] |
    +--------------------+

- Snapped point: square = corner, diamond = edge, circle = plain surface *(call)*.
- First tap sets A. A live line and length follow the aim. Second tap sets B. The next tap starts over.
- Undo removes the last point.
- When it cannot measure, + is disabled and one line says why: "Move the phone slowly", "Need more light or detail", "Too far, come closer", "Can't read this surface". Short dropouts do not make the button or the text flicker.
- Where the tap lands: the marker turns yellow on a corner or edge, the aim fades, and a thin line joins the two. A tap records the marked point, not the aim.
- Loupe *(call)*: a small magnified view of the snapped point, top right. 1 cm at 2 m is about 3 pt on screen, too small to judge otherwise.
- Haptics *(call)*: a light tap on a new corner or edge, a firmer one for A, a success buzz for B. Never repeated while the point stays.
- Everything drawn over the camera has a dark outline or backing. The length never covers the aim. If A is off-screen, the line runs off that edge.
- One row of large buttons at the bottom, + in the middle. One hint, "Aim at a corner, then tap +", until the first finished measurement. No onboarding.
- Camera refused: a short text and a button to Settings. No LiDAR: "CornerTape needs an iPhone with LiDAR."
- After a call or switching apps, a finished length stays. The points return when ARKit recognises the place ("Aim where you measured before"), or the person taps "Start over".
- VoiceOver labels and a spoken result, larger text, Reduce Motion. Shape, not only colour, tells corner, edge and surface apart.
- `±` stays hidden until the tape test gives real error numbers.

## Approaches

| | For | Against |
|---|---|---|
| **Live crosshair (chosen)** | Any size, the phone can move between taps | Tracking drift, shaky hands |
| Freeze a photo, tap on it | No drift, calm aiming | Both points must fit in one photo; other apps do it |

## How a point is found

About 10 to 15 times a second, on a patch around the aim:

1. Fit planes to the LiDAR depth points. Drop low-confidence points, and points on a depth cliff, where front and background mix.
2. Find straight lines in the sharp camera image.
3. Corner: cross two lines to get a pixel. Edge: nearest pixel on the nearest line. Otherwise: the aim itself.
4. Shoot a ray through that pixel and hit a fitted plane. This avoids raw LiDAR depth at an object's edge. The lines split the surroundings into sides; each side votes for its plane, and the nearest hit wins. If something nearer sits there that no plane explains, refuse: a wrong plane can be a metre off.
5. A line counts only if the surface bends or steps there. Printed texture does not. Steps under about 2 cm look the same as print, so they do not snap either.
6. Move the point to the room frame with ARKit's camera pose.
7. Show it only when recent frames agree. Use the median. Between snaps, a surface point slides on its plane and an edge point along its edge, so the marker keeps up with the hand.

A tapped point becomes an ARKit anchor, so it can follow ARKit's own map corrections. Distance is the length of B − A, fixed at the moment B is tapped.

Later, if the tape test calls for it: corners from three planes, and merging one corner across several views.

## Structure

- `Core/`: plain Swift package with all the math and the screen's state logic. No Apple frameworks, so it is tested on Linux.
- `App/`: SwiftUI + ARKit. Reads the sensors, draws, calls Core.
- Built and installed from WSL with xtool. iOS 17+. No third-party dependencies.

The owner is learning the math, so three small functions stay short and commented in one file, `Formulas.swift`: pixel to 3D, plane through three points, and crossing two lines. Agents write them, like the rest.

## Release

GitHub source first. TestFlight and the App Store come after the tape test passes, as a separate piece of work.
