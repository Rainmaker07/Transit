# Transit

A native iOS app (SwiftUI, iOS 17+) for public transport in Berlin.

- **Today**: the next trip you are likely to take, with a live countdown and where to board. Home/Work, and **frequent trips** learned from the routes you search.
- **Routes**: journey planner between stops, addresses and places, with real-time delays, earlier/later results and a route map.
- **Boards**: live departure boards for any station or stop in the VBB area, styled after the displays of each mode: amber LED for bus & tram, U-Bahn, S-Bahn and regional trains (RE/RB).
- **Explore**: the live network map with stops and vehicles in view, refreshed every 15 seconds. Tap a vehicle to draw its line's route. Home/Work shortcuts and the nearest stop's departures float on top.
- **Exits**: tells you whether to board at the **front, middle or back** of the train, so that the exit you want is right at your door when you get off.

Coverage is the whole VBB area (Berlin and Brandenburg): S-Bahn, U-Bahn, tram, bus, ferry and regional trains (RE/RB). The "VBB ticket only" switch in Routes, on by default, leaves out ICE/IC/EC trains.

The UI uses Liquid Glass when built with Xcode 26 or later (iOS 26+). It falls back to frosted materials on iOS 17–18.

Timetable and real-time data come from the BVG HAFAS REST API at [v6.bvg.transport.rest](https://v6.bvg.transport.rest), a free community-run API. It has no key and a rate limit of about 100 requests per minute.

## Project layout

```
project.yml                 XcodeGen spec (the .xcodeproj is generated, not committed)
App/Sources                 SwiftUI app
App/Resources/platform_exits.json   bundled platform exit layouts
Packages/TransitKit         API client, models and boarding logic (plain Swift, unit tested)
UITests                     UI tests that walk through every screen and save screenshots
.github/workflows/ios.yml   CI on GitHub's macOS runners
```

## Install on your iPhone

You need a Mac with Xcode 26 or later and an Apple ID. A free account works, but then the app has to be reinstalled every 7 days.

1. Download **Transit-Xcode.zip** from the [latest-build release](https://github.com/Rainmaker07/transit/releases/tag/latest-build) and unzip it. It contains the source with a ready-made `Transit.xcodeproj`.
2. Open `Transit/Transit.xcodeproj` in Xcode.
3. Select the **Transit** target, open **Signing & Capabilities** and choose your **Team**. If Xcode says the bundle identifier is not available, change `de.rainmaker07.transit` to something unique, for example `de.yourname.transit`.
4. Connect your iPhone with a cable. On the iPhone, enable **Developer Mode** (Settings › Privacy & Security) if asked.
5. Choose your iPhone as the run destination and press **Run** (⌘R).
6. The first time, trust the developer certificate on the iPhone: Settings › General › VPN & Device Management.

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

No public API publishes where the exits are on Berlin platforms, so the app keeps its own data, one entry per platform:

```json
{
  "stationId": "900078101",
  "stationName": "U Hermannplatz",
  "lines": ["U7"],
  "towardsStopName": "Rathaus Neukölln",
  "exits": [
    { "name": "Transfer U8", "position": 0.55, "kind": "escalator", "transfers": ["U8"] }
  ]
}
```

`position` runs from 0 to 1 along the platform: 1 is the end facing `towardsStopName`, a neighbouring station. For each ride in a trip, the app looks at the stop before the arrival station to tell which way the train runs. From that it knows whether an exit is at the front, middle or back of the train. When the next ride leaves from the same station, the app picks the exit that leads to it. Otherwise you choose the exit you want.

**The bundled entries are examples showing the format; their positions have not been surveyed.** Record real layouts in the app's Exits tab, for instance while standing on the platform, or from a trip that lacks them. The Export button shares them as JSON, ready to add to `platform_exits.json`.

## CI

Every push runs `.github/workflows/ios.yml` on a macOS runner. The workflow runs the TransitKit tests, builds the app and runs the UI tests in the iOS simulator against the live API. Screenshots are committed to the [`screenshots` branch](https://github.com/Rainmaker07/transit/tree/screenshots), one folder per source branch. Each successful build also refreshes Transit-Xcode.zip on the `latest-build` release.

When the unit tests, the build and the UI tests all pass on a pushed branch, CI fast-forwards `main` to that exact commit, so `main` always holds the latest green build. If `main` has commits the branch doesn't contain, CI doesn't merge them; it leaves a warning instead.
