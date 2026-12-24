#!/bin/bash
# Run the offline tests from any directory on a Mac with Xcode installed.
set -eu
cd "$(dirname "$0")/.."
out=".build/Checks"
mkdir -p "$out"

check() {
    name="$1"
    shift
    xcrun swiftc -swift-version 5 -parse-as-library Transit/Model/Network.swift "$@" \
        "Tools/${name}Tests.swift" -o "$out/$name"
    "$out/$name"
}

check Feed Transit/Realtime/Feed.swift
check Motion Transit/Realtime/Feed.swift Transit/Realtime/MotionGeometry.swift Transit/Realtime/Motion.swift
check Map Transit/Map/Geometry.swift Transit/Map/Schematic.swift
