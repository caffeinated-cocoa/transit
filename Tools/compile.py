#!/usr/bin/env python3
"""Build Transit/Resources/network.json from locally cached GTFS archives.

Run from the repository root with Python 3.9: ``python3 Tools/compile.py``.
The compiler is offline; place Muni, BART and Caltrain GTFS ZIPs in
Data/Raw/{muni,bart,caltrain}.zip first. Shapes are reduced with 10 m RDP.
"""
import csv
import json
import math
import re
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def table(z, name):
    with z.open(name) as f:
        return list(csv.DictReader((line.decode("utf-8-sig") for line in f)))


def xy(row):
    return float(row["shape_pt_lat"]), float(row["shape_pt_lon"])


def dist_point(p, a, b):
    # Local equirectangular metres are sufficient for this compact city feed.
    lat0 = math.radians((a[0] + b[0]) / 2)
    scale_x, scale_y = 111320 * math.cos(lat0), 111320
    ax, ay = a[1] * scale_x, a[0] * scale_y
    bx, by = b[1] * scale_x, b[0] * scale_y
    px, py = p[1] * scale_x, p[0] * scale_y
    dx, dy = bx - ax, by - ay
    t = max(0, min(1, ((px-ax)*dx + (py-ay)*dy) / (dx*dx+dy*dy or 1)))
    return math.hypot(px-(ax+t*dx), py-(ay+t*dy))


def metres(a, b):
    lat0 = math.radians((a[0] + b[0]) / 2)
    return math.hypot((b[1]-a[1]) * 111320 * math.cos(lat0), (b[0]-a[0]) * 111320)


def project(p, a, b):
    """Return (t, point) where point is the closest position to p on segment a-b."""
    lat0 = math.radians((a[0] + b[0]) / 2)
    scale_x, scale_y = 111320 * math.cos(lat0), 111320
    ax, ay = a[1] * scale_x, a[0] * scale_y
    bx, by = b[1] * scale_x, b[0] * scale_y
    px, py = p[1] * scale_x, p[0] * scale_y
    dx, dy = bx - ax, by - ay
    t = max(0, min(1, ((px-ax)*dx + (py-ay)*dy) / (dx*dx+dy*dy or 1)))
    return t, (a[0] + t*(b[0]-a[0]), a[1] + t*(b[1]-a[1]))


def nearest_on_shape(shape, stop):
    """Return (segment_index, point) of the shape position closest to stop."""
    best = None
    for i in range(len(shape) - 1):
        _, point = project(stop, shape[i], shape[i+1])
        d = metres(stop, point)
        if best is None or d < best[0]:
            best = (d, i, point)
    return best[1], best[2]


def trim_layover(shape, first_stop, last_stop, limit=150):
    """Cut layover-only tails: a terminal end farther than limit from its stop
    is moved to the nearest position on the shape at that stop."""
    out = list(shape)
    if metres(first_stop, out[0]) > limit:
        i, point = nearest_on_shape(out, first_stop)
        out = [point] + out[i+1:]
    if metres(last_stop, out[-1]) > limit:
        j, point = nearest_on_shape(out, last_stop)
        out = out[:j+1] + [point]
    assert len(out) >= 2
    return out


def simplify(points, epsilon=10):
    if len(points) <= 2:
        return points
    a, b = points[0], points[-1]
    far = max(range(1, len(points)-1), key=lambda i: dist_point(points[i], a, b))
    if dist_point(points[far], a, b) > epsilon:
        left, right = simplify(points[:far+1], epsilon), simplify(points[far:], epsilon)
        return left[:-1] + right
    return [a, b]


def name_case(s):
    """Readable title case for uppercase route labels, without mangling acronyms."""
    label = " ".join(w if w in {"SF", "SFO", "BART"} else w.title() for w in s.split())
    return re.sub(r"(?<=\d)(St|Nd|Rd|Th)\b", lambda m: m[0].lower(), label)


def build(feed, selected_routes=None, mode_for=None, id_for=None, name_for=None):
    z = zipfile.ZipFile(ROOT / "Data/Raw" / (feed + ".zip"))
    routes = {r["route_id"]: r for r in table(z, "routes.txt")}
    trips = table(z, "trips.txt")
    stops = {s["stop_id"]: s for s in table(z, "stops.txt")}
    times = defaultdict(list)
    for t in table(z, "stop_times.txt"):
        times[t["trip_id"]].append(t)
    shapes = defaultdict(list)
    if "shapes.txt" in z.namelist():
        for s in table(z, "shapes.txt"):
            shapes[s["shape_id"]].append((int(s["shape_pt_sequence"]), xy(s)))
    for v in shapes.values():
        v.sort()
    bykey = defaultdict(list)
    for trip in trips:
        route = routes.get(trip["route_id"], {})
        short = route.get("route_short_name", "")
        if selected_routes is not None and short not in selected_routes:
            continue
        direction = trip.get("direction_id", "0") or "0"
        bykey[(short, direction)].append(trip)
    output = []
    for (short, direction), candidates in sorted(bykey.items()):
        # Most frequent shape is the representative full-service pattern.
        chosen = Counter(t.get("shape_id", "") for t in candidates).most_common(1)[0][0]
        trip = next(t for t in candidates if t.get("shape_id", "") == chosen)
        ordered = sorted(times[trip["trip_id"]], key=lambda x: int(x["stop_sequence"]))
        stopobjs = []
        for t in ordered:
            s = stops.get(t["stop_id"])
            if not s or not s.get("stop_lat") or not s.get("stop_lon"):
                continue
            stopobjs.append({"id": s["stop_id"], "name": s["stop_name"],
                             "lat": float(s["stop_lat"]), "lon": float(s["stop_lon"])})
        shp = [p for _, p in shapes.get(chosen, [])]
        if not shp:
            shp = [(s["lat"], s["lon"]) for s in stopobjs]
        if feed == "muni" and stopobjs and len(shp) >= 2:
            shp = trim_layover(shp, (stopobjs[0]["lat"], stopobjs[0]["lon"]),
                               (stopobjs[-1]["lat"], stopobjs[-1]["lon"]))
        pattern = {"destination": stopobjs[-1]["name"] if stopobjs else "",
                   "stops": stopobjs, "shape": simplify(shp)}
        route = routes[trip["route_id"]]
        rid = id_for(short) if id_for else short
        name = name_for(short, route) if name_for else name_case(route.get("route_long_name", short))
        mode = mode_for(short, route) if mode_for else "bus"
        output.append((rid, name, mode, int(direction), pattern))
    lines = {}
    for rid, name, mode, direction, pattern in output:
        line = lines.setdefault(rid, {"id": rid, "name": name, "mode": mode, "patterns": []})
        line["patterns"].append((direction, pattern))
    return lines


def main():
    muni = build("muni",
        selected_routes=None,
        mode_for=lambda s, r: ("cable" if s in {"PH", "PM", "CA"} else "streetcar" if s == "F" else "metro" if s in set("JKLMNT") else "bus"),
        name_for=lambda s, r: name_case(r["route_long_name"]))
    # Exclude duplicate bus shuttles, and retain only routes with two directions.
    muni = {k: v for k, v in muni.items()
            if not k.upper().endswith("BUS") and len(v["patterns"]) >= 2}
    for v in muni.values():
        v["patterns"] = [p for _, p in sorted(v["patterns"], key=lambda item: item[0])[:2]]

    bartcodes = {"Yellow-S":"B-Y", "Yellow-N":"B-Y", "Red-S":"B-R", "Red-N":"B-R",
                 "Green-S":"B-G", "Green-N":"B-G", "Blue-S":"B-B", "Blue-N":"B-B"}
    bartnames = {"B-Y":"Yellow Line", "B-R":"Red Line", "B-G":"Green Line", "B-B":"Blue Line"}
    # Choose only trips that serve the complete Daly City–Embarcadero segment.
    # This excludes branches/short turns before frequency-based selection.
    bart_zip = zipfile.ZipFile(ROOT / "Data/Raw/bart.zip")
    b_stops = {s["stop_id"]: s for s in table(bart_zip, "stops.txt")}
    b_times = defaultdict(list)
    for t in table(bart_zip, "stop_times.txt"):
        b_times[t["trip_id"]].append(t)
    b_routes = {r["route_id"]: r for r in table(bart_zip, "routes.txt")}
    b_trips = table(bart_zip, "trips.txt")
    station_ids = {}
    for sid, stop in b_stops.items():
        n = stop["stop_name"].lower()
        for station, token in (("Daly City","daly city"), ("Balboa Park","balboa"),
                               ("Glen Park","glen park"), ("24th St Mission","24th"),
                               ("16th St Mission","16th"), ("Civic Center","civic center"),
                               ("Powell St","powell"), ("Montgomery St","montgomery"),
                               ("Embarcadero","embarcadero")):
            if token in n:
                station_ids[sid] = station
    wanted = ["Daly City", "Balboa Park", "Glen Park", "24th St Mission",
              "16th St Mission", "Civic Center", "Powell St", "Montgomery St", "Embarcadero"]
    line_trips = defaultdict(list)
    for trip in b_trips:
        short = b_routes[trip["route_id"]]["route_short_name"]
        if short not in bartcodes:
            continue
        ordered = sorted(b_times[trip["trip_id"]], key=lambda r:int(r["stop_sequence"]))
        sequence = [station_ids.get(r["stop_id"]) for r in ordered]
        if not all(station in sequence for station in wanted):
            continue
        line_trips[bartcodes[short]].append((short, trip, ordered))
    bart = {}
    for rid in bartnames:
        directional = [x for x in line_trips[rid]]
        # Keep one representative per named route/direction; use most common trip
        # among the valid full-segment candidates.
        for short in sorted({x[0] for x in directional}):
            candidates = [x for x in directional if x[0] == short]
            trip = candidates[0][1]
            ordered = candidates[0][2]
            a, b = next(i for i,r in enumerate(ordered) if station_ids.get(r["stop_id"]) == "Daly City"), next(i for i,r in enumerate(ordered) if station_ids.get(r["stop_id"]) == "Embarcadero")
            subset = ordered[min(a,b):max(a,b)+1]
            # The requested common segment is always stored southbound.
            if a > b:
                subset.reverse()
            stopobjs = [{"id": r["stop_id"], "name": b_stops[r["stop_id"]]["stop_name"],
                         "lat": float(b_stops[r["stop_id"]]["stop_lat"]),
                         "lon": float(b_stops[r["stop_id"]]["stop_lon"])} for r in subset]
            shape = [(s["lat"], s["lon"]) for s in stopobjs]
            bart.setdefault(rid, {"id":rid, "name":bartnames[rid], "mode":"bart", "patterns":[]})
            bart[rid]["patterns"].append({"destination":stopobjs[-1]["name"], "stops":stopobjs, "shape":shape})
    for v in bart.values():
        # Northbound and southbound feed routes both become the same requested
        # city segment; pattern 0 is always Daly City -> Embarcadero.
        if len(v["patterns"]) >= 2:
            forward = v["patterns"][0]
            reverse = dict(forward)
            reverse["stops"] = list(reversed(forward["stops"]))
            reverse["shape"] = [(s["lat"],s["lon"]) for s in reverse["stops"]]
            reverse["destination"] = reverse["stops"][-1]["name"]
            v["patterns"] = [forward, reverse]

    # Caltrain's local north/south weekday routes give the 4th & King–Bayshore pair.
    ct = build("caltrain", {"Local Weekday", "Local Weekend"},
               lambda s,r:"train", lambda s:"CT", lambda s,r:"Caltrain")
    train = ct.get("CT")
    if train:
        patterns = [p for _, p in sorted(train["patterns"], key=lambda item: item[0])]
        def crop(p):
            names = [s["name"].lower() for s in p["stops"]]
            start = next((i for i,n in enumerate(names)
                          if ("san francisco" in n or "4th" in n)
                          and "south san francisco" not in n), 0)
            end = next((i for i,n in enumerate(names) if "bayshore" in n), len(names)-1)
            if start > end: start, end = end, start
            p["stops"] = p["stops"][start:end+1]
            p["destination"] = p["stops"][-1]["name"]
            p["shape"] = [(s["lat"],s["lon"]) for s in p["stops"]]
            return p
        first = crop(patterns[0])
        second = dict(first)
        second["stops"] = list(reversed(first["stops"]))
        second["shape"] = [(s["lat"], s["lon"]) for s in second["stops"]]
        second["destination"] = second["stops"][-1]["name"]
        train["patterns"] = [second, first]
        if not train["patterns"][0]["stops"][0]["name"].lower().startswith("bayshore"):
            train["patterns"][0], train["patterns"][1] = train["patterns"][1], train["patterns"][0]
        if not train["patterns"][0]["stops"][0]["name"].lower().startswith("bayshore"):
            train["patterns"][0]["stops"].reverse()
            train["patterns"][0]["shape"].reverse()
            train["patterns"][0]["destination"] = train["patterns"][0]["stops"][-1]["name"]

    result = list(muni.values()) + list(bart.values()) + ([train] if train else [])
    # Normalize accidental tuples and ensure deterministic route ordering.
    result.sort(key=lambda x: (x["mode"], x["id"]))
    for line in result:
        assert len(line["patterns"]) == 2, (line["id"], len(line["patterns"]))
        for pattern in line["patterns"]:
            assert pattern["stops"] and len(pattern["shape"]) >= 2
    for rid, line in bart.items():
        assert len(line["patterns"]) == 2
        expected = ["Daly City", "Balboa Park", "Glen Park", "24th Street / Mission",
                    "16th Street / Mission", "Civic Center / UN Plaza", "Powell Street",
                    "Montgomery Street", "Embarcadero"]
        assert [s["name"] for s in line["patterns"][0]["stops"]] == expected, rid
        assert len(line["patterns"][0]["shape"]) == 9
        assert line["patterns"][0]["shape"] == [
            (s["lat"], s["lon"]) for s in line["patterns"][0]["stops"]]
        assert line["patterns"][1]["stops"] == list(reversed(line["patterns"][0]["stops"]))
    assert train["patterns"][0]["stops"][0]["name"].lower().startswith("bayshore")
    assert train["patterns"][0]["stops"][-1]["name"].lower().startswith("san francisco")
    target = ROOT / "Transit/Resources/network.json"
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(result, separators=(",", ":"), ensure_ascii=False) + "\n")
    print("Wrote", target, "with", len(result), "lines")
    for line in result:
        if line["id"] in {"1", "14", "49", "F", "B-Y", "B-R", "B-G", "B-B"}:
            print(line["id"], line["name"], " | ".join(
                (p["stops"][0]["name"] + " -> " + p["stops"][-1]["name"])
                for p in line["patterns"] if p["stops"]))


if __name__ == "__main__":
    main()
