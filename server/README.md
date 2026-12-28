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

## 2a. Or: a free Cloudflare Worker (no machine of your own)

`server/worker/` is the same server as a Cloudflare Worker with a D1 database, run every minute by a
cron trigger. It fits the free plan for a handful of followed trips: it checks up to 12 a minute, the
ones leaving soonest first (the free plan allows 50 outgoing requests per run). Set it up with the
GitHub workflow **Push worker**:

1. Make a free account at dash.cloudflare.com; open **Workers & Pages** once, so it makes you a
   `workers.dev` address. Copy the **Account ID** (right side of that page).
2. Profile › API Tokens › Create Token › template **Edit Cloudflare Workers**, then add the
   permission Account › **D1 › Edit**. Copy the token once.
3. Make the APNs key (step 1) and a shared secret: `openssl rand -hex 24`, or any long random text.
4. In the repository on GitHub, Settings › Secrets and variables › Actions, add `CLOUDFLARE_API_TOKEN`,
   `CLOUDFLARE_ACCOUNT_ID`, `APNS_KEY_P8` (the whole `.p8` text), `APNS_KEY_ID` and `FLINK_PUSH_SECRET`.
5. Actions › **Push worker** › Run workflow. The run summary shows the worker's address.
6. In Flink enter that address and the secret (step 3 below).

Later changes to the server deploy themselves once the iOS workflow has put them on `main`.

Tests: `cd server/worker && node --test`.

## 2. Run the server on your own machine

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

The Worker sends the end of a Live Activity five times, a minute apart, as a phone may drop one. It logs what happens to each activity (address received, updates and ends with Apple's answer); see the Worker's Logs in the Cloudflare dashboard.

`POST /v1/devices` answers `{ok, tells}`: what the server can do besides delays and cancellations (`missed` changes, `share` pages, `stops` for trips with stops on the way). The app only relies on what is listed. A watch may carry `never` and `quiet`, lists of `late`, `cancelled` and `missed`: news not to send at all, or not while the trip's Live Activity is registered. A shared page is open to whoever has its link (128 random bits), shows lines, stops, times and delays but no address or position, and is gone when the watch is.

JSON over HTTPS; with `FLINK_PUSH_SECRET` set every write needs `Authorization: Bearer <secret>`.

| Method | Path | Body |
|---|---|---|
| POST | `/v1/devices` | `{token, environment, bundleId, appVersion, startToken?}` |
| DELETE | `/v1/devices/{token}` | |
| PUT | `/v1/shares/{watchId}` (Worker only) | `{token, id?}` → `{id}`; the page is `GET /t/{id}` |
| DELETE | `/v1/shares/{watchId}?token=` (Worker only) | |
| PUT | `/v1/activities/{watchId}` | `{token, activityToken, destination, state}` |
| DELETE | `/v1/activities/{watchId}?token=` | |
| PUT | `/v1/watches/{id}` | `{id, token, kind, refreshToken, title, destination, departure, arrival, threshold}` |
| DELETE | `/v1/watches/{id}?token=` | |
| POST | `/v1/test` | `{token}` |
| GET | `/health` | |

The server keeps device tokens and the journeys' refresh tokens in `flink-push-state.json` and
nothing else; it doesn't log tokens.

Tests: `python3 -m unittest discover -s server`.
