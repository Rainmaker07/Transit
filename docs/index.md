---
title: Flink privacy policy
---

# Flink privacy policy

*Last updated: 18 December 2026*

Flink is a public transport app for Berlin. It has no accounts, no advertising and no analytics, and it does not track you. This page explains what the app keeps and which services it talks to.

## What stays on your phone

Your trips, taken-trip history, calendar and shifts, saved places (home, work), commute plans, settings and exit corrections are stored on your phone. The developer cannot see them.

API keys you may enter yourself (Deutsche Bahn, accessibility.cloud, push server secret) are stored in the iOS Keychain and are sent only to the service they belong to.

## iCloud sync (optional)

If you switch on iCloud sync, your trips, calendar and settings are stored in your own private iCloud (Apple CloudKit), so they appear on your other devices. They are protected by your Apple ID. The developer has no access to your iCloud data.

## Services Flink talks to

| Service | What it receives | Why |
|---|---|---|
| Timetable servers v6.bvg.transport.rest and v6.vbb.transport.rest (public servers run by volunteers, data from BVG and VBB) | The stops, places and times you search for, and your position when you ask for stops near you | Departures, connections and trip details |
| Apple Maps and Core Location | Your position and the places you walk between | Your location, walking routes and address names |
| Apple WeatherKit, or Open-Meteo and Bright Sky (German Weather Service data) | Your position, rounded to the precision you choose in Settings | Rain and ice hints for walks |
| Deutsche Bahn API and accessibility.cloud | Station identifiers, with your own key | Live lift and escalator status. Only if you add a key |
| Push server (optional, see below) | See below | Notifications and Live Activities while the app is closed |
| OpenStreetMap | Nothing. The map data is bundled in the app | Network map, exits and stops |

These services have their own privacy policies and see your network address like any web server does. Flink sends them no name, email address, device identifier or advertising identifier.

## Push server (optional)

Push notifications and Live Activity updates while the app is closed need a small server. You choose whether to use one, and which. It is switched off until you enter a server address in Settings › Push.

If you switch it on, the server receives your phone's push token (an address Apple gives so that it can reach your phone), and for each trip you tick "I took this" the trip's identifier and times, so it can follow the trip and send updates. The server forwards them through Apple's push service. A trip is removed from the server 15 minutes after it ends, or when you stop following it. The server runs on Cloudflare Workers with a Cloudflare D1 database.

## Crash reports

If Flink crashes or freezes, iOS saves a technical report on your phone (Apple MetricKit). It lists which code was running, the iOS version and the phone model. It holds no trips, places or names. It is stored only on your phone and shared only if you share it yourself from Settings › Crash reports.

If you use TestFlight and have allowed it, Apple also gives the developer crash reports and your feedback. That is controlled by Apple in TestFlight and in your iOS settings.

## Permissions

- **Location (while using the app):** nearest stops, planning from where you are, walking times. You can refuse it and search by name instead.
- **Notifications:** leave-now alerts, next-stop alerts and delay news. Optional.
- **Background refresh:** to check delays for a trip you follow and for your commute. Optional.

## Your control

Delete the app to remove everything on your phone. Turn off iCloud sync in Settings to stop syncing, and delete the data in iCloud settings. Switch off push to stop sending trips to the server, and ask the person who runs the server to remove your device.

## Children

Flink is not aimed at children and collects no personal data from anyone.

## Changes and contact

If this policy changes, the new version is published here with a new date. Questions: open an issue at [github.com/Rainmaker07/transit](https://github.com/Rainmaker07/transit/issues).
