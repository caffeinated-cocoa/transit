#!/usr/bin/env python3
"""Compile San Francisco's park outlines into Transit/Resources/parks.json.

Source: "Recreation and Parks Properties", DataSF, public domain (PDDL).
Download https://data.sf.gov/resource/gtr9-ntp6.geojson?$limit=1000
to Data/Raw/parks/parks.geojson first. Points are latitude, longitude.
"""
import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "Data/Raw/parks/parks.geojson"
OUTPUT = ROOT / "Transit/Resources/parks.json"
TOLERANCE = 14  # meters
SMALLEST = 6_000  # square meters, for separate pieces

# Parks a rider would recognize, by name on the map. Golden Gate and Dolores parks
# are drawn by hand: bending their straight edges to fit the diagram looks wrong.
PARKS = {
    "McLaren Park": ["John McLaren Park"],
    "Bernal Hill": ["Bernal Heights Park"],
    "Twin Peaks": ["Twin Peaks"],
    "Glen Canyon Park": ["Glen Canyon Park", "O'Shaughnessy Hollow"],
    "Buena Vista Park": ["Buena Vista Park"],
    "Alamo Square": ["Alamo Square"],
    "Lincoln Park": ["Lincoln Park"],
    "Lake Merced Park": ["Lake Merced Park"],
}


def meters(point):
    lon, lat = point[:2]
    return lon * 111_320 * math.cos(math.radians(37.76)), lat * 110_990


def area(ring):
    p = [meters(q) for q in ring]
    return abs(sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(p, p[1:] + p[:1]))) / 2


def simplify(line):
    """Douglas-Peucker."""
    if len(line) < 3:
        return line
    (ax, ay), (bx, by) = meters(line[0]), meters(line[-1])
    dx, dy = bx - ax, by - ay
    length = dx * dx + dy * dy

    def off(q):
        x, y = meters(q)
        t = max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / length)) if length else 0
        return math.hypot(x - ax - t * dx, y - ay - t * dy)

    index = max(range(1, len(line) - 1), key=lambda i: off(line[i]))
    if off(line[index]) <= TOLERANCE:
        return [line[0], line[-1]]
    return simplify(line[:index + 1])[:-1] + simplify(line[index:])


def main():
    shapes = {}
    for feature in json.loads(SOURCE.read_text())["features"]:
        geometry = feature["geometry"]
        if geometry:
            polygons = geometry["coordinates"]
            polygons = polygons if geometry["type"] == "MultiPolygon" else [polygons]
            shapes.setdefault(feature["properties"].get("property_name"), []).extend(polygons)

    result = []
    for name, sources in PARKS.items():
        missing = [s for s in sources if s not in shapes]
        if missing:
            raise SystemExit(f"Not in the source data: {missing}")
        rings = [polygon[0] for s in sources for polygon in shapes[s]]
        largest = max(map(area, rings))
        rings = [r for r in rings if area(r) >= SMALLEST or area(r) == largest]
        # Split each closed ring at its far side so that simplifying keeps both halves.
        outlines = []
        for ring in rings:
            middle = max(range(len(ring)), key=lambda i: math.dist(meters(ring[0]), meters(ring[i])))
            outline = simplify(ring[:middle + 1])[:-1] + simplify(ring[middle:])[:-1]
            if len(outline) >= 3:
                outlines.append([[round(q[1], 5), round(q[0], 5)] for q in outline])
        result.append({"name": name, "outlines": outlines})
        print(f"{name}: {len(outlines)} outline(s), {sum(map(len, outlines))} points")
    OUTPUT.write_text(json.dumps(result, separators=(",", ":")) + "\n")
    print(f"Wrote {OUTPUT.name}, {OUTPUT.stat().st_size} bytes")


if __name__ == "__main__":
    main()
