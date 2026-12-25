#!/usr/bin/env python3
"""Builds App/Resources/platform_exits.json from OpenStreetMap and Deutsche Bahn data.

For every U-Bahn, S-Bahn and regional platform in Berlin and Potsdam it finds the stairs,
escalators and lifts that leave the platform and works out how far along the platform each
one is (0 at one end, 1 at the other). The app uses those positions, together with the
direction the train arrives from, to say whether to board at the front, middle or back.

Sources
  * OpenStreetMap through the Overpass API (always). Data © OpenStreetMap contributors, ODbL.
  * Deutsche Bahn FaSta (lifts and escalators at DB stations), when DB_CLIENT_ID and
    DB_API_KEY are set. Register at https://developers.deutschebahn.com and subscribe to FaSta.
  * scripts/exits/manual_exits.json: hand-made corrections; an entry with the same id
    replaces the generated one.

Only the Python standard library is used, so it runs on any CI runner.

  python3 scripts/exits/import_exits.py                  # refresh if older than 7 days
  python3 scripts/exits/import_exits.py --force          # always refresh
  python3 scripts/exits/import_exits.py --osm saved.json # build from a saved Overpass answer
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import math
import os
import re
import sys
import time
import urllib.parse
import urllib.request
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / "App" / "Resources" / "platform_exits.json"
MANUAL = Path(__file__).resolve().parent / "manual_exits.json"

# south, west, north, east: Berlin with Potsdam and the edge of the VBB fare zone C.
BBOX = (52.30, 12.95, 52.70, 13.80)
OVERPASS_ENDPOINTS = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]
RETRY_ROUNDS = 3
RETRY_PAUSE_S = 90  # public Overpass servers shed load when busy; a pause usually helps
FASTA_URL = "https://apis.deutschebahn.com/db-api-marketplace/apis/fasta/v2/facilities"
USER_AGENT = "TransitBerlinExitImporter/1.0 (open-source transit app)"

LINE_RE = re.compile(r"^(U\d{1,2}|S\d{1,2}[A-Z]?|RE\d{1,2}|RB\d{1,2}|FEX)$")
TOUCH_TOLERANCE_M = 4.0      # how close a stair's foot must be to the platform outline
LINE_TOLERANCE_M = 6.0       # the same, for platforms drawn as a single line
MERGE_DISTANCE_M = 10.0      # stairs and escalators side by side become one exit
ENTRANCE_RADIUS_M = 120.0
TRANSFER_RADIUS_M = 150.0
MIN_PLATFORM_LENGTH_M = 25.0
NEARBY_FOOT_M = 10.0         # second try: a stair's foot this close to the outline still counts
STOP_TO_PLATFORM_M = 15.0    # a stop position on the track beside a platform edge


# ---------------------------------------------------------------- geometry

class Frame:
    """A flat local frame in metres around a reference point."""

    def __init__(self, lat0: float, lon0: float):
        self.lat0, self.lon0 = lat0, lon0
        self.kx = 111_320.0 * math.cos(math.radians(lat0))
        self.ky = 110_540.0

    def xy(self, lat: float, lon: float) -> tuple[float, float]:
        return ((lon - self.lon0) * self.kx, (lat - self.lat0) * self.ky)

    def latlon(self, x: float, y: float) -> tuple[float, float]:
        return (self.lat0 + y / self.ky, self.lon0 + x / self.kx)


def distance_m(a: tuple[float, float], b: tuple[float, float]) -> float:
    f = Frame(a[0], a[1])
    x, y = f.xy(*b)
    return math.hypot(x, y)


def point_segment_distance(p, a, b) -> float:
    ax, ay = a
    bx, by = b
    px, py = p
    dx, dy = bx - ax, by - ay
    length2 = dx * dx + dy * dy
    t = 0.0 if length2 == 0 else max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / length2))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def point_in_polygon(p, polygon) -> bool:
    x, y = p
    inside = False
    n = len(polygon)
    for i in range(n):
        x1, y1 = polygon[i]
        x2, y2 = polygon[(i + 1) % n]
        if (y1 > y) != (y2 > y):
            if x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
                inside = not inside
    return inside


def principal_axis(points) -> tuple[float, float]:
    """Unit vector along which `points` spread the most."""
    n = len(points)
    mx = sum(p[0] for p in points) / n
    my = sum(p[1] for p in points) / n
    sxx = sum((p[0] - mx) ** 2 for p in points)
    syy = sum((p[1] - my) ** 2 for p in points)
    sxy = sum((p[0] - mx) * (p[1] - my) for p in points)
    angle = 0.5 * math.atan2(2 * sxy, sxx - syy)
    return (math.cos(angle), math.sin(angle))


def compass(dx: float, dy: float) -> str:
    angle = (math.degrees(math.atan2(dx, dy)) + 360) % 360
    return ["north", "east", "south", "west"][int(((angle + 45) % 360) // 90)]


# ---------------------------------------------------------------- tags

def parse_levels(value: str | None) -> set[float]:
    if not value:
        return set()
    levels: set[float] = set()
    for part in value.replace(",", ";").split(";"):
        part = part.strip()
        m = re.fullmatch(r"(-?\d+(?:\.\d+)?)-(-?\d+(?:\.\d+)?)", part)
        try:
            if m:
                lo, hi = sorted((float(m.group(1)), float(m.group(2))))
                levels.update(x / 2 for x in range(int(lo * 2), int(hi * 2) + 1))
            elif part:
                levels.add(float(part))
        except ValueError:
            pass
    return levels


def levels_compatible(a: set[float], b: set[float]) -> bool:
    return not a or not b or bool(a & b)


def normalize_line(ref: str) -> str | None:
    ref = ref.replace(" ", "").upper()
    return ref if LINE_RE.match(ref) else None


def line_sort_key(name: str):
    order = {"S": 0, "U": 1, "R": 2, "F": 3}
    m = re.match(r"([A-Z]+)(\d+)([A-Z]?)", name)
    if not m:
        return (9, 0, name)
    return (order.get(m.group(1)[0], 9), int(m.group(2)), m.group(3))


def split_refs(value: str | None) -> list[str]:
    if not value:
        return []
    return [r.strip() for r in re.split(r"[;,/]", value) if r.strip()]


def clean_station_name(name: str) -> str:
    """ "Berlin, U Alexanderplatz (U5)" -> "U Alexanderplatz" """
    name = re.sub(r"^(Berlin|Potsdam)\s*,\s*", "", name)
    name = re.sub(r",\s*Bahnhof$", "", name)  # "Berlin Ostkreuz, Bahnhof" -> "Berlin Ostkreuz"
    name = re.sub(r"^Berlin[ -](?=[A-ZÄÖÜ])", "", name)  # -> "Ostkreuz", "Berlin-Spandau" -> "Spandau"
    name = re.sub(r"\s*\((Berlin|Bln)\)", "", name)
    name = re.sub(r"\s*\(((S|U|RE|RB)\s?\d+[A-Z]?[,/ ]*)+\)\s*$", "", name)
    name = re.sub(r",?\s*Bahnsteig.*$", "", name, flags=re.I)
    name = re.sub(r"\s*(Gleis|Gl\.)\s*[\d/;\s]+$", "", name, flags=re.I)
    return name.strip()


def station_key(name: str) -> str:
    """The station part of a name, for grouping: "S+U Alexanderplatz Bhf" -> "alexanderplatz"."""
    key = clean_station_name(name).lower()
    key = re.sub(r"\(.*?\)", "", key)
    key = re.sub(r",\s*(bahnhof|bhf)\.?$", "", key.strip())   # "Berlin Ostkreuz, Bahnhof"
    key = re.sub(r"^berlin[- ]", "", key.strip())               # "Berlin-Spandau" -> "spandau"
    key = re.sub(r"^(s\+u|s|u)\s+", "", key.strip())
    key = re.sub(r"\s+(bhf|bahnhof|hbf)\.?$", "", key)
    return key.replace("str.", "straße").replace("strasse", "straße").strip()


# ---------------------------------------------------------------- download

def overpass_query() -> str:
    s, w, n, e = BBOX
    bbox = f"{s},{w},{n},{e}"
    return f"""
[out:json][timeout:900][maxsize:1073741824];
relation["type"="route"]["route"~"^(subway|train|light_rail)$"]({bbox})->.routes;
.routes out body;
node(r.routes)({bbox})->.stops;
.stops out body;
(
  way(r.routes)["public_transport"="platform"]({bbox});
  relation(r.routes)["public_transport"="platform"]({bbox});
  way(around.stops:10)["railway"="platform"];
  relation(around.stops:10)["railway"="platform"];
  way["public_transport"="platform"]["subway"="yes"]({bbox});
  way["public_transport"="platform"]["light_rail"="yes"]({bbox});
  way["public_transport"="platform"]["train"="yes"]({bbox});
)->.pw;
.pw out body geom;
(
  relation(bw.pw)["public_transport"="stop_area"];
  relation(bn.stops)["public_transport"="stop_area"];
);
out body;
(
  way(around.pw:12)["highway"="steps"];
  way(around.pw:12)["conveying"];
  way(around.pw:12)["highway"="elevator"];
  node(around.pw:12)["highway"="elevator"];
)->.access;
.access out tags geom;
node(around.pw:200)["railway"~"^(subway_entrance|train_station_entrance)$"];
out body;
"""


def http(url: str, *, data: bytes | None = None, headers: dict | None = None, timeout: int = 960) -> bytes:
    request = urllib.request.Request(url, data=data, headers={"User-Agent": USER_AGENT, **(headers or {})})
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
            print(f"All servers busy; waiting {RETRY_PAUSE_S} s …", flush=True)
            time.sleep(RETRY_PAUSE_S)
    raise RuntimeError("All Overpass endpoints failed:\n" + "\n".join(errors[-len(OVERPASS_ENDPOINTS):]))


def fetch_fasta() -> list[dict] | None:
    client_id, api_key = os.environ.get("DB_CLIENT_ID"), os.environ.get("DB_API_KEY")
    if not client_id or not api_key:
        print("DB_CLIENT_ID / DB_API_KEY not set: skipping Deutsche Bahn FaSta.")
        return None
    s, w, n, e = BBOX
    query = urllib.parse.urlencode({"type": "ELEVATOR,ESCALATOR", "area": f"{w},{s},{e},{n}"})
    try:
        data = http(f"{FASTA_URL}?{query}", headers={
            "DB-Client-Id": client_id, "DB-Api-Key": api_key, "Accept": "application/json",
        }, timeout=120)
        facilities = json.loads(data)
        print(f"Deutsche Bahn FaSta: {len(facilities)} lifts and escalators.")
        return facilities
    except Exception as error:  # noqa: BLE001 - DB data is optional
        print(f"::warning::Deutsche Bahn FaSta request failed, continuing without it: {error}")
        return None


# ---------------------------------------------------------------- model

def relation_geometry(relation: dict) -> list[dict]:
    """The outline of a multipolygon platform: its outer ways joined end to end."""
    pieces = [list(m["geometry"]) for m in relation.get("members", [])
              if m["type"] == "way" and m.get("role", "outer") in ("outer", "") and m.get("geometry")]
    if not pieces:
        return []
    ring = pieces.pop(0)
    same = lambda a, b: abs(a["lat"] - b["lat"]) < 1e-7 and abs(a["lon"] - b["lon"]) < 1e-7
    while pieces:
        for i, piece in enumerate(pieces):
            if same(piece[0], ring[-1]):
                ring += piece[1:]
            elif same(piece[-1], ring[-1]):
                ring += list(reversed(piece))[1:]
            else:
                continue
            pieces.pop(i)
            break
        else:
            ring += pieces.pop(0)  # not joined up: good enough for the platform's extent
    return ring


class Platform:
    def __init__(self, way: dict):
        # "w123" for a way, "r123" for a multipolygon relation.
        self.id = f"{way['type'][0]}{way['id']}"
        self.tags = way.get("tags", {})
        coords = [(g["lat"], g["lon"]) for g in way["geometry"] if g]
        self.latlon = coords
        lat0 = sum(c[0] for c in coords) / len(coords)
        lon0 = sum(c[1] for c in coords) / len(coords)
        self.frame = Frame(lat0, lon0)
        self.points = [self.frame.xy(*c) for c in coords]
        # Overpass "out geom" gives coordinates but not always node ids: a closed way repeats its first point.
        nodes = way.get("nodes")
        first, last = coords[0], coords[-1]
        self.closed = len(coords) > 3 and (nodes[0] == nodes[-1] if nodes else
                                           abs(first[0] - last[0]) < 1e-7 and abs(first[1] - last[1]) < 1e-7)
        self.axis = principal_axis(self.points)
        ts = [self.project(p) for p in self.points]
        self.tmin, self.tmax = min(ts), max(ts)
        self.levels = parse_levels(self.tags.get("level"))
        self.refs = split_refs(self.tags.get("local_ref") or self.tags.get("ref"))
        self.lines: set[str] = set()
        self.neighbours: set[str] = set()
        self.station_id: str | None = None
        self.station_name: str | None = None
        self.exits: list[dict] = []
        self.reversed = False

    @property
    def length(self) -> float:
        return self.tmax - self.tmin

    @property
    def center(self) -> tuple[float, float]:
        return self.frame.latlon(0.0, 0.0)

    def project(self, p) -> float:
        return p[0] * self.axis[0] + p[1] * self.axis[1]

    def end(self, which: int) -> tuple[float, float]:
        t = self.tmin if which == 0 else self.tmax
        return self.frame.latlon(t * self.axis[0], t * self.axis[1])

    def fraction(self, latlon) -> float:
        t = self.project(self.frame.xy(*latlon))
        return min(1.0, max(0.0, (t - self.tmin) / self.length))

    def outline_distance(self, latlon) -> float:
        p = self.frame.xy(*latlon)
        segments = zip(self.points, self.points[1:])
        return min(point_segment_distance(p, a, b) for a, b in segments)

    def touches(self, latlon) -> bool:
        p = self.frame.xy(*latlon)
        if abs(p[0]) > 600 or abs(p[1]) > 600:
            return False
        if self.closed:
            return point_in_polygon(p, self.points) or self.outline_distance(latlon) <= TOUCH_TOLERANCE_M
        return self.outline_distance(latlon) <= LINE_TOLERANCE_M

    def direction_name(self, latlon) -> str:
        x, y = self.frame.xy(*latlon)
        return compass(x, y)


def access_points(element: dict) -> tuple[str, list[tuple[float, float]], set[float]] | None:
    tags = element.get("tags", {})
    levels = parse_levels(tags.get("level"))
    if element["type"] == "node":
        if tags.get("highway") != "elevator":
            return None
        return "elevator", [(element["lat"], element["lon"])], levels
    geometry = [(g["lat"], g["lon"]) for g in element.get("geometry", []) if g]
    if len(geometry) < 2:
        return None
    if tags.get("highway") == "elevator":
        lat = sum(c[0] for c in geometry) / len(geometry)
        lon = sum(c[1] for c in geometry) / len(geometry)
        return "elevator", [(lat, lon)], levels
    if tags.get("conveying") and tags.get("conveying") != "no":
        return "escalator", [geometry[0], geometry[-1]], levels
    if tags.get("highway") == "steps":
        return "stairs", [geometry[0], geometry[-1]], levels
    return None


KIND_RANK = {"escalator": 2, "stairs": 1, "ramp": 0}


def escalator_run(element: dict, ends: list, on_platform: list[int], levels: set[float],
                  platform_levels: set[float]) -> tuple[str | None, str | None]:
    """Whether an escalator takes you off the platform ("leaving") or only brings people to it
    ("arriving"), and whether one leaves the platform upwards or downwards there. None when
    OpenStreetMap doesn't say, or contradicts itself.

    conveying=forward runs along the way as it is drawn, backward against it, so it matters which end
    of the way lies on the platform (`on_platform`, indices into `ends`)."""
    tags = element.get("tags", {})
    conveying = tags.get("conveying")
    slope = str(tags.get("incline") or "")
    climbs = True if slope == "up" or re.match(r"\+?\d", slope) else False if slope == "down" or slope.startswith("-") else None
    exit_up = None
    if levels and platform_levels:
        above, below = max(levels) > max(platform_levels), min(levels) < min(platform_levels)
        if above != below:
            exit_up = above
    starts_here = None
    if len(on_platform) == 1 and len(ends) == 2:
        starts_here = on_platform[0] == 0
    if climbs is not None and exit_up is not None:
        by_level = climbs == exit_up  # drawn upwards from a platform one leaves upwards
        if starts_here is not None and starts_here != by_level:
            starts_here = None
        else:
            starts_here = by_level
    if exit_up is None and climbs is not None and starts_here is not None:
        exit_up = climbs == starts_here
    way = None if exit_up is None else "up" if exit_up else "down"
    if conveying not in ("forward", "backward") or starts_here is None:
        return None, way
    return ("leaving" if (conveying == "forward") == starts_here else "arriving"), way


def settle_escalators(item: dict) -> None:
    """The kind of a merged exit, by what is of use to someone leaving the platform: next to stairs, an
    escalator that only brings people down to it doesn't make it an escalator."""
    runs = item.pop("runs", [])
    kinds = item.pop("kinds")
    ways = {way for _, way in runs if way}
    if len(ways) == 1 and "escalator" in kinds:
        item["leavesBy"] = ways.pop()
    known = [run for run, _ in runs]
    if "leaving" in known:
        item["escalator"] = "leaving"
    elif known and all(run == "arriving" for run in known):
        item["escalator"] = "arriving"
        if "stairs" in kinds:
            item["kind"] = "stairs"
        elif "ramp" in kinds:
            item["kind"] = "ramp"


def diagnose_unplaced(routes, node_by_id, node_platform, near, candidates, is_rail_platform) -> None:
    """Prints why U-Bahn stops did not land on a platform outline, so gaps in the data can be fixed."""
    seen: dict[str, list[str]] = {}
    for route in routes:
        if route.get("tags", {}).get("route") != "subway":
            continue
        line = route["tags"].get("ref", "?")
        for member in route.get("members", []):
            if member["type"] != "node" or member["ref"] in node_platform:
                continue
            node = node_by_id.get(member["ref"])
            if not node or "lat" not in node:
                continue
            name = node.get("tags", {}).get("name", "(no name)")
            point = (node["lat"], node["lon"])
            levels = parse_levels(node.get("tags", {}).get("level"))
            nearest = None
            for platform in near(*point):
                d = platform.outline_distance(point)
                if nearest is None or d < nearest[0]:
                    nearest = (d, platform, levels_compatible(levels, platform.levels))
            if nearest:
                d, platform, ok = nearest
                why = (f"nearest platform outline {d:.0f} m away (limit {STOP_TO_PLATFORM_M:.0f} m), "
                       f"{platform.length:.0f} m long, levels {sorted(platform.levels) or '-'} vs stop {sorted(levels) or '-'}"
                       f"{'' if ok else ', LEVELS DIFFER'}")
            else:
                short = 0
                for element in candidates:
                    if not is_rail_platform(element):
                        continue
                    geometry = element.get("geometry") or []
                    if geometry and min(abs(g["lat"] - point[0]) + abs(g["lon"] - point[1]) for g in geometry) < 0.0006:
                        short += 1
                why = f"no platform outline within ~1 km grid cell; {short} rail platform(s) within ~60 m dropped (too short or no geometry)"
            seen.setdefault(f"{name} ({line})", []).append(why)
    print(f"DIAGNOSE: {len(seen)} U-Bahn stop(s) not placed on a platform", flush=True)
    for key in sorted(seen):
        print(f"DIAGNOSE: {key}: {seen[key][0]}", flush=True)


def diagnose_no_exits(platforms, ways, nodes) -> None:
    """Prints, for U-Bahn platforms that end up without exits, which condition stopped the stairs,
    escalators and lifts nearby from counting, so the importer can be fixed where OpenStreetMap is fine."""
    found = []
    for element in list(ways.values()) + nodes:
        access = access_points(element)
        if access:
            found.append((element, *access))
    lines_out = 0
    for platform in platforms.values():
        if platform.exits or not any(line.startswith("U") for line in platform.lines):
            continue
        near = level_ok = touching = 0
        for element, kind, ends, levels in found:
            if min(platform.outline_distance(point) for point in ends) > 15:
                continue
            near += 1
            if not levels_compatible(levels, platform.levels):
                continue
            level_ok += 1
            if any(platform.touches(point) for point in ends):
                touching += 1
        name = platform.station_name or "(no station name)"
        print(f"DIAGNOSE-NOEXITS: {name} {sorted(platform.lines)} {platform.id}: {platform.length:.0f} m, "
              f"levels {sorted(platform.levels) or '-'}; access ways within 15 m: {near}, same level: {level_ok}, touching: {touching}",
              flush=True)
        lines_out += 1
    print(f"DIAGNOSE-NOEXITS: {lines_out} U-Bahn platform(s) without exits", flush=True)


def build(osm: dict, fasta: list[dict] | None = None, manual: list[dict] | None = None) -> list[dict]:
    elements = osm.get("elements", [])
    routes = [e for e in elements if e["type"] == "relation" and e.get("tags", {}).get("type") == "route"]
    stop_areas = [e for e in elements if e["type"] == "relation" and e.get("tags", {}).get("public_transport") == "stop_area"]
    ways = {e["id"]: e for e in elements if e["type"] == "way"}
    nodes = [e for e in elements if e["type"] == "node"]

    # Platforms that rail routes name directly.
    route_platforms = {f"{m['type'][0]}{m['ref']}" for r in routes for m in r.get("members", [])
                       if m["type"] in ("way", "relation") and m.get("role", "").startswith("platform")}

    def is_rail_platform(element: dict) -> bool:
        tags = element.get("tags", {})
        if tags.get("public_transport") != "platform" and tags.get("railway") != "platform":
            return False
        if f"{element['type'][0]}{element['id']}" in route_platforms:
            return True
        if any(tags.get(mode) == "yes" for mode in ("train", "subway", "light_rail")):
            return True
        # Street-level tram and bus stops, e.g. under the S-Bahn viaduct at Alexanderplatz.
        return not (tags.get("tram") == "yes" or tags.get("bus") == "yes" or tags.get("highway") == "platform")

    platforms: dict[str, Platform] = {}
    candidates = list(ways.values()) + [e for e in elements if e["type"] == "relation"]
    for element in candidates:
        if not is_rail_platform(element):
            continue
        if element["type"] == "relation":
            element = {**element, "geometry": relation_geometry(element)}
        if len(element.get("geometry", [])) >= 2:
            platform = Platform(element)
            if platform.length >= MIN_PLATFORM_LENGTH_M:
                platforms[platform.id] = platform

    # Each stop node of a route (stop position or platform point) belongs to the platform it
    # lies on or right beside, so routes that list only nodes still reach their platforms.
    node_by_id = {n["id"]: n for n in nodes}
    route_node_ids = {m["ref"] for r in routes for m in r.get("members", []) if m["type"] == "node"}
    grid: dict[tuple[int, int], list[Platform]] = defaultdict(list)
    for platform in platforms.values():
        lat, lon = platform.center
        grid[(int(lat * 100), int(lon * 100))].append(platform)

    def near(lat: float, lon: float):
        cell = (int(lat * 100), int(lon * 100))
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                yield from grid.get((cell[0] + dy, cell[1] + dx), [])

    node_platform: dict[int, str] = {}
    for nid in route_node_ids:
        node = node_by_id.get(nid)
        if not node or "lat" not in node:
            continue
        point = (node["lat"], node["lon"])
        levels = parse_levels(node.get("tags", {}).get("level"))
        best = None
        for platform in near(*point):
            if not levels_compatible(levels, platform.levels):
                continue
            p = platform.frame.xy(*point)
            if abs(p[0]) > 400 or abs(p[1]) > 400:
                continue
            d = 0.0 if platform.closed and point_in_polygon(p, platform.points) else platform.outline_distance(point)
            if d <= STOP_TO_PLATFORM_M and (best is None or d < best[0]):
                best = (d, platform.id)
        if best:
            node_platform[nid] = best[1]

    diagnose_unplaced(routes, node_by_id, node_platform, near, candidates, is_rail_platform)

    # Lines and neighbouring platforms, from the ordered members of each route.
    route_counts: dict[str, int] = defaultdict(int)
    for route in routes:
        line = normalize_line(route["tags"].get("ref", ""))
        if not line:
            continue
        route_counts[route["tags"].get("route", "?")] += 1
        ordered: list[str] = []
        for member in route.get("members", []):
            wid = None
            if member["type"] in ("way", "relation") and member.get("role", "").startswith("platform"):
                wid = f"{member['type'][0]}{member['ref']}"
            elif member["type"] == "node":
                wid = node_platform.get(member["ref"])
            if wid in platforms and (not ordered or ordered[-1] != wid):
                ordered.append(wid)
        for i, wid in enumerate(ordered):
            platforms[wid].lines.add(line)
            for j in (i - 1, i + 1):
                if 0 <= j < len(ordered) and ordered[j] != wid:
                    platforms[wid].neighbours.add(ordered[j])
    print(f"Routes: {dict(route_counts)}; platform outlines: {len(platforms)}; "
          f"route stops placed on platforms: {len(node_platform)} of {len(route_node_ids)}", flush=True)

    for area in stop_areas:
        name = area.get("tags", {}).get("name")
        for member in area.get("members", []):
            if member["type"] == "node":
                wid = node_platform.get(member["ref"])
            else:
                wid = f"{member['type'][0]}{member['ref']}"
            if wid in platforms and platforms[wid].station_name is None:
                platform = platforms[wid]
                platform.station_id = f"osm-r{area['id']}"
                if name:
                    platform.station_name = clean_station_name(name)

    platforms = {wid: p for wid, p in platforms.items() if p.lines}
    stop_names: dict[str, str] = {}
    for nid, wid in node_platform.items():
        name = node_by_id[nid].get("tags", {}).get("name")
        if name:
            stop_names.setdefault(wid, name)
    for platform in platforms.values():
        if not platform.station_name:
            platform.station_name = (clean_station_name(platform.tags.get("name", ""))
                                     or clean_station_name(stop_names.get(platform.id, "")) or None)
        if not platform.station_id:
            platform.station_id = f"osm-{platform.id}"

    # Stairs, escalators and lifts whose foot lies on a platform.
    raw: dict[int, list[dict]] = defaultdict(list)
    for element in list(ways.values()) + nodes:
        found = access_points(element)
        if not found:
            continue
        kind, ends, levels = found
        for platform in near(*ends[0]):
            if platform.id not in platforms or not levels_compatible(levels, platform.levels):
                continue
            on_platform = [i for i, p in enumerate(ends) if platform.touches(p)]
            touching = [ends[i] for i in on_platform]
            if not touching:
                continue
            # A flight that reaches another level leaves the platform, even when, seen from above,
            # both its ends lie within the outline (stairs straight down from an elevated platform).
            leaves_level = bool(levels) and bool(platform.levels) and bool(levels - platform.levels)
            if len(ends) == 2 and len(touching) == 2 and kind != "elevator" and not leaves_level:
                continue  # both ends on the platform: a short flight within it, not a way off it
            if len(touching) == 2:
                foot = ((touching[0][0] + touching[1][0]) / 2, (touching[0][1] + touching[1][1]) / 2)
            else:
                foot = touching[0]
            raw[platform.id].append({
                "kind": kind,
                "coordinate": foot,
                "position": platform.fraction(foot),
                "osm": f"{element['type'][0]}{element['id']}",
                "source": "OpenStreetMap",
                **({"runs": [escalator_run(element, ends, on_platform, levels, platform.levels)]} if kind == "escalator" else {}),
            })

    # Deutsche Bahn lifts and escalators that OpenStreetMap is missing.
    for facility in fasta or []:
        try:
            point = (float(facility["geocoordY"]), float(facility["geocoordX"]))
        except (KeyError, TypeError, ValueError):
            continue
        kind = {"ELEVATOR": "elevator", "ESCALATOR": "escalator"}.get(str(facility.get("type")))
        if not kind:
            continue
        tracks = set(re.findall(r"\d+", (re.search(r"Gleis[e]?\s*([\d\s/,;und-]+)", facility.get("description") or "") or [None, ""])[1]))
        for platform in near(*point):
            if platform.id not in platforms or not any(line.startswith(("S", "R", "F")) for line in platform.lines):
                continue
            if not platform.touches(point):
                continue
            if tracks and platform.refs and not tracks & set(platform.refs):
                continue
            if any(e["kind"] == kind and distance_m(e["coordinate"], point) < 12 for e in raw[platform.id]):
                continue
            raw[platform.id].append({
                "kind": kind,
                "coordinate": point,
                "position": platform.fraction(point),
                "osm": f"db{facility.get('equipmentnumber', '')}",
                "source": "Deutsche Bahn",
                **({"runs": [(None, None)]} if kind == "escalator" else {}),
            })

    # Platforms still without any exit: stairs that end a little short of the outline, or that carry
    # the level of the floor above, are taken in as a second try (and marked as nearby).
    near_found = []
    for element in list(ways.values()) + nodes:
        access = access_points(element)
        if access:
            near_found.append((element, *access))
    for platform in platforms.values():
        if raw[platform.id] or not any(line.startswith(("U", "S")) for line in platform.lines):
            continue
        for element, kind, ends, levels in near_found:
            distances = [platform.outline_distance(point) for point in ends]
            inside = [point for point in ends if platform.touches(point)]
            closest = min(range(len(ends)), key=lambda i: distances[i])
            if not inside and distances[closest] > NEARBY_FOOT_M:
                continue
            if levels and platform.levels and min(abs(a - b) for a in levels for b in platform.levels) > 1:
                continue
            foot = inside[0] if inside else ends[closest]
            raw[platform.id].append({
                "kind": kind,
                "coordinate": foot,
                "position": platform.fraction(foot),
                "osm": f"{element['type'][0]}{element['id']}",
                "source": "OpenStreetMap (nearby)",
                **({"runs": [escalator_run(element, ends, [closest], levels, platform.levels)]} if kind == "escalator" else {}),
            })

    # Merge stairs and escalators side by side into one exit; lifts stay separate.
    for platform in platforms.values():
        items = sorted(raw[platform.id], key=lambda e: e["position"])
        merged: list[dict] = []
        for item in items:
            previous = next((m for m in reversed(merged) if (m["kind"] == "elevator") == (item["kind"] == "elevator")), None)
            if previous and abs(previous["position"] - item["position"]) * platform.length < MERGE_DISTANCE_M:
                if KIND_RANK.get(item["kind"], 0) > KIND_RANK.get(previous["kind"], 0):
                    previous["kind"] = item["kind"]
                previous["ids"].append(item["osm"])
                previous["sources"].add(item["source"])
                previous["kinds"].add(item["kind"])
                previous["runs"] = previous.get("runs", []) + item.get("runs", [])
                continue
            merged.append({**item, "ids": [item["osm"]], "sources": {item["source"]}, "kinds": {item["kind"]}})
        for item in merged:
            settle_escalators(item)
        platform.exits = merged

    diagnose_no_exits(platforms, ways, nodes)

    # Point position 1 of each platform at a neighbouring station, so "towards X" reads well.
    for platform in platforms.values():
        best = None
        for wid in platform.neighbours:
            other = platforms.get(wid)
            if other is None or station_key(other.station_name or "") == station_key(platform.station_name or ""):
                continue
            c = other.center
            score = distance_m(c, platform.end(0)) - distance_m(c, platform.end(1))
            if best is None or abs(score) > abs(best[0]):
                best = (score, other)
        if best and best[0] < 0:
            platform.reversed = True
        platform.towards = best[1].station_name if best else None

    # Street entrances: each one is credited to the nearest exit of each platform.
    entrances = [n for n in nodes if n.get("tags", {}).get("railway") in ("subway_entrance", "train_station_entrance")]
    for platform in platforms.values():
        if not platform.exits:
            continue
        for entrance in entrances:
            label = entrance["tags"].get("name") or entrance["tags"].get("description")
            if not label or station_key(label) == station_key(platform.station_name or ""):
                continue  # an entrance named after the station says nothing about where it leads
            point = (entrance["lat"], entrance["lon"])
            nearest = min(ways_off(platform), key=lambda e: distance_m(e["coordinate"], point))
            if distance_m(nearest["coordinate"], point) <= ENTRANCE_RADIUS_M:
                nearest.setdefault("leadsTo", [])
                if label not in nearest["leadsTo"]:
                    nearest["leadsTo"].append(label)

    # Transfers: the exit closest to another platform of the same station leads to its lines.
    by_station: dict[str, list[Platform]] = defaultdict(list)
    for platform in platforms.values():
        by_station[station_key(platform.station_name or "") or platform.station_id].append(platform)
    for group in by_station.values():
        for platform in group:
            if not platform.exits:
                continue
            for other in group:
                extra = sorted(other.lines - platform.lines, key=line_sort_key)
                if other is platform or not extra:
                    continue
                nearest = min(ways_off(platform), key=lambda e: other.outline_distance(e["coordinate"]))
                if other.outline_distance(nearest["coordinate"]) <= TRANSFER_RADIUS_M:
                    transfers = nearest.setdefault("transfers", [])
                    transfers.extend(line for line in extra if line not in transfers)

    door_sides = door_sides_of(routes, node_by_id, node_platform, platforms)

    # Output, in the app's PlatformExitInfo format.
    result = []
    for platform in sorted(platforms.values(), key=lambda p: (p.station_name or "", sorted(p.lines))):
        if not platform.exits or not platform.station_name:
            continue
        ends = [platform.end(0), platform.end(1)]
        if platform.reversed:
            ends.reverse()
        exits = []
        for item in platform.exits:
            position = 1 - item["position"] if platform.reversed else item["position"]
            exits.append({
                "id": "osm-" + "-".join(item["ids"]),
                "name": exit_name(platform, item, position),
                "position": round(position, 3),
                "kind": item["kind"],
                "leadsTo": item.get("leadsTo", []),
                "transfers": sorted(item.get("transfers", []), key=line_sort_key),
                "coordinate": coordinate(item["coordinate"]),
                "source": ", ".join(sorted(item["sources"], reverse=True)),
                **{key: item[key] for key in ("escalator", "leavesBy") if key in item},
            })
        exits.sort(key=lambda e: e["position"])
        sources = sorted({s for e in platform.exits for s in e["sources"]}, reverse=True)
        result.append({
            "id": f"osm-{platform.id}",
            "stationId": platform.station_id,
            "stationName": platform.station_name,
            "lines": sorted(platform.lines, key=line_sort_key),
            "towardsStopName": platform.towards or "",
            "ends": [coordinate(e) for e in ends],
            "center": coordinate(platform.center),
            "platformRefs": platform.refs,
            "lengthMeters": round(platform.length),
            "verified": False,
            "source": ", ".join(sources),
            "exits": exits,
            **({"doorSide": door_sides[platform.id]} if door_sides.get(platform.id) else {}),
        })

    if manual:
        overrides = {entry["id"]: entry for entry in manual}
        result = [overrides.pop(entry["id"], entry) for entry in result] + list(overrides.values())
    return result


def door_sides_of(routes: list[dict], node_by_id: dict, node_platform: dict, platforms: dict) -> dict[str, dict[str, str]]:
    """Which side the doors open at each platform, for trains running towards its position-1 end
    ("towards") and the other way ("away"): the side of the track the platform lies on, seen in the
    direction of travel. Taken from the stop positions of the routes, which sit on the track."""
    votes: dict[str, dict[str, dict[str, int]]] = defaultdict(lambda: defaultdict(lambda: defaultdict(int)))
    for route in routes:
        stops = []
        for member in route.get("members", []):
            if member["type"] != "node" or not member.get("role", "").startswith("stop"):
                continue
            node = node_by_id.get(member["ref"])
            wid = node_platform.get(member["ref"])
            if node and "lat" in node and wid in platforms and (not stops or stops[-1][1] != wid):
                stops.append(((node["lat"], node["lon"]), wid))
        for i, (point, wid) in enumerate(stops):
            if i + 1 < len(stops):
                heading = (point, platforms[stops[i + 1][1]].center)
            elif i > 0:
                heading = (platforms[stops[i - 1][1]].center, point)
            else:
                continue
            platform = platforms[wid]
            ends = [platform.end(0), platform.end(1)]
            if platform.reversed:
                ends.reverse()

            def metres(a, b):
                return ((b[1] - a[1]) * 111320 * math.cos(math.radians(a[0])), (b[0] - a[0]) * 110540)

            dx, dy = metres(*heading)
            ox, oy = metres(point, platform.center)
            ax, ay = metres(ends[0], ends[1])
            length = math.hypot(ax, ay) or 1
            # Only the offset across the platform counts; along it says nothing about the side.
            across = (ox * -ay + oy * ax) / length
            if abs(across) < 1.5 or math.hypot(dx, dy) < 50:
                continue
            cross = dx * oy - dy * ox
            direction = "towards" if dx * ax + dy * ay > 0 else "away"
            votes[wid][direction]["left" if cross > 0 else "right"] += 1
    result: dict[str, dict[str, str]] = {}
    for wid, by_direction in votes.items():
        sides = {}
        for direction, counts in by_direction.items():
            left, right = counts.get("left", 0), counts.get("right", 0)
            if max(left, right) >= 1 and min(left, right) == 0:
                sides[direction] = "left" if left else "right"
        if sides:
            result[wid] = sides
    return result


def is_way_off(item: dict) -> bool:
    """Not an escalator that only brings people to the platform."""
    return item["kind"] != "escalator" or item.get("escalator") != "arriving"


def ways_off(platform: Platform) -> list[dict]:
    return [e for e in platform.exits if is_way_off(e)] or platform.exits


def exit_name(platform: Platform, item: dict, position: float) -> str:
    kind = {"stairs": "Stairs", "escalator": "Escalator", "elevator": "Lift", "ramp": "Ramp"}[item["kind"]]
    if item["kind"] == "escalator" and item.get("escalator") and item.get("leavesBy"):
        if is_way_off(item):
            kind = f"Escalator {item['leavesBy']}"
        else:
            kind = f"Escalator {'down' if item['leavesBy'] == 'up' else 'up'} only"
    if item.get("leadsTo"):
        return f"{kind} to {item['leadsTo'][0]}"
    if 0.38 <= position <= 0.62:
        return f"{kind}, middle"
    side = platform.direction_name(item["coordinate"])
    if position < 0.15 or position > 0.85:
        return f"{kind}, {side} end"
    return f"{kind}, {side} part"


def coordinate(latlon) -> dict:
    return {"latitude": round(latlon[0], 6), "longitude": round(latlon[1], 6)}


# ---------------------------------------------------------------- main

def importer_version() -> str:
    """Changes with the importer and with the hand corrections, so editing either rebuilds the data."""
    digest = hashlib.sha256(Path(__file__).read_bytes())
    if MANUAL.exists():
        digest.update(MANUAL.read_bytes())
    return digest.hexdigest()[:12]


def is_fresh(max_age_days: float) -> bool:
    try:
        current = json.loads(OUTPUT.read_text())
    except (OSError, ValueError):
        return False
    if not isinstance(current, dict) or current.get("importerVersion") != importer_version():
        return False
    generated = dt.datetime.fromisoformat(current["generatedAt"].replace("Z", "+00:00"))
    return dt.datetime.now(dt.timezone.utc) - generated < dt.timedelta(days=max_age_days)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--force", action="store_true", help="refresh even if the data is recent")
    parser.add_argument("--max-age-days", type=float, default=7)
    parser.add_argument("--osm", type=Path, help="use a saved Overpass answer instead of downloading")
    parser.add_argument("--save-osm", type=Path, help="keep the downloaded Overpass answer here")
    parser.add_argument("--output", type=Path, default=OUTPUT)
    args = parser.parse_args()

    if not args.force and not args.osm and args.output == OUTPUT and is_fresh(args.max_age_days):
        print(f"{OUTPUT.relative_to(ROOT)} is up to date.")
        return 0

    osm = json.loads(args.osm.read_text()) if args.osm else fetch_osm()
    if args.save_osm:
        args.save_osm.write_text(json.dumps(osm))
    fasta = fetch_fasta()
    manual = json.loads(MANUAL.read_text()) if MANUAL.exists() else []
    platforms = build(osm, fasta, manual)

    previous_count = 0
    try:
        previous = json.loads(args.output.read_text())
        previous_count = len(previous["platforms"] if isinstance(previous, dict) else previous)
    except (OSError, ValueError, KeyError):
        pass
    if previous_count > 50 and len(platforms) < previous_count / 2:
        print(f"::error::Only {len(platforms)} platforms (was {previous_count}); keeping the old file.")
        return 1

    sources = ["OpenStreetMap"] + (["Deutsche Bahn FaSta"] if fasta else [])
    document = {
        "generatedAt": dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z"),
        "importerVersion": importer_version(),
        "sources": sources,
        "attribution": "Platform data © OpenStreetMap contributors (ODbL)"
                       + ("; lifts and escalators: Deutsche Bahn AG (CC BY 4.0)" if fasta else ""),
        "platforms": platforms,
    }
    args.output.write_text(json.dumps(document, ensure_ascii=False, indent=1) + "\n")

    exits = sum(len(p["exits"]) for p in platforms)
    stations = len({p["stationName"] for p in platforms})
    lines = sorted({l for p in platforms for l in p["lines"]}, key=line_sort_key)
    summary = (f"Wrote {len(platforms)} platforms at {stations} stations with {exits} exits "
               f"({', '.join(sources)}). Lines: {' '.join(lines)}")
    print(summary)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as handle:
            handle.write(f"## Platform exits\n{summary}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
