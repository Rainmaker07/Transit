"""Tests for import_exits.py with a small made-up station. Run: python3 -m unittest discover scripts/exits"""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import import_exits as ie  # noqa: E402

LAT0, LON0 = 52.5, 13.4
M_LAT = 1 / 110_540
M_LON = 1 / (111_320 * 0.6087614)  # cos(52.5°)


def at(north_m: float, east_m: float) -> dict:
    return {"lat": LAT0 + north_m * M_LAT, "lon": LON0 + east_m * M_LON}


def area(way_id, corners, tags, node_base):
    nodes = list(range(node_base, node_base + len(corners))) + [node_base]
    geometry = [at(*c) for c in corners] + [at(*corners[0])]
    return {"type": "way", "id": way_id, "nodes": nodes, "geometry": geometry, "tags": tags}


def line(way_id, points, tags, node_base):
    return {"type": "way", "id": way_id, "nodes": list(range(node_base, node_base + len(points))),
            "geometry": [at(*p) for p in points], "tags": tags}


def fixture():
    # Alpha U8 platform: 120 m long, north-south, 10 m wide.
    alpha_u8 = area(1, [(0, -5), (0, 5), (120, 5), (120, -5)], {"public_transport": "platform", "level": "-2"}, 100)
    # Beta U8 platform, 1 km north: the next station.
    beta_u8 = area(2, [(1000, -5), (1000, 5), (1120, 5), (1120, -5)], {"public_transport": "platform"}, 200)
    # Alpha U2 platform crossing east-west 60 m north of Alpha's south end, one level up.
    alpha_u2 = area(3, [(55, 20), (65, 20), (65, 140), (55, 140)], {"public_transport": "platform", "level": "-1"}, 300)
    # Gamma U2, the next U2 station to the east.
    gamma_u2 = area(4, [(55, 1020), (65, 1020), (65, 1140), (55, 1140)], {"public_transport": "platform"}, 400)

    stairs_south = line(10, [(3, 0), (-20, 0)], {"highway": "steps", "level": "-2;-1"}, 1000)
    escalator_mid = line(11, [(60, 2), (60, 25)], {"highway": "steps", "conveying": "yes", "level": "-2;-1"}, 1010)
    stairs_mid = line(12, [(63, 2), (63, 25)], {"highway": "steps", "level": "-2;-1"}, 1020)  # merged with 11
    other_level = line(13, [(90, 0), (90, -30)], {"highway": "steps", "level": "0;1"}, 1030)  # wrong level
    elevator = {"type": "node", "id": 20, "lat": at(115, 0)["lat"], "lon": at(115, 0)["lon"],
                "tags": {"highway": "elevator", "level": "-2;0"}}
    entrance = {"type": "node", "id": 30, "lat": at(-40, 0)["lat"], "lon": at(-40, 0)["lon"],
                "tags": {"railway": "subway_entrance", "name": "Hauptstraße"}}

    u8 = {"type": "relation", "id": 500, "tags": {"type": "route", "route": "subway", "ref": "U8"},
          "members": [{"type": "way", "ref": 1, "role": "platform"}, {"type": "way", "ref": 2, "role": "platform"}]}
    u2 = {"type": "relation", "id": 501, "tags": {"type": "route", "route": "subway", "ref": "U2"},
          "members": [{"type": "way", "ref": 3, "role": "platform"}, {"type": "way", "ref": 4, "role": "platform"}]}
    alpha = {"type": "relation", "id": 600, "tags": {"public_transport": "stop_area", "name": "U Alpha (Berlin)"},
             "members": [{"type": "way", "ref": 1, "role": "platform"}, {"type": "way", "ref": 3, "role": "platform"}]}
    beta = {"type": "relation", "id": 601, "tags": {"public_transport": "stop_area", "name": "U Beta"},
            "members": [{"type": "way", "ref": 2, "role": "platform"}]}
    gamma = {"type": "relation", "id": 602, "tags": {"public_transport": "stop_area", "name": "U Gamma"},
             "members": [{"type": "way", "ref": 4, "role": "platform"}]}
    return {"elements": [u8, u2, alpha, beta, gamma, alpha_u8, beta_u8, alpha_u2, gamma_u2,
                         stairs_south, escalator_mid, stairs_mid, other_level, elevator, entrance]}


class ImportTests(unittest.TestCase):
    def setUp(self):
        self.platforms = {p["id"]: p for p in ie.build(fixture())}
        self.alpha = self.platforms["osm-w1"]

    def test_platform_metadata(self):
        self.assertEqual(self.alpha["stationName"], "U Alpha")
        self.assertEqual(self.alpha["lines"], ["U8"])
        self.assertEqual(self.alpha["towardsStopName"], "U Beta")
        self.assertAlmostEqual(self.alpha["lengthMeters"], 120, delta=1)
        # Position 1 is the north end, facing Beta.
        self.assertGreater(self.alpha["ends"][1]["latitude"], self.alpha["ends"][0]["latitude"])

    def test_exits_and_positions(self):
        exits = self.alpha["exits"]
        self.assertEqual([e["kind"] for e in exits], ["stairs", "escalator", "elevator"])
        self.assertAlmostEqual(exits[0]["position"], 3 / 120, delta=0.01)
        self.assertAlmostEqual(exits[1]["position"], 60 / 120, delta=0.03)
        self.assertAlmostEqual(exits[2]["position"], 115 / 120, delta=0.01)
        self.assertEqual(len(exits[1]["id"].split("-")), 3, "escalator and stairs side by side are merged")

    def middle_exit(self, conveying, incline="up", stairs=True, points=None):
        """The exit of Alpha with an escalator 60 m along, drawn from the platform up."""
        data = fixture()
        escalator = next(e for e in data["elements"] if e.get("id") == 11)
        escalator["tags"].update({"conveying": conveying, "incline": incline})
        if points:
            escalator["geometry"] = [at(*p) for p in points]
        if not stairs:
            data["elements"] = [e for e in data["elements"] if e.get("id") != 12]
        exits = {p["id"]: p for p in ie.build(data)}["osm-w1"]["exits"]
        return next(e for e in exits if "w11" in e["id"])

    def test_an_escalator_up_from_the_platform(self):
        exit = self.middle_exit("forward")
        self.assertEqual((exit["kind"], exit["escalator"], exit["leavesBy"]), ("escalator", "leaving", "up"))
        self.assertEqual(exit["name"], "Escalator up, middle")

    def test_an_escalator_down_to_the_platform_leaves_the_stairs(self):
        exit = self.middle_exit("backward")
        self.assertEqual((exit["kind"], exit["escalator"], exit["leavesBy"]), ("stairs", "arriving", "up"))
        self.assertEqual(exit["name"], "Stairs, middle")

    def test_an_escalator_down_without_stairs_is_no_way_to_another_line(self):
        exit = self.middle_exit("backward", stairs=False)
        self.assertEqual((exit["kind"], exit["name"], exit["transfers"]), ("escalator", "Escalator down only, middle", []))

    def test_direction_follows_how_the_way_is_drawn(self):
        # Drawn from the top down to the platform: forward now runs down.
        down = [(60, 25), (60, 2)]
        self.assertEqual(self.middle_exit("forward", "down", points=down)["escalator"], "arriving")
        self.assertEqual(self.middle_exit("backward", "down", points=down)["escalator"], "leaving")
        # Both ends within the outline, as at Friedrichstraße: slope and levels decide.
        inside = [(60, 0), (64, 0)]
        self.assertEqual(self.middle_exit("backward", "up", points=inside)["escalator"], "arriving")
        self.assertEqual(self.middle_exit("forward", "up", points=inside)["escalator"], "leaving")

    def test_unknown_or_contradictory_direction_says_nothing(self):
        for exit in [self.middle_exit("yes"), self.middle_exit("reversible"),
                     self.middle_exit("forward", "down")]:  # drawn up from the platform, tagged as going down
            self.assertEqual(exit["kind"], "escalator")
            self.assertNotIn("escalator", exit)
            self.assertEqual(exit["name"], "Escalator, middle")

    def test_labels_and_transfers(self):
        south, middle, north = self.alpha["exits"]
        self.assertEqual(south["leadsTo"], ["Hauptstraße"])
        self.assertEqual(south["name"], "Stairs to Hauptstraße")
        self.assertEqual(middle["transfers"], ["U2"])
        self.assertEqual(middle["name"], "Escalator, middle")
        self.assertEqual(north["name"], "Lift, north end")

    def test_crossing_platform_points_towards_its_neighbour(self):
        u2 = self.platforms["osm-w3"]
        self.assertEqual(u2["towardsStopName"], "U Gamma")
        self.assertGreater(u2["ends"][1]["longitude"], u2["ends"][0]["longitude"])
        self.assertIn("U8", [t for e in u2["exits"] for t in e["transfers"]])

    def test_reversed_platform_flips_positions(self):
        # Beta's neighbour (Alpha) lies south, so position 1 is Beta's south end.
        data = fixture()
        data["elements"].append(line(14, [(1115, 0), (1140, 0)], {"highway": "steps"}, 1040))
        beta = {p["id"]: p for p in ie.build(data)}["osm-w2"]
        self.assertEqual(beta["towardsStopName"], "U Alpha")
        self.assertLess(beta["ends"][1]["latitude"], beta["ends"][0]["latitude"])
        self.assertAlmostEqual(beta["exits"][0]["position"], 5 / 120, delta=0.01)

    def test_fasta_adds_missing_lifts(self):
        fixture_data = fixture()
        fixture_data["elements"][0]["tags"]["ref"] = "S8"
        fasta = [{"type": "ELEVATOR", "equipmentnumber": 42, "description": "zu Gleis 1/2",
                  "geocoordX": at(30, 0)["lon"], "geocoordY": at(30, 0)["lat"]}]
        platforms = {p["id"]: p for p in ie.build(fixture_data, fasta)}
        kinds = [(e["kind"], e["source"]) for e in platforms["osm-w1"]["exits"]]
        self.assertIn(("elevator", "Deutsche Bahn"), kinds)

    def test_manual_entries_override(self):
        manual = [{"id": "osm-w1", "stationName": "Fixed", "lines": ["U8"], "exits": []}]
        platforms = {p["id"]: p for p in ie.build(fixture(), manual=manual)}
        self.assertEqual(platforms["osm-w1"]["stationName"], "Fixed")

    def test_ways_without_node_ids(self):
        # Overpass "out tags geom" leaves out the node list.
        data = fixture()
        for element in data["elements"]:
            element.pop("nodes", None)
        platforms = {p["id"]: p for p in ie.build(data)}
        self.assertEqual(len(platforms["osm-w1"]["exits"]), 3)

    def test_routes_with_only_stop_nodes(self):
        # Many S-Bahn routes list stop positions on the track, not platform outlines.
        data = fixture()
        u8 = data["elements"][0]
        stop_a = {"type": "node", "id": 900, **at(60, 7), "tags": {"public_transport": "stop_position", "name": "U Alpha"}}
        stop_b = {"type": "node", "id": 901, **at(1060, 7), "tags": {"public_transport": "stop_position"}}
        u8["members"] = [{"type": "node", "ref": 900, "role": "stop"}, {"type": "node", "ref": 901, "role": "stop"}]
        data["elements"] += [stop_a, stop_b]
        platforms = {p["id"]: p for p in ie.build(data)}
        self.assertEqual(platforms["osm-w1"]["lines"], ["U8"])
        self.assertEqual(platforms["osm-w1"]["towardsStopName"], "U Beta")

    def test_station_names_and_grouping(self):
        self.assertEqual(ie.clean_station_name("Berlin, U Alexanderplatz (U5)"), "U Alexanderplatz")
        self.assertEqual(ie.clean_station_name("S+U Alexanderplatz Bhf (Berlin)"), "S+U Alexanderplatz Bhf")
        self.assertEqual(ie.station_key("Berlin, U Alexanderplatz (U8)"), ie.station_key("S+U Alexanderplatz Bhf"))
        self.assertNotEqual(ie.station_key("U Hermannplatz"), ie.station_key("U Hermannstraße"))
        self.assertEqual(ie.station_key("Berlin Ostkreuz, Bahnhof"), ie.station_key("S Ostkreuz (Ost-West)"))
        self.assertEqual(ie.station_key("Berlin-Spandau, Bahnhof"), ie.station_key("S+U Spandau"))
        self.assertEqual(ie.clean_station_name("Berlin Ostkreuz, Bahnhof"), "Ostkreuz")
        self.assertEqual(ie.clean_station_name("Berlin Hauptbahnhof"), "Hauptbahnhof")

    def test_stairs_down_from_an_elevated_platform(self):
        # Seen from above, both ends of a flight under an elevated platform lie inside its outline.
        data = fixture()
        data["elements"].append(line(15, [(80, -2), (80, 2)], {"highway": "steps", "level": "-3;-2"}, 1050))
        exits = {p["id"]: p for p in ie.build(data)}["osm-w1"]["exits"]
        self.assertIn(round(80 / 120, 2), [round(e["position"], 2) for e in exits])
        # Without level tags it is a flight within the platform and is left out.
        data["elements"][-1]["tags"].pop("level")
        exits = {p["id"]: p for p in ie.build(data)}["osm-w1"]["exits"]
        self.assertNotIn(round(80 / 120, 2), [round(e["position"], 2) for e in exits])

    def test_transfers_across_stop_areas(self):
        # Berlin maps one stop area per line, named "U Alpha (U8)" and "U Alpha (U2)".
        data = fixture()
        area = data["elements"][2]
        area["tags"]["name"] = "Berlin, U Alpha (U8)"
        area["members"] = [{"type": "way", "ref": 1, "role": "platform"}]
        data["elements"].append({"type": "relation", "id": 603,
                                 "tags": {"public_transport": "stop_area", "name": "Berlin, U Alpha (U2)"},
                                 "members": [{"type": "way", "ref": 3, "role": "platform"}]})
        platforms = {p["id"]: p for p in ie.build(data)}
        self.assertEqual(platforms["osm-w1"]["stationName"], "U Alpha")
        self.assertEqual(platforms["osm-w1"]["exits"][1]["transfers"], ["U2"])

    def test_entrances_named_after_the_station_are_ignored(self):
        data = fixture()
        data["elements"][-1]["tags"]["name"] = "U Alpha"
        platforms = {p["id"]: p for p in ie.build(data)}
        self.assertEqual(platforms["osm-w1"]["exits"][0]["leadsTo"], [])
        self.assertEqual(platforms["osm-w1"]["exits"][0]["name"], "Stairs, south end")

    def test_levels(self):
        self.assertEqual(ie.parse_levels("-2;-1"), {-2.0, -1.0})
        self.assertEqual(ie.parse_levels("-2--1"), {-2.0, -1.5, -1.0})
        self.assertTrue(ie.levels_compatible(set(), {1.0}))
        self.assertFalse(ie.levels_compatible({0.0}, {-2.0}))

    def test_line_names(self):
        self.assertEqual(ie.normalize_line("S 41"), "S41")
        self.assertEqual(ie.normalize_line("RE1"), "RE1")
        self.assertIsNone(ie.normalize_line("M10"))
        self.assertEqual(sorted(["U8", "S5", "RE1", "S41", "U2"], key=ie.line_sort_key),
                         ["S5", "S41", "U2", "U8", "RE1"])


if __name__ == "__main__":
    unittest.main()


class DoorSideTests(unittest.TestCase):
    def test_doors_open_towards_the_platform(self):
        data = fixture()
        # A track east of Alpha and Beta, run northwards towards Beta: the platform is on the left.
        stop_alpha = {"type": "node", "id": 40, **at(60, 8), "tags": {"public_transport": "stop_position"}}
        stop_beta = {"type": "node", "id": 41, **at(1060, 8), "tags": {"public_transport": "stop_position"}}
        north = {"type": "relation", "id": 502, "tags": {"type": "route", "route": "subway", "ref": "U8"},
                 "members": [{"type": "node", "ref": 40, "role": "stop"}, {"type": "way", "ref": 1, "role": "platform"},
                             {"type": "node", "ref": 41, "role": "stop"}, {"type": "way", "ref": 2, "role": "platform"}]}
        # The same track run southwards: now the platform is on the right.
        south = {"type": "relation", "id": 503, "tags": {"type": "route", "route": "subway", "ref": "U8"},
                 "members": [{"type": "node", "ref": 41, "role": "stop_exit_only"}, {"type": "way", "ref": 2, "role": "platform"},
                             {"type": "node", "ref": 40, "role": "stop"}, {"type": "way", "ref": 1, "role": "platform"}]}
        data["elements"] += [stop_alpha, stop_beta, north, south]
        platforms = {p["id"]: p for p in ie.build(data)}
        self.assertEqual(platforms["osm-w1"].get("doorSide"), {"towards": "left", "away": "right"})
