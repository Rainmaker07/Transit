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
- [x] **Live lift and escalator status** from Deutsche Bahn (FaSta) at S-Bahn and regional stations, with your own API keys entered in Settings and kept in the Keychain.
- [x] Today's next-trip tile follows your position: it reloads when you open the app, when you move, after the shown connection has left, and on pull to refresh.

## Still to do from these

- [ ] **Bike and e-scooter sharing** as a first or last leg (needs a sharing provider's data).
- [ ] **Walking time** from the boarding position to the exit, to judge tight changes.
- [ ] **Suggest fixes to OpenStreetMap** after you correct an exit several times.

## History and learning

- [ ] **Usual trips used.** "Your usual 7:45 to work, 2 min late", suggested at the usual time.
- [ ] **Reliability per line** from your own trips.
- [ ] **Export** the history; CO₂ saved against driving.

## Everywhere

- [ ] **Offline network map** for tunnels and no signal.
- [ ] **Apple Watch:** next departure and "get off now".
- [ ] **Siri Shortcuts** and share a trip's ETA.

## Later: with a paid Apple developer account

- [ ] **Push notifications.** Real push for delays, cancellations and disruptions on your scheduled trips, delivered on time even when the app has not run. Needs the paid account (APNs), a small server that watches the timetable for your trips, and a way for the app to register its device. This replaces the local, best-effort alerts of the commute and of followed trips.
- [ ] **TestFlight** builds and a year-long signing, so no weekly reinstall.
- [ ] **Live Activities by push**, updating the lock screen without the app running.

## Limits to know

- The app is installed with a free Apple ID, which cannot receive push notifications. Alerts are local notifications scheduled by the app and refreshed with iOS background refresh. iOS decides when that runs, so an alert can come late or, rarely, not at all. A paid developer account plus a small server would make alerts reliable; that is a bigger step.
- The Live Activity is updated by the app: when it is open, and when iOS gives it background time (about every few minutes at best). The notifications for a followed trip are scheduled ahead from the timetable, so they arrive on time, but a delay only moves them once the app has checked again.
- Widgets load the timetable themselves, about every 15 minutes, as iOS allows.
- Timetable data comes from a free community API with a rate limit of about 100 requests per minute, so the app checks only the trips you have scheduled.
