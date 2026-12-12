import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import import_network as net  # noqa: E402


def way(ref, points, role=""):
    return {"type": "way", "ref": ref, "role": role, "geometry": [{"lat": a, "lon": b} for a, b in points]}


class NetworkTests(unittest.TestCase):
    def test_simplify_drops_points_on_a_straight_line(self):
        xy = net.project(52.5)
        points = [(52.5, 13.4 + i * 0.0001) for i in range(20)]
        self.assertEqual(net.simplify(points, 5, xy), [points[0], points[-1]])

    def test_simplify_keeps_corners(self):
        xy = net.project(52.5)
        points = [(52.5, 13.40), (52.5, 13.41), (52.51, 13.41)]
        self.assertEqual(len(net.simplify(points, 5, xy)), 3)

    def test_join_ways_in_any_direction(self):
        a = [(0, 0), (0, 1)]
        b = [(0, 2), (0, 1)]
        c = [(0, 2), (0, 3)]
        self.assertEqual(net.join_ways([a, b, c]), [[(0, 0), (0, 1), (0, 2), (0, 3)]])

    def test_products_and_names(self):
        self.assertEqual(net.product_of("subway", "U8"), "subway")
        self.assertEqual(net.product_of("light_rail", "S41"), "suburban")
        self.assertEqual(net.product_of("tram", "M10"), "tram")
        self.assertIsNone(net.product_of("train", "RE1"))
        self.assertEqual(net.clean_name("S+U Alexanderplatz Bhf (Berlin)"), "Alexanderplatz")
        self.assertEqual(sorted(["U2", "M10", "S1", "12"], key=net.line_sort_key), ["S1", "U2", "M10", "12"])

    def test_build_lines_and_stations(self):
        osm = {"elements": [
            {"type": "node", "id": 1, "lat": 52.52, "lon": 13.41, "tags": {"name": "S+U Alexanderplatz Bhf (Berlin)"}},
            {"type": "node", "id": 2, "lat": 52.51, "lon": 13.42, "tags": {"name": "U Jannowitzbrücke"}},
            {"type": "relation", "id": 10, "tags": {"type": "route", "route": "subway", "ref": "U8"}, "members": [
                {"type": "node", "ref": 1, "role": "stop"},
                {"type": "node", "ref": 2, "role": "stop_exit_only"},
                way(100, [(52.52, 13.41), (52.515, 13.415)]),
                way(101, [(52.515, 13.415), (52.51, 13.42)]),
                way(102, [(52.52, 13.41), (52.52, 13.40)], role="platform"),
            ]},
            {"type": "relation", "id": 11, "tags": {"type": "route", "route": "bus", "ref": "100"}, "members": []},
        ]}
        network = net.build(osm)
        self.assertEqual([line["name"] for line in network["lines"]], ["U8"])
        self.assertEqual(len(network["lines"][0]["paths"]), 1)
        self.assertEqual(network["lines"][0]["paths"][0][0], [52.52, 13.41])
        names = [s["name"] for s in network["stations"]]
        self.assertEqual(names, ["Alexanderplatz", "Jannowitzbrücke"])
        self.assertEqual(network["stations"][0]["lines"], ["U8"])

    def test_same_name_far_apart_stays_two_stations(self):
        stations = {}
        a = net.station_for(stations, "Bahnhofstraße", (52.40, 13.10))
        a["points"].append((52.40, 13.10))
        b = net.station_for(stations, "Bahnhofstraße", (52.40, 13.1005))
        self.assertIs(a, b)
        c = net.station_for(stations, "Bahnhofstraße", (52.55, 13.50))
        self.assertIsNot(a, c)


if __name__ == "__main__":
    unittest.main()
