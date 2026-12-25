#!/usr/bin/env python3
"""Capture a small, offline screenshot gallery from the installed Transit app.

Run from the repository root after installing com.local.TransitSF:
    python3 Tools/gallery.py --device 'iPhone 17'
"""
import argparse
import base64
import html
import json
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = "com.local.TransitSF"
OUT = ROOT / "Gallery"
LINES = "22,24,F,J,K,L,M,N,B-Y,CT"
# 16th St Mission station, not anyone's address.
NEAR = ["-focus", "37.7650,-122.4197"]
# Slug, title, appearance and launch arguments. Simulated launches have no departure times.
SCENES = [
    ("city-light", "The whole city", "light", ["-map", LINES]),
    ("city-dark", "The whole city · Dark", "dark", ["-map", LINES]),
    ("near-light", "Near you", "light", ["-map", LINES, *NEAR]),
    ("near-dark", "Near you · Dark", "dark", ["-map", LINES, *NEAR]),
    ("focus-light", "One line", "light", ["-map", LINES, *NEAR, "-select", "J"]),
    ("focus-dark", "One line · Dark", "dark", ["-map", LINES, *NEAR, "-select", "N"]),
    ("nearby-light", "Nearby", "light", ["-map", LINES, *NEAR, "-nearby"]),
    ("nearby-dark", "Nearby · Dark", "dark", ["-map", LINES, *NEAR, "-nearby"]),
    ("metro-light", "Muni Metro", "light", ["-map", "J,K,L,M,N,T"]),
    ("rapid-light", "Buses and Rapids", "light", ["-map", "5,5R,9,9R,14,14R,28,28R,38,38R,49"]),
    ("downtown-dark", "Downtown", "dark", ["-map", "T,N,30,45,F,CT,CA,PH,PM"]),
    ("lines-light", "Choose Lines", "light", ["-welcome", "-welcome-lines", "J,K,L,M,N,F"]),
    ("location-light", "See What’s Nearby", "light", ["-welcome", "-welcome-location"]),
    ("places-light", "Add Places", "light", ["-welcome", "-welcome-places"]),
]


def run(*args):
    return subprocess.run(args, check=True, text=True, capture_output=True).stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True, help="Simulator name or UDID")
    args = parser.parse_args()

    devices = json.loads(run("xcrun", "simctl", "list", "devices", "--json"))["devices"]
    matches = [(d["udid"], d["name"]) for group in devices.values()
               for d in group if args.device in (d["udid"], d["name"])]
    if len(matches) != 1:
        parser.error("device must identify exactly one available simulator")
    udid, _ = matches[0]

    OUT.mkdir(parents=True, exist_ok=True)
    # Screenshots of scenes that are no longer here.
    for old in OUT.glob("*.png"):
        if old.stem not in {scene[0] for scene in SCENES}:
            old.unlink()
    cards = []
    try:
        for slug, title, appearance, launch in SCENES:
            frame = [] if "-welcome" in launch else ["-gallery-frame"]
            run("xcrun", "simctl", "launch", "--terminate-running-process",
                udid, APP, *launch, "-preview-" + appearance, *frame)
            # Choosing lines starts with the city putting itself together.
            time.sleep(9 if "-welcome-lines" in launch else 5)
            image = OUT / (slug + ".png")
            run("xcrun", "simctl", "io", udid, "screenshot", str(image))
            run("sips", "--resampleHeightWidthMax", "1000", str(image))
            data = base64.b64encode(image.read_bytes()).decode("ascii")
            cards.append((title, data))
    finally:
        run("xcrun", "simctl", "launch", "--terminate-running-process",
            udid, APP, "-map", LINES)

    items = "\n".join(
        f'<figure><img src="data:image/png;base64,{data}" alt="{html.escape(title)}">'
        f'<figcaption>{html.escape(title)}</figcaption></figure>'
        for title, data in cards)
    # The demo is optional, and too large to embed.
    video = '<video src="demo.mp4" controls playsinline></video>' if (OUT / "demo.mp4").exists() else ""
    document = f"""<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Transit SF</title>
<style>
*{{box-sizing:border-box}}body{{margin:0;background:#f3f5f4;color:#172522;font:16px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}}
header{{max-width:1100px;margin:0 auto;padding:42px 24px 20px}}h1{{font-size:clamp(2rem,5vw,3.5rem);letter-spacing:-.05em;margin:0}}header p{{color:#596762;margin:.4rem 0}}
main{{max-width:1100px;margin:auto;padding:12px 24px 48px;display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,300px),1fr));gap:22px}}
video{{display:block;width:min(100% - 48px,400px);margin:12px auto 24px;border-radius:24px}}
figure{{margin:0;background:white;padding:10px;border-radius:18px;box-shadow:0 5px 24px #18332b12}}img{{display:block;width:100%;height:auto;border-radius:11px;background:#e7ece9}}figcaption{{padding:12px 5px 5px;font-weight:650}}
</style><header><h1>Transit SF</h1><p>iPhone simulator · Simulated vehicles</p></header>{video}<main>{items}</main></html>
"""
    (OUT / "index.html").write_text(document, encoding="utf-8")
    print(f"Wrote {OUT / 'index.html'} ({len(cards)} screenshots)")


if __name__ == "__main__":
    main()
