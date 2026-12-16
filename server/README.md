# Flink push server

Flink installed with a free Apple ID can't receive push notifications, so its alerts are local and
iOS decides when the app may check for delays. Once Flink is signed with a **paid Apple developer
account**, this small server follows your ticked trips and your commute with the timetable and
pushes delays and cancellations straight away, even when Flink hasn't run.

## 1. Apple side (paid account)

The app already carries the Push Notifications capability in its Release entitlements
(`App/Flink.entitlements`), together with the App Group and WeatherKit. Before building for
TestFlight, switch these on for both app IDs on developer.apple.com › Identifiers:

- `de.rainmaker07.transit`: Push Notifications, App Groups (with the group
  `group.de.rainmaker07.transit`), WeatherKit (under App Services), iCloud with CloudKit.
- `de.rainmaker07.transit.widgets`: App Groups with the same group.

Then create the push key: Certificates, Identifiers & Profiles › **Keys**, a key with **Apple Push
Notifications service (APNs)**. Download the `.p8` file once and note its **Key ID** and your
**Team ID**. (This is a different key from the App Store Connect API key.)

## 2. Run the server

Any small always-on machine works: a Raspberry Pi at home, a cheap VPS, or a free tier of a
container host. It needs Python 3.10 or newer and must be reachable from your phone over HTTPS
(put it behind Caddy or nginx, or a tunnel like Cloudflare Tunnel or Tailscale Funnel).

```bash
cd server
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
export FLINK_APNS_KEY_FILE=/path/to/AuthKey_ABC123.p8
export FLINK_APNS_KEY_ID=ABC123
export FLINK_APNS_TEAM_ID=XYZ987
export FLINK_PUSH_SECRET="$(openssl rand -hex 24)"   # optional, recommended
python3 push_server.py
```

`GET /health` shows how many devices and journeys it follows and whether the APNs key is set.

## 3. In Flink

Settings › Live trips › **Push notifications**: turn it on, enter the server's address and the
secret, tap **Save and connect**, then **Send a test notification**.

### Live Activities by push

With push on, Flink starts its trip and "leave now" Live Activities with push enabled and tells the
server their tokens. The server then updates the countdown whenever times, platforms, cancellations
or the delay change, also while Flink sleeps, and ends it after arrival. For a commute with alerts it
can also start the "leave now" countdown an hour before you have to leave, even if Flink isn't
running (iOS 17.2 or later; Flink sends the server the token for that).

While push is on, Flink sends the server each trip you tick and the next connection of each commute
with alerts. The server checks them every minute from two hours before departure until arrival, and
pushes a cancelled ride or a change of departure or arrival of 3 minutes or more. Flink keeps its own
"leave now" and "get off" reminders, which are timed on the phone.

## API

JSON over HTTPS; with `FLINK_PUSH_SECRET` set every write needs `Authorization: Bearer <secret>`.

| Method | Path | Body |
|---|---|---|
| POST | `/v1/devices` | `{token, environment, bundleId, appVersion, startToken?}` |
| DELETE | `/v1/devices/{token}` | |
| PUT | `/v1/activities/{watchId}` | `{token, activityToken, destination, state}` |
| DELETE | `/v1/activities/{watchId}?token=` | |
| PUT | `/v1/watches/{id}` | `{id, token, kind, refreshToken, title, destination, departure, arrival, threshold}` |
| DELETE | `/v1/watches/{id}?token=` | |
| POST | `/v1/test` | `{token}` |
| GET | `/health` | |

The server keeps device tokens and the journeys' refresh tokens in `flink-push-state.json` and
nothing else; it doesn't log tokens.

Tests: `python3 -m unittest discover -s server`.
