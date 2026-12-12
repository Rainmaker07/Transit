#!/usr/bin/env python3
"""Builds App/Resources/stop_positions.json: where buses and trams stop at each stop in Berlin.

Many stops have several stopping points, one per direction or per group of lines, often signed
with a letter or number ("A", "B", "1"). For every stopping point this keeps its position, its sign
(OpenStreetMap local_ref, else ref), the lines that call there and, per line, the next stop, so the
app can tell which point a bus leaves from in which direction.

  python3 scripts/network/import_stop_positions.py            # refresh if older than 30 days
  python3 scripts/network/import_stop_positions.py --force
  python3 scripts/network/import_stop_positions.py --osm saved.json

Data © OpenStreetMap contributors, ODbL. Standard library only.
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import import_network as net  # noqa: E402  (shares the download and name rules)

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / "App" / "Resources" / "stop_positions.json"
BBOX = (52.30, 12.95, 52.70, 13.80)
LINE_RE = re.compile(r"^([A-Z]{0,3}\d{1,3}[A-Z]?)$")


def overpass_query() -> str:
    s, w, n, e = BBOX
    bbox = f"{s},{w},{n},{e}"
    return f"""
[out:json][timeout:600];
relation["type"="route"]["route"~"^(bus|tram|trolleybus)$"]({bbox})->.routes;
.routes out body;
(
  node(r.routes:"platform");
  node(r.routes:"platform_entry_only");
  node(r.routes:"platform_exit_only");
  node(r.routes:"stop");
  node(r.routes:"stop_entry_only");
  node(r.routes:"stop_exit_only");
)->.nodes;
.nodes out body;
(
  way(r.routes:"platform");
  way(r.routes:"platform_entry_only");
  way(r.routes:"platform_exit_only");
)->.ways;
.ways out tags center;
"""


def label_of(tags: dict) -> str | None:
    """The sign at the stopping point: local_ref, else a short ref that isn't a stop number."""
    for key in ("local_ref", "ref"):
        value = (tags.get(key) or "").strip()
        if value and len(value) <= 4 and not value.isdigit() or (value.isdigit() and len(value) <= 2):
            return value
    return None


def build(osm: dict) -> dict:
    elements = osm.get("elements", [])
    points: dict[tuple[str, int], dict] = {}
    for e in elements:
        if e.get("type") not in ("node", "way"):
            continue
        tags = e.get("tags", {})
        lat = e.get("lat") or (e.get("center") or {}).get("lat")
        lon = e.get("lon") or (e.get("center") or {}).get("lon")
        if lat is None or lon is None:
            continue
        points[(e["type"], e["id"])] = {"tags": tags, "lat": lat, "lon": lon}

    # The platforms of each route in order, to know the next stop of each line at each point.
    positions: dict[tuple[str, int], dict] = {}
    for relation in elements:
        if relation.get("type") != "relation":
            continue
        tags = relation.get("tags", {})
        line = (tags.get("ref") or "").replace(" ", "")
        if not LINE_RE.match(line):
            continue
        product = "tram" if tags.get("route") == "tram" else "bus"
        platforms = []
        for member in relation.get("members", []):
            role = member.get("role", "")
            key = (member.get("type"), member.get("ref"))
            if role.startswith("platform") and key in points:
                platforms.append(key)
        names = [net.clean_name(points[k]["tags"].get("name", "")) for k in platforms]
        for index, key in enumerate(platforms):
            point = points[key]
            name = point["tags"].get("name")
            if not name:
                continue
            position = positions.setdefault(key, {
                "name": net.clean_name(name),
                "lat": round(point["lat"], 6),
                "lon": round(point["lon"], 6),
                "label": label_of(point["tags"]),
                "lines": {},
                "product": product,
            })
            if product == "tram":
                position.setdefault("trams", set()).add(line)
            following = next((n for n in names[index + 1:] if n and n != names[index]), None)
            towards = position["lines"].setdefault(line, [])
            if following and following not in towards:
                towards.append(following)

    # Only stops with more than one stopping point need telling apart.
    by_name: dict[str, list[dict]] = {}
    for position in positions.values():
        by_name.setdefault(position["name"], []).append(position)
    out = []
    for name in sorted(by_name):
        group = by_name[name]
        for position in group:
            siblings = [p for p in group if p is not position
                        and net_distance(p, position) <= 400]
            if not siblings:
                continue
            entry = {"n": name, "lat": position["lat"], "lon": position["lon"],
                     "l": {line: towards for line, towards in sorted(position["lines"].items())}}
            if position["label"]:
                entry["ref"] = position["label"]
            if position.get("trams"):
                entry["t"] = sorted(position["trams"])
            out.append(entry)
    return {"positions": out}


def net_distance(a: dict, b: dict) -> float:
    import math
    dy = (a["lat"] - b["lat"]) * 110_540
    dx = (a["lon"] - b["lon"]) * 111_320 * math.cos(math.radians(a["lat"]))
    return math.hypot(dx, dy)


def importer_version() -> str:
    return hashlib.sha1(Path(__file__).read_bytes()).hexdigest()[:12]


def is_fresh(max_age_days: float) -> bool:
    try:
        existing = json.loads(OUTPUT.read_text())
        if existing.get("importer") != importer_version() or not existing.get("positions"):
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
    parser.add_argument("--output", type=Path, default=OUTPUT)
    args = parser.parse_args()
    if not args.force and not args.osm and args.output == OUTPUT and is_fresh(args.max_age_days):
        print(f"{OUTPUT.relative_to(ROOT)} is recent; nothing to do.")
        return 0
    if args.osm:
        osm = json.loads(args.osm.read_text())
    else:
        net.overpass_query = overpass_query  # same mirrors and retries, other query
        osm = net.fetch_osm()
    result = build(osm)
    if len(result["positions"]) < 100:
        print(f"Only {len(result['positions'])} stopping points; keeping the existing file.", file=sys.stderr)
        return 1
    document = {
        "generatedAt": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "importer": importer_version(),
        "attribution": net.ATTRIBUTION,
        **result,
    }
    args.output.write_text(json.dumps(document, ensure_ascii=False, separators=(",", ":")))
    labelled = sum(1 for p in result["positions"] if p.get("ref"))
    print(f"Wrote {args.output}: {len(result['positions'])} stopping points, {labelled} with a sign, "
          f"{args.output.stat().st_size // 1024} KB.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
