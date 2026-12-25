#!/bin/bash
# Run the offline tests from any directory on a Mac with Xcode installed.
set -eu
cd "$(dirname "$0")/.."
out=".build/Checks"
mkdir -p "$out"

check() {
    name="$1"
    shift
    xcrun swiftc -swift-version 5 -parse-as-library Transit/Model/{Network,TrainRun}.swift "$@" \
        "Tools/${name}Tests.swift" -o "$out/$name"
    "$out/$name"
}

check Feed Transit/Realtime/{Feed,TripTimes,Wire}.swift
check Bart Transit/Realtime/{BartFeed,Feed,TripTimes,Wire}.swift
check Motion Transit/Model/Estimates.swift Transit/Realtime/{Feed,TripTimes,Wire}.swift Transit/Realtime/MotionGeometry.swift Transit/Realtime/Motion.swift
check Departure Transit/Model/{Departures,Destinations,Estimates}.swift Transit/Realtime/{Feed,TripTimes,Wire}.swift
check Map Transit/Realtime/{Feed,TripTimes,Wire}.swift Transit/Map/*.swift Transit/Map/Routes/*.swift
check Address Transit/Realtime/{Feed,TripTimes,Wire}.swift Transit/Model/AddressQuery.swift
