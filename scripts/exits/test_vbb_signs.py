import unittest

from vbb_signs import Network, same_street, signs_for, street_name


def stop(stop_id, kind, lat, desc="", parent="station"):
    return {"stop_id": stop_id, "location_type": kind, "stop_lat": str(lat), "stop_lon": "13.4",
            "stop_desc": desc, "parent_station": parent}


class StreetNameTests(unittest.TestCase):
    def test_equipment_codes_and_directions_are_left_out(self):
        self.assertEqual(street_name("Zugang Rolltreppe Voßstr./Ebertstraße"), "Voßstraße/Ebertstraße")
        self.assertEqual(street_name("Zugang Leipziger Platz, Treppe zum Bahnsteig I/1"), "Leipziger Platz")
        self.assertEqual(street_name("Zugang Pankow, Steinmetzstraße/Dennewitzplatz I/2"),
                         "Steinmetzstraße/Dennewitzplatz")
        self.assertEqual(street_name("Zugang A Viktoriastraße, vom Treppenabsatz Viktoriastraße I/1"),
                         "Viktoriastraße (A)")
        self.assertIsNone(street_name("Zugang Aufzug Pankow III/2"))
        self.assertIsNone(street_name("Bushalt Albrechtstraße vor Schloßstraße"))

    def test_two_spellings_of_one_street(self):
        self.assertTrue(same_street("Potsdamer-/Ebertstraße", "Potsdamer Straße/Ebertstraße"))
        self.assertFalse(same_street("Leipziger Platz", "Stresemannstraße"))


class SignTests(unittest.TestCase):
    def test_each_end_of_a_platform_gets_the_streets_it_is_nearest_to(self):
        stops = [stop("platform", "0", 52.5), stop("south", "3", 52.5), stop("north", "3", 52.501),
                 stop("a", "2", 52.4999, "Zugang Treppe Südstraße"), stop("b", "2", 52.5012, "Zugang Nordplatz")]
        ways = [{"from_stop_id": a, "to_stop_id": b, "length": str(length), "is_bidirectional": "1"}
                for a, b, length in [("platform", "south", 10), ("platform", "north", 10),
                                     ("south", "a", 10), ("north", "b", 10), ("south", "north", 120)]]
        exits = [{"id": i, "coordinate": {"latitude": lat, "longitude": 13.4}}
                 for i, lat in (("s", 52.5), ("n", 52.501))]
        signs = signs_for([{"lines": ["S1"], "exits": exits}], Network(stops, ways))
        self.assertEqual(signs, {"s": ["Südstraße"], "n": ["Nordplatz"]})


if __name__ == "__main__":
    unittest.main()
