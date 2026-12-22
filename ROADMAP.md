# Flink roadmap

What is planned, in the order it is likely to be built. Done items move to the README.

## Done in 0.5: your commute

The app learns your routes already; this lets you tell it.

- [x] **Work schedule.** Enter the days and times you work (shifts, a weekly pattern, or single days). Each entry has a route.
- [x] **Usual leave time.** Set when you normally leave for each entry, with a "leave by" time worked out from the connection.
- [x] **Customise the connection.** Pick the exact connection you take: via stop, preferred lines, modes to avoid, number of changes, step-free only, bike carriage, buffer for changes. (Walking speed is done, see the README.)
- [x] **Disruption and delay notifications for those trips.** A notification before you leave when the connection is late, cancelled or disrupted, with the next best option. Needs background refresh; see "Limits" below.

## Done in 0.6: alerts, live trips, planning and boarding extras

- [x] **Disruptions.** Works, closures and replacement buses from the timetable's notices, on connections, on each ride, and on departure boards with the lines affected.
- [x] **Notifications for a trip you ticked.** Tick "I took this" before a connection arrives and Flink follows it: "leave now" at your walking pace, "next stop: get off" with the exit and the change, and news when it runs late or a ride is cancelled.
- [x] **Live Activity** on the lock screen and in the Dynamic Island for the trip you follow.
- [x] **Widgets.** Departures from a stop you choose, and the next connections between two stops; home screen and lock screen.
- [x] **Last-train warning.** In the evening Today shows the last train home and the night lines after it, with a reminder 15 minutes before; Routes marks the last train and night lines.
- [x] **Step-free routing, fewer changes, extra change time, via stops and modes** in Routes (Options).
- [x] **Ticket advice.** Fare zones (AB, BC, ABC) and the single fare for each connection, a short-trip ticket where it applies, or whether your Deutschlandticket covers it.
- [x] **Bike carriage.** Only connections that take bikes.
- [x] **Which side the doors open**, where OpenStreetMap's stop positions show it.
- [x] **Lift and escalator outages** at your exit, from the timetable's notices, with the nearest other exit.
- [x] **Lift and escalator status from accessibility.cloud** for stations beyond Deutsche Bahn, with your own free app token. Whether it covers BVG lifts is checked on the phone with the token.
- [x] **Live lift and escalator status** from Deutsche Bahn (FaSta) at S-Bahn and regional stations, with your own API keys entered in Settings and kept in the Keychain.
- [x] Today's next-trip tile follows your position: it reloads when you open the app, when you move, after the shown connection has left, and on pull to refresh.

## Done in 0.7: learning, offline and ready for push

- [x] **Walking time** from the doors to the exit at your pace, what boarding in the right place saves, and the platform walk counted in tight changes.
- [x] **Suggest fixes to OpenStreetMap** after you correct a platform's exits three times: a ready note to paste at the station on openstreetmap.org.
- [x] **Usual trips.** "Your usual 07:45 to Alexanderplatz · 2 min late" on Today around the time you usually leave, learnt from the trips you ticked.
- [x] **Reliability per line** from the delays of your own rides.
- [x] **Export** the history as a spreadsheet (CSV) or data (JSON); **CO₂ saved** against driving, and the kilometres by public transport.
- [x] **Offline network map** of the S-Bahn, U-Bahn and trams, drawn from OpenStreetMap data in the app, with your position.
- [x] **Walking limit**: how far Flink walks you to the first stop when an address has no stop close by (Settings › Walking).
- [x] **Bus and tram stopping points**: which one to board at, and the walk to it when changing.
- [x] **Live delay at every stop** of a ride, in an aligned list.
- [x] **Occupancy** of buses and trains where the timetable gives it.
- [x] **Push notifications, prepared**: Settings › Live trips › Push notifications and a small push server (server/README.md). Works once Flink is signed with a paid account.

## Done in 0.8: calendar, weather, history and data

- [x] **Calendar** for shifts and plans: labels (Work, Travel, Friends, … and your own), shift presets, one shift on many days, month and week views, a Today card and a trip shortcut.
- [x] **Commute trips follow the calendar**: to a shift before it starts, home after it ends, with a margin.
- [x] **Leave-now countdown** on the lock screen an hour before the next commute trip.
- [x] **Connection order** from one cost per connection (arrival, travel time, walking, changes, weather, taken before), cancelled ones last, with a "Why this order" sheet.
- [x] **Timetable server choice**: BVG, VBB or automatic (the quicker one lately, with a fallback), and **saved connections** shown at once while the same search reloads.
- [x] **Disruption alerts** on the lines you ride most.
- [x] **Rain and ice**: rain on walks (Open-Meteo), black ice and snow from Open-Meteo and German Weather Service warnings, slower walking, and routes with less walking in bad weather (within ten minutes of the soonest arrival).
- [x] **Learned routes**: "You usually take this" and an option to rank them first.
- [x] **History**: lines ridden and stations stopped at or passed per mode, with full lists for S-Bahn, U-Bahn, tram, bus and ferry; a heat map of the stretches you rode; line ends; real addresses instead of "Current Location"; editing a trip recalculates its times.
- [x] **Bus and ferry lines** with their stops and ends (OpenStreetMap, VBB timetable file as second source), and **escalator positions** at stations (OpenStreetMap).
- [x] **Walking time to the nearest station** from Apple Maps, at your pace.
- [x] **Backup** of everything to a file, and restore.
- [x] **iCloud sync** of trips, calendar, labels, shift templates (CloudKit) and settings, places, commute (key-value store). Needs on-device testing via TestFlight.
- [x] Scheduled times by default with live times on a toggle; occupancy from the timetable's notices too; faster decoding and cached calculations.

## Done in 0.9: Apple Watch

- [x] **Watch app** for watchOS 10 and later: departures, next connections, and the trip you follow step by step with wrist taps.
- [x] **Watch face widgets** for the next trip and a stop's departures, and a watch layout for the trip's Live Activity.

## Code

- [ ] **Swift 6 language mode** with strict concurrency checking, so data races are caught by the compiler. The app and TransitKit build in Swift 5.9 mode today; moving means marking the stores' isolation and the shared caches, one module at a time.
- [ ] UI tests for the calendar, commute and history screens beyond screenshots.

## Everywhere

- [ ] **Apple Watch:** next departure and "get off now".
- [ ] **Siri Shortcuts** and share a trip's ETA.

## Not planned

- Bike and e-scooter sharing.

## Later: with a paid Apple developer account

- [x] **Push notifications** switched on in the Release build (entitlement). They work once the capability is on the app ID, an APNs key exists and the server runs (server/README.md).
- [x] **TestFlight** builds from GitHub (Actions › TestFlight), so no weekly reinstall: see the README.
- [x] **Live Activities by push**: the server updates, ends and (for commutes) starts the lock screen countdown.
- [x] **App Group** `group.de.rainmaker07.transit`: widgets use the VBB-only switch and your first commute's stops.
- [x] **WeatherKit** for the next hour's rain, with Open-Meteo for the ground data and as the fallback.

## Limits to know

- The app is installed with a free Apple ID, which cannot receive push notifications. Alerts are local notifications scheduled by the app and refreshed with iOS background refresh. iOS decides when that runs, so an alert can come late or, rarely, not at all. A paid developer account plus a small server would make alerts reliable; that is a bigger step.
- The Live Activity is updated by the app: when it is open, and when iOS gives it background time (about every few minutes at best). The notifications for a followed trip are scheduled ahead from the timetable, so they arrive on time, but a delay only moves them once the app has checked again.
- Widgets load the timetable themselves, about every 15 minutes, as iOS allows.
- Timetable data comes from a free community API with a rate limit of about 100 requests per minute, so the app checks only the trips you have scheduled.
