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

    def test_missed_change_once(self):
        def changing(arrival):
            return {"legs": [
                {"line": {"name": "U7"}, "departure": "2026-12-12T08:00:00+01:00", "arrival": arrival,
                 "destination": {"name": "Hermannplatz"}},
                {"line": {"name": "U8"}, "departure": "2026-12-12T08:14:00+01:00", "arrival": "2026-12-12T08:30:00+01:00"},
            ]}
        seen = ps.next_seen({}, ps.summarize(changing("2026-12-12T08:12:00+01:00")), False)
        broken = ps.summarize(changing("2026-12-12T08:16:00+01:00"))
        note = ps.change(seen, broken, 3, "Home")
        self.assertEqual(note[0], "You will miss the U8")
        self.assertIsNone(ps.change(ps.next_seen(seen, broken, True), broken, 3, "Home"))

    def test_muted_notes(self):
        late = ("4 min later: now arrives 08:24", "")
        self.assertFalse(ps.muted({}, late))
        self.assertTrue(ps.muted({"never": ["late"]}, late))
        self.assertFalse(ps.muted({"quiet": ["late"]}, late))
        self.assertTrue(ps.muted({"quiet": ["late"], "activity": {"token": "a"}}, late))
        self.assertFalse(ps.muted({"never": ["late"]}, ("You will miss the U8", "")))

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


def full_journey(departure_delay_s=0, arrival_delay_s=0):
    return {"legs": [
        {"walking": True, "distance": 250, "departure": "2026-12-12T07:40:00+01:00", "arrival": "2026-12-12T07:44:00+01:00"},
        {"line": {"name": "U8", "product": "subway"}, "direction": "Wittenau", "origin": {"name": "Hermannplatz"},
         "destination": {"name": "Alexanderplatz"}, "departurePlatform": "2",
         "plannedDeparture": "2026-12-12T08:00:00+01:00", "departure": "2026-12-12T08:00:00+01:00",
         "plannedArrival": "2026-12-12T08:20:00+01:00", "arrival": "2026-12-12T08:20:00+01:00",
         "arrivalDelay": arrival_delay_s},
    ]}


class RefusedTokenTests(unittest.TestCase):
    def test_journey_from_the_runs_of_the_rides(self):
        asked = []

        def answer(url):
            asked.append(url)
            return {"trip": {"stopovers": [
                {"stop": {"id": "900000001"}, "departure": "2026-01-01T10:09:00+00:00"},
                {"stop": {"id": "900000002"}, "arrival": "2026-01-01T10:24:00+00:00"}]}}

        original, ps._get_json = ps._get_json, answer
        try:
            found = ps.journey_from_rides({"walkBefore": 300, "rides": [
                {"tripId": "run|1", "from": "900000001", "to": "900000002", "line": "S2"}]})
        finally:
            ps._get_json = original
        self.assertIn("/trips/run%7C1?", asked[0])
        self.assertEqual(found["legs"][0]["departure"], "2026-01-01T10:04:00+00:00")
        self.assertEqual(ps.summarize(found)["arrival"], "2026-01-01T10:24:00+00:00")


class FakeAPNs:
    configured = True

    def __init__(self):
        self.sent = []

    def live_activity(self, device, token, event, state, attributes=None, dismiss_after=300):
        self.sent.append((event, token, state, attributes))
        return 200


class ActivityTests(unittest.TestCase):
    def test_state_from_journey(self):
        state = ps.activity_state(full_journey(arrival_delay_s=-120), at=5.0)
        ride = state["rides"][0]
        self.assertEqual(ride["line"], "U8")
        self.assertEqual(ride["platform"], "2")
        self.assertEqual(ride["product"], "subway")
        self.assertEqual(state["delayMinutes"], -2)
        self.assertEqual(state["updated"], 5.0)
        # 250 m at 1.25 m/s is 200 s before the first departure.
        self.assertAlmostEqual(state["leaveAt"], ride["departure"] - 200)
        self.assertIsNone(ps.activity_state({"legs": [{"walking": True}]}))

    def test_base_state_keeps_hints_and_shifts_leave_time(self):
        base = ps.activity_state(full_journey())
        base["rides"][0]["hint"] = "Board at the front"
        late = full_journey()
        late["legs"][1]["departure"] = "2026-12-12T08:05:00+01:00"
        state = ps.activity_state(late, base)
        self.assertEqual(state["rides"][0]["hint"], "Board at the front")
        self.assertAlmostEqual(state["leaveAt"], base["leaveAt"] + 300)

    def test_base_state_keeps_a_walk_only_the_app_knows(self):
        base = ps.activity_state(full_journey())
        base["arrival"] += 600
        self.assertAlmostEqual(ps.activity_state(full_journey(), base)["arrival"], base["arrival"])

    def test_signature_ignores_the_update_stamp(self):
        a = ps.activity_state(full_journey(), at=1.0)
        b = ps.activity_state(full_journey(), at=99.0)
        self.assertEqual(ps.activity_signature(a), ps.activity_signature(b))
        self.assertNotEqual(ps.activity_signature(a), ps.activity_signature(ps.activity_state(full_journey(arrival_delay_s=300))))

    def test_signature_changes_as_moments_pass(self):
        state = ps.activity_state(full_journey(), at=1.0)
        leave = state["leaveAt"]
        before = ps.activity_signature(state, at=leave - 10)
        after = ps.activity_signature(state, at=leave + 10)
        self.assertNotEqual(before, after)
        self.assertEqual(ps.next_stale(state, at=leave - 10), int(leave) + 1)

    def test_register_and_update_once(self):
        with tempfile.TemporaryDirectory() as directory:
            state = ps.State(Path(directory) / "s.json")
            state.add_device({"token": "dev", "bundleId": "app"})
            state.put_watch("w", {"token": "dev", "kind": "trip", "refreshToken": "r", "destination": "d"})
            self.assertFalse(state.put_activity("w", {"token": "other", "activityToken": "t"}))
            self.assertTrue(state.put_activity("w", {"token": "dev", "activityToken": "act", "state": ps.activity_state(full_journey())}))
            apns = FakeAPNs()
            journey = full_journey(arrival_delay_s=360)
            journey["legs"][1]["arrival"] = "2026-12-12T08:26:00+01:00"
            # In the past, so the activity ends.
            ps.update_activity(state, apns, "w", state.watches["w"], state.devices["dev"], journey)
            self.assertEqual(apns.sent[0][0], "end")
            self.assertNotIn("activity", state.watches["w"])

    def test_update_then_no_repeat(self):
        with tempfile.TemporaryDirectory() as directory:
            state = ps.State(Path(directory) / "s.json")
            state.add_device({"token": "dev", "bundleId": "app"})
            state.put_watch("w", {"token": "dev", "kind": "trip", "refreshToken": "r", "destination": "d"})
            soon = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(minutes=30)).isoformat()
            later = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(minutes=50)).isoformat()
            journey = full_journey()
            journey["legs"][1].update({"departure": soon, "arrival": later})
            journey["legs"][0]["departure"] = soon
            state.put_activity("w", {"token": "dev", "activityToken": "act"})
            apns = FakeAPNs()
            for _ in range(2):
                ps.update_activity(state, apns, "w", state.watches["w"], state.devices["dev"], journey)
            self.assertEqual([e[0] for e in apns.sent], ["update"])

    def test_start_for_commute(self):
        with tempfile.TemporaryDirectory() as directory:
            state = ps.State(Path(directory) / "s.json")
            state.add_device({"token": "dev", "bundleId": "app", "startToken": "start"})
            state.put_watch("c", {"token": "dev", "kind": "commute", "refreshToken": "r", "title": "Work", "destination": "d"})
            soon = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(minutes=30)).isoformat()
            later = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(minutes=50)).isoformat()
            journey = full_journey()
            journey["legs"][1].update({"departure": soon, "arrival": later})
            apns = FakeAPNs()
            for _ in range(2):
                ps.update_activity(state, apns, "c", state.watches["c"], state.devices["dev"], journey)
            self.assertEqual(len(apns.sent), 1)
            event, token, _, attributes = apns.sent[0]
            self.assertEqual((event, token), ("start", "start"))
            self.assertEqual(attributes, {"destination": "Work", "leaveNow": True, "watchId": "c"})


if __name__ == "__main__":
    unittest.main()
