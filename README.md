# CornerTape

A free, open source tape measure for iPhones with LiDAR. Aim near a corner, the point snaps to it, tap. Walk, tap the second one, read the distance.

**Status: builds, but not yet tested on a phone. Accuracy is not measured yet.**

- Snaps to corners and edges before you tap
- Refuses to measure when the depth is bad, instead of guessing
- No ads, account, subscription or tracking

Needs an iPhone with LiDAR (Pro models, 12 Pro or later) and iOS 17.

## Build

Needs WSL or Linux with Swift 6.4, rsync and xtool. Set xtool up first (`xtool setup`). Run these from the repo root:

- `bash run.sh test`: runs the Core tests
- `bash run.sh build`: builds the app
- `bash run.sh install`: installs and runs the app on an iPhone attached to WSL

## Limits

- Points are read up to about 5 m from the phone. Farther, the app asks you to come closer.
- Steps thinner than about 2 cm (paper, thin frames) do not snap.
- Glass, mirrors and very dark surfaces may not measure.

[Phone checklist](docs/phone-checklist.md) · [Tape test](docs/tape-test.md) · [Design](docs/superpowers/specs/2026-12-27-cornertape-design.md) · [Build plan](docs/superpowers/plans/2026-12-27-cornertape-v1.md) · [MIT license](LICENSE)
