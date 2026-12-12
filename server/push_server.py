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
  FLINK_TIMETABLE       default https://v6.bvg.transport.rest

The HTTP part and the timetable checks use only the standard library. Sending to Apple needs
HTTP/2: pip install -r requirements.txt (httpx[http2], PyJWT[crypto]).
"""

from __future__ import annotations

import datetime as dt
import json
import os
import threading
import time
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

TIMETABLE = os.environ.get("FLINK_TIMETABLE", "https://v6.bvg.transport.rest")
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
            # Keep what was last seen, so a repeated watch doesn't notify again.
            watch["seen"] = old.get("seen") or {"departure": watch.get("departure"), "arrival": watch.get("arrival"),
                                                  "cancelled": []}
            self.watches[watch_id] = watch
            self.save()

    def remove_watch(self, watch_id: str, token: str | None):
        with self.lock:
            if watch_id in self.watches and (token is None or self.watches[watch_id].get("token") == token):
                del self.watches[watch_id]
                self.save()


# ---------------------------------------------------------------- what changed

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
    }


def change(seen: dict, current: dict, threshold_min: int, destination: str) -> tuple[str, str] | None:
    """A notification (title, body) when a ride was cancelled or the times moved by the threshold."""
    new_cancelled = [c for c in current["cancelled"] if c not in seen.get("cancelled", [])]
    if new_cancelled:
        return ("Cancelled: " + ", ".join(new_cancelled),
                f"Your connection to {destination} no longer works. Open Flink for another one.")
    for key, word in (("departure", "leaves"), ("arrival", "arrives")):
        before, after = parse_time(seen.get(key)), parse_time(current.get(key))
        if before and after:
            minutes = round((after - before).total_seconds() / 60)
            if abs(minutes) >= threshold_min:
                at = after.astimezone().strftime("%H:%M")
                direction = "later" if minutes > 0 else "earlier"
                return (f"{abs(minutes)} min {direction}: now {word} {at}",
                        f"Your connection to {destination} {word} at {at}.")
    return None


# ---------------------------------------------------------------- timetable and Apple

def fetch_journey(refresh_token: str) -> dict:
    url = f"{TIMETABLE}/journeys/{urllib.parse.quote(refresh_token, safe='')}?stopovers=false&remarks=false"
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=30) as response:
        data = json.loads(response.read())
    return data.get("journey", data)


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

    def send(self, device: dict, title: str, body: str, thread: str = "flink") -> int:
        import httpx

        if self._client is None:
            self._client = httpx.Client(http2=True, timeout=20)
        host = "api.sandbox.push.apple.com" if device.get("environment") == "development" else "api.push.apple.com"
        payload = {"aps": {"alert": {"title": title, "body": body}, "sound": "default",
                           "thread-id": thread, "interruption-level": "time-sensitive"}}
        response = self._client.post(
            f"https://{host}/3/device/{device['token']}",
            json=payload,
            headers={"authorization": f"bearer {self._token()}", "apns-topic": device.get("bundleId", ""),
                     "apns-push-type": "alert", "apns-priority": "10"},
        )
        if response.status_code != 200:
            print(f"APNs {response.status_code}: {response.text}", flush=True)
        return response.status_code


# ---------------------------------------------------------------- following journeys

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
            current = summarize(fetch_journey(watch["refreshToken"]))
        except Exception as error:  # noqa: BLE001 - try again next round
            print(f"{watch_id}: timetable error {error}", flush=True)
            continue
        note = change(watch["seen"], current, int(watch.get("threshold", 3)), watch.get("destination", ""))
        with state.lock:
            if watch_id in state.watches:
                state.watches[watch_id]["seen"] = current
                if current.get("arrival"):
                    state.watches[watch_id]["arrival"] = current["arrival"]
                state.save()
        device = state.devices.get(watch["token"])
        if note and device and apns.configured:
            status = apns.send(device, *note, thread=watch.get("kind", "trip"))
            if status == 410:  # the app was deleted or push turned off
                state.remove_device(watch["token"])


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
                return self._reply(200, {"ok": True})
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
