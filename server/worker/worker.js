// Flink push server as a Cloudflare Worker: the same API as ../push_server.py, with the watches in
// D1 and a cron trigger (every minute) in place of the polling thread. See README.md.

const USER_AGENT = "FlinkPushWorker/1.0";
const WALK_SPEED_MS = 1.25;
const TIMEZONE = "Europe/Berlin";

// ------------------------------------------------------------ what changed

export function parseTime(value) {
  if (!value) return null;
  const d = new Date(value);
  return Number.isNaN(d.getTime()) ? null : d;
}

export function summarize(journey) {
  const legs = journey.legs ?? [];
  const rides = legs.filter((l) => !l.walking && l.line);
  return {
    departure: legs.length ? legs[0].departure || legs[0].plannedDeparture || null : null,
    arrival: legs.length ? legs[legs.length - 1].arrival || legs[legs.length - 1].plannedArrival || null : null,
    cancelled: rides.filter((l) => l.cancelled).map((l) => `${l.line.name ?? "?"} from ${l.origin?.name ?? "?"}`),
  };
}

function clock(date) {
  return new Intl.DateTimeFormat("de-DE", { hour: "2-digit", minute: "2-digit", hour12: false, timeZone: TIMEZONE }).format(date);
}

export function change(seen, current, thresholdMin, destination, now = null) {
  const fresh = current.cancelled.filter((c) => !(seen.cancelled ?? []).includes(c));
  if (fresh.length) {
    return [`Cancelled: ${fresh.join(", ")}`,
      `Your connection to ${destination} no longer works. Open Flink for another one.`];
  }
  for (const [key, word] of [["departure", "leaves"], ["arrival", "arrives"]]) {
    const before = parseTime(seen[key]), after = parseTime(current[key]);
    // Once it has left, a new departure time is of no use to anyone; the arrival still is.
    if (key === "departure" && now && after && after < now) continue;
    if (before && after) {
      const minutes = Math.round((after - before) / 60000);
      if (Math.abs(minutes) >= thresholdMin) {
        const at = clock(after);
        return [`${Math.abs(minutes)} min ${minutes > 0 ? "later" : "earlier"}: now ${word} ${at}`,
          `Your connection to ${destination} ${word} at ${at}.`];
      }
    }
  }
  return null;
}

// What the next check compares with: what the user was last told, not what was last looked up.
// Otherwise a delay that grows a minute at a time would never reach the threshold.
export const nextSeen = (seen, current, told) => told ? current : {
  departure: seen?.departure ?? current.departure,
  arrival: seen?.arrival ?? current.arrival,
  cancelled: seen?.cancelled ?? [],
};

// ------------------------------------------------------------ Live Activities

const seconds = (value) => { const d = parseTime(value); return d ? d.getTime() / 1000 : null; };

export function activityState(journey, base = null, at = null) {
  const legs = journey.legs ?? [];
  const rideLegs = legs.filter((l) => !l.walking && l.line);
  const oldRides = base?.rides ?? [];
  const rides = [];
  rideLegs.forEach((leg, index) => {
    const departure = seconds(leg.departure || leg.plannedDeparture);
    const arrival = seconds(leg.arrival || leg.plannedArrival);
    if (departure === null || arrival === null) return;
    const old = oldRides[index] ?? {};
    const ride = {
      ...old,
      line: leg.line.name ?? "?",
      direction: leg.direction || leg.destination?.name || "",
      from: leg.origin?.name ?? "",
      to: leg.destination?.name ?? "",
      departure, arrival,
      cancelled: Boolean(leg.cancelled),
    };
    if (leg.line.product) ride.product = leg.line.product;
    const platform = leg.departurePlatform || leg.platform || old.platform;
    if (platform) ride.platform = platform;
    rides.push(ride);
  });
  if (!rides.length) return null;
  let leaveAt;
  if (base?.rides?.length && base.leaveAt != null) {
    leaveAt = base.leaveAt + (rides[0].departure - base.rides[0].departure);
  } else {
    const first = legs.findIndex((l) => rideLegs.includes(l));
    const walk = legs.slice(0, Math.max(first, 0)).filter((l) => l.walking)
      .reduce((sum, l) => sum + (l.distance ?? 0) / WALK_SPEED_MS, 0);
    leaveAt = rides[0].departure - walk;
  }
  const last = legs[legs.length - 1];
  let arrival = seconds(last.arrival || last.plannedArrival) ?? rides[rides.length - 1].arrival;
  if (oldRides.length === rides.length && base.arrival != null) {
    // The app may have added a walk to the address, which the timetable doesn't know.
    arrival = base.arrival + (rides[rides.length - 1].arrival - oldRides[oldRides.length - 1].arrival);
  }
  return {
    rides, leaveAt, arrival,
    delayMinutes: Math.trunc((last.arrivalDelay ?? 0) / 60),
    updated: at ?? Date.now() / 1000,
  };
}

// The moments the lock screen should change: leaving, each ride departing and arriving.
export const eventTimes = (s) => [s.leaveAt, ...s.rides.flatMap((r) => [r.departure, r.arrival])];

// The last item counts the moments already passed, so the activity is drawn again as time moves on.
export const activitySignature = (s, at = Date.now() / 1000) => JSON.stringify([s.leaveAt, s.arrival, s.delayMinutes,
  s.rides.map((r) => [r.departure, r.arrival, r.platform ?? null, r.cancelled]),
  eventTimes(s).filter((t) => t <= at).length]);

export function nextStale(s, at = Date.now() / 1000) {
  const later = eventTimes(s).filter((t) => t > at);
  return later.length ? Math.floor(Math.min(...later)) + 1 : Math.floor(s.arrival) + 600;
}

// ------------------------------------------------------------ Apple

const b64url = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes)))
  .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");

export class APNs {
  constructor(env, fetchFn = fetch) {
    // Called through a wrapper: Workers refuse the global fetch as a method of another object.
    this.env = env; this.fetch = (...args) => fetchFn(...args); this.jwt = null; this.jwtAt = 0;
  }
  get configured() { return Boolean(this.env.APNS_KEY_P8 && this.env.APNS_KEY_ID && this.env.APNS_TEAM_ID); }

  async token() {
    const now = Date.now() / 1000;
    if (this.jwt && now - this.jwtAt < 45 * 60) return this.jwt;
    const pem = this.env.APNS_KEY_P8.replace(/-----[A-Z ]+-----/g, "").replace(/\s+/g, "");
    const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
    const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
    const enc = (o) => b64url(new TextEncoder().encode(JSON.stringify(o)));
    const head = enc({ alg: "ES256", kid: this.env.APNS_KEY_ID });
    const body = enc({ iss: this.env.APNS_TEAM_ID, iat: Math.floor(now) });
    const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(`${head}.${body}`));
    this.jwt = `${head}.${body}.${b64url(sig)}`;
    this.jwtAt = now;
    return this.jwt;
  }

  async post(device, token, payload, pushType, topic) {
    const host = device.environment === "development" ? "api.sandbox.push.apple.com" : "api.push.apple.com";
    const response = await this.fetch(`https://${host}/3/device/${token}`, {
      method: "POST",
      headers: { authorization: `bearer ${await this.token()}`, "apns-topic": topic,
        "apns-push-type": pushType, "apns-priority": "10", "content-type": "application/json" },
      body: JSON.stringify(payload),
    });
    this.lastReason = null;
    if (response.status !== 200) {
      const text = await response.text();
      console.log(`APNs ${response.status}: ${text}`);
      try { this.lastReason = JSON.parse(text).reason ?? text; } catch { this.lastReason = text; }
    }
    return response.status;
  }

  send(device, title, body, thread = "flink") {
    return this.post(device, device.token, { aps: { alert: { title, body }, sound: "default",
      "thread-id": thread, "interruption-level": "time-sensitive" } }, "alert", device.bundleId ?? "");
  }

  liveActivity(device, token, event, state, attributes = null, dismissAfter = 300) {
    const now = Math.floor(Date.now() / 1000);
    const aps = { timestamp: now, event, "content-state": state, "stale-date": nextStale(state) };
    if (event === "end") aps["dismissal-date"] = now + dismissAfter;
    if (event === "start") {
      aps["attributes-type"] = "TripActivityAttributes";
      aps.attributes = attributes ?? {};
      aps.alert = { title: "Time to leave soon", body: "Your trip is ready on the lock screen." };
    }
    return this.post(device, token, { aps }, "liveactivity", `${device.bundleId ?? ""}.push-type.liveactivity`);
  }
}

// ------------------------------------------------------------ storage (D1)

export class D1Store {
  constructor(db) { this.db = db; }
  async counts() {
    const d = await this.db.prepare("SELECT COUNT(*) AS n FROM devices").first();
    const w = await this.db.prepare("SELECT COUNT(*) AS n FROM watches").first();
    return { devices: d.n, watches: w.n };
  }
  async device(token) {
    const row = await this.db.prepare("SELECT json FROM devices WHERE token = ?").bind(token).first();
    return row ? JSON.parse(row.json) : null;
  }
  async putDevice(device) {
    await this.db.prepare("INSERT OR REPLACE INTO devices (token, json) VALUES (?, ?)")
      .bind(device.token, JSON.stringify({ ...device, seen: new Date().toISOString() })).run();
  }
  async removeDevice(token) {
    await this.db.batch([
      this.db.prepare("DELETE FROM watches WHERE token = ?").bind(token),
      this.db.prepare("DELETE FROM devices WHERE token = ?").bind(token),
    ]);
  }
  async watch(id) {
    const row = await this.db.prepare("SELECT json FROM watches WHERE id = ?").bind(id).first();
    return row ? JSON.parse(row.json) : null;
  }
  async saveWatch(id, watch) {
    await this.db.prepare("INSERT OR REPLACE INTO watches (id, token, json) VALUES (?, ?, ?)")
      .bind(id, watch.token, JSON.stringify(watch)).run();
  }
  // For a watch that was read a moment ago: writes it only when it still exists, so one the app
  // removed meanwhile doesn't come back.
  async updateWatch(id, watch) {
    await this.db.prepare("UPDATE watches SET json = ? WHERE id = ?").bind(JSON.stringify(watch), id).run();
  }
  async removeWatch(id) { await this.db.prepare("DELETE FROM watches WHERE id = ?").bind(id).run(); }
  async allWatches() {
    const rows = await this.db.prepare("SELECT id, json FROM watches").all();
    return rows.results.map((r) => [r.id, JSON.parse(r.json)]);
  }
  async devicesByToken(tokens) {
    const out = {};
    for (const token of tokens) { const d = await this.device(token); if (d) out[token] = d; }
    return out;
  }
}

// ------------------------------------------------------------ following journeys

// A journey can only be looked up at the server it came from, and Flink uses both of these.
const TIMETABLES = ["https://v6.bvg.transport.rest", "https://v6.vbb.transport.rest"];

// The journey and the server that knew it, asking the one that knew it last time first.
export async function fetchJourney(env, refreshToken, fetchFn, last = null) {
  const servers = env.TIMETABLE ? [env.TIMETABLE] : [...TIMETABLES];
  if (servers.includes(last)) servers.sort((a, b) => (b === last) - (a === last));
  let failure;
  for (const server of servers) {
    try {
      const response = await fetchFn(`${server}/journeys/${encodeURIComponent(refreshToken)}?stopovers=false&remarks=false`,
        { headers: { "User-Agent": USER_AGENT }, signal: AbortSignal.timeout(10000) });
      if (!response.ok) throw new Error(`timetable ${response.status}`);
      const data = await response.json();
      return { journey: data.journey ?? data, server };
    } catch (error) { failure = error; }
  }
  throw failure;
}

async function updateActivity(store, apns, id, watch, device, journey, nowSec) {
  if (!apns.configured) return;
  const activity = watch.activity;
  if (activity) {
    const next = activityState(journey, activity.state);
    if (!next) return;
    // A trip ends five minutes after arriving; a "leave now" countdown a minute after its first ride left.
    const commute = watch.kind === "commute";
    const arrived = (commute ? next.rides[0].departure + 60 : next.arrival + TRIP_GRACE) < nowSec;
    const signature = activitySignature(next, nowSec);
    if (arrived || signature !== activity.sent) {
      const status = await apns.liveActivity(device, activity.token, arrived ? "end" : "update", next, null, 0);
      if (status === 200 && !arrived) { activity.sent = signature; activity.state = next; }
      else if (status === 400 || status === 410 || arrived) delete watch.activity;
      await store.updateWatch(id, watch);
    }
    return;
  }
  if (watch.kind !== "commute" || !device.startToken || watch.activityStarted) return;
  const next = activityState(journey);
  if (!next || !(next.rides[0].departure - nowSec > 0 && next.leaveAt - nowSec <= 3600)) return;
  const status = await apns.liveActivity(device, device.startToken, "start", next,
    { destination: watch.title || watch.destination || "", leaveNow: true, watchId: id });
  watch.activityStarted = status === 200;
  await store.updateWatch(id, watch);
}

// How long a followed trip stays on the lock screen after arriving, in seconds.
const TRIP_GRACE = 300;

// A finished trip may no longer be fetchable from the timetable, so ending its activity can't wait for a fresh journey.
async function endFinishedActivity(store, apns, id, watch, nowSec) {
  const activity = watch.activity;
  if (!activity || !apns.configured) return;
  const commute = watch.kind === "commute";
  const state = activity.state ?? {};
  const watched = parseTime(watch.arrival);
  const finish = commute
    ? (state.rides?.[0]?.departure ?? null) !== null ? state.rides[0].departure + 60 : null
    : (state.arrival ?? (watched ? watched.getTime() / 1000 : null)) !== null
      ? (state.arrival ?? watched.getTime() / 1000) + TRIP_GRACE : null;
  if (finish === null || finish >= nowSec) return;
  const device = await store.device(watch.token);
  if (!device) return;
  const status = await apns.liveActivity(device, activity.token, "end", state, null, 0);
  if (status === 200 || status === 400 || status === 410) {
    delete watch.activity;
    await store.updateWatch(id, watch);
  }
}

export async function checkAll(env, store, apns, fetchFn = fetch, now = new Date()) {
  const limit = Number(env.MAX_WATCHES_PER_RUN || 12);
  let checked = 0;
  const all = await store.allWatches();
  // The ones leaving soonest first, so a long list never starves what matters.
  all.sort((a, b) => (a[1].departure ?? "").localeCompare(b[1].departure ?? ""));
  for (const [id, watch] of all) {
    try { await endFinishedActivity(store, apns, id, watch, now.getTime() / 1000); }
    catch (error) { console.log(`${id}: ending activity failed ${error.message}`); }
    const arrival = parseTime(watch.arrival);
    if (arrival && arrival < new Date(now - 15 * 60000)) { await store.removeWatch(id); continue; }
    const departure = parseTime(watch.departure);
    if (departure && departure > new Date(now.getTime() + 2 * 3600000)) continue;
    // Only the looking up is limited; the rest of the list is still cleaned up.
    if (checked >= limit) continue;
    checked++;
    let found, current;
    try {
      found = await fetchJourney(env, watch.refreshToken, fetchFn, watch.server);
      current = summarize(found.journey);
    } catch (error) {
      console.log(`${id}: ${error.message}`);
      continue;
    }
    try { await tell(store, apns, id, watch, found, current, now.getTime() / 1000); }
    catch (error) { console.log(`${id}: ${error.message}`); }
  }
}

async function tell(store, apns, id, listed, found, current, nowSec) {
  // The lookup took a while: the app may have removed the watch or registered its activity since.
  const watch = await store.watch(id);
  if (!watch || watch.refreshToken !== listed.refreshToken) return;
  const device = await store.device(watch.token);
  const note = change(watch.seen ?? {}, current, Number(watch.threshold ?? 3), watch.destination ?? "",
    new Date(nowSec * 1000));
  let told = false;
  if (note && device && apns.configured) {
    const status = await apns.send(device, ...note, watch.kind ?? "trip");
    if (status === 410) { await store.removeDevice(watch.token); return; }
    told = status === 200;
  }
  const before = JSON.stringify(watch);
  watch.seen = nextSeen(watch.seen, current, told);
  if (current.arrival) watch.arrival = current.arrival;
  watch.server = found.server;
  if (JSON.stringify(watch) !== before) await store.updateWatch(id, watch);
  if (!device) return;
  try { await updateActivity(store, apns, id, watch, device, found.journey, nowSec); }
  catch (error) { console.log(`${id}: live activity error ${error.message}`); }
}

// ------------------------------------------------------------ HTTP

const json = (status, body = {}) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

export async function handle(request, env, store, apns) {
  const url = new URL(request.url);
  const parts = url.pathname.split("/").filter(Boolean);
  if (request.method === "GET") {
    if (parts[0] === "health" && parts.length === 1) {
      // Say whether the Apple key can be read, so a bad .p8 shows here and not as a bare 500.
      let key = "not set";
      if (apns.configured) { try { await apns.token(); key = "ok"; } catch (error) { key = `unreadable: ${error.message}`; } }
      return json(200, { ok: true, ...(await store.counts()), apns: apns.configured, apnsKey: key });
    }
    return json(404);
  }
  if (env.FLINK_PUSH_SECRET && request.headers.get("authorization") !== `Bearer ${env.FLINK_PUSH_SECRET}`) return json(401);
  const body = request.method === "DELETE" ? {} : await request.json().catch(() => ({}));
  const queryToken = url.searchParams.get("token");

  if (request.method === "POST" && parts.join("/") === "v1/devices" && body.token) {
    await store.putDevice(body);
    return json(200, { ok: true });
  }
  if (request.method === "POST" && parts.join("/") === "v1/test") {
    const device = body.token ? await store.device(body.token) : null;
    if (!device) return json(404);
    if (!apns.configured) return json(503, { error: "APNs key not configured" });
    try {
      const status = await apns.send(device, "Flink push works", "Delays and cancellations of your trips will reach you here.");
      return json(status === 200 ? 200 : 502, { apns: status, error: apns.lastReason ? `Apple says: ${apns.lastReason}` : undefined });
    } catch (error) {
      return json(502, { error: error.message });
    }
  }
  if (request.method === "PUT" && parts.length === 3 && parts[0] === "v1" && parts[1] === "activities") {
    const watch = await store.watch(parts[2]);
    if (!watch || watch.token !== body.token || !body.activityToken) return json(404);
    const old = watch.activity ?? {};
    watch.activity = { token: body.activityToken, state: body.state ?? old.state,
      destination: body.destination ?? watch.destination ?? "",
      sent: old.token === body.activityToken ? old.sent ?? null : null };
    await store.saveWatch(parts[2], watch);
    return json(200);
  }
  if (request.method === "PUT" && parts.length === 3 && parts[0] === "v1" && parts[1] === "watches") {
    if (!body.token || !(await store.device(body.token))) return json(404);
    if (!body.refreshToken) return json(400);
    const known = (await store.watch(parts[2])) ?? {};
    // Another journey under the same id starts afresh: its times aren't a change of the old one's.
    const old = known.refreshToken === body.refreshToken ? known : { activity: known.activity };
    const watch = { ...body };
    // Keep what was last seen, so a repeated watch doesn't notify again.
    watch.seen = old.seen ?? { departure: body.departure, arrival: body.arrival, cancelled: [] };
    for (const key of ["activity", "activityStarted", "server"]) if (old[key] !== undefined) watch[key] = old[key];
    await store.saveWatch(parts[2], watch);
    return json(200, { ok: true });
  }
  if (request.method === "DELETE" && parts.length === 3 && parts[0] === "v1") {
    if (parts[1] === "devices") { await store.removeDevice(parts[2]); return json(200, { ok: true }); }
    const watch = await store.watch(parts[2]);
    if (parts[1] === "activities") {
      if (watch && watch.token === queryToken) { delete watch.activity; await store.saveWatch(parts[2], watch); }
      return json(200, { ok: true });
    }
    if (parts[1] === "watches") {
      if (watch && (queryToken === null || watch.token === queryToken)) await store.removeWatch(parts[2]);
      return json(200, { ok: true });
    }
  }
  return json(404);
}

export default {
  fetch: async (request, env) => {
    try { return await handle(request, env, new D1Store(env.DB), new APNs(env)); }
    catch (error) { console.log(`error: ${error.message}`); return json(500, { error: error.message }); }
  },
  scheduled: (_event, env, ctx) => ctx.waitUntil(checkAll(env, new D1Store(env.DB), new APNs(env))),
};
