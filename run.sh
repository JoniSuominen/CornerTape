#!/usr/bin/env bash
# In WSL:  bash run.sh test [swift test args] | build | install
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
work="$HOME/.cache/cornertape"
mkdir -p "$work"
# Build on the Linux disk: much faster than a Windows drive.
rsync -a --delete --exclude .git --exclude .build --exclude xtool --exclude docs "$here/" "$work/"
case "${1:-}" in
  test) shift; cd "$work/Core"; swift test "$@" ;;
  build) cd "$work/App"; xtool dev build -c release ;;
  install)
    grep -qs 05ac /sys/bus/usb/devices/*/idVendor || { echo "No iPhone attached to WSL."; exit 1; }
    cd "$work/App"; xtool dev run -c release ;;
  *) echo "usage: bash run.sh test|build|install"; exit 2 ;;
esac
