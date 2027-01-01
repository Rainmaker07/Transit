import test from "node:test";
import assert from "node:assert/strict";
import { summarize, change, activityState, handle, checkAll, APNs, parseTime, nextSeen, stopTokens, fetchJourney, muted } from "./worker.js";

class MemoryStore {
  constructor() { this.devices = {}; this.watches = {}; this.shares = {}; }
  async counts() { return { devices: Object.keys(this.devices).length, watches: Object.keys(this.watches).length }; }
  async device(t) { return this.devices[t] ?? null; }
  async putDevice(d) { this.devices[d.token] = d; }
  async share(id) { return this.shares[id] ?? null; }
  async putShare(id, watch, token) { await this.removeShares(watch); this.shares[id] = { watch, token }; }
  async removeShares(watch) { for (const [k, s] of Object.entries(this.shares)) if (s.watch === watch) delete this.shares[k]; }
  async removeDevice(t) { delete this.devices[t]; for (const [k, w] of Object.entries(this.watches)) if (w.token === t) delete this.watches[k]; }
  async watch(id) { return this.watches[id] ? structuredClone(this.watches[id]) : null; }
  async saveWatch(id, w) { this.watches[id] = structuredClone(w); }
  async updateWatch(id, w) { if (this.watches[id]) this.watches[id] = structuredClone(w); }
  async removeWatch(id) { delete this.watches[id]; await this.removeShares(id); }
  async allWatches() { return Object.entries(this.watches).map(([k, w]) => [k, structuredClone(w)]); }
}

const journey = (dep, arr, extra = {}) => ({ legs: [{ line: { name: "S2", product: "suburban" }, origin: { name: "A" },
  destination: { name: "B" }, departure: dep, arrival: arr, ...extra }] });
const fakeApns = () => { const sent = []; return { sent, configured: true,
  send: async (d, t, b) => { sent.push([t, b]); return 200; },
  liveActivity: async (d, tok, ev) => { sent.push(["activity", ev]); return 200; } }; };
const req = (method, path, body) => new Request(`https://x.test${path}`, { method, body: body ? JSON.stringify(body) : undefined });

test("summarize lists the cancelled rides", () => {
  const s = summarize(journey("2026-01-01T10:00:00Z", "2026-01-01T10:20:00Z", { cancelled: true }));
  assert.deepEqual(s.cancelled, ["S2 from A"]);
});

test("change reports a delay at the threshold only", () => {
  const seen = { departure: "2026-01-01T10:00:00Z", arrival: "2026-01-01T10:20:00Z", cancelled: [] };
  assert.equal(change(seen, { ...seen, arrival: "2026-01-01T10:22:00Z" }, 3, "Home"), null);
  const note = change(seen, { ...seen, arrival: "2026-01-01T10:24:00Z" }, 3, "Home");
  assert.match(note[0], /^4 min later: now arrives 11:24$/);
});

test("a new cancellation wins over a delay", () => {
  const seen = { departure: "2026-01-01T10:00:00Z", arrival: "2026-01-01T10:20:00Z", cancelled: [] };
  const note = change(seen, { ...seen, cancelled: ["S2 from A"] }, 3, "Home");
  assert.match(note[0], /^Cancelled: S2 from A/);
});

test("a new departure time is not told once the ride has left", () => {
  const seen = { departure: "2026-01-01T10:00:00Z", arrival: "2026-01-01T10:20:00Z", cancelled: [] };
  const late = { ...seen, departure: "2026-01-01T10:05:00Z" };
  assert.ok(change(seen, late, 3, "Home", new Date("2026-01-01T10:01:00Z")));
  assert.equal(change(seen, late, 3, "Home", new Date("2026-01-01T10:06:00Z")), null);
});

test("activity state keeps hints and shifts the leave time", () => {
  const first = activityState(journey("2026-01-01T10:00:00Z", "2026-01-01T10:20:00Z"));
  const base = { ...first, leaveAt: first.leaveAt - 300, rides: [{ ...first.rides[0], hint: "front" }] };
  const later = activityState(journey("2026-01-01T10:05:00Z", "2026-01-01T10:25:00Z"), base);
  assert.equal(later.rides[0].hint, "front");
  assert.equal(later.leaveAt, base.leaveAt + 300);
});

test("activity state keeps a walk to the address that only the app knows", () => {
  const first = activityState(journey("2026-01-01T10:00:00Z", "2026-01-01T10:20:00Z"));
  const base = { ...first, arrival: first.arrival + 600 };
  const later = activityState(journey("2026-01-01T10:05:00Z", "2026-01-01T10:25:00Z"), base);
  assert.equal(later.arrival, base.arrival + 300);
});

test("devices and watches over HTTP, with the secret", async () => {
  const store = new MemoryStore(), apns = fakeApns(), env = { FLINK_PUSH_SECRET: "s" };
  const auth = (r) => new Request(r, { headers: { authorization: "Bearer s" } });
  assert.equal((await handle(req("POST", "/v1/devices", { token: "t" }), env, store, apns)).status, 401);
  assert.equal((await handle(auth(req("POST", "/v1/devices", { token: "t", bundleId: "b" })), env, store, apns)).status, 200);
  assert.equal((await handle(auth(req("PUT", "/v1/watches/w1", { token: "t", refreshToken: "r", departure: "d", arrival: "a" })), env, store, apns)).status, 200);
  assert.equal((await handle(req("GET", "/health"), env, store, apns).then((r) => r.json())).watches, 1);
  assert.equal((await handle(auth(req("PUT", "/v1/watches/w2", { token: "nobody", refreshToken: "r" })), env, store, apns)).status, 404);
  assert.equal((await handle(auth(req("DELETE", "/v1/watches/w1?token=wrong")), env, store, apns)).status, 200);
  assert.equal(Object.keys(store.watches).length, 1);
  await handle(auth(req("DELETE", "/v1/watches/w1?token=t")), env, store, apns);
  assert.equal(Object.keys(store.watches).length, 0);
});

test("a delayed trip sends one alert and then stays quiet", async () => {
  const store = new MemoryStore(), apns = fakeApns();
  const now = new Date("2026-01-01T09:30:00Z");
  await store.putDevice({ token: "t", bundleId: "b" });
  await store.saveWatch("w", { token: "t", refreshToken: "r", destination: "Home", threshold: 3,
    departure: "2026-01-01T10:00:00Z", arrival: "2026-01-01T10:20:00Z",
    seen: { departure: "2026-01-01T10:00:00Z", arrival: "2026-01-01T10:20:00Z", cancelled: [] } });
  const fetchFn = async () => new Response(JSON.stringify({ journey: journey("2026-01-01T10:05:00Z", "2026-01-01T10:25:00Z") }));
  await checkAll({}, store, apns, fetchFn, now);
  assert.equal(apns.sent.filter((s) => s[0] !== "activity").length, 1);
  await checkAll({}, store, apns, fetchFn, now);
  assert.equal(apns.sent.filter((s) => s[0] !== "activity").length, 1);
});

test("old and far-off watches are skipped or removed", async () => {
  const store = new MemoryStore(), apns = fakeApns();
  const now = new Date("2026-01-01T09:30:00Z");
  await store.putDevice({ token: "t" });
  await store.saveWatch("old", { token: "t", refreshToken: "r", arrival: "2026-01-01T08:00:00Z", seen: {} });
  await store.saveWatch("far", { token: "t", refreshToken: "r", departure: "2026-01-01T15:00:00Z", seen: {} });
  let calls = 0;
  await checkAll({}, store, apns, async () => { calls++; return new Response("{}"); }, now);
  assert.equal(calls, 0);
  assert.deepEqual(Object.keys(store.watches), ["far"]);
});

test("the APNs token is a valid ES256 JWT", async () => {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----`;
  const calls = [];
  const apns = new APNs({ APNS_KEY_P8: pem, APNS_KEY_ID: "KID", APNS_TEAM_ID: "TEAM" },
    async (url, init) => { calls.push([url, init]); return new Response("{}", { status: 200 }); });
  assert.equal(await apns.send({ token: "dev", bundleId: "b", environment: "development" }, "T", "B"), 200);
  assert.match(calls[0][0], /^https:\/\/api\.sandbox\.push\.apple\.com\/3\/device\/dev$/);
  const jwt = calls[0][1].headers.authorization.replace("bearer ", "");
  const [h, p, s] = jwt.split(".");
  const raw = (x) => Uint8Array.from(atob(x.replaceAll("-", "+").replaceAll("_", "/")), (c) => c.charCodeAt(0));
  assert.equal(JSON.parse(new TextDecoder().decode(raw(h))).kid, "KID");
  assert.equal(JSON.parse(new TextDecoder().decode(raw(p))).iss, "TEAM");
  assert.ok(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, pair.publicKey, raw(s), new TextEncoder().encode(`${h}.${p}`)));
  assert.equal(parseTime("nonsense"), null);
});

test("health says when the Apple key is unreadable", async () => {
  const store = new MemoryStore();
  const apns = new APNs({ APNS_KEY_P8: "not a key", APNS_KEY_ID: "k", APNS_TEAM_ID: "t" });
  const body = await (await handle(req("GET", "/health"), {}, store, apns)).json();
  assert.match(body.apnsKey, /^unreadable/);
});

test("a refused test push passes Apple's reason on", async () => {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----`;
  const apns = new APNs({ APNS_KEY_P8: pem, APNS_KEY_ID: "k", APNS_TEAM_ID: "t" },
    async () => new Response(JSON.stringify({ reason: "BadDeviceToken" }), { status: 400 }));
  const store = new MemoryStore();
  await store.putDevice({ token: "dev", bundleId: "b" });
  const response = await handle(req("POST", "/v1/test", { token: "dev" }), {}, store, apns);
  assert.equal(response.status, 502);
  assert.match((await response.json()).error, /BadDeviceToken/);
});

test("the activity is drawn again as its moments pass", async () => {
  const { activitySignature, nextStale } = await import("./worker.js");
  const state = activityState(journey("2026-01-01T10:00:00Z", "2026-01-01T10:20:00Z"));
  assert.notEqual(activitySignature(state, state.leaveAt - 10), activitySignature(state, state.leaveAt + 10));
  assert.equal(nextStale(state, state.leaveAt - 10), Math.floor(state.leaveAt) + 1);
});

test("fetch is not called as a method of the APNs object", async () => {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----`;
  let boundTo = "unset";
  const apns = new APNs({ APNS_KEY_P8: pem, APNS_KEY_ID: "k", APNS_TEAM_ID: "t" }, function () {
    boundTo = this; return Promise.resolve(new Response("{}", { status: 200 }));
  });
  await apns.send({ token: "d", bundleId: "b" }, "T", "B");
  assert.equal(boundTo, undefined);
});

test("an activity is ended even when the finished trip can no longer be fetched", async () => {
  const store = new MemoryStore(), apns = fakeApns();
  const now = new Date("2026-01-01T10:30:00Z");
  await store.putDevice({ token: "t" });
  const state = activityState(journey("2026-01-01T10:00:00Z", "2026-01-01T10:20:00Z"));
  await store.saveWatch("w", { token: "t", refreshToken: "r", arrival: "2026-01-01T10:20:00Z", activity: { token: "a", state }, seen: {} });
  await checkAll({}, store, apns, async () => new Response("gone", { status: 404 }), now);
  assert.deepEqual(apns.sent, [["activity", "end"]]);
  // Kept, to be sent again.
  assert.equal(store.watches.w.activity.ends, 1);
});

test("a commute countdown is ended a minute after the first ride leaves", async () => {
  const store = new MemoryStore(), apns = fakeApns();
  const now = new Date("2026-01-01T10:02:00Z");
  await store.putDevice({ token: "t" });
  const state = activityState(journey("2026-01-01T10:00:00Z", "2026-01-01T10:20:00Z"));
  await store.saveWatch("w", { token: "t", kind: "commute", refreshToken: "r", arrival: "2026-01-01T10:20:00Z", activity: { token: "a", state }, seen: {} });
  await checkAll({}, store, apns, async () => new Response("gone", { status: 404 }), now);
  assert.deepEqual(apns.sent, [["activity", "end"]]);
});

test("a finished trip stays five minutes and is then ended for good", async () => {
  const state = activityState(journey("2026-01-01T10:00:00Z", "2026-01-01T10:20:00Z"));
  const run = async (now) => {
    const store = new MemoryStore(), apns = fakeApns();
    await store.putDevice({ token: "t" });
    await store.saveWatch("w", { token: "t", refreshToken: "r", arrival: "2026-01-01T10:20:00Z", activity: { token: "a", state }, seen: {} });
    await checkAll({}, store, apns, async () => new Response("gone", { status: 404 }), new Date(now));
    return apns.sent;
  };
  assert.deepEqual(await run("2026-01-01T10:24:00Z"), []);
  assert.deepEqual(await run("2026-01-01T10:26:00Z"), [["activity", "end"]]);
});

const followed = { token: "t", refreshToken: "r", destination: "Home", threshold: 3,
  departure: "2026-01-01T10:00:00Z", arrival: "2026-01-01T10:20:00Z",
  seen: { departure: "2026-01-01T10:00:00Z", arrival: "2026-01-01T10:20:00Z", cancelled: [] } };

test("a delay that grows a minute at a time is told once it reaches the threshold", async () => {
  const store = new MemoryStore(), apns = fakeApns();
  await store.putDevice({ token: "t", bundleId: "b" });
  await store.saveWatch("w", followed);
  for (const late of [1, 2, 3, 4]) {
    const fetchFn = async () => new Response(JSON.stringify({ journey: journey(`2026-01-01T10:0${late}:00Z`, `2026-01-01T10:2${late}:00Z`) }));
    await checkAll({}, store, apns, fetchFn, new Date("2026-01-01T09:30:00Z"));
  }
  assert.equal(apns.sent.filter((s) => s[0] !== "activity").length, 1);
  assert.match(apns.sent[0][0], /^3 min later/);
});

test("a journey the first timetable server doesn't know is asked of the other", async () => {
  const store = new MemoryStore(), apns = fakeApns(), asked = [];
  await store.putDevice({ token: "t", bundleId: "b" });
  await store.saveWatch("w", followed);
  const fetchFn = async (url) => {
    asked.push(new URL(url).host);
    return url.includes("vbb") ? new Response(JSON.stringify({ journey: journey("2026-01-01T10:05:00Z", "2026-01-01T10:25:00Z") }))
      : new Response("{}", { status: 404 });
  };
  await checkAll({}, store, apns, fetchFn, new Date("2026-01-01T09:30:00Z"));
  assert.equal(apns.sent.filter((s) => s[0] !== "activity").length, 1);
  await checkAll({}, store, apns, fetchFn, new Date("2026-01-01T09:31:00Z"));
  assert.deepEqual(asked, ["v6.bvg.transport.rest", "v6.vbb.transport.rest", "v6.vbb.transport.rest"]);
});

test("a watch removed during the lookup stays removed and tells nothing", async () => {
  const store = new MemoryStore(), apns = fakeApns();
  await store.putDevice({ token: "t", bundleId: "b" });
  await store.saveWatch("w", followed);
  const fetchFn = async () => {
    await store.removeWatch("w");
    return new Response(JSON.stringify({ journey: journey("2026-01-01T10:09:00Z", "2026-01-01T10:29:00Z") }));
  };
  await checkAll({}, store, apns, fetchFn, new Date("2026-01-01T09:30:00Z"));
  assert.deepEqual(apns.sent, []);
  assert.deepEqual(store.watches, {});
});

test("an alert Apple didn't take is tried again", async () => {
  const store = new MemoryStore(), apns = fakeApns();
  let tries = 0;
  apns.send = async () => (++tries === 1 ? 503 : 200);
  await store.putDevice({ token: "t", bundleId: "b" });
  await store.saveWatch("w", followed);
  const fetchFn = async () => new Response(JSON.stringify({ journey: journey("2026-01-01T10:05:00Z", "2026-01-01T10:25:00Z") }));
  for (let i = 0; i < 3; i++) await checkAll({}, store, apns, fetchFn, new Date("2026-01-01T09:30:00Z"));
  assert.equal(tries, 2);
});

const changing = (arrival) => ({ legs: [
  { line: { name: "U7" }, origin: { name: "A" }, destination: { name: "Hermannplatz" }, departure: "2026-01-01T10:00:00Z", arrival },
  { line: { name: "U8" }, origin: { name: "Hermannplatz" }, destination: { name: "C" }, departure: "2026-01-01T10:14:00Z",
    plannedDeparture: "2026-01-01T10:14:00Z", arrival: "2026-01-01T10:30:00Z" },
] });

test("a change that stops working is told once, and again when it breaks again", () => {
  const fine = summarize(changing("2026-01-01T10:12:00Z"));
  const broken = summarize(changing("2026-01-01T10:16:00Z"));
  const seen = nextSeen(null, fine, false);
  const note = change(seen, broken, 3, "C", new Date("2026-01-01T10:05:00Z"));
  assert.equal(note[0], "You will miss the U8");
  assert.match(note[1], /reaches Hermannplatz at 11:16, and the U8 leaves at 11:14/);
  const told = nextSeen(seen, broken, true);
  assert.equal(change(told, broken, 3, "C", new Date("2026-01-01T10:06:00Z")), null);
  assert.ok(change(nextSeen(told, fine, false), broken, 3, "C", new Date("2026-01-01T10:07:00Z")));
});

const stopsToken = (tokens) => "flink-stops:" + Buffer.from(JSON.stringify({ parts: tokens.map((token) => ({ token })),
  stops: [{ place: { name: "Schöneberg" } }] })).toString("base64");

test("a trip with stops is looked up part by part", async () => {
  assert.deepEqual(stopTokens(stopsToken(["a", "b"])), ["a", "b"]);
  const asked = [];
  const fetchFn = async (url) => { asked.push(url); return new Response(JSON.stringify({ journey: changing("2026-01-01T10:12:00Z") })); };
  const { journey } = await fetchJourney({ TIMETABLE: "https://t.test" }, stopsToken(["a", "b"]), fetchFn);
  assert.equal(journey.legs.length, 4);
  assert.equal(asked.length, 2);
});

test("a shared trip has a page without addresses, which ends with the watch", async () => {
  const store = new MemoryStore(), apns = fakeApns();
  const fetchFn = async () => new Response(JSON.stringify({ journey: {
    legs: [{ walking: true, origin: { address: "Secretstr. 1" }, destination: { name: "A" } }, ...changing("2026-01-01T10:12:00Z").legs] } }));
  const call = (method, path, body) => handle(req(method, path, body), {}, store, apns, fetchFn);
  const registered = await call("POST", "/v1/devices", { token: "t" }).then((r) => r.json());
  assert.ok(registered.tells.includes("share"));
  await call("PUT", "/v1/watches/w1", { token: "t", refreshToken: "r", destination: "Secretstr. 1", title: "To Secretstr. 1" });
  assert.equal((await call("PUT", "/v1/shares/w1", { token: "other" })).status, 404);
  const { id } = await call("PUT", "/v1/shares/w1", { token: "t" }).then((r) => r.json());
  assert.match(id, /^[0-9a-f]{32}$/);
  const page = await call("GET", `/t/${id}`);
  const html = await page.text();
  assert.equal(page.status, 200);
  assert.match(page.headers.get("content-security-policy"), /default-src 'none'/);
  assert.match(html, /U8/);
  assert.ok(!html.includes("Secretstr"));
  // The same link is kept when asked for again.
  assert.equal((await call("PUT", "/v1/shares/w1", { token: "t", id }).then((r) => r.json())).id, id);
  await call("DELETE", "/v1/watches/w1?token=t");
  assert.equal((await call("GET", `/t/${id}`)).status, 404);
});

test("stopping the sharing removes the page", async () => {
  const store = new MemoryStore(), apns = fakeApns();
  const fetchFn = async () => new Response(JSON.stringify({ journey: changing("2026-01-01T10:12:00Z") }));
  const call = (method, path, body) => handle(req(method, path, body), {}, store, apns, fetchFn);
  await call("POST", "/v1/devices", { token: "t" });
  await call("PUT", "/v1/watches/w1", { token: "t", refreshToken: "r" });
  const { id } = await call("PUT", "/v1/shares/w1", { token: "t" }).then((r) => r.json());
  await call("DELETE", "/v1/shares/w1?token=t");
  assert.equal((await call("GET", `/t/${id}`)).status, 404);
  assert.equal(Object.keys(store.watches).length, 1);
});

test("notes the user muted are recognised", () => {
  const late = ["4 min later: now arrives 08:24", ""];
  assert.equal(muted({}, late), false);
  assert.equal(muted({ never: ["late"] }, late), true);
  assert.equal(muted({ quiet: ["late"] }, late), false);
  assert.equal(muted({ quiet: ["late"], activity: { token: "a" } }, late), true);
  assert.equal(muted({ never: ["cancelled"] }, ["Cancelled: U8 from U Hermannplatz", ""]), true);
});

test("the end of an activity is sent five times, a minute apart, then forgotten", async () => {
  const state = activityState(journey("2026-01-01T10:00:00Z", "2026-01-01T10:20:00Z"));
  const store = new MemoryStore(), apns = fakeApns();
  await store.putDevice({ token: "t" });
  await store.saveWatch("w", { token: "t", refreshToken: "r", arrival: "2026-01-01T10:20:00Z", activity: { token: "a", state }, seen: {} });
  const gone = async () => { throw new Error("gone"); };
  for (let minute = 26; minute < 33; minute++) await checkAll({}, store, apns, gone, new Date(`2026-01-01T10:${minute}:00Z`));
  assert.equal(apns.sent.filter((s) => s[1] === "end").length, 5);
  assert.equal(store.watches.w.activity, undefined);
});

test("a token the timetable refuses is replaced by the runs of the rides", async () => {
  const store = new MemoryStore(), apns = fakeApns();
  await store.putDevice({ token: "t", bundleId: "b" });
  await store.saveWatch("w", { ...followed, walkBefore: 300, walkAfter: 0,
    rides: [{ tripId: "run1", from: "900000001", to: "900000002", fromName: "A", toName: "B", line: "S2" }] });
  const fetchFn = async (url) => url.includes("/journeys/") ? new Response("{}", { status: 400 })
    : new Response(JSON.stringify({ trip: { stopovers: [
      { stop: { id: "900000001" }, plannedDeparture: "2026-01-01T10:05:00Z", departure: "2026-01-01T10:09:00Z" },
      { stop: { id: "900000002" }, plannedArrival: "2026-01-01T10:20:00Z", arrival: "2026-01-01T10:24:00Z" },
    ] } }));
  await checkAll({}, store, apns, fetchFn, new Date("2026-01-01T09:30:00Z"));
  assert.equal(apns.sent.filter((s) => s[0] !== "activity").length, 1);
  assert.match(apns.sent[0][0], /^4 min later/);
});
