#!/bin/bash
# Check and draw some lines from one file in Transit/Map/Routes:
#   bash Tools/routes.sh Richmond 38 38R
# Several areas can be worked on at once: the others' files are used as they last compiled.
set -eu
cd "$(dirname "$0")/.."
area="$1"; shift
root=".build/Routes"; out="$root/$area"
mkdir -p "$out/Routes" "$root/good"
for file in Transit/Map/Routes/*.swift; do
    name="$(basename "$file")"
    [ -f "$root/good/$name" ] || cp "$file" "$root/good/$name"
    cp "$root/good/$name" "$out/Routes/$name"
done
cp "Transit/Map/Routes/$area.swift" "$out/Routes/$area.swift"
cp Transit/Resources/parks.json "$out/"
# A steady copy of the rest of the map, so that other work can't break this.
map="$root/map"
if [ ! -d "$map" ]; then mkdir -p "$map"; cp Transit/Map/*.swift Transit/Model/{Network,TrainRun}.swift Transit/Realtime/{Feed,TripTimes,Wire}.swift "$map/"; fi
xcrun swiftc -swift-version 5 -parse-as-library "$map"/*.swift "$out"/Routes/*.swift Tools/RouteCheck.swift -o "$out/check" 2>&1 \
    | grep -E "error" && { echo "Does not compile"; exit 1; }
cp "$out/Routes/$area.swift" "$root/good/$area.swift"
"$out/check" "$out/out.png" "$@"
