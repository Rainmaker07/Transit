#!/usr/bin/env python3
"""Lists U-Bahn stations of the bundled network map that have no platform in an importer result,
and what the raw OpenStreetMap answer holds under each station's name.

    python3 scripts/exits/missing_u.py exits.json overpass.json
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def norm(name: str) -> str:
    name = name.lower().replace("[u-bahn]", "")
    name = re.sub(r"^(s\+u|s|u)\s+", "", name.strip())
    name = name.replace("ß", "ss").replace("str.", "strasse")
    return re.sub(r"[^a-zäöü0-9]", "", name)


def main() -> int:
    exits = json.loads(Path(sys.argv[1]).read_text())["platforms"]
    osm = json.loads(Path(sys.argv[2]).read_text())["elements"]
    network = json.loads((ROOT / "App/Resources/network.json").read_text())
    have = {norm(p["stationName"]) for p in exits if any(l.startswith("U") for l in p["lines"])}
    missing = sorted({s["name"] for s in network["stations"]
                      if any(re.fullmatch(r"U\d+", l) for l in s["lines"]) and norm(s["name"]) not in have})
    print(f"MISSING: {len(missing)} U-Bahn stations without a platform in the result")
    for name in missing:
        key = norm(name)
        hits = [e for e in osm if norm(e.get("tags", {}).get("name", "")) == key]
        kinds = {}
        for e in hits:
            tags = e.get("tags", {})
            label = f'{e["type"]}:{tags.get("public_transport") or tags.get("railway") or tags.get("highway") or "-"}'
            kinds[label] = kinds.get(label, 0) + 1
        print(f"MISSING: {name}: {len(hits)} named OSM element(s) {kinds}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
