import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import import_stop_positions as sp  # noqa: E402


def node(id, name, lat, lon, **tags):
    return {"type": "node", "id": id, "lat": lat, "lon": lon, "tags": {"name": name, **tags}}


def route(id, ref, platforms, route_type="bus"):
    return {"type": "relation", "id": id, "tags": {"type": "route", "route": route_type, "ref": ref},
            "members": [{"type": "node", "ref": p, "role": "platform"} for p in platforms]}


class StopPositionTests(unittest.TestCase):
    def test_labels(self):
        self.assertEqual(sp.label_of({"local_ref": "B"}), "B")
        self.assertEqual(sp.label_of({"ref": "3"}), "3")
        self.assertIsNone(sp.label_of({"ref": "900078101"}))
        self.assertIsNone(sp.label_of({}))

    def test_points_per_direction_with_next_stop(self):
        osm = {"elements": [
            node(1, "U Hermannplatz", 52.4870, 13.4240, local_ref="A"),
            node(2, "U Hermannplatz", 52.4868, 13.4250, local_ref="B"),
            node(3, "Karl-Marx-Str./Werbellinstr.", 52.4840, 13.4290),
            node(4, "Sonnenallee", 52.4875, 13.4235),
            node(5, "U Kottbusser Tor", 52.4990, 13.4180),
            node(9, "Lonely stop", 52.40, 13.30),
            route(10, "M41", [5, 1, 3]),
            route(11, "M41", [3, 2, 5]),
            route(12, "171", [1, 4]),
            route(13, "X99", [9, 3]),
            route(14, "M10", [1, 3], route_type="tram"),
        ]}
        positions = sp.build(osm)["positions"]
        hermann = [p for p in positions if p["n"] == "Hermannplatz"]
        self.assertEqual(len(hermann), 2)
        a = next(p for p in hermann if p.get("ref") == "A")
        b = next(p for p in hermann if p.get("ref") == "B")
        self.assertEqual(a["l"]["M41"], ["Karl-Marx-Str./Werbellinstr."])
        self.assertEqual(b["l"]["M41"], ["Kottbusser Tor"])
        self.assertIn("171", a["l"])
        self.assertEqual(a["t"], ["M10"])
        self.assertNotIn("t", b)
        # A stop with one stopping point needs no telling apart.
        self.assertFalse(any(p["n"] == "Lonely stop" for p in positions))


if __name__ == "__main__":
    unittest.main()
