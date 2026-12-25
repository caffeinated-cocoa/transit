#!/bin/bash
# Regenerate the Android artwork from the same Swift sources as the iOS map.
set -eu
cd "$(dirname "$0")/.."
out=".build/AndroidExport"
assets="Android/app/src/main/assets"
mkdir -p "$out" "$assets"
cp Transit/Resources/parks.json "$out/"
# These extensions are compiled in the types' source files to read private artwork
# constants and alignment. The iOS sources are never modified.
cat Transit/Map/Geometry.swift Tools/android_export_projection.swift > "$out/Geometry.swift"
cat Transit/Realtime/Motion.swift Tools/android_export_motion.swift > "$out/Motion.swift"
map=()
for source in Transit/Map/*.swift; do
    if [ "$source" != "Transit/Map/Geometry.swift" ]; then map+=("$source"); fi
done
xcrun swiftc -O -swift-version 5 -parse-as-library \
    "${map[@]}" Transit/Map/Routes/*.swift "$out/Geometry.swift" \
    Transit/Model/{Network,TrainRun,Estimates}.swift \
    Transit/Realtime/{Feed,TripTimes,Wire,MotionGeometry}.swift \
    "$out/Motion.swift" Tools/android_export.swift -o "$out/export"
"$out/export" "$assets/schematic.json"
