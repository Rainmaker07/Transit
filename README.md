# Transit

A native iOS app (SwiftUI, iOS 17+) for public transport in Berlin.

- **First start**: a short welcome for location, Home and Work, and notifications; it can be skipped.
- **Favourite stops**: star a station on its board. Favourites lead the Boards tab and the stop search, and the ones near you show on Today.
- **Stops on the way** (Routes): up to three places to stop at for a while, searched and followed as one trip.
- **Find another way**: when a ride of a followed trip is cancelled or a change will be missed, Flink says so and offers new connections from where you will be.
- **Share live**: send someone a link on which they see your lines, stops, times and delays until you arrive (needs your push server).
- **Today**: the next trip you are likely to take, with a live countdown and where to board: one you took from the same place at about this time on at least three days, else Home or Work. **Frequent trips** lists routes you searched for on at least three days.
- **Search**: stops show the lines that serve them (S1, U2, M41…). Places you use often (Home/Work, recent picks, searched and taken trips) come first, then stops within 1.5 km, then the rest. Matches from those show as you type, before the server answers.
- **Routes**: journey planner between stops, addresses and places, with real-time delays, earlier/later results and a route map.
- **Boards**: live departure boards for any station or stop in the VBB area, styled after the displays of each mode: amber LED for bus & tram, U-Bahn, S-Bahn and regional trains (RE/RB).
- **Explore**: opens centred on where you are (when location access is on). The live network map with stops and vehicles in view, refreshed every 15 seconds. Tap a vehicle to draw its line's route. Home/Work shortcuts and the nearest stop's departures float on top.
- **Connections**: under each ride, how often the line runs ("every 10 min") and when the next one leaves, from the journey's own timetable data or the departure board of the stop. Pull down on an open connection to refresh its delays, platforms and cancellations.
- **Your trips** (clock button on Today): tap "I took this" on a connection to keep it. The history shows trips, rides, time on board, your modes of transport, the most used line of each mode (bus, tram, U-Bahn, S-Bahn, regional), and your top connections, lines and stations. Open a trip to change the exit if the recommended one was wrong.
- **Your commute** (Settings › Home, work and commute): trips that follow your calendar: route, the calendar label, to or from each shift, a margin, and days off. Each trip's connection can be tuned: via stop, preferred lines, modes to leave out, how many changes, minimum time to change, step-free only, with a bike. Today shows the next trip, only when it is due within 24 hours, with when to leave and whether it's on time. Alerts: a reminder before you leave, and a notification when the connection is late, cancelled, disrupted, or has a change that's too tight at your walking speed. iOS decides when Flink may check in the background, so an alert can come late (push notifications need a paid developer account; see the roadmap).
- **Follow a trip**: tick "I took this" on a connection before it arrives and Flink follows it: a "leave now" alert timed at your walking pace, "next stop: get off" with the exit and your change, and news of delays and cancellations. The trip shows on the lock screen and in the Dynamic Island as a Live Activity, and on Today. Under Alerts each sort of notification can be always on, only without a Live Activity (the default) or off.
- **Widgets**: Departures (the nearest station, or a stop you choose) and Connection (two stops), for the home screen and the lock screen. Settings › Appearance › Widgets and lock screen shows them.
- **Apple Watch** (watchOS 10 or later, from the first Apple Watch SE): departures nearby and at your recent stops, the next connections to Home, Work, your commute and places you search, and the trip you follow step by step: when to leave, where to board, when to get off and which exit. Widgets for the watch face and the Smart Stack show your next trip or a stop's departures. A trip started on the watch is followed on the iPhone too, whose alerts reach your wrist; without the iPhone the watch sends its own. The trip's Live Activity has its own layout in the Smart Stack (watchOS 11 or later).
- **Disruptions**: works, closures and replacement buses from the timetable's notices, on connections, rides and departure boards. A broken lift or escalator at your exit shows on the boarding advice with the nearest other exit, from the timetable's notices and, with your Deutsche Bahn API keys (Settings › Advanced › Live lift status, stored in the Keychain), live from Deutsche Bahn for S-Bahn and regional stations, and with a free accessibility.cloud app token (same screen) for lifts and escalators at other stations such as the U-Bahn, where that service has data; where the data shows it, the advice also says which side the doors open.
- **Last train**: in the evening Today shows the last train home and the night lines after it, with a reminder 15 minutes before; Routes marks the last train and night lines.
- **Route options** (Routes › Options): step-free only, how many changes, minimum time to change, a via stop, modes to leave out, with a bike. Every connection shows its **ticket**: fare zones (AB, BC, ABC) and the single fare, a short-trip ticket where it applies, or whether your Deutschlandticket covers it.
- **Tight changes**: a connection warns when a change takes longer at your walking speed than the timetable allows.
- **Walking speed** (Settings › Travel): pick slow, normal or fast, set it in 0.1 km/h steps, or time a walk: enter how far and how long it took you, and Flink works out your pace. Walks in connections are timed at your speed, and the timetable plans changes with the nearest of its three speeds.
- **Door to exit**: the boarding advice says how long it takes from the doors off the platform at your pace, and what boarding there saves against the middle of the train; tight changes count that walk.
- **Learns from your trips**: your usual connections show on Today around the usual time with their live delay; the history shows how reliable each line was on your rides, the kilometres you travelled and the CO₂ saved against driving, and exports as CSV or JSON.
- **Fix OpenStreetMap**: correct a platform's exits three times and Flink offers a ready note for mappers at that station.
- **Offline network map** (Explore › Offline map): S-Bahn, U-Bahn and trams drawn from OpenStreetMap data bundled in the app, with your position; works without a connection.
- **Bus and tram stopping points**: at stops with several stopping points, a ride says which one it leaves from ("Board at Stop B · Schloßstr."), a change onto a bus or tram shows the walk to its stopping point on a small map with the direction and walking directions, and bus boards list each stopping point with its lines and next stops. From OpenStreetMap (signs as `local_ref`).
- **Every stop on the way** with its timetable time in a column and the live delay next to it; cancelled stops are struck through.
- **Connection order**: arriving early counts most, then a little for a shorter trip, less walking, fewer changes, less walking in rain or on ice and what you took before; cancelled connections go last. The ⓘ next to the routes count shows each connection's cost, part by part.
- **Occupancy**: how full a bus or train is expected to be, on rides, stops and departure boards, wherever the timetable gives it.
- **Walking limit** (Settings › Travel): how far Flink walks you to the first stop when an address has no stop close by (500 m to 3 km).
- **Push notifications, ready for a paid account** (Settings › Advanced › Push notifications): with your own push server (`server/`), delays and cancellations arrive on time even when Flink hasn't run.
- **Calendar** (calendar button on Today): your actual shifts and other plans with labels (Work, Travel, Friends, Family, Appointment, Other, or your own), shift presets (Early, Late, Night or your own) added to several days at once, a month and a week view, hours worked, and a Today card with a shortcut to plan the trip there. Commute trips can **follow the calendar** instead of weekdays: arrive before a shift starts, leave when it ends. An hour before you need to leave, a **leave-now countdown** shows on the lock screen.
- **Weather**: rain on the walks of a connection, rain at the destination, black ice and snow warnings (Open-Meteo and the German Weather Service), walks timed slower on ice, and an option for less walking in rain or on ice.
- **Disruptions on your lines**: Flink watches the lines you rode most in the last two months and tells you about new disruption notices on them.
- **Your network**: per mode, lines ridden (with their ends) and stations stopped at or passed through, with full lists to tick off, including buses and ferries; a map of the stretches you rode.
- **Escalators**: boards show how many escalators a station has, from OpenStreetMap (positions only, not whether they run).
- **Backup** (Settings › Data › Backup): your trips, calendar, commute, places, exit corrections and settings in one file to keep in Files or iCloud Drive, and restore it after a reinstall.
- **iCloud sync** (Settings › Data › iCloud sync, TestFlight and App Store builds only): trips, calendar events, labels and shift templates go through your private CloudKit database; settings, places and commute trips through iCloud's key-value store. Newer change wins; API keys never leave the Keychain. One-time setup: create the iCloud container `iCloud.de.rainmaker07.transit`, add it to the app ID, then in the CloudKit Console create record type `Item` (fields `payload` Bytes, `modified` Date/Time) in Development and deploy the schema to Production. A free Apple ID can't sign the iCloud entitlement, so Xcode builds have it off.
- **Built-in keys**: TestFlight builds can come with the Deutsche Bahn keys, the accessibility.cloud token and the push server's address and secret, from the repository secrets `DB_CLIENT_ID`, `DB_API_KEY`, `ACCESSIBILITY_CLOUD_TOKEN`, `PUSH_SERVER_URL` and `FLINK_PUSH_SECRET`. Anyone who has such a build can extract them.
- **Settings**: Home, work and commute; Travel, Alerts, Appearance and Data; under Advanced the push server, API keys, **Exits by platform** and the install expiry; and **Credits** for the data sources (VBB/BVG via transport.rest, © OpenStreetMap contributors, Deutsche Bahn when used, Apple Maps). Trips use the exit data to tell you whether to board at the **front, middle or back** of the train, so that the exit you want is right at your door when you get off.

Coverage is the whole VBB area (Berlin and Brandenburg): S-Bahn, U-Bahn, tram, bus, ferry and regional trains (RE/RB). The "VBB ticket only" switch in Routes, on by default, leaves out ICE/IC/EC trains.

The UI uses Liquid Glass when built with Xcode 26 or later (iOS 26+). It falls back to frosted materials on iOS 17–18.

Timetable and real-time data come from the BVG HAFAS REST API at [v6.bvg.transport.rest](https://v6.bvg.transport.rest), a free community-run API. It has no key and a rate limit of about 100 requests per minute.

See [ROADMAP.md](ROADMAP.md) for what is planned next.

## Project layout

```
project.yml                 XcodeGen spec (CI regenerates and commits Transit.xcodeproj)
App/Sources                 SwiftUI app
Widgets                     widget extension: Departures and Connection widgets, the trip's Live Activity
Watch                       Apple Watch app and its watch face widgets
Glance                      views shared by the app and the widgets
App/Resources/platform_exits.json   bundled platform exit layouts
App/Resources/network.json          S-Bahn, U-Bahn and tram network for the offline map
App/Resources/stop_positions.json   bus and tram stopping points with their signs
scripts/network             importers for the two files above (OpenStreetMap)
server                      optional push server for a paid Apple developer account
Packages/TransitKit         API client, models and boarding logic (plain Swift, unit tested)
UITests                     UI tests that walk through every screen and save screenshots
.github/workflows/ios.yml   CI on GitHub's macOS runners
```


## TestFlight (paid developer account)

With a paid account, GitHub can build Flink, sign it and send it to TestFlight, so you install it from the TestFlight app and it lasts 90 days per build, with no cable or Xcode.

1. In App Store Connect create the app (bundle ID `de.rainmaker07.transit`).
2. Create an App Store Connect API key (Users and Access › Integrations) and add three repository secrets: `ASC_KEY_P8` (the `.p8` file's text), `ASC_KEY_ID` and `ASC_ISSUER_ID`.
3. Run **Actions › TestFlight › Run workflow**. The team ID is set at the top of `.github/workflows/testflight.yml`.
4. When Apple has processed the build, open TestFlight on the iPhone and install or update Flink. Add yourself under TestFlight › Internal Testing first.

If the build fails with a message about cloud signing or certificates, make the API key's role **Admin** instead of App Manager.

## Install on your iPhone

You need a Mac with Xcode 26 or later and an Apple ID. A free account works, but then the app has to be reinstalled every 7 days.

1. Download **Transit-Xcode.zip** from the [latest-build release](https://github.com/Rainmaker07/transit/releases/tag/latest-build) and unzip it. It contains the source with a ready-made `Transit.xcodeproj`.
2. Open `Transit/Transit.xcodeproj` in Xcode.
3. Select the **Transit** target, open **Signing & Capabilities** and choose your **Team**. Do the same for the **FlinkWidgets** target (the widgets and the lock screen trip). If Xcode says a bundle identifier is not available, change `de.rainmaker07.transit` to something unique, for example `de.yourname.transit`, and the widgets' `de.rainmaker07.transit.widgets` to the same with `.widgets` on the end: it must start with the app's.
4. Connect your iPhone with a cable. On the iPhone, enable **Developer Mode** (Settings › Privacy & Security) if asked.
5. Choose your iPhone as the run destination and press **Run** (⌘R).
6. The first time, trust the developer certificate on the iPhone: Settings › General › VPN & Device Management.

### Reinstalling

Apps installed from Xcode stop opening when their signing profile expires: after 7 days with a free Apple ID, after a year with a paid developer account. The **Settings** tab shows the app version and the date the install expires, and can remind you the day before. Today also shows a banner in the last two days. To renew, connect the iPhone, open `Transit.xcodeproj` and press Run. Your trips and settings are kept.

## Building from a clone

`Transit.xcodeproj` is committed, so a clone (or GitHub's **Code › Download ZIP**) opens directly in Xcode:

```bash
open Transit.xcodeproj
```

The project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen). CI regenerates it on every push and commits any change, so it always matches. To change targets or build settings, edit `project.yml` and either let CI update the project or run:

```bash
xcodegen generate
```

Run the package tests with `swift test` in `Packages/TransitKit`.

## How boarding advice works

The app knows, for each U-Bahn, S-Bahn and regional platform in Berlin and Potsdam, where its stairs, escalators and lifts are. `scripts/exits/import_exits.py` builds that data into `App/Resources/platform_exits.json`:

- **OpenStreetMap** (always). Through the Overpass API it fetches every platform that belongs to a U-Bahn, S-Bahn or regional route, plus the stairs, escalators and lifts whose foot lies on it (on the same level). It measures how far along the platform each one is. Street entrances nearby name the exits ("Stairs to Karl-Marx-Straße"). The exit nearest to another platform of the same station is marked as the transfer to that platform's lines.
- **Deutsche Bahn FaSta** (optional). It adds lifts and escalators at S-Bahn and regional stations that OpenStreetMap lacks. To turn it on, register at [developers.deutschebahn.com](https://developers.deutschebahn.com), subscribe to the FaSta API, and add the client ID and API key as the repository secrets `DB_CLIENT_ID` and `DB_API_KEY`.
- **`scripts/exits/manual_exits.json`**: hand corrections. An entry with the same `id` replaces the generated one.

One generated platform looks like this:

```json
{
  "id": "osm-w123",
  "stationName": "U Hermannplatz",
  "lines": ["U7"],
  "towardsStopName": "U Rathaus Neukölln",
  "ends": [{"latitude": 52.4869, "longitude": 13.4239}, {"latitude": 52.4863, "longitude": 13.4253}],
  "exits": [
    { "name": "Escalator, middle", "position": 0.52, "kind": "escalator", "transfers": ["U8"] }
  ]
}
```

`position` runs from 0 to 1 along the platform, from `ends[0]` to `ends[1]`. For each ride in a trip, the app checks which end is nearer the stop the train comes from. The train runs away from that end, so the app knows whether each exit is at the front, middle or back. Trip stops are matched to platforms by line and distance, and by platform number when the trip gives one. When the next ride leaves from the same station, the app picks the exit that leads to it. When you walk on, to another stop or to your destination, it picks the exit on that side of the station, judged from the first stretch of the walking route. If the exit was wrong, open the trip in **Your trips** and choose the one you wanted. Flink then recommends that exit whenever you arrive on that platform and go on the same way (the same connecting line or the same walking destination).

Coverage and accuracy depend on how well each station is mapped. Wrong data can be corrected in the app under Settings › Exits by platform ("Correct this platform"), or fixed in OpenStreetMap itself, which helps everyone.

CI rebuilds the data when it is more than a week old or the importer has changed, and commits it. To force a rebuild, run the workflow by hand with "Rebuild the platform exit data". To run the importer locally:

```bash
python3 scripts/exits/import_exits.py --force
```

Exit data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright) (ODbL). Lift and escalator data: Deutsche Bahn AG (CC BY 4.0).

## CI

Every push runs `.github/workflows/ios.yml` on a macOS runner. The workflow runs the TransitKit tests, builds the app and runs the UI tests in the iOS simulator against the live API. Screenshots are committed to the [`screenshots` branch](https://github.com/Rainmaker07/transit/tree/screenshots), one folder per source branch. Each successful build also refreshes Transit-Xcode.zip on the `latest-build` release.

When the unit tests, the build and the UI tests all pass on a pushed branch, CI fast-forwards `main` to that exact commit, so `main` always holds the latest green build. If `main` has commits the branch doesn't contain, CI doesn't merge them; it leaves a warning instead.
