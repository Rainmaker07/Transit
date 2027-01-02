#!/usr/bin/env python3
"""Flink push server: follows the journeys Flink sends it and pushes delays and cancellations.

Flink installed with a free Apple ID can't receive push notifications; this is for when it is
signed with a paid Apple developer account. See README.md for setting it up.

Environment
  FLINK_APNS_KEY_FILE   path of the APNs key (.p8) from developer.apple.com
  FLINK_APNS_KEY_ID     its key id
  FLINK_APNS_TEAM_ID    your team id
  FLINK_PUSH_SECRET     optional; then the app must send it (Settings › Push notifications)
  FLINK_PUSH_PORT       default 8787
  FLINK_PUSH_STATE      default ./flink-push-state.json
  FLINK_TIMETABLE       only this timetable server; default BVG's, then VBB's

The HTTP part and the timetable checks use only the standard library. Sending to Apple needs
HTTP/2: pip install -r requirements.txt (httpx[http2], PyJWT[crypto]).
"""

from __future__ import annotations

import datetime as dt
import json
import os
import re
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

# A journey can only be looked up at the server it came from, and Flink uses both of these.
TIMETABLES = ([os.environ["FLINK_TIMETABLE"]] if os.environ.get("FLINK_TIMETABLE")
              else ["https://v6.bvg.transport.rest", "https://v6.vbb.transport.rest"])
STATE_FILE = Path(os.environ.get("FLINK_PUSH_STATE", "flink-push-state.json"))
SECRET = os.environ.get("FLINK_PUSH_SECRET", "")
PORT = int(os.environ.get("FLINK_PUSH_PORT", "8787"))
CHECK_EVERY_S = 60
USER_AGENT = "FlinkPushServer/1.0 (self-hosted)"


def parse_time(value: str | None) -> dt.datetime | None:
    if not value:
        return None
    try:
        return dt.datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None


def now() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc)


# ---------------------------------------------------------------- state

class State:
    """Devices and watches, kept in a JSON file."""

    def __init__(self, path: Path):
        self.path = path
        self.lock = threading.Lock()
        self.devices: dict[str, dict] = {}
        self.watches: dict[str, dict] = {}
        if path.exists():
            data = json.loads(path.read_text())
            self.devices = data.get("devices", {})
            self.watches = data.get("watches", {})

    def save(self):
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps({"devices": self.devices, "watches": self.watches}, indent=1))
        tmp.replace(self.path)

    def add_device(self, device: dict):
        with self.lock:
            self.devices[device["token"]] = {**device, "seen": now().isoformat()}
            self.save()

    def remove_device(self, token: str):
        with self.lock:
            self.devices.pop(token, None)
            self.watches = {k: w for k, w in self.watches.items() if w.get("token") != token}
            self.save()

    def put_watch(self, watch_id: str, watch: dict):
        with self.lock:
            old = self.watches.get(watch_id, {})
            if old.get("refreshToken") != watch.get("refreshToken"):
                # Another journey under the same id starts afresh: its times aren't a change of the old one's.
                old = {"activity": old["activity"]} if "activity" in old else {}
            # Keep what was last seen, so a repeated watch doesn't notify again.
            watch["seen"] = old.get("seen") or {"departure": watch.get("departure"), "arrival": watch.get("arrival"),
                                                  "cancelled": []}
            for key in ("activity", "activityStarted"):
                if key in old:
                    watch[key] = old[key]
            self.watches[watch_id] = watch
            self.save()

    def put_activity(self, watch_id: str, body: dict) -> bool:
        """The Live Activity following a watch: its push token and the state the app last showed."""
        with self.lock:
            watch = self.watches.get(watch_id)
            if not watch or watch.get("token") != body.get("token") or not body.get("activityToken"):
                return False
            old = watch.get("activity") or {}
            watch["activity"] = {"token": body["activityToken"], "state": body.get("state") or old.get("state"),
                                 "destination": body.get("destination", watch.get("destination", "")),
                                 "sent": old.get("sent") if old.get("token") == body["activityToken"] else None}
            self.save()
            return True

    def remove_watch(self, watch_id: str, token: str | None):
        with self.lock:
            if watch_id in self.watches and (token is None or self.watches[watch_id].get("token") == token):
                del self.watches[watch_id]
                self.save()


# ---------------------------------------------------------------- what changed

# What this server can do besides telling delays and cancellations; the app asks before relying on it.
TELLS = ["missed"]


def missed_changes(journey: dict) -> list[dict]:
    """Changes that no longer work: by the live times the next ride leaves before the one before arrives."""
    found, before = [], None
    for leg in journey.get("legs", []):
        if leg.get("walking") or not leg.get("line"):
            continue
        if leg.get("cancelled"):
            break
        arrives = before and (before.get("arrival") or before.get("plannedArrival"))
        leaves = leg.get("departure") or leg.get("plannedDeparture")
        if parse_time(arrives) and parse_time(leaves) and parse_time(leaves) < parse_time(arrives):
            found.append({"id": f"{leg['line'].get('name', '?')} at {leg.get('plannedDeparture') or leaves}",
                          "line": leg["line"].get("name", "next ride"),
                          "before": before["line"].get("name", "ride before"),
                          "station": plain(before.get("destination", {}).get("name", "the station")),
                          "arrives": arrives, "leaves": leaves})
        before = leg
    return found


def summarize(journey: dict) -> dict:
    """Departure, arrival and cancelled rides of a timetable journey."""
    legs = journey.get("legs", [])
    rides = [leg for leg in legs if not leg.get("walking") and leg.get("line")]
    return {
        "departure": (legs[0].get("departure") or legs[0].get("plannedDeparture")) if legs else None,
        "arrival": (legs[-1].get("arrival") or legs[-1].get("plannedArrival")) if legs else None,
        "cancelled": [
            f"{leg['line'].get('name', '?')} from {leg.get('origin', {}).get('name', '?')}"
            for leg in rides if leg.get("cancelled")
        ],
        "missed": missed_changes(journey),
    }


def change(seen: dict, current: dict, threshold_min: int, destination: str,
           at_time: dt.datetime | None = None) -> tuple[str, str] | None:
    """A notification (title, body) when a ride was cancelled or the times moved by the threshold."""
    new_cancelled = [c for c in current["cancelled"] if c not in seen.get("cancelled", [])]
    if new_cancelled:
        return ("Cancelled: " + ", ".join(new_cancelled),
                f"Your connection to {destination} no longer works. Open Flink for another one.")
    for missed in current.get("missed", []):
        if missed["id"] in seen.get("missed", []) or (at_time and parse_time(missed["arrives"]) <= at_time):
            continue
        arrives = parse_time(missed["arrives"]).astimezone().strftime("%H:%M")
        leaves = parse_time(missed["leaves"]).astimezone().strftime("%H:%M")
        return (f"You will miss the {missed['line']}",
                f"The {missed['before']} reaches {missed['station']} at {arrives}, and the {missed['line']} "
                f"leaves at {leaves}. Open Flink for another connection.")
    for key, word in (("departure", "leaves"), ("arrival", "arrives")):
        before, after = parse_time(seen.get(key)), parse_time(current.get(key))
        # Once it has left, a new departure time is of no use to anyone; the arrival still is.
        if key == "departure" and at_time and after and after < at_time:
            continue
        if before and after:
            minutes = round((after - before).total_seconds() / 60)
            if abs(minutes) >= threshold_min:
                at = after.astimezone().strftime("%H:%M")
                direction = "later" if minutes > 0 else "earlier"
                return (f"{abs(minutes)} min {direction}: now {word} {at}",
                        f"Your connection to {destination} {word} at {at}.")
    return None


def muted(watch: dict, note: tuple[str, str]) -> bool:
    """Whether the user doesn't want this note: never, or not while the Live Activity shows the trip."""
    title = note[0]
    kind = "cancelled" if title.startswith("Cancelled") else "missed" if title.startswith("You will miss") else "late"
    return kind in (watch.get("never") or []) or bool(watch.get("activity") and kind in (watch.get("quiet") or []))


# ---------------------------------------------------------------- Live Activities

WALK_SPEED_MS = 1.25  # when the app didn't send a state, to time the walk to the first stop


def _ts(value: str | None) -> float | None:
    parsed = parse_time(value)
    return parsed.timestamp() if parsed else None


def plain(name) -> str:
    """A stop's name without the city, as the app shows it."""
    return re.sub(r" ?\((Berlin|Bln)\)", "", name or "").strip()


def activity_state(journey: dict, base: dict | None = None, at: float | None = None) -> dict | None:
    """The Live Activity's content state for a journey, with times as seconds since 1970.

    `base` is the state the app sent last: its hints and exits are kept, the times, platforms and
    cancellations come from the timetable. None when the journey has no ride.
    """
    legs = journey.get("legs", [])
    rides_legs = [leg for leg in legs if not leg.get("walking") and leg.get("line")]
    old_rides = (base or {}).get("rides", [])
    rides = []
    for index, leg in enumerate(rides_legs):
        departure = _ts(leg.get("departure") or leg.get("plannedDeparture"))
        arrival = _ts(leg.get("arrival") or leg.get("plannedArrival"))
        if departure is None or arrival is None:
            continue
        old = old_rides[index] if index < len(old_rides) else {}
        line = leg["line"]
        ride = {
            **old,
            "line": line.get("name", "?"),
            "direction": plain(leg.get("direction") or leg.get("destination", {}).get("name", "")),
            "from": plain(leg.get("origin", {}).get("name", "")),
            "to": plain(leg.get("destination", {}).get("name", "")),
            "departure": departure,
            "arrival": arrival,
            "cancelled": bool(leg.get("cancelled")),
        }
        if line.get("product"):
            ride["product"] = line["product"]
        platform = leg.get("departurePlatform") or leg.get("platform") or old.get("platform")
        if platform:
            ride["platform"] = platform
        rides.append(ride)
    if not rides:
        return None
    if base and base.get("rides") and base.get("leaveAt") is not None:
        leave_at = base["leaveAt"] + (rides[0]["departure"] - base["rides"][0]["departure"])
    else:
        first_ride = next((i for i, leg in enumerate(legs) if leg in rides_legs), 0)
        walk = sum((leg.get("distance") or 0) / WALK_SPEED_MS for leg in legs[:first_ride] if leg.get("walking"))
        leave_at = rides[0]["departure"] - walk
    last = legs[-1]
    arrives = _ts(last.get("arrival") or last.get("plannedArrival")) or rides[-1]["arrival"]
    if len(old_rides) == len(rides) and base.get("arrival") is not None:
        # The app may have added a walk to the address, which the timetable doesn't know.
        arrives = base["arrival"] + (rides[-1]["arrival"] - old_rides[-1]["arrival"])
    return {
        "rides": rides,
        "leaveAt": leave_at,
        "arrival": arrives,
        "delayMinutes": int((last.get("arrivalDelay") or 0) / 60),
        "updated": at if at is not None else time.time(),
    }


def event_times(state: dict) -> list[float]:
    """The moments the lock screen should change: leaving, each ride departing and arriving."""
    return [state["leaveAt"]] + [t for r in state["rides"] for t in (r["departure"], r["arrival"])]


def activity_signature(state: dict, at: float | None = None) -> list:
    """What a viewer would notice; the `updated` stamp alone is no reason to send a push.

    The last item counts the moments already passed, so the activity is drawn again as time moves on.
    """
    at = time.time() if at is None else at
    return [state["leaveAt"], state["arrival"], state["delayMinutes"],
            [[r["departure"], r["arrival"], r.get("platform"), r["cancelled"]] for r in state["rides"]],
            sum(1 for t in event_times(state) if t <= at)]


# ---------------------------------------------------------------- timetable and Apple

def _stop_id(value) -> str:
    return next((p for p in str(value or "").split(":") if len(p) == 9 and p.startswith("900")), str(value or ""))


def _get_json(url: str) -> dict:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=15) as response:
        return json.loads(response.read())


def _shifted(value, seconds: float):
    date = parse_time(value)
    return (date + dt.timedelta(seconds=seconds)).isoformat() if date else value


def journey_from_rides(watch: dict) -> dict:
    """Puts the journey together from the run of each ride, for when the timetable refuses its token."""
    legs = []
    for ride in watch["rides"]:
        stops, failure = None, OSError("no timetable server")
        for server in TIMETABLES:
            url = f"{server}/trips/{urllib.parse.quote(ride['tripId'], safe='')}?stopovers=true&remarks=false"
            try:
                data = _get_json(url)
                stops = data.get("trip", data).get("stopovers") or []
                break
            except (OSError, ValueError) as error:
                failure = error
        if stops is None:
            raise failure
        ids = [_stop_id(s.get("stop", {}).get("id")) for s in stops]
        start = ids.index(_stop_id(ride["from"]))
        end = ids.index(_stop_id(ride["to"]), start + 1)
        origin, to = stops[start], stops[end]
        legs.append({
            "origin": {"name": ride.get("fromName")}, "destination": {"name": ride.get("toName")},
            "line": {"name": ride.get("line"), "product": ride.get("product")}, "direction": ride.get("direction"),
            "departure": origin.get("departure") or origin.get("plannedDeparture"),
            "plannedDeparture": origin.get("plannedDeparture"), "departureDelay": origin.get("departureDelay"),
            "departurePlatform": origin.get("departurePlatform"),
            "arrival": to.get("arrival") or to.get("plannedArrival"), "plannedArrival": to.get("plannedArrival"),
            "arrivalDelay": to.get("arrivalDelay"),
            "cancelled": bool(origin.get("cancelled") or to.get("cancelled")),
        })
    before, after = watch.get("walkBefore") or 0, watch.get("walkAfter") or 0
    if before > 0:
        leaves = legs[0]["departure"]
        legs.insert(0, {"walking": True, "distance": before * 1.25, "departure": _shifted(leaves, -before),
                        "arrival": leaves})
    if after > 0:
        arrives = legs[-1]["arrival"]
        legs.append({"walking": True, "distance": after * 1.25, "departure": arrives,
                     "arrival": _shifted(arrives, after)})
    return {"legs": legs}


def fetch_watched(watch: dict) -> dict:
    """The journey of a watch: by its token, and ride by ride when the timetable refuses that."""
    try:
        return fetch_journey(watch["refreshToken"])
    except urllib.error.HTTPError as error:
        if not (400 <= error.code < 500 and error.code != 429 and watch.get("rides")):
            raise
        return journey_from_rides(watch)


def fetch_journey(refresh_token: str) -> dict:
    failure: Exception = OSError("no timetable server")
    for server in TIMETABLES:
        url = f"{server}/journeys/{urllib.parse.quote(refresh_token, safe='')}?stopovers=false&remarks=false"
        request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
        try:
            with urllib.request.urlopen(request, timeout=15) as response:
                data = json.loads(response.read())
            return data.get("journey", data)
        except (OSError, ValueError) as error:  # not known here or no answer: ask the next one
            failure = error
    raise failure


def next_stale(state: dict, at: float | None = None) -> int:
    """When the lock screen next needs to look different, or ten minutes after arrival."""
    at = time.time() if at is None else at
    later = [t for t in event_times(state) if t > at]
    return int(min(later) + 1) if later else int(state["arrival"]) + 10 * 60


class APNs:
    """Sends alerts with a token-based (.p8) key. Needs httpx[http2] and PyJWT[crypto]."""

    def __init__(self):
        self.key_file = os.environ.get("FLINK_APNS_KEY_FILE")
        self.key_id = os.environ.get("FLINK_APNS_KEY_ID")
        self.team_id = os.environ.get("FLINK_APNS_TEAM_ID")
        self._jwt = None
        self._jwt_at = 0.0
        self._client = None

    @property
    def configured(self) -> bool:
        return bool(self.key_file and self.key_id and self.team_id)

    def _token(self) -> str:
        import jwt  # PyJWT

        if self._jwt is None or time.time() - self._jwt_at > 45 * 60:
            key = Path(self.key_file).read_text()
            self._jwt = jwt.encode({"iss": self.team_id, "iat": int(time.time())}, key, algorithm="ES256",
                                   headers={"kid": self.key_id})
            self._jwt_at = time.time()
        return self._jwt

    def _post(self, device: dict, token: str, payload: dict, push_type: str, topic: str) -> int:
        import httpx

        if self._client is None:
            self._client = httpx.Client(http2=True, timeout=20)
        host = "api.sandbox.push.apple.com" if device.get("environment") == "development" else "api.push.apple.com"
        response = self._client.post(
            f"https://{host}/3/device/{token}",
            json=payload,
            headers={"authorization": f"bearer {self._token()}", "apns-topic": topic,
                     "apns-push-type": push_type, "apns-priority": "10"},
        )
        if response.status_code != 200:
            print(f"APNs {response.status_code}: {response.text}", flush=True)
        return response.status_code

    def send(self, device: dict, title: str, body: str, thread: str = "flink") -> int:
        payload = {"aps": {"alert": {"title": title, "body": body}, "sound": "default",
                           "thread-id": thread, "interruption-level": "time-sensitive"}}
        return self._post(device, device["token"], payload, "alert", device.get("bundleId", ""))

    def live_activity(self, device: dict, token: str, event: str, state: dict,
                      attributes: dict | None = None, dismiss_after: int = 300) -> int:
        """Updates, ends or (with `attributes` and a push-to-start token) starts a Live Activity."""
        aps = {"timestamp": int(time.time()), "event": event, "content-state": state,
               "stale-date": next_stale(state)}
        if event == "end":
            aps["dismissal-date"] = int(time.time()) + dismiss_after
        if event == "start":
            aps["attributes-type"] = "TripActivityAttributes"
            aps["attributes"] = attributes or {}
            aps["alert"] = {"title": "Time to leave soon", "body": "Your trip is ready on the lock screen."}
        topic = device.get("bundleId", "") + ".push-type.liveactivity"
        return self._post(device, token, {"aps": aps}, "liveactivity", topic)


# ---------------------------------------------------------------- following journeys

def next_seen(seen: dict, current: dict, told: bool) -> dict:
    """What the next check compares with: what the user was last told, not what was last looked up.

    Otherwise a delay that grows a minute at a time would never reach the threshold.
    """
    missed = [m["id"] for m in current.get("missed", [])]
    if told:
        return {**current, "missed": missed}
    return {"departure": seen.get("departure") or current["departure"],
            "arrival": seen.get("arrival") or current["arrival"], "cancelled": seen.get("cancelled") or [],
            # A change that works again is told again when it breaks again.
            "missed": [i for i in seen.get("missed", []) if i in missed]}


def update_activity(state: State, apns: APNs, watch_id: str, watch: dict, device: dict, journey: dict):
    """Pushes the Live Activity of a watch when what it shows has changed; ends it after arrival."""
    if not apns.configured:
        return
    activity = watch.get("activity")
    if activity:
        new_state = activity_state(journey, activity.get("state"))
        if not new_state:
            return
        # A trip ends five minutes after arriving; a "leave now" countdown a minute after its first ride left.
        commute = bool(watch.get("kind") == "commute")
        arrived = (new_state["rides"][0]["departure"] + 60 if commute else new_state["arrival"] + 300) < time.time()
        signature = activity_signature(new_state)
        if arrived or signature != activity.get("sent"):
            status = apns.live_activity(device, activity["token"], "end" if arrived else "update", new_state,
                                        dismiss_after=0)
            with state.lock:
                if watch_id in state.watches:
                    if status == 200 and not arrived:
                        state.watches[watch_id]["activity"]["sent"] = signature
                        state.watches[watch_id]["activity"]["state"] = new_state
                    elif status in (400, 410) or arrived:  # the activity is gone or over
                        state.watches[watch_id].pop("activity", None)
                    state.save()
        return
    # A commute without a Live Activity yet: start one an hour before leaving, if the app allows it.
    start_token = device.get("startToken")
    if watch.get("kind") != "commute" or not start_token or watch.get("activityStarted"):
        return
    new_state = activity_state(journey)
    if not new_state or not (0 < new_state["rides"][0]["departure"] - time.time()
                             and new_state["leaveAt"] - time.time() <= 3600):
        return
    attributes = {"destination": watch.get("title") or watch.get("destination", ""), "leaveNow": True,
                  "watchId": watch_id}
    status = apns.live_activity(device, start_token, "start", new_state, attributes)
    with state.lock:
        if watch_id in state.watches:
            state.watches[watch_id]["activityStarted"] = status == 200
            state.save()


def check_all(state: State, apns: APNs):
    current_time = now()
    for watch_id, watch in list(state.watches.items()):
        arrival = parse_time(watch.get("arrival"))
        if arrival and arrival < current_time - dt.timedelta(minutes=15):
            state.remove_watch(watch_id, None)
            continue
        departure = parse_time(watch.get("departure"))
        # Start following two hours ahead.
        if departure and departure > current_time + dt.timedelta(hours=2):
            continue
        try:
            journey = fetch_watched(watch)
            current = summarize(journey)
        except Exception as error:  # noqa: BLE001 - try again next round
            print(f"{watch_id}: timetable error {error}", flush=True)
            continue
        with state.lock:
            if watch_id not in state.watches:  # removed while the timetable was asked
                continue
            seen = state.watches[watch_id].get("seen") or {}
        note = change(seen, current, int(watch.get("threshold", 3)), watch.get("destination", ""), current_time)
        device = state.devices.get(watch["token"])
        told = False
        # A muted note counts as told, or it would come later, when the lock screen is gone.
        if note and muted(state.watches.get(watch_id, watch), note):
            note, told = None, True
        if note and device and apns.configured:
            status = apns.send(device, *note, thread=watch.get("kind", "trip"))
            if status == 410:  # the app was deleted or push turned off
                state.remove_device(watch["token"])
                continue
            told = status == 200
        with state.lock:
            if watch_id not in state.watches:
                continue
            state.watches[watch_id]["seen"] = next_seen(seen, current, told)
            if current.get("arrival"):
                state.watches[watch_id]["arrival"] = current["arrival"]
            state.save()
        if device:
            try:
                update_activity(state, apns, watch_id, state.watches.get(watch_id, watch), device, journey)
            except Exception as error:  # noqa: BLE001 - the alert matters more than the countdown
                print(f"{watch_id}: live activity error {error}", flush=True)


def follow(state: State, apns: APNs):
    while True:
        try:
            check_all(state, apns)
        except Exception as error:  # noqa: BLE001 - keep the server alive
            print(f"check failed: {error}", flush=True)
        time.sleep(CHECK_EVERY_S)


# ---------------------------------------------------------------- HTTP

def make_handler(state: State, apns: APNs):
    class Handler(BaseHTTPRequestHandler):
        server_version = "FlinkPush/1"

        def _reply(self, status: int, body: dict | None = None):
            data = json.dumps(body or {}).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _authorized(self) -> bool:
            if not SECRET:
                return True
            return self.headers.get("Authorization", "") == f"Bearer {SECRET}"

        def _body(self) -> dict:
            length = int(self.headers.get("Content-Length") or 0)
            return json.loads(self.rfile.read(length) or b"{}") if length else {}

        def _route(self):
            parsed = urllib.parse.urlparse(self.path)
            parts = [p for p in parsed.path.split("/") if p]
            return parts, urllib.parse.parse_qs(parsed.query)

        def do_GET(self):
            parts, _ = self._route()
            if parts == ["health"]:
                return self._reply(200, {"ok": True, "devices": len(state.devices), "watches": len(state.watches),
                                         "apns": apns.configured})
            self._reply(404)

        def do_POST(self):
            if not self._authorized():
                return self._reply(401)
            parts, _ = self._route()
            body = self._body()
            if parts == ["v1", "devices"] and body.get("token"):
                state.add_device(body)
                return self._reply(200, {"ok": True, "tells": TELLS})
            if parts == ["v1", "test"] and body.get("token") in state.devices:
                if not apns.configured:
                    return self._reply(503, {"error": "APNs key not configured"})
                status = apns.send(state.devices[body["token"]], "Flink push works",
                                   "Delays and cancellations of your trips will reach you here.")
                return self._reply(200 if status == 200 else 502, {"apns": status})
            self._reply(404)

        def do_PUT(self):
            if not self._authorized():
                return self._reply(401)
            parts, _ = self._route()
            body = self._body()
            if len(parts) == 3 and parts[:2] == ["v1", "activities"]:
                return self._reply(200 if state.put_activity(parts[2], body) else 404)
            if len(parts) == 3 and parts[:2] == ["v1", "watches"] and body.get("token") in state.devices \
                    and body.get("refreshToken"):
                state.put_watch(parts[2], body)
                return self._reply(200, {"ok": True})
            self._reply(404 if body.get("token") not in state.devices else 400)

        def do_DELETE(self):
            if not self._authorized():
                return self._reply(401)
            parts, query = self._route()
            if len(parts) == 3 and parts[:2] == ["v1", "devices"]:
                state.remove_device(parts[2])
                return self._reply(200, {"ok": True})
            if len(parts) == 3 and parts[:2] == ["v1", "activities"]:
                with state.lock:
                    watch = state.watches.get(parts[2])
                    if watch and watch.get("token") == (query.get("token") or [None])[0]:
                        watch.pop("activity", None)
                        state.save()
                return self._reply(200, {"ok": True})
            if len(parts) == 3 and parts[:2] == ["v1", "watches"]:
                state.remove_watch(parts[2], (query.get("token") or [None])[0])
                return self._reply(200, {"ok": True})
            self._reply(404)

        def log_message(self, fmt, *args):  # quieter: no device tokens in logs
            print(f"{self.command} {self.path.split('?')[0][:40]} {args[1] if len(args) > 1 else ''}", flush=True)

    return Handler


def main():
    state = State(STATE_FILE)
    apns = APNs()
    if not apns.configured:
        print("APNs key not configured: watching journeys, but not sending. See README.md.", flush=True)
    threading.Thread(target=follow, args=(state, apns), daemon=True).start()
    server = ThreadingHTTPServer(("0.0.0.0", PORT), make_handler(state, apns))
    print(f"Flink push server on port {PORT}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
