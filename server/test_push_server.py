import datetime as dt
import json
import sys
import tempfile
import threading
import unittest
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import push_server as ps  # noqa: E402


def journey(departure, arrival, cancelled=False):
    return {"legs": [
        {"walking": True, "departure": departure},
        {"line": {"name": "U8"}, "origin": {"name": "Hermannplatz"}, "cancelled": cancelled,
         "departure": departure, "arrival": arrival},
    ]}


class ChangeTests(unittest.TestCase):
    def test_summary(self):
        s = ps.summarize(journey("2026-12-12T08:00:00+01:00", "2026-12-12T08:20:00+01:00", cancelled=True))
        self.assertEqual(s["departure"], "2026-12-12T08:00:00+01:00")
        self.assertEqual(s["arrival"], "2026-12-12T08:20:00+01:00")
        self.assertEqual(s["cancelled"], ["U8 from Hermannplatz"])

    def test_delay_over_threshold(self):
        seen = ps.summarize(journey("2026-12-12T08:00:00+01:00", "2026-12-12T08:20:00+01:00"))
        later = ps.summarize(journey("2026-12-12T08:00:00+01:00", "2026-12-12T08:24:00+01:00"))
        title, body = ps.change(seen, later, 3, "Alexanderplatz")
        self.assertTrue(title.startswith("4 min later"))
        self.assertIn("Alexanderplatz", body)
        small = ps.summarize(journey("2026-12-12T08:00:00+01:00", "2026-12-12T08:21:00+01:00"))
        self.assertIsNone(ps.change(seen, small, 3, "Alexanderplatz"))

    def test_cancellation_once(self):
        seen = ps.summarize(journey("2026-12-12T08:00:00+01:00", "2026-12-12T08:20:00+01:00"))
        gone = ps.summarize(journey("2026-12-12T08:00:00+01:00", "2026-12-12T08:20:00+01:00", cancelled=True))
        self.assertTrue(ps.change(seen, gone, 3, "X")[0].startswith("Cancelled"))
        self.assertIsNone(ps.change(gone, gone, 3, "X"))


class ServerTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.state = ps.State(Path(self.dir.name) / "state.json")
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), ps.make_handler(self.state, ps.APNs()))
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{self.server.server_address[1]}"

    def tearDown(self):
        self.server.shutdown()
        self.dir.cleanup()

    def call(self, method, path, body=None):
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(self.base + path, data=data, method=method,
                                         headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request) as response:
                return response.status
        except urllib.error.HTTPError as error:
            return error.code

    def test_register_watch_and_remove(self):
        self.assertEqual(self.call("POST", "/v1/devices", {"token": "abc", "environment": "development",
                                                          "bundleId": "x", "appVersion": "0.7.0"}), 200)
        watch = {"id": "w1", "token": "abc", "kind": "trip", "refreshToken": "r", "title": "t",
                 "destination": "d", "departure": "2026-12-12T08:00:00Z", "arrival": "2026-12-12T08:20:00Z",
                 "threshold": 3}
        self.assertEqual(self.call("PUT", "/v1/watches/w1", watch), 200)
        self.assertIn("w1", self.state.watches)
        self.assertEqual(self.state.watches["w1"]["seen"]["arrival"], "2026-12-12T08:20:00Z")
        self.assertEqual(self.call("PUT", "/v1/watches/w2", {**watch, "token": "unknown"}), 404)
        self.assertEqual(self.call("DELETE", "/v1/watches/w1?token=abc"), 200)
        self.assertNotIn("w1", self.state.watches)
        self.assertEqual(self.call("POST", "/v1/test", {"token": "abc"}), 503)

    def test_old_watches_are_dropped(self):
        self.state.add_device({"token": "abc"})
        past = (ps.now() - dt.timedelta(hours=1)).isoformat()
        self.state.put_watch("old", {"token": "abc", "refreshToken": "r", "arrival": past, "departure": past})
        ps.check_all(self.state, ps.APNs())
        self.assertNotIn("old", self.state.watches)


if __name__ == "__main__":
    unittest.main()
