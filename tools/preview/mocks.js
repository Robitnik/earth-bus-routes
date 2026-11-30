import base from "../../mod/ui/modules/apps/EarthBusHud/mockdata/snapshot.json"
import { shiftMenuStates, shiftHudStates } from "./mocks_shift.js"
import { specialsMenuStates, specialsHudStates } from "./mocks_specials.js"
const clone = o => JSON.parse(JSON.stringify(o))

export const HUD_STATES = {
  approach: clone(base),
  late: { ...clone(base), next: { ...base.next, delta: 205 } },
  early: { ...clone(base), next: { ...base.next, delta: -140 } },
  ontime: { ...clone(base), next: { ...base.next, delta: 12 }, requested: false, waitingNext: 0 },
  atstop: { ...clone(base), phase: "atStop", atStop: { alightLeft: 3, boardLeft: 5, doorsHint: false }, lastBoard: 2, lastAlight: 1 },
  doors: { ...clone(base), phase: "atStop", atStop: { alightLeft: 3, boardLeft: 5, doorsHint: true } },
  full: { ...clone(base), onboard: 79, capacity: 80, seats: 25, score: { points: 512, grade: "C", parts: {} } },
  free: { ...clone(base), scheduled: false, next: { ...base.next, sched: null, delta: null } },
  ghostbehind: { ...clone(base), ghost: { points: 812, grade: "B", delta: 12, text: "+0:12" } },
  ghostahead: { ...clone(base), ghost: { points: 812, grade: "B", delta: -7, text: "\u22120:07" } },
  ghostwait: { ...clone(base), ghost: { points: 812, grade: "B" } },
  note: { ...clone(base), noteSeq: 1, notes: [{ text: "Moving with doors open", points: -50 }] },
  limit: { ...clone(base), rules: { limit: 50, over: false, doorsMoving: false, signal: { side: "L", on: true } } },
  speeding: { ...clone(base), rules: { limit: 50, over: true, doorsMoving: false, signal: { side: "L", on: false } }, noteSeq: 1, notes: [{ text: "Speeding", points: 0 }] },
  doorsmoving: { ...clone(base), rules: { limit: 90, over: false, doorsMoving: true, signal: null } },
  signalhint: { ...clone(base), phase: "atStop", atStop: { alightLeft: 0, boardLeft: 0, doorsHint: false }, rules: { limit: null, over: false, doorsMoving: false, signal: { side: "L", on: false } } },
  pastmissed: { ...clone(base), past: { name: "Nové Město nad Metují, náměstí", index: 4, outcome: "missed" } },
  pastpassed: { ...clone(base), past: { name: "Nové Město nad Metují, náměstí", index: 4, outcome: "passed" }, next: { ...base.next, delta: 12 } },
  shortname: { ...clone(base), stops: [{ ...base.stops[0], name: "Krčín, most" }, ...base.stops.slice(1)], requested: false },
  idle: { idle: true },
  armed: { armed: { ref: "305", colour: "#2f9e8f", to: "Hradec Králové", stop: "Náchod, aut. nádraží", dist: 3420, units: "km/h" } },
  done: { finished: true, result: { grade: "A", points: 874 } },
  mph: { ...clone(base), units: "mph" },
  // plan 006 A: the LED board and the live comfort (data under `cabin`)
  ledrequest: { ...clone(base), requested: false, cabin: { led: { stop: base.next.name, line: "305", dest: "Hradec Králové", onRequest: true, requested: false, bellSeq: 0, last: false, here: false },
    comfort: { standing: 0, seats: 25, cup: 3.2, spill: false, falls: 0, fallSeq: 0 } } },
  ledasked: { ...clone(base), cabin: { led: { stop: base.next.name, line: "305", dest: "Hradec Králové", onRequest: false, requested: true, bellSeq: 1, last: false, here: false },
    comfort: { standing: 9, seats: 25, cup: -11.5, spill: false, falls: 0, fallSeq: 0 } } },
  standing: { ...clone(base), onboard: 52, capacity: 80, cabin: { led: { stop: base.next.name, line: "305", dest: "Hradec Králové", onRequest: false, requested: false, bellSeq: 0, last: false, here: false },
    comfort: { standing: 27, seats: 25, cup: 24, spill: true, falls: 1, fallSeq: 1 } }, noteSeq: 1, notes: [{ text: "Passenger fell", points: -30 }] },
  waiting: { ...clone(base), phase: "atStop", atStop: { alightLeft: 0, boardLeft: 0, doorsHint: true }, next: { ...base.next, delta: -300 }, requested: false, waitingNext: 0,
    cabin: { led: { stop: base.next.name, line: "305", dest: "Hradec Králové", onRequest: false, requested: false, bellSeq: 0, last: false, here: true, waitSec: 312 },
    comfort: { standing: 0, seats: 25, cup: 0, spill: false, falls: 0, fallSeq: 0 } } },
  radio: { ...clone(base), dispatch: { key: "school", params: { stop: "Náchod, ZŠ Plhov", n: 11 }, kind: "event", seq: 1 } },
  transfer: { ...clone(base), dispatch: { key: "connection", params: { stop: "Náchod, aut. nádraží", ref: "360", time: "14:31", mins: 3 }, kind: "transfer", seq: 2 } },
  breakdown: { ...clone(base), breakdown: { state: "fault", kind: "engine" } },
  breakdowncalled: { ...clone(base), breakdown: { state: "called", due: 28920, no: 41 }, dispatch: { key: "replacementCalled", params: { time: "08:02" }, kind: "info", seq: 3 } },
  breakdownwalk: { ...clone(base), breakdown: { state: "walk", no: 41, name: "Iveco Crossway", dist: 34 } },
  inspection: { ...clone(base), inspection: true, dispatch: { key: "inspectors", params: { stop: "Náchod, aut. nádraží" }, kind: "event", seq: 4 }, cabin: { led: { stop: base.next.name, line: "305", dest: "Hradec Králové", onRequest: false, requested: false, bellSeq: 0, last: false, here: false } } },
  hold: { ...clone(base), phase: "atStop", atStop: { alightLeft: 0, boardLeft: 0, doorsHint: false }, hold: { ref: "360", left: 95 } },
  // plan 012: a detour, its banner and the closed stops struck out in the list
  detour: { ...clone(base), stops: base.stops.map((s, i) => (i === 1 || i === 2 ? { ...s, skipped: true } : s)),
    detour: { reason: "works", from: base.stops[0].name, to: base.stops[3].name, stops: base.stops[1].name + ", " + base.stops[2].name, count: 2 },
    dispatch: { key: "detour", params: { from: base.stops[0].name, to: base.stops[3].name, stops: base.stops[1].name + ", " + base.stops[2].name }, kind: "event", seq: 3 } },
  // plan 011: the special passengers: at the stop a wheelchair waits for the bus to kneel, a pram is boarding; before it who waits
  special: { ...clone(base), phase: "atStop", atStop: { alightLeft: 0, boardLeft: 2, doorsHint: false, specialLeft: 2 }, kneeling: false,
    special: [{ kind: "wheelchair", state: "waiting", need: "kneel" }, { kind: "pram", state: "boarding", left: 4 }] },
  specialwait: { ...clone(base), special: [{ kind: "bike", state: "waiting" }] },
}

const lines = [
  { ref: "305", colour: "#2f9e8f" }, { ref: "308", colour: "#c0572b" }, { ref: "309", colour: "#4a6fc7" }, { ref: "302", colour: "#c9a227" }, { ref: "334", colour: "#8a4fb0" }, { ref: "392", colour: "#2d2d2d" },
]
const common = {
  version: "0.2.0", earth: true, reason: "ok", error: null, loading: null, units: "km/h", day: 3, nowSec: 27300, tripActive: false, starting: false, source: { choice: "auto", supported: true }, voice: { on: true, supported: true, state: "ready" }, pax: { crowd: true, special: true, sounds: false, count: 2 },
  service: { up: true, version: "0.1.0", port: 47630 }, pos: { lat: 50.41573, lon: 16.16261 },
  place: { street: "Masarykovo náměstí", place: "Náchod", country: "Czechia" }, mapCredit: "© OpenStreetMap contributors",
  stats: { trips: 7, passengers: 214, points: 5120 },
}
const stations = [
  { id: 1, name: "Náchod, Masarykovo náměstí", dist: 124, dir: "NE", station: false, platforms: 2, lines: lines.slice(0, 5), lineCount: 7 },
  { id: 2, name: "Náchod, autobusové nádraží", dist: 310, dir: "S", station: true, platforms: 8, lines: lines, lineCount: 14 },
  { id: 3, name: "Náchod, Okresní soud", dist: 412, dir: "W", station: false, platforms: 2, lines: lines.slice(0, 2), lineCount: 2 },
  { id: 4, name: "Náchod, Staré Město, rozcestí", dist: 560, dir: "NW", station: false, platforms: 1, lines: [lines[2]], lineCount: 1 },
]
const stopNames = ["Náchod, aut. nádraží", "Náchod, Masarykovo náměstí", "Náchod, Staré Město, rozcestí", "Vrchoviny, rozcestí", "Nové Město nad Metují, Malecí nemocnice", "Nové Město nad Metují, Krčín, most", "Černilov, kino", "Sněžka", "Hradec Králové, Šimkova", "Hradec Králové, Pospíšilova", "Hradec Králové, terminál"]
const rstops = stopNames.map((name, i) => ({ i: i + 1, name, km: Math.round(i * 5.4 * 10) / 10 }))
const route = { source: { kind: "db", parts: "osm+gtfs", feeds: "Mobility Database 991", lic: "CC-BY" },
  id: 6964117, ref: "305", colour: "#2f9e8f", name: "305: Náchod - Hradec Králové", from: "Náchod", to: "Hradec Králové", network: "IREDO", operator: "ICOM transport a.s.",
  kind: "regional", loop: false, km: 54.2, stopCount: stopNames.length, minutes: 86, incomplete: false, gaps: 0, stops: rstops,
  periods: [
    { from: 5, to: 6, minutes: 60 }, { from: 6, to: 9, minutes: 30, peak: true }, { from: 9, to: 15, minutes: 60 }, { from: 15, to: 18, minutes: 30, peak: true },
    { from: 18, to: 21, minutes: 60 }, { from: 21, to: 24, minutes: 120 }, { from: 0, to: 5 },
  ],
  tripsToday: 17, first: "05:30", last: "22:30",
}
const start = { mode: "here", index: 2, stopName: stopNames[1], timeSec: 27300, timeLabel: "07:35", tomorrow: false, dep: 1, reverseId: 6964118, reversed: false,
  deps: [{ trip: 4, sec: 27600, label: "07:40" }, { trip: 5, sec: 29400, label: "08:10" }, { trip: 6, sec: 31200, label: "08:40" }, { trip: 7, sec: 33000, label: "09:10" }, { trip: 8, sec: 34800, label: "09:40" }] }
const sel = { station: stations[0], lines: lines.slice(0, 4).map((l, i) => ({ id: i + 1, ref: l.ref, colour: l.colour, network: "IREDO", operator: i % 2 ? "ČSAD Náchod" : "ICOM transport a.s.",
  variants: [{ id: 100 + i * 2, label: "Náchod → Hradec Králové", from: "Náchod", to: "Hradec Králové" }, { id: 101 + i * 2, label: "Hradec Králové → Náchod", from: "Hradec Králové", to: "Náchod" }] })) }

export const MENU_STATES = {
  nearby: { ...common, screen: "nearby", stations },
  nexttrip: { ...common, screen: "nearby", stations, nextTrip: { routeId: 6964117, ref: "305", colour: "#2f9e8f", to: "Hradec Králové", from: "Náchod", stopName: "Náchod, Masarykovo náměstí", label: "07:40", inMin: 6, wait: true, tomorrow: false, place: "from", source: "gtfs" } },
  nexttripjump: { ...common, screen: "nearby", stations, nextTrip: { routeId: 6964117, ref: "363", colour: "#c0572b", to: "Police nad Metují, aut. st.", from: "Náchod", stopName: "Náchod, Masarykovo náměstí", label: "11:05", inMin: 210, wait: false, tomorrow: false, place: "through", source: "generated" } },
  loading: { ...common, screen: "nearby", loading: "nearby" },
  down: { ...common, screen: "nearby", error: "service_down", service: { up: false, error: "connect timeout", port: 47630 } },
  empty: { ...common, screen: "nearby", stations: [] },
  lines: { ...common, screen: "lines", stations, ...sel },
  route: { ...common, screen: "route", stations, ...sel, route, start },
  routefirst: { ...common, screen: "route", stations, ...sel, route: { ...route, incomplete: true }, start: { ...start, mode: "first", index: 1 } },
  trip: { ...common, screen: "trip", tripActive: true, route },
  result: { ...common, screen: "result", result: { show: true, points: 874, grade: "A", stars: 4, parts: { punctuality: 0.91, service: 1, comfort: 0.78, safety: 0.95 }, passengers: 63, revenue: 94.5,
    served: 10, planned: 10, missed: 0, notes: [{ text: "Left early", points: -25 }, { text: "Moving with doors open", points: -50 }], ref: "305", colour: "#2f9e8f", from: "Náchod", to: "Hradec Králové",
    record: true, previous: 801, minutes: 84, canReverse: true, totals: { trips: 8, passengers: 277, points: 5994 }, scheduled: true } },
  mph: { ...common, screen: "nearby", units: "mph", stations },
}

// ---- manual mode
const chain = [
  { name: "Náchod, autobusové nádraží", lat: 50.4157, lon: 16.1626, station: true },
  { name: "Police nad Metují, náměstí", lat: 50.5262, lon: 16.2437, station: false },
  { name: "Broumov, autobusové nádraží", lat: 50.5855, lon: 16.332, station: true },
]
const roadLine = [[50.4157, 16.1626], [50.43, 16.17], [50.46, 16.2], [50.5, 16.22], [50.5262, 16.2437], [50.54, 16.27], [50.56, 16.3], [50.5855, 16.332]]
const cands = [
  { id: 1, name: "Broumov, autobusové nádraží", dist: 21400, dir: "NE", station: true, ahead: true, lat: 50.5855, lon: 16.332 },
  { id: 2, name: "Hradec Králové, terminál", dist: 24100, dir: "SW", station: true, ahead: false, lat: 50.2, lon: 15.83 },
  { id: 3, name: "Jaroměř, autobusové nádraží", dist: 17200, dir: "W", station: true, ahead: false, lat: 50.354, lon: 15.926 },
  { id: 4, name: "Velké Poříčí, náměstí", dist: 2700, dir: "NE", station: false, ahead: true, lat: 50.4397, lon: 16.1884 },
  { id: 5, name: "Hronov, Rokytnice", dist: 8100, dir: "E", station: false, ahead: true, lat: 50.4825, lon: 16.1945 },
  { id: 6, name: "Česká Skalice, náměstí", dist: 9100, dir: "SW", station: false, ahead: false, lat: 50.3907, lon: 16.0536 },
]
const build = {
  points: chain.slice(0, 2), line: roadLine.slice(0, 5), legs: [{ from: chain[0].name, to: chain[1].name, km: 13.2, min: 21, ready: true }],
  km: 13.2, minutes: 21, mode: "all", straight: false, cands, candKind: "ring", query: null, busy: {}, err: null, pathErr: null, alongErr: null,
  stops: null, ref: "", colour: "#7f6bb7", customColour: null, name: null, canFinish: true, full: false, maxPoints: 25, saved: false, justSaved: false,
}
const buildStops = [
  { id: "w1", name: chain[0].name, km: 0, chosen: true, on: true, lat: 50.4157, lon: 16.1626 },
  { id: "1", name: "Náchod, Pavlišov", km: 2.1, chosen: false, on: true, lat: 50.43, lon: 16.17 },
  { id: "2", name: "Velké Poříčí, náměstí", km: 4.4, chosen: false, on: true, lat: 50.4397, lon: 16.1884 },
  { id: "3", name: "Velké Poříčí, škola", km: 5.2, chosen: false, on: false, lat: 50.45, lon: 16.19 },
  { id: "4", name: "Hronov, Rokytnice", km: 8.0, chosen: false, on: true, lat: 50.4825, lon: 16.1945 },
  { id: "w2", name: chain[1].name, km: 13.2, chosen: true, on: true, lat: 50.5262, lon: 16.2437 },
  { id: "5", name: "Police nad Metují, Bělý", km: 15.9, chosen: false, on: true, lat: 50.54, lon: 16.27 },
  { id: "6", name: "Machov, rozcestí", km: 20.4, chosen: false, on: true, lat: 50.56, lon: 16.3 },
  { id: "w3", name: chain[2].name, km: 33.1, chosen: true, on: true, lat: 50.5855, lon: 16.332 },
]
const own = { ...route, source: null, id: -1, ref: "310", colour: "#7f6bb7", from: chain[0].name, to: chain[2].name, name: "310: Náchod => Broumov", network: "Custom", operator: null, custom: true,
  km: 33.1, stopCount: 9, minutes: 52, stops: buildStops.filter(x => x.on).map((x, i) => ({ i: i + 1, name: x.name, km: x.km })), tripsToday: 14, first: "05:15", last: "20:45" }
const common2 = { ...common, version: "0.3.0", service: { up: true, version: "0.2.0", port: 47630 }, features: { path: true, along: true, search: true, stations: true } }
const mine = [
  { i: 1, id: "r1", name: "310: Náchod => Broumov", ref: "310", colour: "#7f6bb7", from: chain[0].name, to: chain[2].name, n: 3, mode: "all" },
  { i: 2, id: "r2", name: "N1: Hradec Králové => Náchod", ref: "N1", colour: "#2d2d2d", from: "Hradec Králové, terminál", to: chain[0].name, n: 5, mode: "express" },
]

Object.assign(MENU_STATES, {
  mine: { ...common2, screen: "nearby", stations, saved: mine, tab: "mine" },
  build: { ...common2, screen: "build", stations, build },
  build3: { ...common2, screen: "build", stations, build: { ...build, points: chain, line: roadLine, legs: [
    { from: chain[0].name, to: chain[1].name, km: 13.2, min: 21, ready: true }, { from: chain[1].name, to: chain[2].name, km: 19.9, min: 31, ready: true }], km: 33.1, minutes: 52,
    cands: cands.slice(0, 5).map((c, i) => ({ ...c, id: i + 1 })) } },
  buildsearch: { ...common2, screen: "build", stations, build: { ...build, candKind: "search", query: "Broum", cands: [cands[0]] } },
  buildbusy: { ...common2, screen: "build", stations, build: { ...build, busy: { cands: true, path: true }, cands: [], legs: [{ from: chain[0].name, to: chain[1].name, km: null, min: null, ready: false }], km: 0, minutes: 0, line: null } },
  buildstraight: { ...common2, screen: "build", stations, build: { ...build, straight: true, pathErr: "no path" } },
  buildstops: { ...common2, screen: "buildStops", stations, build: { ...build, points: chain, line: roadLine, km: 33.1, minutes: 52, stops: buildStops, ref: "310", colour: "#7f6bb7", customColour: "#7f6bb7" } },
  ownexport: { ...common2, screen: "route", stations, route: own, build, start: { ...start, mode: "first", index: 1, stopName: chain[0].name, reverseId: "custom", saved: false }, export: { ok: true, cc: "CZ", stops: 3, matched: 2, newStops: 1, road: true, folder: "C:/Users/you/AppData/Local/earth-bus-routes/export/CZ" } },
  routeend: { ...common2, screen: "route", stations, ...sel, route, start: { ...start, partial: true, endIndex: 6, endName: route.stops[5].name } },
  ownroute: { ...common2, screen: "route", stations, route: own, build, start: { ...start, mode: "first", index: 1, stopName: chain[0].name, reverseId: "custom", saved: false } },
})

// ---- station tabs
const tvars = [
  { id: 200, label: "x", from: "Náchod", to: "Hradec Králové", place: "from" },
  { id: 201, label: "x", from: "Hradec Králové", to: "Náchod", place: "to" },
  { id: 202, label: "x", from: "Broumov", to: "Hradec Králové", place: "through" },
  { id: 203, label: "x", from: "Police nad Metují", to: "Police nad Metují", place: "loop" },
]
const tlines = lines.slice(0, 4).map((l, i) => ({ id: i + 1, ref: l.ref, colour: l.colour, network: "IREDO", operator: "ČSAD", variants: [{ ...tvars[i], ref: l.ref }] }))
Object.assign(MENU_STATES, {
  tabfrom: { ...common2, screen: "lines", stations, station: stations[1], lines: tlines, tab: "from", tabCounts: { from: 2, to: 2, through: 1 } },
  tabto: { ...common2, screen: "lines", stations, station: stations[1], lines: tlines, tab: "to", tabCounts: { from: 2, to: 2, through: 1 } },
  tabthrough: { ...common2, screen: "lines", stations, station: stations[1], lines: tlines, tab: "through", tabCounts: { from: 2, to: 2, through: 1 } },
  routeto: { ...common2, screen: "route", stations, station: stations[1], lines: tlines, tab: "to", tabCounts: { from: 2, to: 2, through: 1 }, route, armed: null,
    start: { ...start, mode: "first", index: 1, place: "to", dist: 21400, canDrive: true } },
  armedbar: { ...common2, screen: "nearby", stations, armed: { ref: "305", colour: "#2f9e8f", to: "Hradec Králové", stopName: "Náchod, aut. nádraží", dist: 3420 } },
})

// ---- search
const hits = [
  { id: 1, name: "Broumov, autobusové nádraží", dist: 21400, dir: "NE", station: true, platforms: 6, lat: 50.5855, lon: 16.332 },
  { id: 2, name: "Broumov, železniční stanice", dist: 21750, dir: "NE", station: true, platforms: 2, lat: 50.5859, lon: 16.3322 },
  { id: 3, name: "Broumov, Hradební", dist: 21500, dir: "NE", station: false, platforms: 2, lat: 50.5849, lon: 16.3301 },
]
const found = tlines.map(l => ({ ...l, variants: l.variants.map(v => ({ ...v, place: undefined })) }))
Object.assign(MENU_STATES, {
  findstations: { ...common2, screen: "nearby", stations, find: { q: "broum", kind: "stations", items: hits, busy: true, err: null } },
  findlines: { ...common2, screen: "nearby", stations, find: { q: "363", kind: "lines", busy: false, err: null, items: [
    { id: 1, ref: "363", colour: "#c0572b", network: "IREDO", operator: "ČDS", variants: [
      { id: 7185111, label: "Police nad Metují, autobusové stanoviště → Police nad Metují, autobusové stanoviště", from: "Police nad Metují, autobusové stanoviště", to: "Police nad Metují, autobusové stanoviště" },
      { id: 11872572, label: "x", from: "Hlavňov, chata Hvězda", to: "Hlavňov, točna" }, { id: 11872574, label: "x", from: "Hlavňov, točna", to: "Hlavňov, chata Hvězda" }] }] } },
  findnone: { ...common2, screen: "nearby", stations, find: { q: "zzz", kind: "stations", items: [], busy: false, err: null } },
  buildlines: { ...common2, screen: "build", stations, build: { ...build, candKind: "lines", query: "305", cands: [], lineHits: [
    { id: 1, ref: "305", colour: "#2f9e8f", variants: [{ id: 6964117, label: "x", from: "Náchod", to: "Hradec Králové" }] }] } },
})

// ---- towns and progress
const prog = { busy: [{ id: 3, what: "overpass", label: "route", state: "running", mirror: 2, of: 4, elapsed: 18.4 }, { id: 4, what: "overpass", label: "stops nearby", state: "waiting", mirror: 0, of: 0, elapsed: 2 }], waiting: 1 }
Object.assign(MENU_STATES, {
  findplaces: { ...common2, screen: "nearby", stations, progress: prog, find: { q: "broum", kind: "stations", busy: false, err: null, items: hits,
    places: [{ id: 1, name: "Broumov", kind: "town", lat: 50.58, lon: 16.33 }, { id: 2, name: "Broumov", kind: "municipality", lat: 49.9, lon: 12.6 }, { id: 3, name: "Broumova Lhota", kind: "hamlet", lat: 50.5, lon: 16.3 }] } },
  progress: { ...common2, screen: "nearby", loading: "nearby", stations: [], progress: prog },
  buildplaces: { ...common2, screen: "build", stations, build: { ...build, candKind: "search", query: "broum", cands: hits.map(h => ({ ...h, ahead: true })),
    places: [{ id: 1, name: "Broumov", kind: "town" }, { id: 2, name: "Broumova Lhota", kind: "hamlet" }] } },
})

// ---- the map of towns
const towns = [
  { id: 1, name: "Hradec Králové", kind: "city", lat: 50.2092, lon: 15.8328 }, { id: 2, name: "Náchod", kind: "town", lat: 50.4157, lon: 16.1626 },
  { id: 3, name: "Jaroměř", kind: "town", lat: 50.3568, lon: 15.9231 }, { id: 4, name: "Broumov", kind: "town", lat: 50.5855, lon: 16.332 },
  { id: 5, name: "Nové Město nad Metují", kind: "town", lat: 50.3442, lon: 16.1514 }, { id: 6, name: "Trutnov", kind: "town", lat: 50.5612, lon: 15.9125 },
  { id: 7, name: "Police nad Metují", kind: "town", lat: 50.5262, lon: 16.2437 }, { id: 8, name: "Hronov", kind: "town", lat: 50.4825, lon: 16.1945 },
  { id: 9, name: "Česká Skalice", kind: "town", lat: 50.3907, lon: 16.0536 }, { id: 10, name: "Červený Kostelec", kind: "town", lat: 50.4731, lon: 16.0954 },
  { id: 11, name: "Hlavňov", kind: "village", lat: 50.5198, lon: 16.2905 }, { id: 12, name: "Suchý Důl", kind: "village", lat: 50.5463, lon: 16.2561 },
  { id: 13, name: "Velké Poříčí", kind: "village", lat: 50.4397, lon: 16.1884 }, { id: 14, name: "Dobruška", kind: "town", lat: 50.2917, lon: 16.1598 },
]
// stations and stops of the map (what /v1/mapstops gives round Police nad Metují)
const mstop = (id, name, lat, lon, kind, lines) => ({ id, name, lat, lon, kind, lines })
const mapStops = [
  mstop(1, "Trutnov, autobusové nádraží", 50.5646, 15.9084, "station", ["101", "102", "211", "212"]),
  mstop(2, "Náchod, autobusová stanice", 50.4171, 16.1608, "station", ["219", "300", "301", "302", "305"]),
  mstop(3, "Broumov, železniční stanice", 50.5815, 16.3389, "station", ["305", "364", "371", "375"]),
  mstop(4, "Hronov, žel.st.", 50.4797, 16.1823, "station", ["305", "340", "351", "375"]),
  mstop(5, "Police n.Met.,aut.st.", 50.5351, 16.2328, "stop", ["305", "360", "361", "363", "375"]),
  mstop(6, "Nové Město n.Met.,Na Rychtě", 50.3449, 16.1513, "stop", ["267", "305", "307", "308"]),
  mstop(7, "Jaroměř,aut.st.", 50.3561, 15.9211, "stop", ["211", "305", "330", "620"]),
  ...Array.from({ length: 60 }, (_, i) => mstop(10 + i, "Stop " + i, 50.33 + ((i * 37) % 100) / 400, 15.9 + ((i * 53) % 100) / 220, "stop", i % 5 ? ["305"] : [])),
]
const policeStops = [
  mstop(1, "Police n.Met.,aut.st.", 50.5351, 16.2328, "stop", ["305", "360", "361", "363", "375"]),
  mstop(2, "Police n.Met.,škola", 50.5364, 16.2369, "stop", ["360", "361", "363", "375"]),
  mstop(3, "Police n.Met.,Ostašská", 50.5297, 16.2294, "stop", ["305", "363", "375"]),
  mstop(4, "Police n.Met.,Nádražní", 50.5262, 16.2437, "stop", ["305", "361", "375"]),
  mstop(5, "Police n.Met.,nákupní centrum", 50.5396, 16.2333, "stop", ["361"]),
  mstop(6, "Bukovice", 50.5468, 16.2242, "stop", ["305", "363", "375"]),
  mstop(7, "Velké Petrovice,hlavní silnice", 50.5199, 16.2125, "stop", ["305", "361", "375"]),
  mstop(8, "Hlavňov,most", 50.5468, 16.2618, "stop", ["363"]),
]
Object.assign(MENU_STATES, {
  map: { ...common2, screen: "nearby", stations, tab: "map", map: { towns, stops: mapStops,
    sel: { id: 5, name: "Police n.Met.,aut.st.", kind: "stop", dist: 12400, lat: 50.5351, lon: 16.2328,
      lines: ["305", "360", "361", "363", "375"].map(r => ({ ref: r, colour: lines.find(l => l.ref === r)?.colour || "#d8e04a" })) } } },
  maptown: { ...common2, screen: "nearby", stations, tab: "map", map: { towns, stops: mapStops, focus: { id: 7, name: "Police nad Metují", lat: 50.5351, lon: 16.2328, radius: 3500 },
    focusStops: policeStops, sel: { id: 2, name: "Police n.Met.,škola", kind: "stop", dist: 12500, lat: 50.5364, lon: 16.2369,
      lines: ["360", "361", "363", "375"].map(r => ({ ref: r, colour: "#d8e04a" })) } } },
  buildcities: { ...common2, screen: "build", stations, build: { ...build, showCities: true, cities: towns, cands: [] } },
})

// plan 006 B: the shift pages
Object.assign(HUD_STATES, shiftHudStates(base))
Object.assign(MENU_STATES, shiftMenuStates(common2, stations, sel, route, start))
Object.assign(HUD_STATES, specialsHudStates(base))
Object.assign(MENU_STATES, specialsMenuStates(common2, stations))
// ---- the career (plan 006, stage E)
const ACH_IDS = ["first_trip", "trips_10", "trips_100", "on_time_all", "night_line", "km_100_trip", "km_1000", "towns_10", "towns_50", "countries_3", "transfers_10", "smooth_trip",
  "smooth_shift", "first_s", "ghost_beat", "pax_1000", "records_5", "regional_10", "city_20", "first_shift", "shifts_10", "rank_driver", "rank_experienced", "rank_mentor", "credits_5000"]
const unlockedIds = new Set(["first_trip", "trips_10", "on_time_all", "km_100_trip", "first_s", "towns_10", "first_shift", "rank_driver", "smooth_trip"])
const unlocksOf = { driver: { lines: ["city", "suburban"], shiftHours: 2, depot: false, night: false, heavyEvents: false } }
const driveLine = pts => ({ ref: "305", pts })
const layer = {
  lines: [
    driveLine([[50.4157, 16.1626], [50.4397, 16.1884], [50.4825, 16.1945], [50.5262, 16.2437], [50.5855, 16.332]]),
    driveLine([[50.4157, 16.1626], [50.3907, 16.0536], [50.3568, 15.9231], [50.2092, 15.8328]]),
    driveLine([[50.4157, 16.1626], [50.3442, 16.1514], [50.2917, 16.1598]]),
  ],
  towns: [{ name: "Náchod", lat: 50.4157, lon: 16.1626, n: 12 }, { name: "Hronov", lat: 50.4825, lon: 16.1945, n: 3 }, { name: "Police nad Metují", lat: 50.5262, lon: 16.2437, n: 4 },
    { name: "Broumov", lat: 50.5855, lon: 16.332, n: 2 }, { name: "Hradec Králové", lat: 50.2092, lon: 15.8328, n: 1 }, { name: "Jaroměř", lat: 50.3568, lon: 15.9231, n: 1 }],
  stations: [{ name: "Náchod, autobusová stanice", lat: 50.4171, lon: 16.1608, n: 9 }, { name: "Broumov, železniční stanice", lat: 50.5815, lon: 16.3389, n: 2 }],
}
const profile = {
  totals: { trips: 34, passengers: 1186, points: 24100, km: 612.4, hours: 19.5, onTimePct: 87, shifts: 4, shiftHours: 7.5, credits: 1830, revenue: 1450 },
  rank: { id: "driver", index: 2, hours: 7.5, avg: 2.5, avgLetter: "A", next: "experienced", hoursNeed: 10, gradeNeed: "B", hoursPct: 0.75, gradeOk: true, progress: 0.75, unlocks: unlocksOf.driver },
  records: [
    { key: "305|IREDO", ref: "305", from: "Náchod", to: "Hradec Králové", points: 931, grade: "S" }, { key: "360|IREDO", ref: "360", from: "Police nad Metují", to: "Náchod", points: 874, grade: "A" },
    { key: "211|", ref: "211", from: "Trutnov", to: "Hradec Králové", points: 802, grade: "A" }, { key: "N1|", ref: "N1", from: "Hradec Králové", to: "Náchod", points: 688, grade: "B" },
    { key: "12|", ref: "12", from: "Hronov", to: "Náchod", points: 540, grade: "C" },
  ],
  achievements: ACH_IDS.map(id => ({ id, name: id, unlocked: unlockedIds.has(id), at: unlockedIds.has(id) ? 1 : undefined })),
  unlockedCount: unlockedIds.size, visited: { towns: 11, stations: 5, countries: 2 }, layer,
}
Object.assign(MENU_STATES, {
  profile: { ...common2, screen: "nearby", stations, tab: "profile", career: { on: true }, profile },
  profilenew: { ...common2, screen: "nearby", stations, tab: "profile", career: { on: true }, profile: { ...profile,
    totals: { trips: 0, passengers: 0, points: 0, km: 0, hours: 0, onTimePct: null, shifts: 0, shiftHours: 0, credits: 0, revenue: 0 },
    rank: { id: "trainee", index: 1, hours: 0, avg: null, avgLetter: null, next: "driver", hoursNeed: 3, gradeNeed: "C", hoursPct: 0, gradeOk: false, progress: 0,
      unlocks: { lines: ["city"], shiftHours: 1, depot: false, night: false, heavyEvents: false } },
    records: [], achievements: ACH_IDS.map(id => ({ id, name: id, unlocked: false })), unlockedCount: 0, visited: { towns: 0, stations: 0, countries: 0 }, layer: { lines: [], towns: [], stations: [] } } },
  profileoff: { ...common2, screen: "nearby", stations, tab: "profile", career: { on: false } },
  mapdriven: { ...common2, screen: "nearby", stations, tab: "map", career: { on: true }, profile, map: { towns, stops: mapStops, sel: null } },
  resultcareer: { ...MENU_STATES.result, career: { on: true }, result: { ...MENU_STATES.result.result, career: { earned: 148, unlocked: ["first_s", "km_100_trip"], rankUp: "driver" } } },
})

// ---- plan 007 T1: the buses of the lines on the map and the live board of a station
const BC = { "305": "#2f9e8f", "360": "#d8a02b", "361": "#4a6fc7", "363": "#c0572b", "375": "#8a4fb0" }
const bus = (key, ref, head, lat, lon, heading, state, next, late = 0) => ({ key, ref, colour: BC[ref], head, lat, lon, heading, state, next, nextIn: 120, late })
const buses = [
  bus("305@1", "305", "Hradec Králové", 50.5351, 16.2328, 80, "stop", "Police n.Met.,aut.st."),
  bus("305@2", "305", "Broumov", 50.5111, 16.2084, 20, "run", "Velké Petrovice,hlavní silnice", 2),
  bus("305@3", "305", "Hradec Králové", 50.5462, 16.2661, 245, "run", "Hlavňov,most"),
  bus("360@1", "360", "Hlavňov, točna", 50.5398, 16.2301, 350, "run", "Police n.Met.,nákupní centrum"),
  bus("361@1", "361", "Police nad Metují, aut. st.", 50.5364, 16.2369, 100, "run", "Police n.Met.,škola"),
  bus("361@2", "361", "Náchod", 50.5199, 16.2125, 215, "run", "Velké Petrovice,hlavní silnice"),
  bus("363@1", "363", "Hlavňov, chata Hvězda", 50.5468, 16.2618, 60, "run", "Hlavňov,most"),
  bus("375@1", "375", "Nové Město nad Metují", 50.5297, 16.2294, 190, "run", "Police n.Met.,Ostašská", 5),
  bus("375@2", "375", "Broumov", 50.5568, 16.2142, 330, "wait", "Bukovice"),
]
const board = {
  name: "Police n.Met.,aut.st.", lines: 6, loading: false,
  rows: [
    { key: "a", ref: "305", colour: BC["305"], head: "Hradec Králové", time: "07:36", inMin: 0, late: 0, state: "stop" },
    { key: "b", ref: "361", colour: BC["361"], head: "Náchod", time: "07:41", inMin: 5, late: 2, state: "run" },
    { key: "c", ref: "360", colour: BC["360"], head: "Hlavňov, točna", time: "07:48", inMin: 12, late: 0, state: "run" },
    { key: "d", ref: "375", colour: BC["375"], head: "Broumov, aut. nádraží", time: "07:55", inMin: 19, late: 0, state: "sched" },
    { key: "e", ref: "363", colour: BC["363"], head: "Hlavňov, chata Hvězda", time: "08:10", inMin: 34, late: 0, state: "sched" },
  ],
}
Object.assign(MENU_STATES, {
  mapbuses: { ...common2, screen: "nearby", stations, tab: "map", buses, busNet: { lines: 6, loading: false, buses: buses.length },
    map: { towns, stops: mapStops, focus: { id: 7, name: "Police nad Metují", lat: 50.5351, lon: 16.2328, radius: 3500 }, focusStops: policeStops, sel: null } },
  mapboard: { ...common2, screen: "nearby", stations, tab: "map", buses, busNet: { lines: 6, loading: false, buses: buses.length }, board,
    map: { towns, stops: mapStops, focus: { id: 7, name: "Police nad Metují", lat: 50.5351, lon: 16.2328, radius: 3500 }, focusStops: policeStops,
      sel: { id: 1, name: "Police n.Met.,aut.st.", kind: "stop", dist: 12400, lat: 50.5351, lon: 16.2328,
        lines: ["305", "360", "361", "363", "375"].map(r => ({ ref: r, colour: BC[r] })) } } },
  linesboard: { ...common2, screen: "lines", stations, ...sel, board, buses, busNet: { lines: 6, loading: false, buses: buses.length } },
  linesboardwait: { ...common2, screen: "lines", stations, ...sel, board: { name: "Police n.Met.,aut.st.", rows: [], lines: 0, loading: true }, busNet: { lines: 0, loading: true, buses: 0 } },
})

// ---- duties (plan 010) ----
const dutyForm = { minutes: 480, gearbox: "manual", swaps: 2, priority: "known", startMode: "at", startSec: 5 * 3600 + 30 * 60, startLabel: "05:30" }
const dutyBase = { form: dutyForm, durations: [120, 240, 360, 480], swapChoices: [0, 1, 2, 3, 4], priorities: ["any", "known", "new"],
  hub: { name: "Náchod, aut. st.", dist: 640 }, buses: { total: 5, all: 9, counts: { mini: 1, city: 1, regional: 3 } } }
const sor = { no: 23, name: "SOR CN(G) 12 CN 12 CDS Náchod (6M)", class: "regional", gearbox: "manual", own: true }
const karosa = { no: 7, name: "Karosa C735 Base", class: "regional", gearbox: "manual", own: true }
const sprinter = { no: 41, name: "Mercedes-Benz Sprinter CDS Náchod", class: "mini", gearbox: "manual", own: true }
const dutySheet = { place: "Náchod, aut. st.", from: "05:30", to: "13:30", minutes: 480, trips: 7, buses: 3, gearbox: "manual", rows: [
  { kind: "report", at: "05:30", bus: sor, place: "Náchod, aut. st." },
  { kind: "trip", no: 1, at: "05:52", arrive: "06:31", ref: "363", colour: BC["363"], from: "Náchod, aut. st.", to: "Hronov, nám.", stops: 14, total: 14, peak: false, known: true, bus: 23 },
  { kind: "trip", no: 2, at: "06:40", arrive: "07:22", ref: "363", colour: BC["363"], from: "Hronov, nám.", to: "Náchod, aut. st.", stops: 14, total: 14, peak: true, known: true, bus: 23 },
  { kind: "trip", no: 3, at: "07:35", arrive: "08:02", ref: "360", colour: BC["360"], from: "Náchod, aut. st.", to: "Nové Město n.Met., nám.", stops: 8, total: 15, short: true, peak: true, bus: 23 },
  { kind: "trip", no: 4, at: "08:20", arrive: "08:49", ref: "360", colour: BC["360"], from: "Nové Město n.Met., nám.", to: "Náchod, aut. st.", stops: 8, total: 15, peak: true, bus: 23 },
  { kind: "swap", at: "08:49", bus: sprinter, old: 23, place: "Náchod, aut. st." },
  { kind: "trip", no: 5, at: "09:10", arrive: "09:41", ref: "305", colour: BC["305"], from: "Náchod, aut. st.", to: "Police n.Met., aut. st.", stops: 9, total: 9, bus: 41 },
  { kind: "break", at: "09:46", minutes: 30 },
  { kind: "trip", no: 6, at: "10:25", arrive: "10:58", ref: "305", colour: BC["305"], from: "Police n.Met., aut. st.", to: "Náchod, aut. st.", stops: 9, total: 9, bus: 41 },
  { kind: "swap", at: "10:58", bus: karosa, old: 41, place: "Náchod, aut. st." },
  { kind: "trip", no: 7, at: "11:40", arrive: "13:02", ref: "375", colour: BC["375"], from: "Náchod, aut. st.", to: "Broumov, aut. nádraží", stops: 22, total: 22, known: false, bus: 7 },
  { kind: "run", at: "13:02", place: "Náchod, aut. st." },
  { kind: "end", at: "13:30", place: "Náchod, aut. st." },
] }
Object.assign(MENU_STATES, {
  duty: { ...common2, screen: "duty", stations, duty: dutyBase },
  dutysheet: { ...common2, screen: "duty", stations, duty: { ...dutyBase, sheet: dutySheet } },
  dutyerr: { ...common2, screen: "duty", stations, duty: { ...dutyBase, form: { ...dutyForm, startMode: "now" }, err: "notrips" } },
})
Object.assign(HUD_STATES, {
  dutyreport: { report: { no: 23, name: "SOR CN(G) 12 CN 12 CDS Náchod (6M)", ref: "363", colour: "#c0572b", to: "Hronov, nám.", stop: "Náchod, aut. st.",
    departs: 21120, now: 20400, dist: 74, units: "km/h", late: 0 } },
  dutyswap: { layover: { ref: "305", colour: "#2f9e8f", from: "Náchod, aut. st.", to: "Police n.Met., aut. st.", planned: 33000, departs: 33000, remaining: 1260,
    late: 0, number: 5, away: true, loading: false, endsIn: 16000, units: "km/h", swap: { no: 41, name: "Mercedes-Benz Sprinter CDS Náchod", dist: 38 } } },
})
dutySheet.no = 14
MENU_STATES.dutyresult = JSON.parse(JSON.stringify(MENU_STATES.shiftresult))
MENU_STATES.dutyresult.shift.result.source = "duty"
MENU_STATES.dutyresult.shift.result.duty = { no: 14, place: "Náchod, aut. st.", from: "05:30", to: "13:30", planned: 7, reportLate: 300,
  buses: [{ no: 23, name: "SOR CN(G) 12 CN 12 CDS Náchod (6M)", class: "regional", trips: 4 }, { no: 41, name: "Mercedes-Benz Sprinter CDS Náchod", class: "mini", trips: 2 }] }
