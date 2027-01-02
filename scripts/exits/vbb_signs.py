#!/usr/bin/env python3
"""Street names for the platform exits, from the station entrances in VBB's GTFS download (CC BY 4.0).

The download names every entrance ("Zugang Rolltreppe Leipziger Platz") and records the paths from
each platform to it. Each exit of platform_exits.json is matched to the stairs or lift at that spot,
and gets the streets it is the shortest way to. Written to App/Resources/exit_signs.json, by exit id.
"""

from __future__ import annotations

import argparse
import csv
import datetime as dt
import hashlib
import heapq
import io
import json
import math
import re
import sys
import tempfile
import urllib.request
import zipfile
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EXITS = ROOT / "App/Resources/platform_exits.json"
OUTPUT = ROOT / "App/Resources/exit_signs.json"
URL = "https://unternehmen.vbb.de/gtfs"

MATCH_RADIUS_M = 30
SAME_SPOT_M = 10
MOST_NAMES = 3

EQUIPMENT = r"\b(?:Rolltreppen?|Fahrtreppen?|Treppen?|Aufzug|Aufzüge|Rampen?|Stufen?)\b"


def street_name(description: str) -> str | None:
    """"Zugang Treppe Voßstr./Ebertstraße" is "Voßstraße/Ebertstraße"; None for what is no entrance."""
    if not description.startswith("Zugang "):
        return None
    text = description[len("Zugang "):]
    text = re.sub(r"\([^)]*\)", " ", text)
    text = re.sub(r"\s+", " ", re.sub(EQUIPMENT, " ", text))
    # What the way leads on to, after the street: "…, Treppe zum Bahnsteig I/1", "… zur Unterführung".
    text = re.split(r",? (?:zu\w*|vom) |,? (?:Zugang|Zwischengeschoss|Unterführung|Eingangsbereich)\b|, (?:am|Tür)\b", text)[0]
    # The timetable's own codes for the way down ("I/2"), and the train's direction before a U2 exit.
    text = re.sub(r"\b[IVX]+(?:/\d+)?(?=\s|,|$)", " ", text)
    text = re.sub(r"^\s*(?:Pankow|Ruhleben)\b,?", " ", text.strip())
    text = re.sub(r"(?<=[a-zäöüß])str\.", "straße", text)
    text = re.sub(r"\bStr\.", "Straße", text)
    text = re.sub(r"\s*/\s*", "/", text)
    text = re.sub(r"\s+", " ", text).strip(" ,;-/")
    # "A Viktoriastraße": the letter is the exit's own, on the signs.
    text = re.sub(r"^([A-H]),? (.+)$", r"\2 (\1)", text)
    return text if len(text) > 4 and re.search(r"[A-ZÄÖÜ]", text) else None


def same_street(a: str, b: str) -> bool:
    """"Potsdamer-/Ebertstraße" says no more than "Potsdamer Straße/Ebertstraße"."""
    plain = [re.sub(r"straße|strasse|[\s-]|\([A-H]\)", "", name.lower()) for name in (a, b)]
    return plain[0] in plain[1] or plain[1] in plain[0]


def metres(a: tuple[float, float], b: tuple[float, float]) -> float:
    return math.hypot((a[0] - b[0]) * 111320, (a[1] - b[1]) * 111320 * math.cos(math.radians(a[0])))


class Network:
    """The stations' walkways: platforms, the nodes between and the street entrances."""

    def __init__(self, stops: list[dict], pathways: list[dict]):
        self.stops = {s["stop_id"]: s for s in stops}
        self.edges: dict[str, list[tuple[str, float]]] = defaultdict(list)
        for way in pathways:
            a, b = way["from_stop_id"], way["to_stop_id"]
            if a not in self.stops or b not in self.stops:
                continue
            cost = float(way.get("length") or 0) or float(way.get("traversal_time") or 0) or 1.0
            self.edges[a].append((b, cost))
            if way.get("is_bidirectional") == "1":
                self.edges[b].append((a, cost))
        # The foot or head of each way off a platform: (node, point, station, "S", "U" or "").
        self.ways_off: list[tuple[str, tuple[float, float], str, str]] = []
        seen = set()
        for stop_id, stop in self.stops.items():
            if not self.is_platform(stop_id):
                continue
            kind = "S" if "S-Bahn" in stop["stop_desc"] else "U" if "U-Bahn" in stop["stop_desc"] else ""
            for node, _ in self.edges.get(stop_id, []):
                if self.is_platform(node) or (node, kind) in seen:
                    continue
                seen.add((node, kind))
                other = self.stops[node]
                self.ways_off.append((node, (float(other["stop_lat"]), float(other["stop_lon"])),
                                      stop["parent_station"], kind))

    def is_platform(self, stop_id: str) -> bool:
        return self.stops[stop_id].get("location_type") in ("", "0")

    def entrances(self, start: str) -> dict[str, float]:
        """The distance from `start` to each street entrance, without going back over a platform."""
        best = {start: 0.0}
        queue = [(0.0, start)]
        found: dict[str, float] = {}
        while queue:
            cost, node = heapq.heappop(queue)
            if cost > best[node]:
                continue
            if self.stops[node].get("location_type") == "2":
                found[node] = cost
                continue  # out on the street: the way doesn't lead back in
            for other, step in self.edges.get(node, []):
                if self.is_platform(other):
                    continue
                if cost + step < best.get(other, math.inf):
                    best[other] = cost + step
                    heapq.heappush(queue, (cost + step, other))
        return found


def signs_for(platforms: list[dict], network: Network) -> dict[str, list[str]]:
    grid: dict[tuple[int, int], list] = defaultdict(list)
    for way in network.ways_off:
        grid[(int(way[1][0] * 1000), int(way[1][1] * 1000))].append(way)
    cache: dict[str, dict[str, float]] = {}

    def reach(node: str) -> dict[str, float]:
        if node not in cache:
            cache[node] = network.entrances(node)
        return cache[node]

    result: dict[str, list[str]] = {}
    for platform in platforms:
        letters = {line[0] for line in platform["lines"] if re.match(r"^[SU]\d", line)}
        matched: dict[str, set[str]] = {}
        stations = set()
        for exit_ in platform["exits"]:
            point = exit_.get("coordinate")
            if not point:
                continue
            here = (point["latitude"], point["longitude"])
            cell = (int(here[0] * 1000), int(here[1] * 1000))
            near = [(metres(here, way[1]), way) for dx in (-1, 0, 1) for dy in (-1, 0, 1)
                    for way in grid.get((cell[0] + dx, cell[1] + dy), [])
                    if not way[3] or not letters or way[3] in letters]
            near = [pair for pair in near if pair[0] <= MATCH_RADIUS_M]
            if not near:
                continue
            closest = min(distance for distance, _ in near)
            chosen = [way for distance, way in near if distance <= closest + SAME_SPOT_M]
            matched[exit_["id"]] = {way[0] for way in chosen}
            stations.update((way[2], way[3]) for way in chosen)
        if not matched:
            continue
        # Every way off these platforms competes, also one OpenStreetMap doesn't have.
        rivals = {way[0] for way in network.ways_off if (way[2], way[3]) in stations}
        shortest: dict[str, float] = {}
        for node in rivals:
            for entrance, cost in reach(node).items():
                shortest[entrance] = min(cost, shortest.get(entrance, math.inf))
        for exit_id, nodes in matched.items():
            claimed: dict[str, float] = {}
            for node in nodes:
                for entrance, cost in reach(node).items():
                    # As good as the shortest: both ends of a short passage name the street.
                    if cost <= shortest[entrance] * 1.15 + 5:
                        claimed[entrance] = min(cost, claimed.get(entrance, math.inf))
            names: list[str] = []
            for entrance in sorted(claimed, key=lambda e: (claimed[e], e)):
                name = street_name(network.stops[entrance]["stop_desc"])
                if name and not any(same_street(name, other) for other in names):
                    names.append(name)
            if names:
                result[exit_id] = names[:MOST_NAMES]
    return result


def read(archive: zipfile.ZipFile, name: str) -> list[dict]:
    with archive.open(name) as handle:
        return list(csv.DictReader(io.TextIOWrapper(handle, encoding="utf-8-sig")))


def download(to: Path) -> None:
    request = urllib.request.Request(URL, headers={"User-Agent": "transit-app-exit-signs"})
    with urllib.request.urlopen(request, timeout=300) as response, to.open("wb") as out:
        while chunk := response.read(1 << 20):
            out.write(chunk)


def version() -> str:
    return hashlib.sha256(Path(__file__).read_bytes()).hexdigest()[:12]


def is_fresh(exits_generated: str, max_age_days: float) -> bool:
    try:
        current = json.loads(OUTPUT.read_text())
        generated = dt.datetime.fromisoformat(current["generatedAt"].replace("Z", "+00:00"))
    except (OSError, ValueError, KeyError):
        return False
    return (current.get("version") == version() and current.get("exitsGeneratedAt") == exits_generated
            and dt.datetime.now(dt.timezone.utc) - generated < dt.timedelta(days=max_age_days))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--force", action="store_true", help="rebuild even if the file is recent")
    parser.add_argument("--max-age-days", type=float, default=30)
    parser.add_argument("--gtfs", type=Path, help="use a downloaded GTFS zip instead of fetching it")
    args = parser.parse_args()

    exits = json.loads(EXITS.read_text())
    if not args.force and not args.gtfs and is_fresh(exits["generatedAt"], args.max_age_days):
        print(f"{OUTPUT.relative_to(ROOT)} is up to date.")
        return 0

    with tempfile.TemporaryDirectory() as folder:
        path = args.gtfs or Path(folder) / "gtfs.zip"
        if not args.gtfs:
            download(path)
        with zipfile.ZipFile(path) as archive:
            network = Network(read(archive, "stops.txt"), read(archive, "pathways.txt"))
    signs = signs_for(exits["platforms"], network)

    try:
        previous = len(json.loads(OUTPUT.read_text())["signs"])
    except (OSError, ValueError, KeyError):
        previous = 0
    if len(signs) < previous / 2:
        print(f"::error::Only {len(signs)} named exits (was {previous}); keeping the old file.")
        return 1

    OUTPUT.write_text(json.dumps({
        "generatedAt": dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z"),
        "exitsGeneratedAt": exits["generatedAt"],
        "version": version(),
        "attribution": "Station entrances: VBB Verkehrsverbund Berlin-Brandenburg GmbH (CC BY 4.0)",
        "signs": dict(sorted(signs.items())),
    }, ensure_ascii=False, indent=0) + "\n")
    total = sum(len(p["exits"]) for p in exits["platforms"])
    print(f"Named {len(signs)} of {total} exits.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
