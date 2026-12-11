# Transit

A native iOS app (SwiftUI, iOS 17+) for public transport in Berlin.

- **Trips**: journey planner between stops, addresses and places, with real-time delays, earlier/later results and a route map.
- **Departures**: live departure boards for any station or stop (S-Bahn, U-Bahn, tram, bus, ferry, regional), nearby stops, filters by mode, and each run's stops on a map.
- **Map**: the live network. Stops and vehicles in view, refreshed every 15 seconds. Tap a vehicle to draw its line's route.
- **Exits**: tells you whether to board at the **front, middle or back** of the train, so that the exit you want is right at your door when you get off.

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

## Building

```bash
brew install xcodegen
```

```bash
xcodegen generate && open Transit.xcodeproj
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

Every push runs `.github/workflows/ios.yml` on a macOS runner. The workflow runs the TransitKit tests, builds the app and runs the UI tests in the iOS simulator against the live API. The screenshots are uploaded as the `screenshots` artifact.
