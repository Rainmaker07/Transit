#!/usr/bin/env python3
"""Builds App/Resources/escalators.json: where the escalators of Berlin's S-Bahn, U-Bahn and
regional stations are, from OpenStreetMap (steps tagged conveying=*). Positions only: OpenStreetMap
says nothing about whether an escalator is running.

  python3 scripts/network/import_escalators.py            # refresh if older than 30 days
  python3 scripts/network/import_escalators.py --force

Data © OpenStreetMap contributors (ODbL).
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import math
import sys
import time
import urllib.parse
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import import_network as net  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / "App" / "Resources" / "escalators.json"
NETWORK = ROOT / "App" / "Resources" / "network.json"
MATCH_RADIUS_M = 300.0


def overpass_query() -> str:
    s, w, n, e = net.BBOX
    return f"""
[out:json][timeout:300];
way["highway"="steps"]["conveying"]["conveying"!="no"]({s},{w},{n},{e});
out tags center;
"""


def fetch_osm() -> dict:
    body = urllib.parse.urlencode({"data": overpass_query()}).encode()
    errors = []
    for round_number in range(1, net.RETRY_ROUNDS + 1):
        for endpoint in net.OVERPASS_ENDPOINTS:
            try:
                print(f"Querying {endpoint} (round {round_number}) …", flush=True)
                result = json.loads(net.http(endpoint, data=body))
                if not result.get("elements"):
                    raise RuntimeError("empty answer")
                return result
            except Exception as error:  # noqa: BLE001 - try the next mirror
                errors.append(f"{endpoint}: {error}")
                print(f"  failed: {error}", flush=True)
        if round_number < net.RETRY_ROUNDS:
            time.sleep(net.RETRY_PAUSE_S)
    raise RuntimeError("All Overpass endpoints failed:\n" + "\n".join(errors[-len(net.OVERPASS_ENDPOINTS):]))


def distance_m(a, b) -> float:
    dy = (a[0] - b[0]) * 110_540
    dx = (a[1] - b[1]) * 111_320 * math.cos(math.radians(a[0]))
    return math.hypot(dx, dy)


def build(osm: dict, stations: list[dict]) -> dict:
    """Escalators grouped by the nearest station within 300 m; others are left out."""
    result: dict[str, list[dict]] = {}
    for element in osm.get("elements", []):
        center = element.get("center")
        if not center:
            continue
        point = (center["lat"], center["lon"])
        best, best_d = None, MATCH_RADIUS_M
        for station in stations:
            d = distance_m(point, (station["lat"], station["lon"]))
            if d <= best_d:
                best, best_d = station, d
        if not best:
            continue
        tags = element.get("tags", {})
        entry = {"lat": round(point[0], 6), "lon": round(point[1], 6)}
        if tags.get("conveying") in ("forward", "backward", "reversible"):
            entry["dir"] = tags["conveying"]
        if tags.get("level"):
            entry["level"] = tags["level"]
        result.setdefault(best["name"], []).append(entry)
    return {name: result[name] for name in sorted(result)}


def importer_version() -> str:
    return hashlib.sha1(Path(__file__).read_bytes()).hexdigest()[:12]


def is_fresh(max_age_days: float) -> bool:
    try:
        existing = json.loads(OUTPUT.read_text())
        if existing.get("importer") != importer_version():
            return False
        generated = dt.datetime.fromisoformat(existing["generatedAt"].replace("Z", "+00:00"))
    except Exception:  # noqa: BLE001
        return False
    return dt.datetime.now(dt.timezone.utc) - generated < dt.timedelta(days=max_age_days)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--force", action="store_true")
    parser.add_argument("--max-age-days", type=float, default=30)
    parser.add_argument("--osm", type=Path)
    args = parser.parse_args()
    if not args.force and not args.osm and is_fresh(args.max_age_days):
        print(f"{OUTPUT.relative_to(ROOT)} is recent; nothing to do.")
        return 0
    stations = json.loads(NETWORK.read_text())["stations"]
    osm = json.loads(args.osm.read_text()) if args.osm else fetch_osm()
    by_station = build(osm, stations)
    total = sum(len(v) for v in by_station.values())
    if total < 20:
        print(f"Only {total} escalators found; keeping the existing file.", file=sys.stderr)
        return 1
    OUTPUT.write_text(json.dumps({
        "generatedAt": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "importer": importer_version(),
        "attribution": "© OpenStreetMap contributors (ODbL)",
        "stations": by_station,
    }, ensure_ascii=False, separators=(",", ":")))
    print(f"Wrote {OUTPUT}: {total} escalators at {len(by_station)} stations.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
