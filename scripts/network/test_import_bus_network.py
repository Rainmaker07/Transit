import io
import sys
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import import_bus_network as bus  # noqa: E402


def node(i, name, lat):
    return {"type": "node", "id": i, "lat": lat, "lon": 13.4, "tags": {"name": name}}


def relation(ref, nodes, route="bus"):
    return {"type": "relation", "tags": {"type": "route", "route": route, "ref": ref},
            "members": [{"type": "node", "ref": n, "role": "stop"} for n in nodes]}


class BusNetworkTests(unittest.TestCase):
    def test_longest_variant_and_termini(self):
        osm = {"elements": [
            node(1, "S+U Zoologischer Garten (Berlin)", 52.50), node(2, "Hardenbergplatz", 52.51), node(3, "Alexanderplatz", 52.52),
            relation("100", [1, 2, 3]), relation("100", [1, 2]),
        ]}
        lines = bus.build_osm(osm, {"100"})
        self.assertEqual(lines["100"]["termini"], ["Zoologischer Garten", "Alexanderplatz"])
        self.assertEqual(len(lines["100"]["stops"]), 3)

    def test_unknown_refs_and_regional_are_left_out(self):
        osm = {"elements": [node(1, "A", 52.5), node(2, "B", 52.6), relation("999", [1, 2])]}
        self.assertEqual(bus.build_osm(osm, {"100"}), {})

    def test_ferry_lines_are_kept(self):
        osm = {"elements": [node(1, "Wannsee", 52.4), node(2, "Kladow", 52.45), relation("F10", [1, 2], route="ferry"),
                            relation("X10", [1, 2], route="ferry")]}
        lines = bus.build_osm(osm, {"100"})
        self.assertEqual(list(lines), ["F10"])
        self.assertEqual(lines["F10"]["product"], "ferry")

    def test_repeated_stop_names_collapse(self):
        osm = {"elements": [node(1, "A", 52.5), node(2, "A", 52.5001), node(3, "B", 52.6), relation("100", [1, 2, 3])]}
        self.assertEqual(len(bus.build_osm(osm, {"100"})["100"]["stops"]), 2)

    def test_gtfs_fills_a_missing_line(self):
        files = {
            "routes.txt": "route_id,route_short_name,route_type\nr1,248,700\nr2,300,2\n",
            "trips.txt": "route_id,trip_id\nr1,t1\nr1,t2\n",
            "stop_times.txt": "trip_id,stop_id,stop_sequence\nt1,s1,1\nt1,s2,2\nt2,s1,1\n",
            "stops.txt": "stop_id,stop_name,stop_lat,stop_lon\ns1,Start (Berlin),52.5,13.4\ns2,Ende,52.6,13.5\n",
        }
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as z:
            for name, text in files.items():
                z.writestr(name, text)
        lines = bus.build_gtfs(buffer.getvalue(), {"248"})
        self.assertEqual(lines["248"]["termini"], ["Start", "Ende"])


if __name__ == "__main__":
    unittest.main()
