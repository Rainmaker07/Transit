#!/usr/bin/env python3
"""Builds App/Resources/network.json: the S-Bahn, U-Bahn and tram network of Berlin, for the
offline network map.

Each line keeps the tracks of its OpenStreetMap route relations, simplified to a few metres,
and the stations it stops at. Only the Python standard library is used.

  python3 scripts/network/import_network.py               # refresh if older than 30 days
  python3 scripts/network/import_network.py --force       # always refresh
  python3 scripts/network/import_network.py --osm saved.json

Data © OpenStreetMap contributors, ODbL.
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import math
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / "App" / "Resources" / "network.json"

# south, west, north, east: Berlin with Potsdam and the S-Bahn ends.
BBOX = (52.25, 12.90, 52.78, 13.95)
OVERPASS_ENDPOINTS = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]
RETRY_ROUNDS = 3
RETRY_PAUSE_S = 90
USER_AGENT = "TransitBerlinNetworkImporter/1.0 (open-source transit app)"
SIMPLIFY_M = 6.0
ATTRIBUTION = "© OpenStreetMap contributors (ODbL)"

SUBWAY_RE = re.compile(r"^U\d{1,2}$")
SUBURBAN_RE = re.compile(r"^S\d{1,2}[A-Z]?$")
TRAM_RE = re.compile(r"^(M\d{1,2}|\d{1,2})$")


def overpass_query() -> str:
    s, w, n, e = BBOX
    bbox = f"{s},{w},{n},{e}"
    return f"""
[out:json][timeout:600];
(
  relation["type"="route"]["route"="subway"]({bbox});
  relation["type"="route"]["route"~"^(light_rail|train)$"]["ref"~"^S[0-9]"]({bbox});
  relation["type"="route"]["route"="tram"]({bbox});
)->.routes;
.routes out geom;
node(r.routes:"stop")->.stops;
node(r.routes:"stop_entry_only")->.entry;
node(r.routes:"stop_exit_only")->.exit;
(.stops; .entry; .exit;);
out body;
"""


def http(url: str, *, data: bytes | None = None, timeout: int = 700) -> bytes:
    request = urllib.request.Request(url, data=data, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read()


def fetch_osm() -> dict:
    body = urllib.parse.urlencode({"data": overpass_query()}).encode()
    errors = []
    for round_number in range(1, RETRY_ROUNDS + 1):
        for endpoint in OVERPASS_ENDPOINTS:
            try:
                print(f"Querying {endpoint} (round {round_number}) …", flush=True)
                result = json.loads(http(endpoint, data=body))
                if result.get("remark") and "error" in result["remark"].lower():
                    raise RuntimeError(result["remark"])
                if not result.get("elements"):
                    raise RuntimeError("empty answer")
                return result
            except Exception as error:  # noqa: BLE001 - try the next mirror
                errors.append(f"{endpoint}: {error}")
                print(f"  failed: {error}", flush=True)
        if round_number < RETRY_ROUNDS:
            time.sleep(RETRY_PAUSE_S)
    raise RuntimeError("All Overpass endpoints failed:\n" + "\n".join(errors[-len(OVERPASS_ENDPOINTS):]))


# ---------------------------------------------------------------- geometry

def project(lat0: float):
    kx = 111_320 * math.cos(math.radians(lat0))
    ky = 110_540

    def xy(p):
        return (p[1] * kx, p[0] * ky)
    return xy


def simplify(points: list[tuple[float, float]], tolerance: float, xy) -> list[tuple[float, float]]:
    """Douglas–Peucker on lat/lon points, tolerance in metres."""
    if len(points) < 3:
        return points
    projected = [xy(p) for p in points]
    keep = [False] * len(points)
    keep[0] = keep[-1] = True
    stack = [(0, len(points) - 1)]
    while stack:
        first, last = stack.pop()
        ax, ay = projected[first]
        bx, by = projected[last]
        dx, dy = bx - ax, by - ay
        length2 = dx * dx + dy * dy
        worst, index = -1.0, -1
        for i in range(first + 1, last):
            px, py = projected[i]
            if length2 == 0:
                d = math.hypot(px - ax, py - ay)
            else:
                t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / length2))
                d = math.hypot(px - (ax + t * dx), py - (ay + t * dy))
            if d > worst:
                worst, index = d, i
        if worst > tolerance:
            keep[index] = True
            stack.append((first, index))
            stack.append((index, last))
    return [p for p, k in zip(points, keep) if k]


def join_ways(ways: list[list[tuple[float, float]]]) -> list[list[tuple[float, float]]]:
    """Chains ways that share end points into longer paths."""
    remaining = {i: list(w) for i, w in enumerate(ways) if len(w) > 1}
    by_end: dict[tuple[float, float], set[int]] = {}
    for i, w in remaining.items():
        by_end.setdefault(w[0], set()).add(i)
        by_end.setdefault(w[-1], set()).add(i)

    def take(point, exclude):
        for j in by_end.get(point, ()):
            if j != exclude and j in remaining:
                return j
        return None

    paths = []
    while remaining:
        i, path = remaining.popitem()
        for end in (-1, 0):
            while True:
                j = take(path[end], i)
                if j is None:
                    break
                other = remaining.pop(j)
                if end == -1:
                    path = path + (other[1:] if other[0] == path[-1] else other[-2::-1])
                else:
                    path = (other[:-1] if other[-1] == path[0] else other[:0:-1]) + path
        paths.append(path)
    return paths


def product_of(route: str, ref: str) -> str | None:
    if route == "subway" and SUBWAY_RE.match(ref):
        return "subway"
    if route in ("light_rail", "train") and SUBURBAN_RE.match(ref):
        return "suburban"
    if route == "tram" and TRAM_RE.match(ref):
        return "tram"
    return None


def clean_name(name: str) -> str:
    name = re.sub(r"\s*\(Berlin\)$", "", name.strip())
    name = re.sub(r"^(S\+U|S|U)\s+", "", name)
    name = re.sub(r"\s+(Bhf|Bahnhof)$", "", name)
    return name.strip()


def line_sort_key(name: str):
    order = {"S": 0, "U": 1, "M": 2}
    prefix = name[0] if name[0] in order else "T"
    digits = re.sub(r"\D", "", name) or "0"
    return (order.get(prefix, 3), int(digits), name)


STATION_RADIUS_M = 600.0  # stops of one name closer than this are one station


def centroid(points):
    return (sum(p[0] for p in points) / len(points), sum(p[1] for p in points) / len(points))


def station_for(stations: dict, name: str, point) -> dict:
    """The station of this name near the point; tram stops of the same name across town stay apart."""
    for station in stations.setdefault(name, []):
        lat, lon = centroid(station["points"])
        dy = (lat - point[0]) * 110_540
        dx = (lon - point[1]) * 111_320 * math.cos(math.radians(lat))
        if math.hypot(dx, dy) <= STATION_RADIUS_M:
            return station
    station = {"points": [], "lines": set()}
    stations[name].append(station)
    return station


def build(osm: dict) -> dict:
    elements = osm.get("elements", [])
    nodes = {e["id"]: e for e in elements if e.get("type") == "node"}
    lat0 = (BBOX[0] + BBOX[2]) / 2
    xy = project(lat0)

    lines: dict[str, dict] = {}
    stations: dict[str, list[dict]] = {}
    for relation in elements:
        if relation.get("type") != "relation":
            continue
        tags = relation.get("tags", {})
        ref = (tags.get("ref") or "").replace(" ", "")
        product = product_of(tags.get("route", ""), ref)
        if not product:
            continue
        line = lines.setdefault(ref, {"name": ref, "product": product, "ways": {}, "stops": set()})
        for member in relation.get("members", []):
            if member.get("type") == "way" and member.get("role", "") in ("", "route", "forward", "backward") \
                    and member.get("geometry"):
                points = tuple((round(g["lat"], 6), round(g["lon"], 6)) for g in member["geometry"])
                line["ways"][member["ref"]] = points
            elif member.get("type") == "node" and member.get("role", "").startswith("stop"):
                node = nodes.get(member["ref"])
                if node and node.get("tags", {}).get("name"):
                    name = clean_name(node["tags"]["name"])
                    line["stops"].add(name)
                    station = station_for(stations, name, (node["lat"], node["lon"]))
                    station["points"].append((node["lat"], node["lon"]))
                    station["lines"].add(ref)

    out_lines = []
    for name in sorted(lines, key=line_sort_key):
        line = lines[name]
        paths = join_ways(list(line["ways"].values()))
        simplified = [simplify(p, SIMPLIFY_M, xy) for p in paths]
        encoded = [[[round(lat, 5), round(lon, 5)] for lat, lon in p] for p in simplified if len(p) > 1]
        if not encoded:
            continue
        out_lines.append({"name": name, "product": line["product"], "paths": encoded})

    out_stations = []
    for name in sorted(stations):
        for station in stations[name]:
            lat, lon = centroid(station["points"])
            out_stations.append({
                "name": name,
                "lat": round(lat, 5),
                "lon": round(lon, 5),
                "lines": sorted(station["lines"], key=line_sort_key),
            })
    return {"lines": out_lines, "stations": out_stations}


# ---------------------------------------------------------------- main

def importer_version() -> str:
    return hashlib.sha1(Path(__file__).read_bytes()).hexdigest()[:12]


def is_fresh(max_age_days: float) -> bool:
    try:
        existing = json.loads(OUTPUT.read_text())
        if existing.get("importer") != importer_version() or not existing.get("lines"):
            return False
        generated = dt.datetime.fromisoformat(existing["generatedAt"].replace("Z", "+00:00"))
    except Exception:  # noqa: BLE001 - missing or old file: rebuild
        return False
    return dt.datetime.now(dt.timezone.utc) - generated < dt.timedelta(days=max_age_days)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--force", action="store_true")
    parser.add_argument("--max-age-days", type=float, default=30)
    parser.add_argument("--osm", type=Path, help="use a saved Overpass answer")
    parser.add_argument("--output", type=Path, default=OUTPUT)
    args = parser.parse_args()

    if not args.force and not args.osm and args.output == OUTPUT and is_fresh(args.max_age_days):
        print(f"{OUTPUT.relative_to(ROOT)} is recent; nothing to do.")
        return 0
    osm = json.loads(args.osm.read_text()) if args.osm else fetch_osm()
    network = build(osm)
    if len(network["lines"]) < 10:
        print(f"Only {len(network['lines'])} lines found; keeping the existing file.", file=sys.stderr)
        return 1
    document = {
        "generatedAt": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "importer": importer_version(),
        "attribution": ATTRIBUTION,
        **network,
    }
    args.output.write_text(json.dumps(document, ensure_ascii=False, separators=(",", ":")))
    points = sum(len(p) for line in network["lines"] for p in line["paths"])
    print(f"Wrote {args.output}: {len(network['lines'])} lines, {len(network['stations'])} stations, "
          f"{points} points, {args.output.stat().st_size // 1024} KB.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
