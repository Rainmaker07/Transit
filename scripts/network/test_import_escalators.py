import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import import_escalators as esc  # noqa: E402


class EscalatorTests(unittest.TestCase):
    def test_grouped_by_nearest_station(self):
        stations = [{"name": "Alexanderplatz", "lat": 52.5215, "lon": 13.4110},
                    {"name": "Jannowitzbrücke", "lat": 52.5150, "lon": 13.4180}]
        osm = {"elements": [
            {"type": "way", "center": {"lat": 52.5216, "lon": 13.4112}, "tags": {"conveying": "forward", "level": "-1"}},
            {"type": "way", "center": {"lat": 52.5151, "lon": 13.4179}, "tags": {"conveying": "yes"}},
            {"type": "way", "center": {"lat": 52.60, "lon": 13.30}, "tags": {"conveying": "yes"}},
        ]}
        result = esc.build(osm, stations)
        self.assertEqual(sorted(result), ["Alexanderplatz", "Jannowitzbrücke"])
        self.assertEqual(result["Alexanderplatz"][0]["dir"], "forward")
        self.assertNotIn("dir", result["Jannowitzbrücke"][0])


if __name__ == "__main__":
    unittest.main()
