# Flink roadmap

What is planned, in the order it is likely to be built. Done items move to the README.

## Done in 0.5: your commute

The app learns your routes already; this lets you tell it.

- [x] **Work schedule.** Enter the days and times you work (shifts, a weekly pattern, or single days). Each entry has a route.
- [x] **Usual leave time.** Set when you normally leave for each entry, with a "leave by" time worked out from the connection.
- [x] **Customise the connection.** Pick the exact connection you take: via stop, preferred lines, modes to avoid, number of changes, step-free only, bike carriage, buffer for changes. (Walking speed is done, see the README.)
- [x] **Disruption and delay notifications for those trips.** A notification before you leave when the connection is late, cancelled or disrupted, with the next best option. Needs background refresh; see "Limits" below.

## Alerts and live trips

- [ ] **Disruptions.** Line closures, replacement buses and works from the timetable remarks, shown on connections and on a line.
- [ ] **Notifications for a trip you ticked.** "Leave in 4 min", "Your train is 6 min late", "Get off at the next stop".
- [ ] **Live Activity** on the lock screen for a running trip.
- [ ] **Widgets.** Next departures for Home, Work or a favourite stop.
- [ ] **Last-train warning** and night-bus suggestions.

## Planning

- [ ] **Step-free routing** (lifts only) and "fewer changes" in Routes.
- [ ] **Ticket advice.** Which fare the route needs (AB, BC, ABC, Deutschlandticket). No ticket sales.
- [ ] **Arrive-by** planning and via stops.
- [ ] **Bike and e-scooter** as first or last leg.

## Boarding advice

- [ ] **Which side the doors open** on platforms with two sides.
- [ ] **Walking time** from the boarding position to the exit, to judge tight changes.
- [ ] **Lift outages** at your exit, with the next best exit (needs the Deutsche Bahn FaSta keys).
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

- [ ] **Push notifications.** Real push for delays, cancellations and disruptions on your scheduled trips, delivered on time even when the app has not run. Needs the paid account (APNs), a small server that watches the timetable for your trips, and a way for the app to register its device. This replaces the local, best-effort alerts from "Next: your commute".
- [ ] **TestFlight** builds and a year-long signing, so no weekly reinstall.
- [ ] **Live Activities by push**, updating the lock screen without the app running.

## Limits to know

- The app is installed with a free Apple ID, which cannot receive push notifications. Alerts are local notifications scheduled by the app and refreshed with iOS background refresh. iOS decides when that runs, so an alert can come late or, rarely, not at all. A paid developer account plus a small server would make alerts reliable; that is a bigger step.
- Timetable data comes from a free community API with a rate limit of about 100 requests per minute, so the app checks only the trips you have scheduled.
