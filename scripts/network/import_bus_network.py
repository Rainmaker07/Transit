#!/usr/bin/env python3
"""Builds App/Resources/bus_network.json: for every Berlin bus line (and the BVG ferries) its stops
in order and its two ends, for the history lists ("stops passed", "lines ridden").

Source 1 is OpenStreetMap route relations. Lines OpenStreetMap lacks are filled from the VBB
timetable file (GTFS) when it can be downloaded. Only the Python standard library is used.

  python3 scripts/network/import_bus_network.py            # refresh if older than 30 days
  python3 scripts/network/import_bus_network.py --force
  python3 scripts/network/import_bus_network.py --osm saved.json --no-gtfs

Data © OpenStreetMap contributors (ODbL); timetable data VBB (CC BY 4.0).
"""

from __future__ import annotations

import argparse
import csv
import datetime as dt
import hashlib
import io
import json
import re
import sys
import time
import urllib.parse
import urllib.request
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / "App" / "Resources" / "bus_network.json"
BUS_LINES = ROOT / "App" / "Resources" / "bus_lines.json"

BBOX = (52.33, 13.08, 52.68, 13.77)  # Berlin
OVERPASS_ENDPOINTS = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]
GTFS_URL = "https://www.vbb.de/vbbgtfs"
RETRY_ROUNDS = 3
RETRY_PAUSE_S = 90
USER_AGENT = "TransitBerlinBusImporter/1.0 (open-source transit app)"
FERRY_RE = re.compile(r"^F\d{1,2}$")
ATTRIBUTION = "© OpenStreetMap contributors (ODbL); VBB timetable data (CC BY 4.0)"


def overpass_query() -> str:
    s, w, n, e = BBOX
    bbox = f"{s},{w},{n},{e}"
    return f"""
[out:json][timeout:600];
(
  relation["type"="route"]["route"="bus"]["ref"]({bbox});
  relation["type"="route"]["route"="ferry"]["ref"~"^F[0-9]"]({bbox});
)->.routes;
.routes out body;
(node(r.routes:"stop"); node(r.routes:"stop_entry_only"); node(r.routes:"stop_exit_only"););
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
                if not result.get("elements"):
                    raise RuntimeError("empty answer")
                return result
            except Exception as error:  # noqa: BLE001 - try the next mirror
                errors.append(f"{endpoint}: {error}")
                print(f"  failed: {error}", flush=True)
        if round_number < RETRY_ROUNDS:
            time.sleep(RETRY_PAUSE_S)
    raise RuntimeError("All Overpass endpoints failed:\n" + "\n".join(errors[-len(OVERPASS_ENDPOINTS):]))


def clean_name(name: str) -> str:
    name = re.sub(r"\s*\(Berlin\)$", "", name.strip())
    name = re.sub(r"^(S\+U|S|U)\s+", "", name)
    return name.strip()


def line_sort_key(name: str):
    digits = re.sub(r"\D", "", name) or "0"
    return (re.sub(r"\d", "", name), int(digits), name)


def known_bus_refs() -> set[str]:
    try:
        data = json.loads(BUS_LINES.read_text())
        return set(data.get("lines", []))
    except Exception:  # noqa: BLE001 - without the list, accept every Berlin bus ref
        return set()


def dedupe(stops: list[tuple[str, float, float]]) -> list[tuple[str, float, float]]:
    out: list[tuple[str, float, float]] = []
    for stop in stops:
        if not out or out[-1][0] != stop[0]:
            out.append(stop)
    return out


def build_osm(osm: dict, wanted: set[str]) -> dict[str, dict]:
    elements = osm.get("elements", [])
    nodes = {e["id"]: e for e in elements if e.get("type") == "node"}
    best: dict[str, dict] = {}
    for relation in elements:
        if relation.get("type") != "relation":
            continue
        tags = relation.get("tags", {})
        ref = (tags.get("ref") or "").replace(" ", "")
        route = tags.get("route")
        if route == "ferry":
            if not FERRY_RE.match(ref):
                continue
        elif route != "bus" or (wanted and ref not in wanted):
            continue
        stops = []
        for member in relation.get("members", []):
            if member.get("type") == "node" and member.get("role", "").startswith("stop"):
                node = nodes.get(member["ref"])
                if node and node.get("tags", {}).get("name"):
                    stops.append((clean_name(node["tags"]["name"]), round(node["lat"], 5), round(node["lon"], 5)))
        stops = dedupe(stops)
        if len(stops) < 2:
            continue
        # The longest variant stands for the line; ties keep the first.
        if ref not in best or len(stops) > len(best[ref]["stops"]):
            best[ref] = {"product": "ferry" if route == "ferry" else "bus", "stops": stops,
                         "from": clean_name(tags.get("from", "")), "to": clean_name(tags.get("to", ""))}
    result = {}
    for ref, line in best.items():
        stops = line["stops"]
        result[ref] = {
            "product": line["product"],
            "termini": [stops[0][0], stops[-1][0]],
            "stops": [list(s) for s in stops],
        }
    return result


# ---------------------------------------------------------------- GTFS (second source)

def build_gtfs(zip_bytes: bytes, missing: set[str]) -> dict[str, dict]:
    """The longest trip of each missing line from the VBB timetable file."""
    archive = zipfile.ZipFile(io.BytesIO(zip_bytes))

    def rows(name: str):
        with archive.open(name) as raw:
            yield from csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8-sig"))

    routes = {}
    for row in rows("routes.txt"):
        ref = (row.get("route_short_name") or "").replace(" ", "")
        if ref in missing and (row.get("route_type") in ("3", "700", "711", "714", "715", "716", "1000") or FERRY_RE.match(ref)):
            routes[row["route_id"]] = ref
    trips_of: dict[str, list[str]] = defaultdict(list)
    for row in rows("trips.txt"):
        if row["route_id"] in routes:
            trips_of[routes[row["route_id"]]].append(row["trip_id"])
    wanted_trips = {t for trips in trips_of.values() for t in trips}
    sequences: dict[str, list[tuple[int, str]]] = defaultdict(list)
    for row in rows("stop_times.txt"):
        if row["trip_id"] in wanted_trips:
            sequences[row["trip_id"]].append((int(row["stop_sequence"]), row["stop_id"]))
    stops = {row["stop_id"]: row for row in rows("stops.txt")}
    result = {}
    for ref, trips in trips_of.items():
        trip = max(trips, key=lambda t: len(sequences.get(t, ())))
        ordered = [stops[sid] for _, sid in sorted(sequences.get(trip, ())) if sid in stops]
        names = dedupe([(clean_name(s["stop_name"]), round(float(s["stop_lat"]), 5), round(float(s["stop_lon"]), 5)) for s in ordered])
        if len(names) >= 2:
            result[ref] = {"product": "ferry" if FERRY_RE.match(ref) else "bus",
                           "termini": [names[0][0], names[-1][0]], "stops": [list(s) for s in names]}
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--force", action="store_true")
    parser.add_argument("--max-age-days", type=float, default=30)
    parser.add_argument("--osm", type=Path, help="use a saved Overpass answer")
    parser.add_argument("--no-gtfs", action="store_true")
    parser.add_argument("--output", type=Path, default=OUTPUT)
    args = parser.parse_args()

    if not args.force and not args.osm and args.output == OUTPUT and is_fresh(args.max_age_days):
        print(f"{OUTPUT.relative_to(ROOT)} is recent; nothing to do.")
        return 0
    wanted = known_bus_refs()
    osm = json.loads(args.osm.read_text()) if args.osm else fetch_osm()
    lines = build_osm(osm, wanted)
    print(f"OpenStreetMap: {len(lines)} lines.")
    missing = {ref for ref in wanted if ref not in lines}
    if missing and not args.no_gtfs:
        print(f"{len(missing)} lines not in OpenStreetMap; trying the VBB timetable file …", flush=True)
        try:
            extra = build_gtfs(http(GTFS_URL, timeout=900), missing)
            lines.update({ref: line for ref, line in extra.items() if ref not in lines})
            print(f"VBB timetable file added {len(extra)} lines.")
        except Exception as error:  # noqa: BLE001 - the OpenStreetMap lines are still good
            print(f"::warning::VBB timetable file not used: {error}")
    if len(lines) < 50:
        print(f"Only {len(lines)} lines found; keeping the existing file.", file=sys.stderr)
        return 1
    document = {
        "generatedAt": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "importer": importer_version(),
        "attribution": ATTRIBUTION,
        "lines": {ref: lines[ref] for ref in sorted(lines, key=line_sort_key)},
    }
    args.output.write_text(json.dumps(document, ensure_ascii=False, separators=(",", ":")))
    print(f"Wrote {args.output}: {len(lines)} lines, {args.output.stat().st_size // 1024} KB; "
          f"still missing: {len([r for r in wanted if r not in lines])}.")
    return 0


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


if __name__ == "__main__":
    sys.exit(main())
