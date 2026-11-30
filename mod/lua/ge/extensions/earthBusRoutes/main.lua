-- Earth Bus Routes: entry point (extension "earthBusRoutes_main").
-- Works only on top of BeamNG.Earth's modding API v1 (beamngEarth_api). The menu pages (ui/ui-vue/mods/earthBusRoutes) and
-- the HUD app (ui/modules/apps/EarthBusHud) are thin: they show what this module publishes with guihooks
-- ('EarthBusRoutesState' for the menu, 'EarthBusRoutesHud' for the HUD) and call the M.ui* functions below.
-- Pure logic lives in osm / schedule / demand / scoring / trip / menu (tested under lupa); everything that touches the game is
-- in world.lua and datasvc.lua.

local M = {}
local TAG = 'earthBusRoutes'
M.VERSION = '0.15.1'
-- Features of beamngEarth_api this mod needs (docs/ADDONS.md "Modding API v1").
M.NEEDS = { 'pose', 'place', 'teleport', 'gpsRoute', 'events', 'options' }
M.PREFETCH_MOVE_M = 250
M.NEARBY_AGAIN_S = 10       -- a partial answer of the stops round you is asked again this often while the menu is open
M.START_NEAR_M = 250         -- already this near the start stop: no teleport (the first stop is a stop like the rest)
M.ARRIVE_M = 60             -- a drive-to-the-start trip begins when the bus is this near the start stop
M.ARRIVE_SPEED = 4         -- ... and slower than this (m/s)
M.BOARD_GAP_S = 120        -- the departure is the first one after the arrival plus this much
M.REVERSE_GAP_S = 300        -- the reverse trip leaves this long after the arrival
M.DISPLAY_AGAIN_S = 10       -- the bus's screens are sent the stops ahead this often during a trip (a reset of the bus clears them)

local datasvc = require('earthBusRoutes/datasvc')
local osm = require('earthBusRoutes/osm')
local schedule = require('earthBusRoutes/schedule')
local trip = require('earthBusRoutes/trip')
local menu = require('earthBusRoutes/menu')
local builder = require('earthBusRoutes/builder')
local markers = require('earthBusRoutes/markers')
local world = require('earthBusRoutes/world')
local texts = require('earthBusRoutes/texts')            -- the toasts in the player's language
local geo = require('earthBusRoutes/geomath')
local quick = require('earthBusRoutes/quick')
local cabin = require('earthBusRoutes/cabin')
local shiftrun = require('earthBusRoutes/shiftrun')       -- shifts with a dispatcher (plan 006 B)
local connections = require('earthBusRoutes/connections')
local ghostrun = require('earthBusRoutes/ghostrun')     -- the ghost of the best trip (plan 006 D)
local careersvc = require('earthBusRoutes/careersvc')       -- the profile, ranks, achievements, the driven-lines layer (plan 006, stage E)
local busnetrun = require('earthBusRoutes/busnetrun')       -- the virtual bus network: moving dots on the map, a live station board (plan 007 T1)
local voice = require('earthBusRoutes/voice')               -- the stop announcer's voice (informer.lua says when, this says it)
local informer = require('earthBusRoutes/informer')
local dutyrun = require('earthBusRoutes/dutyrun')           -- duties: several lines and buses out of one station (plan 010)
local fleetrun = require('earthBusRoutes/fleetrun')         -- the physical AI buses that take trips of the net over (plan 007 T4/T5)
local detour = require('earthBusRoutes/detour')             -- a closure ahead and the road round it (plan 012)
local detourrun = require('earthBusRoutes/detourrun')
local breakrun = require('earthBusRoutes/breakrun')         -- a bus that breaks down and its replacement (plan 013 A)
local inspection = require('earthBusRoutes/inspection')     -- the ticket inspectors on board (plan 013 B)
local paxopts = require('earthBusRoutes/paxopts')           -- plan 011: the switches of the people at the stops, the specials, the sounds
local paxrun = require('earthBusRoutes/paxrun')             -- plan 011: the figures at the stops and the sounds of the cabin
local boardrun = require('earthBusRoutes/boardrun')         -- departure boards at the stops: electronic at stations, paper at stops (plan 015)
local specialrun = require('earthBusRoutes/specialrun')     -- tours with a guide, school runs, charters (plan 014)

local S = {
  earth = false, reason = 'not checked', warned = false,
  screen = 'nearby', loading = nil, err = nil,
  cell = nil,                 -- { stations, routes, model } for the cell the player is in
  sel = {},                   -- station (index), lines, routeId, mode, timeSec, dep, reversed
  routes = {}, trips = {}, reverseOf = {},
  trip = nil, starting = nil, result = nil, hudTimer = 0,
  opts = {}, prefetchAt = nil, prefetchTimer = 0, hudAsked = false,
  build = nil,                -- manual mode: { b = builder state, busy = {..}, cands, ... }
  saved = {}, customSer = {}, nextCustomId = -1,
}

local function earthApi() return rawget(_G, 'beamngEarth_api') end

local function readStats()
  S.stats = careersvc.stats()          -- profile.json (stats.json of older versions is moved into it on the first read)
  if S.stats and S.stats.trips == 0 then S.stats = nil end
end

-- the career's counting (the map layer, achievements, pay) can be switched off in the add-on's options; free play is never affected
local function careerOn() return S.opts.career ~= 'off' end

local function readOptions()
  readStats()
  local o = world.options()
  if next(o) ~= nil then S.opts = o end        -- Earth answers {} until its add-on list is loaded: keep what we had
  if tonumber(S.opts.dataPort) then datasvc.PORT = tonumber(S.opts.dataPort) end
end

-- true, or false + why. Pure: no side effects, so the tests can call it with stub APIs.
function M.checkEarth()
  local api = earthApi()
  if not api then return false, 'BeamNG.Earth is not installed' end
  local ok, major = pcall(api.version)
  if not ok or major ~= 1 then return false, 'BeamNG.Earth modding API v1 is required' end
  for _, name in ipairs(M.NEEDS) do
    if not api.has(name) then return false, 'BeamNG.Earth is too old (API feature "' .. name .. '" missing)' end
  end
  return true
end

local function refreshEarth()
  local ok, why = M.checkEarth()
  S.earth, S.reason = ok, why or 'ok'
  if not ok and not S.warned then
    S.warned = true
    log('W', TAG, 'Earth Bus Routes is idle: ' .. S.reason)
    world.toast(texts.t('needsEarth', { reason = S.reason }), 6)
  end
  return ok
end

function M.status() return { version = M.VERSION, earth = S.earth, reason = S.reason, trip = S.trip ~= nil, screen = S.screen } end

-- ---- the menu model ------------------------------------------------------------------------------------------------

local function stationRef(i) return S.cell and S.cell.model and S.cell.model[i] and S.cell.model[i].ref end

-- The stop a trip ends at (the player may drive only part of the line): the chosen one when it lies after the start, else the last
local function endIndexFor(route, startIdx)
  local e = tonumber(S.sel.endIdx)
  if e and e > startIdx and e < #route.stops then return math.floor(e) end
  return #route.stops
end

local function startIndexFor(route)
  if S.sel.custom then
    local p = S.sel.mode ~= 'first' and world.pose() or nil
    if not p then return 1 end
    return (menu.nearestStopIndex(route, p.lat, p.lon))
  end
  local st = S.sel.station and stationRef(S.sel.station)
  if S.sel.mode == 'first' or not st then return 1 end
  return (menu.nearestStopIndex(route, st.lat, st.lon))
end

-- What a dropped request (datasvc.drop) left behind: no error to show, nothing loading, the map and the search asked again
-- when the menu opens
local function forgetDropped()
  if S.err == 'cancelled' then S.err = nil end
  if S.loading == 'nearby' then S.loading = nil end
  if S.map and (S.map.busy or S.map.err == 'cancelled') then S.map = nil end
  if S.find and (S.find.busy or S.find.err == 'cancelled') then S.find.busy, S.find.err = false, nil end
  S.nearbyAgain = nil
end

-- Nothing in the background once the menu is closed or a trip began (the user: "I picked a route and drove off, nothing more
-- is needed"): the requests of the menu are dropped and the service stops asking the public servers for them
local function dropBackground()
  if datasvc.drop then datasvc.drop() end
  forgetDropped()
end

-- leaving the menu: the service need not be asked what it is busy with any more
local function goPlay()
  datasvc.watching = false
  dropBackground()
  world.navigate('play')
end

local function currentRoute() return S.sel.routeId and S.routes[S.sel.routeId] or nil end

local function currentTrips(route)
  local c = S.trips[route.id]
  local day = world.weekday()
  if not c or c.day ~= day then
    local ctx = { busy = (S.sel.lines and #S.sel.lines >= 4) or false }
    c = { day = day, trips = schedule.generate(route, day, ctx), ctx = ctx }
    S.trips[route.id] = c
  end
  return c
end

local function buildModel()
  local pose = world.pose()
  local model = {
    version = M.VERSION, earth = S.earth, reason = S.reason, screen = S.screen, loading = S.loading, error = S.err,
    service = { up = datasvc.state.up, error = datasvc.state.error, version = datasvc.state.version, port = datasvc.PORT },
    pos = pose and { lat = pose.lat, lon = pose.lon } or nil, place = world.place(),
    units = S.opts.units or 'km/h', day = world.weekday(), nowSec = world.nowSec(),
    tripActive = S.trip ~= nil, starting = S.starting ~= nil,
    mapCredit = '© OpenStreetMap contributors',
  }
  if S.cell and S.cell.model then
    local list = {}
    for i, st in ipairs(S.cell.model) do
      list[i] = { id = st.id, name = st.name, dist = st.dist, dir = st.dir, station = st.station, platforms = st.platforms,
        lines = st.lines, lineCount = st.lineCount }
    end
    model.stations = list
  end
  model.station = S.sel.station and model.stations and model.stations[S.sel.station] or nil
  model.lines = S.sel.lines
  model.tabCounts, model.tab = S.sel.tabCounts, S.sel.tab
  model.armed = M.armedModel()
  model.nextTrip = M.nextTripModel()
  local route = currentRoute()
  if route then
    local c = currentTrips(route)
    model.route = menu.routeModel(route, c.trips, c.day, c.ctx)
    local idx = startIndexFor(route)
    local sec = S.sel.timeSec or world.nowSec()
    local deps, tomorrow = menu.departuresModel(c.trips, idx, sec, 8)
    model.start = { mode = S.sel.mode or 'here', index = idx, stopName = route.stops[idx].name, timeSec = sec,
      timeLabel = menu.clockLabel(sec), deps = deps, tomorrow = tomorrow, dep = S.sel.dep or 1,
      endIndex = endIndexFor(route, idx), endName = route.stops[endIndexFor(route, idx)].name, partial = endIndexFor(route, idx) < #route.stops,
      reverseId = S.reverseOf[route.id] or nil, reverseGuess = S.reverseOf[route.id] == 'synthetic', reversed = S.sel.reversed or false, saved = S.sel.savedId ~= nil,
      place = S.sel.place, approx = S.sel.approx or false, dist = M.distToStop(route.stops[idx]), canDrive = M.distToStop(route.stops[idx]) > M.START_NEAR_M }
  end
  if S.result then model.result = S.result end
  model.stats = S.stats
  model.shift = shiftrun.model()
  model.duty = dutyrun.model()
  model.specials = specialrun.model()
  model.career = { on = careerOn() }
  if S.profileOpen and careerOn() then model.profile = careersvc.model() end
  model.find = M.findModel()
  model.progress = datasvc.state.progress
  model.map = S.map
  model.saved = M.savedModel()
  -- where the data comes from (the choice is the player's; the service must be 0.12+) and the export of the route on screen
  model.source = { choice = datasvc.source, supported = datasvc.has('source') == true }
  model.voice = { on = voice.on, supported = voice.supported(), state = voice.status() }
  model.pax = paxopts.model()                         -- plan 011: { crowd, special, sounds, count }
  model.boards = boardrun.model()
  model.export = S.sel and S.sel.export or nil
  model.canExport = datasvc.has('export') == true
  model.features = datasvc.state.features
  if S.build then model.build = M.buildModelOf() end
  -- plan 007 T1: the buses of the lines round you (moving dots) and the board of the station on screen; nil when the option is off
  model.buses, model.busNet = busnetrun.buses(), busnetrun.info()
  model.board = busnetrun.boardModel(M.boardSpec())
  model.fleet = fleetrun.info()                       -- plan 007 T4: { n, pool, physical, stuck, ... } for a small diagnostics line; nil when off
  return model
end
M.model = buildModel

local function publish()
  guihooks.trigger('EarthBusRoutesState', buildModel())
end
M.publish = publish
datasvc.onProgress = function() publish() end          -- what the service is busy with changes: the menu shows it

-- The station whose next departures the menu shows: the one of the lines screen, else the stop picked on the map of towns
function M.boardSpec()
  if S.screen == 'lines' and S.sel.station then
    local st = stationRef(S.sel.station)
    if st then
      local pts = {}
      for _, p in ipairs(st.platforms or {}) do pts[#pts + 1] = { lat = p.lat, lon = p.lon } end
      return { name = st.name, lat = st.lat, lon = st.lon, pts = pts }
    end
  end
  local sel = S.map and S.map.sel
  if sel and S.screen == 'nearby' then return { name = sel.name, lat = sel.lat, lon = sel.lon } end
  return nil
end

-- ---- data ----------------------------------------------------------------------------------------------------------

local function onNearby(data, lat, lon)
  local a = osm.parseAround(data)
  local stations = osm.groupStops(a.stops)
  local model = menu.nearbyModel(stations, a.routes, lat, lon)
  S.cell = { stations = stations, routes = a.routes, model = model, lat = lat, lon = lon }
end

local function loadNearby(silent)
  local pose = world.pose()
  if not pose then
    if not silent then S.err = 'The BeamNG.Earth world is not ready yet' publish() end
    return
  end
  local lat, lon = pose.lat, pose.lon
  S.prefetchAt = { lat = lat, lon = lon }
  if not silent then S.loading, S.err = 'nearby', nil publish() end
  datasvc.nearby(lat, lon, function(data, info)
    if not data then
      S.loading = nil
      if info and info.cancelled then return end
      if not silent then S.err = info and info.down and 'service_down' or (info and info.error) or 'unknown error' end
      publish()
      return
    end
    -- the timetables came first, the map's stops are still being fetched: asked again while the menu stays open (the service
    -- fetches them only while somebody keeps asking)
    S.nearbyAgain = (type(data) == 'table' and data.partial and datasvc.watching) and M.NEARBY_AGAIN_S or nil
    local ok, err = pcall(onNearby, data, lat, lon)
    if not ok then log('E', TAG, 'parse failed: ' .. tostring(err)) S.err = 'Could not read the map data' end
    S.loading = nil
    if not silent then S.screen = 'nearby' end
    pcall(M.nextTripRefresh)
    publish()
  end, (not silent) and 'urgent' or nil)
end

-- Load (or take from memory) one route relation: cb(route) or cb(nil, why)
local function loadRoute(id, cb, low)
  if S.routes[id] then cb(S.routes[id]) return end
  datasvc.route(id, function(data, info)
    if not data then cb(nil, info and info.error or 'unknown error') return end
    local ok, route, why = pcall(osm.parseRoute, data)
    if not ok then cb(nil, tostring(route)) return end
    if not route then cb(nil, why) return end
    S.routes[id] = route
    cb(route)
  end, low)
end

-- After a route is chosen: load its sibling variants (same line) in the background to find its opposite direction
local function findReverse(route)
  if S.reverseOf[route.id] ~= nil then return end
  local siblings = {}
  for _, ln in ipairs(S.sel.lines or {}) do
    if ln.ref == route.ref then for _, v in ipairs(ln.variants) do if v.id ~= route.id then siblings[#siblings + 1] = v.id end end end
  end
  -- until the map data shows the opposite direction, it is the same road the other way (osm.reversed)
  S.reverseOf[route.id] = 'synthetic'
  for i = 1, math.min(#siblings, 6) do
    loadRoute(siblings[i], function(r)
      if r and S.reverseOf[route.id] == 'synthetic' then
        local back = osm.reverseOf(route, { r })
        if back then S.reverseOf[route.id] = r.id S.reverseOf[r.id] = route.id publish() end
      end
    end)
  end
end

-- ---- places (cities, towns) --------------------------------------------------------------------------------------------------

M.PLACE_STATIONS_M = 6000     -- the stations of a town are those this near its centre

local function placesOf(data)
  local out = {}
  for i, p in ipairs(data and data.places or {}) do
    if i > 6 then break end
    if p.lat and p.lon and p.name then out[#out + 1] = { id = #out + 1, name = p.name, lat = p.lat, lon = p.lon, kind = p.kind, state = p.state } end
  end
  return out
end

-- The stations and stops around a point (the stops nearby and the bus stations within 25 km, as the builder's list has them);
-- cb(stations) or cb(nil, why)
local function stationsAround(lat, lon, cb)
  local pending, stops, failed, got = 2, {}, nil, false
  local function fin()
    pending = pending - 1
    if pending > 0 then return end
    if not got then cb(nil, failed or 'unknown error') return end
    cb(builder.fromStops(stops))
  end
  local function take(data, info)
    if data then
      got = true
      local ok, a = pcall(osm.parseAround, data)
      if ok then for _, st in ipairs(a.stops) do stops[#stops + 1] = st end end
    elseif not failed then
      failed = info and info.down and 'service_down' or (info and info.error) or 'unknown error'
    end
    fin()
  end
  datasvc.nearby(lat, lon, take, 'urgent')
  if datasvc.has('stations') == false then fin() else datasvc.stations(lat, lon, take) end
end

-- The stations of a town, bus stations first, then by distance from its centre
local function townStations(stations, lat, lon)
  local near = {}
  for _, st in ipairs(stations) do
    if geo.dist(lat, lon, st.lat, st.lon) <= M.PLACE_STATIONS_M then near[#near + 1] = st end
  end
  local hits = builder.nameHits(near, lat, lon)
  table.sort(hits, function(a, b)
    if a.station ~= b.station then return a.station end
    return a.dist < b.dist
  end)
  for k, h in ipairs(hits) do h.id = k end
  return hits
end

-- The town's main station: the nearest bus station, else the nearest stop
local function mainStation(stations, lat, lon)
  local hits = townStations(stations, lat, lon)
  local best
  for _, h in ipairs(hits) do
    if h.station then best = h break end
  end
  if not best then
    for _, h in ipairs(hits) do if not best or h.dist < best.dist then best = h end end
  end
  return best
end

-- ---- search: stations by name, lines by number -------------------------------------------------------------------------------

local function trim(q) return (tostring(q or ''):gsub('^%s+', ''):gsub('%s+$', '')) end

-- Asks the data service for stations by name (or lines by number, when `q` is one): first what it already knows (its index, on
-- the fast lane: results as you type), then the public servers (a final answer). cb(kind, data, final, err); returns the kind.
local function twoStep(q, lat, lon, onlyFast, wanted, cb)
  local kind = osm.isLineRef(q) and 'lines' or 'stations'
  local ask = (kind == 'lines') and datasvc.lines or datasvc.search
  if datasvc.has(kind == 'lines' and 'lines' or 'search') == false then cb(kind, nil, true, 'service_old') return kind end
  local gotFull = false
  if datasvc.has('local') == true then
    ask(q, lat, lon, function(data) if data and not gotFull and wanted() then cb(kind, data, false) end end, true)
  end
  if not onlyFast then
    ask(q, lat, lon, function(data, info)
      gotFull = true
      if not wanted() then return end
      if data then cb(kind, data, true)
      else cb(kind, nil, true, (info and info.down and 'service_down') or (info and info.error) or 'unknown error') end
    end, false)
  end
  return kind
end

local function findPos()
  local pose = world.pose()
  if pose then return pose.lat, pose.lon end
  if S.cell then return S.cell.lat, S.cell.lon end
end

function M.findModel()
  local F = S.find
  if not F then return nil end
  local items = {}
  for i, it in ipairs(F.items or {}) do
    if F.kind == 'lines' then items[i] = it
    else items[i] = { id = it.id, name = it.name, dist = it.dist, dir = it.dir, station = it.station, platforms = it.platforms, lat = it.lat, lon = it.lon } end
  end
  return { q = F.q, kind = F.kind, items = items, busy = F.busy or false, err = F.err, places = F.places or {}, placeName = F.placeName }
end

-- The search box of the first screen
function M.uiFind(q, onlyFast)
  q = trim(q)
  local lat, lon = findPos()
  if not lat then return end
  if not osm.isLineRef(q) and #q < 2 then M.uiFindClear() return end
  if not S.find or S.find.q ~= q then S.find = { q = q, items = {} } end
  local F = S.find
  F.token = (F.token or 0) + 1
  local token = F.token
  F.err = nil
  if not onlyFast then F.busy = true end
  F.kind = twoStep(q, lat, lon, onlyFast, function() return S.find == F and F.token == token end, function(kind, data, final, err)
    if final then F.busy = false end
    if data then
      local ok, a = pcall(osm.parseAround, data)
      if ok then
        F.kind = kind
        F.placeName = nil
        if kind == 'lines' then F.items, F.places = menu.linesModel(nil, a.routes), {}
        else F.items, F.places = builder.nameHits(builder.fromStops(a.stops), lat, lon), placesOf(data) end
      end
    elseif err and #(F.items or {}) == 0 then
      F.err = err
    end
    publish()
  end)
  if not onlyFast then publish() end
end

function M.uiFindClear()
  S.find = nil
  publish()
end

local function openTown(F, place)
  F.busy, F.err, F.placeName = true, nil, place.name
  publish()
  stationsAround(place.lat, place.lon, function(stations, err)
    if S.find ~= F then return end
    F.busy = false
    if not stations then F.err = err publish() return end
    F.kind, F.items = 'stations', townStations(stations, place.lat, place.lon)
    publish()
  end)
end

-- A town of the results: its stations, bus stations first
function M.uiFindPlace(i)
  local F = S.find
  local place = F and F.places and F.places[tonumber(i)]
  if place then openTown(F, place) end
end

-- ---- the map of towns: the chips of the towns round you; a chip opens the town's stations on the first screen

local loadMapStops, openStationAt          -- defined below (the map's stops; the station screen of a place)

local function townsOf(data, limit)
  local out = {}
  for _, p in ipairs(data and data.towns or {}) do
    if #out >= (limit or 90) then break end
    if p.lat and p.lon and p.name then out[#out + 1] = { id = #out + 1, name = p.name, lat = p.lat, lon = p.lon, kind = p.kind, population = p.population } end
  end
  return out
end

function M.uiMapOpen()
  local lat, lon = findPos()
  if not lat then return end
  if S.map and S.map.towns and S.map.lat and geo.dist(lat, lon, S.map.lat, S.map.lon) < 15000 then
    if not S.map.stops or S.map.stopsPartial then loadMapStops(S.map, S.map.lat, S.map.lon, M.MAP_STOPS_M, 'stops') end
    publish()
    return
  end
  if datasvc.has('towns') == false then S.map = { err = 'service_old' } publish() return end
  S.map = { busy = true, lat = lat, lon = lon }
  local map = S.map
  publish()
  loadMapStops(map, lat, lon, M.MAP_STOPS_M, 'stops')
  datasvc.towns(lat, lon, function(data, info)
    if S.map ~= map then return end
    map.busy = false
    if data then map.towns = townsOf(data)
    else map.err = info and info.down and 'service_down' or (info and info.error) or 'unknown error' end
    publish()
  end)
end

M.MAP_STOPS_M = 25000       -- the stations and stops on the map of the region
M.TOWN_STOPS_M = 3500       -- a town's close-up

local function mapStopsOf(data)
  local out = {}
  for _, s in ipairs(data and data.stops or {}) do
    if #out >= 450 then break end
    if s.lat and s.lon and s.name then
      local lines = {}
      for i, r in ipairs(s.lines or {}) do if i <= 16 then lines[i] = r end end
      out[#out + 1] = { id = #out + 1, name = s.name, lat = s.lat, lon = s.lon, kind = s.kind, lines = lines }
    end
  end
  return out
end

function loadMapStops(map, lat, lon, r, field)           -- (declared with townsOf)
  if datasvc.has('mapstops') ~= true then return end
  datasvc.mapStops(lat, lon, r, function(data)
    if S.map ~= map then return end
    map[field] = mapStopsOf(data)
    map[field .. 'Partial'] = not (data and data.timetables)      -- (asked again later: the timetables may still be coming)
    publish()
  end)
end

-- A town's chip: the map comes closer, with every stop of the town
function M.uiMapFocus(id)
  local map = S.map
  local town = map and map.towns and map.towns[tonumber(id)]
  if not town then return end
  map.focus = { id = town.id, name = town.name, lat = town.lat, lon = town.lon, radius = M.TOWN_STOPS_M }
  map.focusStops, map.sel, map.actErr = nil, nil, nil
  publish()
  loadMapStops(map, town.lat, town.lon, M.TOWN_STOPS_M, 'focusStops')
end

function M.uiMapUnfocus()
  local map = S.map
  if not map then return end
  map.focus, map.focusStops, map.sel, map.actErr = nil, nil, nil, nil
  publish()
end

-- A stop's chip or dot: it is chosen (the panel under the map offers the way there, a teleport, its lines)
function M.uiMapPick(id)
  local map = S.map
  if not map then return end
  local list = map.focus and map.focusStops or map.stops
  local st = list and list[tonumber(id)]
  if not st then return end
  local pose = world.pose()
  local lines = {}
  for i, r in ipairs(st.lines or {}) do lines[i] = { ref = r, colour = osm.colorFor(r) } end
  map.sel = { id = st.id, name = st.name, lat = st.lat, lon = st.lon, kind = st.kind, lines = lines,
    dist = pose and math.floor(geo.dist(pose.lat, pose.lon, st.lat, st.lon) + 0.5) or nil }
  map.actErr = nil
  publish()
end

-- What to do with the chosen stop: 'gps' (the GPS leads there), 'teleport', 'lines' (its station screen)
function M.uiMapGo(action)
  local map = S.map
  local st = map and map.sel
  if not st then return end
  if action == 'gps' then
    if not world.gpsRoute({ { lat = st.lat, lon = st.lon, name = st.name } }) then map.actErr = 'gps' publish() return end
    world.toast(texts.t('gps', { name = tostring(st.name) }), 5)
    goPlay()
  elseif action == 'teleport' then
    local ok, err = world.teleport(st.lat, st.lon, st.name)
    if not ok then map.actErr = 'teleport: ' .. tostring(err) publish() return end
    S.cell = nil                                      -- the stops round you are elsewhere now
    world.toast(texts.t('taking', { name = tostring(st.name) }), 5)
    goPlay()
  elseif action == 'lines' then
    openStationAt({ lat = st.lat, lon = st.lon, name = st.name })
  end
end

function M.uiMapPlace(id)
  local place = S.map and S.map.towns and S.map.towns[tonumber(id)]
  if not place then return end
  S.find = { q = place.name, kind = 'stations', items = {}, places = {}, token = 0 }
  openTown(S.find, place)
end

-- The station screen of a place ({lat, lon, name}): its lines, as if it were the one nearest to you
function openStationAt(item)          -- (the local declared before the map's functions)
  S.loading, S.err = 'nearby', nil
  publish()
  datasvc.nearby(item.lat, item.lon, function(data, info)
    S.loading = nil
    if not data then S.err = info and info.down and 'service_down' or (info and info.error) or 'unknown error' publish() return end
    local ok, a = pcall(osm.parseAround, data)
    if not ok then S.err = 'Could not read the map data' publish() return end
    local stations = osm.groupStops(a.stops)
    local model = menu.nearbyModel(stations, a.routes, item.lat, item.lon)
    if #model == 0 then S.err = 'No stop found there' publish() return end
    S.cell = { stations = stations, routes = a.routes, model = model, lat = item.lat, lon = item.lon, found = item.name }
    local pick = 1
    for k, st in ipairs(model) do if st.name == item.name then pick = k break end end
    M.uiSelectStation(pick)
  end, 'urgent')
end

-- A station of the results
function M.uiFindStation(i)
  local F = S.find
  local item = F and F.kind == 'stations' and F.items[tonumber(i)]
  if item then openStationAt(item) end
end

-- A line of the results: its card, to start from its first stop
function M.uiFindLine(id)
  local F = S.find
  if not (F and F.kind == 'lines') then return end
  S.sel = { lines = F.items, mode = 'first' }
  M.uiSelectRoute(id)
end

-- ---- manual mode: a route built from stations ----------------------------------------------------------------------------

local SAVED_PATH = '/settings/earthBusRoutes/myroutes.json'
M.MAX_SAVED = 50
local MAX_LINE_POINTS = 300

local function readSaved()
  local ok, d = pcall(jsonReadFile, SAVED_PATH)
  local out = {}
  if ok and type(d) == 'table' and type(d.routes) == 'table' then
    for _, r in ipairs(d.routes) do
      if type(r) == 'table' and type(r.id) == 'string' and builder.deserialize(r.state) then out[#out + 1] = r end
    end
  end
  S.saved = out
end

local function writeSaved() pcall(jsonWriteFile, SAVED_PATH, { format = 1, routes = S.saved }, true) end

local function defaultName(ser)
  local a, b = ser.points[1], ser.points[#ser.points]
  local ref = (ser.ref and ser.ref ~= '') and ser.ref or 'My'
  return ref .. ': ' .. (a.name or '?') .. ' => ' .. (b.name or '?')
end

function M.savedModel()
  local out = {}
  for i, e in ipairs(S.saved) do
    out[i] = { i = i, id = e.id, name = e.name, ref = e.ref, colour = e.colour, from = e.from, to = e.to, n = e.n, mode = e.mode }
  end
  return out
end

-- road path of the chosen stations (the straight line when the data service cannot give one); cb(ok, err)
local function fetchPath(b, cb)
  if datasvc.has('path') == false then builder.applyPath(b, builder.straightAnswer(b)) cb(false, 'service_old') return end
  local serial = b.serial
  datasvc.path(builder.pts(b), function(ans, info)
    if b.serial ~= serial then return end
    if ans and ans.points and builder.applyPath(b, ans) then cb(true) return end
    builder.applyPath(b, builder.straightAnswer(b))
    cb(false, info and info.error or 'no path')
  end)
end

-- the stops along the path, in "all stops" mode; cb(ok, err)
local function fetchAlong(b, cb)
  if b.mode ~= 'all' or b.auto then cb(true) return end
  if b.straight then builder.setAuto(b, {}) cb(true) return end
  if datasvc.has('along') == false then builder.setAuto(b, {}) b.alongErr = 'service_old' cb(false, 'service_old') return end
  local serial = b.serial
  datasvc.along(builder.pts(b), function(ans, info)
    if b.serial ~= serial then return end
    if ans and ans.elements then
      local ok, stops = pcall(builder.stopsAlong, b, ans.elements)
      builder.setAuto(b, ok and stops or {})
      b.alongErr = (not ok) and 'parse' or (ans.fallback and 'fallback' or nil)
      cb(ok, b.alongErr)
      return
    end
    builder.setAuto(b, {})
    b.alongErr = info and info.error or 'no stops'
    cb(false, b.alongErr)
  end)
end

-- A finished route table of a builder state (asks the service for what is missing); cb(route) or cb(nil, why)
local function makeRoute(state, cb)
  local function done()
    local id = S.nextCustomId
    S.nextCustomId = id - 1
    local r, why = builder.toRoute(state, id)
    if not r then cb(nil, why) return end
    S.routes[id] = r
    S.customSer[id] = builder.serialize(state)
    S.reverseOf[id] = 'custom'
    cb(r)
  end
  local function along() fetchAlong(state, function() done() end) end
  if state.path then along() else fetchPath(state, function() along() end) end
end

local function openCustomRoute(route, keepTime)
  local prevTime = S.sel and S.sel.timeSec
  S.sel = { routeId = route.id, custom = true, dep = 1, reversed = S.sel and S.sel.reversed or false }
  local pose = world.pose()
  local _, d = menu.nearestStopIndex(route, pose and pose.lat or route.stops[1].lat, pose and pose.lon or route.stops[1].lon)
  S.sel.mode = (pose and d <= 250) and 'here' or 'first'
  S.sel.timeSec = (keepTime and prevTime) or world.nowSec()
  S.loading, S.err = nil, nil
  S.screen = 'route'
  publish()
end

local function busy(key, on) if S.build then S.build.busy[key] = on or nil end end

-- the list the player picks the next station from
local function activeCands()
  local B = S.build
  if not B then return nil end
  return (B.candKind == 'search' and B.searchCands) or B.cands
end

local function loadCandidates()
  local B = S.build
  if not B then return end
  local b = B.b
  local last = b.points[#b.points]
  local token = (B.candToken or 0) + 1
  B.candToken = token
  B.cands, B.err = nil, nil
  busy('cands', true)
  local pending, stops, failed, got = 2, {}, nil, false
  local function fin()
    pending = pending - 1
    if pending > 0 then return end
    if S.build ~= B or B.candToken ~= token then return end
    busy('cands', false)
    local ok, list = pcall(function() return builder.candidates(builder.fromStops(stops), b, {}) end)
    B.cands = ok and list or {}
    if not got and failed then B.err = failed end
    publish()
  end
  local function take(data, info)
    if data then
      got = true
      local ok, a = pcall(osm.parseAround, data)
      if ok then for _, st in ipairs(a.stops) do stops[#stops + 1] = st end end
    elseif not failed then
      failed = info and info.down and 'service_down' or (info and info.error) or 'unknown error'
    end
    fin()
  end
  -- (the last asked goes first: the stations list is what the player waits for, the nearby stops are the extra)
  datasvc.nearby(last.lat, last.lon, take, 'urgent')
  if datasvc.has('stations') == false then fin() else datasvc.stations(last.lat, last.lon, take) end
end

local function requestPath()
  local B = S.build
  if not B then return end
  local b = B.b
  B.pathErr = nil
  if #b.points < 2 then publish() return end
  busy('path', true)
  fetchPath(b, function(ok, err)
    if S.build ~= B or B.b ~= b then return end
    busy('path', false)
    B.pathErr = (not ok) and err or nil
    publish()
  end)
end

function M.uiBuildStart(i)
  readOptions()
  readSaved()
  local st, name
  local idx = tonumber(i)
  if idx and S.cell and S.cell.model and S.cell.model[idx] then
    st, name = S.cell.model[idx].ref, S.cell.model[idx].name
  elseif S.cell and S.cell.model and S.cell.model[1] then
    st, name = S.cell.model[1].ref, S.cell.model[1].name
  end
  local pose = world.pose()
  local first = st and { name = name, lat = st.lat, lon = st.lon, station = st.station }
    or (pose and { name = 'Start', lat = pose.lat, lon = pose.lon })
  if not first then S.err = 'The BeamNG.Earth world is not ready yet' publish() return end
  S.build = { b = builder.new(first), busy = {}, candKind = 'ring' }
  S.screen = 'build'
  S.err = nil
  loadCandidates()
  publish()
end

function M.uiBuildAdd(id)
  local B = S.build
  local list = activeCands()
  local c = list and list[tonumber(id)]
  if not c then return end
  local ok, why = builder.add(B.b, c)
  if not ok then B.err = (why == 'full') and 'build_full' or nil publish() return end
  B.query, B.candKind, B.searchCands, B.justSaved, B.lineName, B.places = nil, 'ring', nil, false, nil, nil
  loadCandidates()
  requestPath()
  publish()
end

-- The towns round the last station, as chips on the builder's map
function M.uiBuildCities(on)
  local B = S.build
  if not B then return end
  B.showCities = (on == true or on == 'true')
  if not B.showCities then publish() return end
  local last = B.b.points[#B.b.points]
  if B.cities and B.citiesAt and geo.dist(last.lat, last.lon, B.citiesAt.lat, B.citiesAt.lon) < 15000 then publish() return end
  if datasvc.has('towns') == false then B.err = 'service_old' B.showCities = false publish() return end
  busy('cities', true)
  publish()
  datasvc.towns(last.lat, last.lon, function(data, info)
    if S.build ~= B then return end
    busy('cities', false)
    if data then B.cities, B.citiesAt = townsOf(data), { lat = last.lat, lon = last.lon }
    else B.err = info and info.down and 'service_down' or (info and info.error) or 'unknown error' B.showCities = false end
    publish()
  end)
end

-- A town's chip on the builder's map: its main station is the next one
function M.uiBuildCity(id)
  local B = S.build
  local place = B and B.cities and B.cities[tonumber(id)]
  if place then M.addTown(B, place) end
end

-- A town picked in the search: its main station is the next one
function M.uiBuildPlace(i)
  local B = S.build
  local place = B and B.places and B.places[tonumber(i)]
  if place then M.addTown(B, place) end
end

function M.addTown(B, place)
  if not B then return end
  busy('search', true)
  B.err = nil
  publish()
  stationsAround(place.lat, place.lon, function(stations, err)
    if S.build ~= B then return end
    busy('search', false)
    if not stations then B.err = err publish() return end
    local main = mainStation(stations, place.lat, place.lon)
    if not main then B.err = 'build_nostation' publish() return end
    local ok, why = builder.add(B.b, { name = main.name, lat = main.lat, lon = main.lon, station = main.station })
    if not ok then B.err = (why == 'full') and 'build_full' or nil publish() return end
    B.query, B.candKind, B.searchCands, B.justSaved, B.lineName, B.places = nil, 'ring', nil, false, nil, nil
    B.cities = nil          -- (the chips are for the station we are at now)
    loadCandidates()
    requestPath()
    if B.showCities then M.uiBuildCities(true) end
    publish()
  end)
end

function M.uiBuildUndo()
  local B = S.build
  if not B or not builder.undo(B.b) then return end
  B.query, B.candKind, B.searchCands, B.justSaved, B.lineName = nil, 'ring', nil, false, nil
  loadCandidates()
  requestPath()
  publish()
end

function M.uiBuildSearch(q, onlyFast)
  local B = S.build
  if not B then return end
  q = trim(q)
  if not osm.isLineRef(q) and #q < 2 then B.query, B.candKind, B.searchCands, B.lineHits = nil, 'ring', nil, nil publish() return end
  B.query, B.lineName = q, nil
  B.searchToken = (B.searchToken or 0) + 1
  local token = B.searchToken
  local last = B.b.points[#B.b.points]
  if not onlyFast then busy('search', true) end
  B.err = nil
  local got = false
  twoStep(q, last.lat, last.lon, onlyFast, function() return S.build == B and B.searchToken == token end, function(kind, data, final, err)
    if final then busy('search', false) end
    if data then
      got = true
      local ok, a = pcall(osm.parseAround, data)
      if kind == 'lines' then
        B.lineHits = (ok and menu.linesModel(nil, a.routes)) or {}
        B.candKind = 'lines'
      else
        local list = {}
        if ok then
          local ok2, l = pcall(function() return builder.candidates(builder.fromStops(a.stops), B.b, { byName = true }) end)
          if ok2 then list = l end
        end
        B.searchCands, B.candKind, B.places = list, 'search', placesOf(data)
      end
    elseif err and not got then
      B.err = err
    end
    publish()
  end)
  if not onlyFast then publish() end
end

-- A line found by its number: its stations to pick from, in the order of the line
function M.uiBuildLine(id)
  local B = S.build
  id = tonumber(id)
  if not (B and id) then return end
  busy('search', true)
  publish()
  loadRoute(id, function(route, why)
    if S.build ~= B then return end
    busy('search', false)
    if not route then B.err = why or 'unknown error' publish() return end
    B.searchCands = builder.candidates(builder.routeStations(route), B.b, { byName = true, order = true })
    B.candKind, B.query, B.lineName = 'search', route.ref, route.ref
    publish()
  end)
end

function M.uiBuildClearSearch()
  local B = S.build
  if not B then return end
  B.query, B.candKind, B.searchCands, B.lineHits, B.lineName = nil, 'ring', nil, nil, nil
  publish()
end

function M.uiBuildMode(mode)
  local B = S.build
  if not B then return end
  builder.setMode(B.b, mode)
  publish()
end

function M.uiBuildToggleStop(id)
  local B = S.build
  if B and builder.toggleStop(B.b, id) then publish() end
end

-- the stops screen: the stops on the way come from the service the first time it is opened
function M.uiBuildStops()
  local B = S.build
  if not B then return end
  if #B.b.points < 2 or not B.b.path then B.err = 'build_few' publish() return end
  S.screen = 'buildStops'
  if B.b.mode == 'all' and not B.b.auto then
    busy('along', true)
    publish()
    fetchAlong(B.b, function()
      if S.build ~= B then return end
      busy('along', false)
      publish()
    end)
  else
    publish()
  end
end

function M.uiBuildRetryAlong()
  local B = S.build
  if not B then return end
  B.b.auto, B.b.alongErr = nil, nil
  datasvc.forget()
  M.uiBuildStops()
end

function M.uiBuildMeta(ref, colour, name)
  local B = S.build
  if not B then return end
  local b = B.b
  if type(ref) == 'string' then b.ref = ref:gsub('[^%w%-/ ]', ''):sub(1, 6) end
  if type(colour) == 'string' then b.colour = colour:match('^#%x%x%x%x%x%x$') and colour:lower() or nil end
  if type(name) == 'string' then b.name = (#name > 0) and name:sub(1, 80) or nil end
  B.justSaved = false
  publish()
end

-- "Done": the route card (timetable, start) of what was built
function M.uiBuildFinish()
  local B = S.build
  if not B then return end
  local b = B.b
  if #b.points < 2 or not b.path then B.err = 'build_few' publish() return end
  S.loading, S.err = 'route', nil
  publish()
  makeRoute(b, function(route, why)
    S.loading = nil
    if not route then S.err = why or 'could not build the route' publish() return end
    S.sel = {}
    openCustomRoute(route)
    S.sel.savedId = B.savedId
  end)
end

-- Back from a built route's card to the builder
function M.uiBuildBack()
  if S.build then S.screen = 'build' S.sel = {} publish() end
end

local function saveSer(ser, savedId)
  readSaved()
  local first, last = ser.points[1], ser.points[#ser.points]
  local ref = (ser.ref and ser.ref ~= '') and ser.ref or 'My'
  local entry = {
    id = savedId or ('r' .. tostring(os.time()) .. tostring(#S.saved + 1)), name = ser.name or defaultName(ser),
    ref = ref, colour = osm.colorFor(ref, ser.colour), from = first.name, to = last.name, n = #ser.points, mode = ser.mode,
    state = ser, savedAt = os.time(),
  }
  for i, e in ipairs(S.saved) do
    if e.id == entry.id then S.saved[i] = entry writeSaved() return entry.id end
  end
  if #S.saved >= M.MAX_SAVED then return nil, 'full' end
  S.saved[#S.saved + 1] = entry
  writeSaved()
  return entry.id
end

-- Save what is on screen (the builder, or the built route's card)
function M.uiSave()
  if S.screen == 'build' or S.screen == 'buildStops' then
    local B = S.build
    if not B or #B.b.points < 2 then return end
    local id = saveSer(builder.serialize(B.b), B.savedId)
    if not id then S.err = 'save_full' else B.savedId, B.justSaved = id, true end
    publish()
  elseif S.sel and S.sel.custom and S.sel.routeId then
    local ser = S.customSer[S.sel.routeId]
    if not ser then return end
    local id = saveSer(ser, S.sel.savedId)
    if not id then S.err = 'save_full' else S.sel.savedId, S.sel.justSaved = id, true end
    publish()
  end
end

function M.uiOpenSaved(i)
  local e = S.saved[tonumber(i)]
  local state = e and builder.deserialize(e.state)
  if not state then return end
  S.loading, S.err = 'route', nil
  S.sel = {}
  publish()
  makeRoute(state, function(route, why)
    S.loading = nil
    if not route then S.err = why or 'could not build the route' S.screen = 'nearby' publish() return end
    S.sel = {}
    openCustomRoute(route)
    S.sel.savedId = e.id
  end)
end

function M.uiEditSaved(i)
  local e = S.saved[tonumber(i)]
  local state = e and builder.deserialize(e.state)
  if not state then return end
  S.build = { b = state, busy = {}, candKind = 'ring', savedId = e.id }
  S.screen = 'build'
  S.err = nil
  loadCandidates()
  requestPath()
  publish()
end

function M.uiDeleteSaved(i)
  i = tonumber(i)
  if not i or not S.saved[i] then return end
  table.remove(S.saved, i)
  writeSaved()
  publish()
end

-- Opposite direction of a built route: the stations the other way round
function M.uiCustomReverse()
  local route = currentRoute()
  local ser = route and S.customSer[route.id]
  local state = ser and builder.deserialize(ser)
  if not state then return end
  S.loading = 'route'
  publish()
  local reversed = not S.sel.reversed
  local savedId = S.sel.savedId
  makeRoute(builder.reverse(state), function(r, why)
    S.loading = nil
    if not r then S.err = why publish() return end
    openCustomRoute(r, true)
    S.sel.reversed, S.sel.savedId = reversed, savedId
    publish()
  end)
end

function M.uiCustomReverseTrip()
  local cur = S.finishedRouteId and S.routes[S.finishedRouteId]
  local ser = cur and S.customSer[cur.id]
  local state = ser and builder.deserialize(ser)
  if not state then return end
  S.result = nil
  S.loading = 'route'
  S.screen = 'route'
  publish()
  makeRoute(builder.reverse(state), function(r, why)
    S.loading = nil
    if not r then S.err = why S.screen = 'nearby' publish() return end
    S.sel = { routeId = r.id, custom = true, mode = 'first', dep = 1, reversed = true, timeSec = world.nowSec() + M.REVERSE_GAP_S }
    M.uiStart()
  end)
end

-- "Continue this line": an OSM route (even an incomplete one) as the first stations of a route of your own
function M.uiBuildFromRoute()
  local route = currentRoute()
  if not route or route.custom then return end
  readOptions()
  readSaved()
  S.build = { b = builder.fromRoute(route), busy = {}, candKind = 'ring' }
  S.screen = 'build'
  S.err = nil
  loadCandidates()
  requestPath()
  publish()
end

-- After a trip: build the next leg from where it ended (the end of the route is the first station of the new one)
function M.uiBuildContinue()
  local last = S.finishedLast
  if not last then return end
  readOptions()
  readSaved()
  S.result = nil
  S.sel = {}
  S.build = { b = builder.new(last), busy = {}, candKind = 'ring' }
  S.screen = 'build'
  S.err = nil
  loadCandidates()
  publish()
  guihooks.trigger('EarthBusRoutesHud', { idle = true })
end

-- What the builder screens show
function M.buildModelOf()
  local B = S.build
  local b = B.b
  local pts = {}
  for i, p in ipairs(b.points) do pts[i] = { name = p.name or ('Stop ' .. i), lat = p.lat, lon = p.lon, station = p.station or false } end
  local km, min = 0, 0
  for _, l in ipairs(b.legs or {}) do km = km + l.dist min = min + l.dur / 60 * 1.25 end
  local line
  if b.path then
    line = {}
    local step = math.max(1, math.ceil(#b.path / MAX_LINE_POINTS))
    for i = 1, #b.path, step do line[#line + 1] = { b.path[i].lat, b.path[i].lon } end
    local lastp = b.path[#b.path]
    if line[#line][1] ~= lastp.lat or line[#line][2] ~= lastp.lon then line[#line + 1] = { lastp.lat, lastp.lon } end
  end
  local cands = {}
  for i, c in ipairs(activeCands() or {}) do
    cands[i] = { id = c.id, name = c.name, dist = c.dist, dir = c.dir, station = c.station, ahead = c.ahead, lat = c.lat, lon = c.lon }
  end
  local stops
  if b.path then
    stops = {}
    for i, st in ipairs(builder.stopList(b)) do
      stops[i] = { id = tostring(st.id), name = st.name, km = math.floor(st.along / 100 + 0.5) / 10, chosen = st.chosen or false,
        on = st.on ~= false, lat = st.lat, lon = st.lon }
    end
  end
  return {
    points = pts, legs = builder.legInfo(b), km = math.floor(km / 100 + 0.5) / 10, minutes = math.floor(min + 0.5),
    mode = b.mode, straight = b.straight or false, line = line, cands = cands, candKind = B.candKind, query = B.query,
    lineHits = (B.candKind == 'lines') and B.lineHits or nil,
    places = (B.candKind == 'search' and not B.lineName) and B.places or nil,
    cities = B.showCities and B.cities or nil, showCities = B.showCities or false,
    lineName = (B.candKind == 'search') and B.lineName or nil,
    busy = B.busy, err = B.err, pathErr = B.pathErr, alongErr = b.alongErr, stops = stops,
    ref = b.ref, colour = osm.colorFor((b.ref ~= '' and b.ref) or 'My', b.colour), customColour = b.colour, name = b.name,
    canFinish = b.path ~= nil and #b.points >= 2, full = #b.points >= builder.MAX_POINTS, maxPoints = builder.MAX_POINTS,
    saved = B.savedId ~= nil, justSaved = B.justSaved or false,
  }
end

-- ---- menu actions (called by the Vue pages through bngApi.engineLua) --------------------------------------------------

function M.uiOpen()
  readOptions()
  readSaved()
  if datasvc.state.features == nil then datasvc.ping(function() publish() end) end
  S.screen = S.trip and 'trip' or ((S.result and S.result.show) and 'result') or 'nearby'
  S.screen = shiftrun.screenFor(S.screen) or S.screen
  if S.screen == 'nearby' then loadNearby(false) else publish() end
  datasvc.watching = true world.navigate('earthBusRoutes')
end

function M.toggleMenu() M.uiOpen() end

function M.uiClose() goPlay() end

function M.uiState() publish() end

function M.uiRefresh() datasvc.forget() S.cell = nil loadNearby(false) end

-- The source of the data: 'auto' (the route database where it has the place, else the live servers), 'db' (the database only),
-- 'live' (the map servers and timetables only). What was loaded under the old choice is dropped; the stops round you are asked again.
function M.uiSource(code)
  if not datasvc.setSource(code) then return end
  S.routes, S.reverseOf, S.trips = {}, {}, {}
  if S.trip or S.starting then publish() return end              -- (the trip has its route; the next screen reads the new choice)
  S.cell, S.sel, S.result = nil, {}, nil
  if S.screen ~= 'build' and S.screen ~= 'buildStops' then S.screen = 'nearby' end
  loadNearby(false)
end

-- The stop announcer on or off (kept in a file)
function M.uiVoice(on)
  voice.setOn(on == true or on == 'on')
  informer.enabled = voice.on
  publish()
end

-- One of the passengers' switches (plan 011: 'crowd', 'special', 'sounds') the other way round (kept in a file). The specials of
-- a running trip stay as they were when it began; the figures and the sounds follow at once.
function M.uiPassengers(key)
  if paxopts.set(key) and key == 'crowd' and not paxopts.wants('crowd') then pcall(paxrun.clear) end
  publish()
end

-- The departure boards at the stops on or off (kept in a file)
function M.uiBoards(on)
  boardrun.setOn(on == true or on == 'on')
  publish()
end

-- Export the hand-made route on screen as files for the hand-made layer of the route database (the service writes them into its
-- export folder, with a README on how to send them in). The result (or an error code) is shown on the card: S.sel.export.
function M.uiExport()
  local route = currentRoute()
  local ser = route and S.customSer[route.id]
  if not ser or not S.sel then return end
  if datasvc.has('export') ~= true then S.sel.export = { error = 'old' } publish() return end
  local pts = {}
  for i, p in ipairs(ser.points) do pts[i] = { name = p.name or '', lat = p.lat, lon = p.lon } end
  S.sel.export = { busy = true }
  publish()
  local sel = S.sel
  datasvc.post('/v1/export', { points = pts, ref = ser.ref or route.ref, name = ser.name or route.name, colour = ser.colour or route.colour }, function(data, info)
    if S.sel ~= sel then return end
    if data then
      sel.export = { ok = true, cc = data.cc, folder = data.folder, stops = data.stops, matched = data.matched, newStops = data.new_stops, road = data.road }
    else
      sel.export = { error = (info and info.down) and 'down' or 'failed', detail = info and info.error or nil }
    end
    publish()
  end)
end

function M.uiBackTo(screen)
  S.screen = screen
  if screen == 'nearby' then
    S.sel = {} S.result = nil S.build = nil
    if S.cell and S.cell.found then S.cell = nil loadNearby(false) return end      -- back from a station found by search: around you again
  end
  if screen == 'build' then S.sel = {} end
  if screen == 'lines' then S.sel.routeId, S.sel.dep, S.sel.reversed = nil, nil, false end
  if screen == 'buildStops' then M.uiBuildStops() return end
  publish()
end

function M.uiSelectStation(i)
  local st = stationRef(i)
  if not st then return end
  S.sel = { station = i, mode = 'here' }
  S.sel.lines = menu.linesModel(st, S.cell.routes)
  S.sel.tabCounts = menu.tabCounts(S.sel.lines)
  S.sel.tab = menu.firstTab(S.sel.tabCounts)
  S.screen = 'lines'
  publish()
end

function M.uiSetTab(tab)
  if tab ~= 'from' and tab ~= 'to' and tab ~= 'through' then return end
  S.sel.tab = tab
  publish()
end

function M.uiSelectRoute(id)
  id = tonumber(id)
  if not id then return end
  S.loading, S.err = 'route', nil
  S.sel.routeId, S.sel.dep, S.sel.endIdx = id, 1, nil
  publish()
  loadRoute(id, function(route, why)
    S.loading = nil
    if not route then S.err = why or 'could not load the route' S.sel.routeId = nil publish() return end
    -- the player starts at the stop they are at when it is near enough, else at the route's first stop
    local st = S.sel.station and stationRef(S.sel.station)
    local _, d = menu.nearestStopIndex(route, st and st.lat or route.stops[1].lat, st and st.lon or route.stops[1].lon)
    S.sel.mode = (st and d <= 250) and 'here' or 'first'
    -- where the station is on the route, now that its stops are known (the lists only had a first guess)
    S.sel.place, S.sel.approx = nil, false
    if st and d <= 250 then
      local idx = menu.nearestStopIndex(route, st.lat, st.lon)
      S.sel.place = route.loop and 'loop' or (idx == 1 and 'from') or (idx == #route.stops and 'to') or 'through'
    else
      for _, ln in ipairs(S.sel.lines or {}) do
        for _, v in ipairs(ln.variants) do if v.id == id then S.sel.place, S.sel.approx = v.place, v.approx end end
      end
    end
    if S.sel.place == 'to' then S.sel.mode = 'first' end        -- a route that ends here cannot be started from here
    S.sel.timeSec = S.sel.timeSec or world.nowSec()
    S.screen = 'route'
    findReverse(route)
    publish()
  end)
end

function M.uiSetStartMode(mode)
  S.sel.mode = (mode == 'first' or S.sel.place == 'to') and 'first' or 'here'
  S.sel.dep = 1
  publish()
end

function M.uiSetTime(sec)
  sec = tonumber(sec)
  if not sec then return end
  S.sel.timeSec = sec % 86400
  S.sel.dep = 1
  publish()
end

function M.uiSelectDep(i) S.sel.dep = tonumber(i) or 1 publish() end

-- Where the trip ends: stop number `i` of the route (nil, 0 or the last stop: the end of the line). The trip then runs only that far.
function M.uiSetEnd(i)
  i = tonumber(i)
  S.sel.endIdx = (i and i > 0) and math.floor(i) or nil
  publish()
end

-- The opposite direction of the chosen route, when the data has it
-- The route driven the other way (kept for the session): returns its id
function M.syntheticReverse(route)
  local rev = osm.reversed(route)
  S.routes[rev.id] = S.routes[rev.id] or rev
  S.reverseOf[route.id], S.reverseOf[rev.id] = rev.id, route.id
  return rev.id
end

function M.uiToggleReverse()
  local route = currentRoute()
  local back = route and S.reverseOf[route.id]
  if not back then return end
  if back == 'custom' then return M.uiCustomReverse() end
  if back == 'synthetic' then back = M.syntheticReverse(route) end
  S.sel.reversed = not S.sel.reversed
  M.uiSelectRoute(back)
end

-- ---- starting a trip -----------------------------------------------------------------------------------------------

-- `full`: the whole line even when the player chose an end stop (shifts drive whole lines)
-- The options of a trip, from the add-on's settings
local function tripOpts()
  return { density = S.opts.density or 'normal', difficulty = S.opts.difficulty or 'normal', timeScale = S.opts.timeScale or 1,
    weather = world.weather(),
    -- the dispatcher's events, tickets sold by the driver and transfers: on unless the player turned them off
    events = S.opts.events ~= 'off', tickets = S.opts.tickets ~= 'off', transfers = S.opts.transfers ~= 'off', rules = S.opts.rules ~= 'off',
    detours = S.opts.events ~= 'off',        -- (plan 012: under the events' switch, Earth allows no 17th option)
    special = paxopts.wants('special'), month = world.month() }       -- plan 011: wheelchairs, prams, bicycles (bicycles ride in summer)
end

local function buildPlan(full)
  readOptions()
  local route = currentRoute()
  if not route then return nil, 'no route chosen' end
  local c = currentTrips(route)
  local idx = startIndexFor(route)
  local sec = S.sel.timeSec or world.nowSec()
  local deps = menu.departuresModel(c.trips, idx, sec, 8)
  local dep = deps[S.sel.dep or 1]
  local entry
  if dep then
    for _, tr in ipairs(c.trips) do if tr.id == dep.trip then entry = { trip = tr, at = dep.sec } break end end
  end
  local veh = world.vehicleInfo()
  if not veh then return nil, 'Sit in a bus first' end
  local clock = entry and schedule.scheduled(entry.trip, idx) or sec
  return {
    route = full and route or menu.partialRoute(route, endIndexFor(route, idx)), trips = c.trips, entry = entry, startIndex = idx, day = c.day, clock = clock, ctx = c.ctx,
    opts = tripOpts(), vehicle = { bus = veh.bus }, vehicleName = veh.name,
  }
end

local function gpsAhead(t)
  -- the stops ahead; on a detour without the closed ones and through the detour's own points (plan 012)
  world.gpsRoute(detour.gpsPoints(t, 10))
end

-- The next stops for the bus's screens: { name, eta (s to the timetable's time there, when the trip has one) }
local function stopsAhead(t, n)
  local out = {}
  for i = t.idx, #t.route.stops do
    if #out >= (n or 8) then break end
    local s = t.route.stops[i]
    local ok, at = pcall(trip.scheduledArrival, t, i)
    local eta = (ok and type(at) == 'number' and type(t.clock) == 'number') and math.max(0, math.floor(at - t.clock)) or nil
    if not detour.skipped(t, i) then out[#out + 1] = { name = s.name, eta = eta } end      -- (closed by a detour: not on the screens)
  end
  return out
end

-- What the bus's screens show besides the line (bus_displays contract): where in the line it is, the clock, the language
local function displayExtra(t, state)
  local c = tonumber(t.clock)
  local clock = c and string.format('%02d:%02d', math.floor(c / 3600) % 24, math.floor(c / 60) % 60) or nil
  local sh = S.shift
  return { state = state or 'driving', index = t.idx, total = #t.route.stops, clock = clock, lang = texts.lang(),
    duty = sh and sh.duty and sh.duty.no or nil, fleet = sh and sh.busNo or nil }       -- a duty's number and the bus's (plan 010 D)
end

-- ---- transfers (plan 006 stage C): what arrives at the stops ahead ------------------------------------------------------------------

-- The lines of the map's cell that call at a stop (for a guess where the timetables do not reach): { { ref, to, kind } }, and
-- whether the stop is a bus station
local function linesAtStop(stop)
  if not (S.cell and S.cell.stations) then return nil end
  local st, best = nil, connections.NEAR_M
  for _, c in ipairs(S.cell.stations) do
    local d = geo.dist(stop.lat, stop.lon, c.lat, c.lon)
    if d <= best then st, best = c, d end
  end
  if not st then return nil end
  local out = {}
  for _, ln in ipairs(menu.linesAt(st, S.cell.routes)) do
    out[#out + 1] = { ref = ln.ref, to = ln.variants[1] and ln.variants[1].to, kind = 'city' }
  end
  return out, st.station
end

-- Asks for the arrivals at the next three stops (once each). Real timetables: the data service; elsewhere a guess from the
-- lines of the map. Never an error for the trip: whatever fails, there is simply no transfer.
local function askConnections(t)
  if not t or t.finished or t.opts.transfers == false then return end
  t.connAsked = t.connAsked or {}
  local stops = t.route.stops
  for i = t.idx, math.min(#stops - 1, t.idx + 2) do
    if not t.connAsked[i] then
      t.connAsked[i] = true
      local stop = stops[i]
      local eta = trip.scheduledArrival(t, i) or (t.clock + math.max(0, (stop.along or 0) - (t.along or 0)) / connections.SPEED_M_S)
      local tq = math.floor(eta) % 86400
      local function guess()
        local lines, station = linesAtStop(stop)
        if not lines then return end
        local others = {}
        for _, ln in ipairs(lines) do if tostring(ln.ref) ~= tostring(t.route.ref) then others[#others + 1] = ln end end
        local tt = connections.approx(others, tq, t.day, connections.WIN_MIN * 60)
        connections.store(t, i, eta, tq, { arrivals = tt, lines = #lines + (station and connections.HUB_LINES or 0), approx = true })
      end
      if t.route.gtfsOffs then
        if datasvc.has('connections') ~= false then
          datasvc.connections(stop.lat, stop.lon, tq, t.day, t.route.ref, function(data)
            if S.trip == t and data and data.arrivals then pcall(connections.store, t, i, eta, tq, data) end
          end)
        end
      else
        local ok, err = pcall(guess)
        if not ok then log('W', TAG, 'transfers: ' .. tostring(err)) end
      end
    end
  end
end

local function beginTrip(plan, rotate)
  dropBackground()                         -- the trip needs nothing the menu was still waiting for
  local veh = world.vehicle()
  S.result = nil
  S.trip = trip.new(plan)
  S.trip.veh = veh
  informer.enabled = voice.on
  pcall(voice.begin, S.trip)
  cabin.configure(S.trip, S.opts)
  pcall(ghostrun.begin, S.trip, S.opts)
  careersvc.begin()
  S.hudTimer = 0
  world.resetAccel()
  world.watchDoors(veh)
  world.watchSignals(veh)
  world.clockBegin()
  world.clockSet(plan.clock)
  local stop = plan.route.stops[plan.startIndex]
  local _, _, bearing = geo.pointAt(plan.route.path, plan.route.cum, stop.along)
  if bearing and rotate then world.faceHeading(veh, bearing) end       -- only after our own teleport: never move a bus the player drove there
  if world.ensureHud() and not S.hudAsked then
    S.hudAsked = true
    world.toast(texts.t('hudAdded'), 7)
  end
  world.busDisplay(veh, plan.route, stopsAhead(S.trip), displayExtra(S.trip))
  gpsAhead(S.trip)
  pcall(askConnections, S.trip)
  S.screen = 'trip'
  goPlay()
  publish()
  M.sendHud()
  log('I', TAG, ('trip started: %s %s -> %s from stop %d, clock %s'):format(plan.route.ref, tostring(plan.route.from), tostring(plan.route.to),
    plan.startIndex, menu.clockLabel(plan.clock)))
end

function M.uiStart()
  if S.armed then M.uiCancelArmed(true) end
  local plan, why = buildPlan()
  if not plan then S.err = why publish() return end
  if S.quickPlan then pcall(quick.adjustPlan, plan, S.quickPlan, world.nowSec()) S.quickPlan = nil end
  S.err = nil
  local stop = plan.route.stops[plan.startIndex]
  local pose = world.pose()
  local near = pose and geo.dist(pose.lat, pose.lon, stop.lat, stop.lon) <= M.START_NEAR_M
  if near then beginTrip(plan) return end
  local ok, err = world.teleport(stop.lat, stop.lon, stop.name)
  if not ok then S.err = 'Could not take you to the stop: ' .. tostring(err) publish() return end
  S.starting = { plan = plan, t = 0, seenTeleport = false }
  publish()
  goPlay()
  world.toast(texts.t('taking', { name = tostring(stop.name) }), 5)
end

-- ---- "next trip from here" (plan 006, idea 11) -----------------------------------------------------------------------------

-- The routes of the lines at the nearest stop are loaded (a few, cached) and the earliest departure over them is the card on top of
-- the Stops tab. S.nextTrip = { station, ctx, cands } ; a new nearby answer starts it again.
M.NEXT_TRIP_VARIANTS = 6

function M.nextTripRefresh()
  S.nextTrip = nil
  local cell = S.cell
  local st = cell and not cell.found and cell.model and cell.model[1]
  if S.opts.quickStart == 'off' or S.trip or not st or st.dist > quick.NEAR_M then return end
  local lines = menu.linesModel(st.ref, cell.routes)
  local nt = { station = st.id, ctx = { busy = #lines >= 4 }, cands = {} }      -- the same context the menu's own timetable uses
  S.nextTrip = nt
  -- the card is a convenience: its lines are loaded after everything the player waits for (lowest priority, so an urgent request
  -- takes the lane), and only the first few, so a slow road server cannot hold the menu up
  for i, v in ipairs(quick.variants(lines)) do
    if i > M.NEXT_TRIP_VARIANTS then break end
    loadRoute(v.id, function(route)
      if S.nextTrip ~= nt or not route then return end
      local ok, cand = pcall(quick.candidate, route, st, nt.ctx)
      if ok and cand then nt.cands[#nt.cands + 1] = cand publish() end
    end, true)
  end
end

function M.nextTripModel()
  local nt = S.nextTrip
  if not nt or S.opts.quickStart == 'off' or S.trip then return nil end
  local now = world.nowSec()
  local ok, q = pcall(quick.pick, nt.cands, now, world.weekday())
  return ok and quick.model(q, now) or nil
end

-- One press: the trip of the card starts (waited for at the stop when it leaves within 20 minutes, else the clock moves to it)
function M.uiStartNext()
  local nt = S.nextTrip
  local st = nt and S.cell and S.cell.model and S.cell.model[nt.station]
  if not st or S.trip or S.starting then return end
  local now = world.nowSec()
  local q = quick.pick(nt.cands, now, world.weekday())
  if not q then return end
  local lines = menu.linesModel(st.ref, S.cell.routes)
  S.sel = { station = nt.station, mode = 'here', routeId = q.routeId, timeSec = q.sec, dep = 1, place = q.place, lines = lines }
  S.sel.tabCounts = menu.tabCounts(lines)
  S.sel.tab = menu.firstTab(S.sel.tabCounts)
  S.quickPlan = q
  M.uiStart()
  S.quickPlan = nil
end

-- ---- driving to the start: the trip waits for the bus ----------------------------------------------------------------------

function M.distToStop(stop)
  local pose = world.pose()
  if not (pose and stop) then return 0 end
  return geo.dist(pose.lat, pose.lon, stop.lat, stop.lon)
end

function M.armedModel()
  local a = S.armed
  if not a then return nil end
  return { ref = a.ref, colour = a.colour, to = a.to, stopName = a.stop.name, dist = math.floor(M.distToStop(a.stop) + 0.5), mode = a.mode }
end

-- "Take me there": the GPS leads to the start stop; the trip begins by itself when the bus gets there
function M.uiDriveToStart()
  local route = currentRoute()
  if not route then return end
  if S.trip then S.err = 'A trip is already running' publish() return end
  if S.armed then M.uiCancelArmed(true) end
  local idx = startIndexFor(route)
  local stop = route.stops[idx]
  local sel = {}
  for k, v in pairs(S.sel) do sel[k] = v end
  sel.dep = 1
  S.armed = { routeId = S.sel.routeId, ref = route.ref, colour = route.colour, to = route.to, stop = { name = stop.name, lat = stop.lat, lon = stop.lon, along = stop.along },
    mode = S.sel.mode, sel = sel, hudTimer = 0 }
  S.err = nil
  world.gpsRoute({ { lat = stop.lat, lon = stop.lon, name = stop.name } })
  world.toast(texts.t('driveTo', { name = tostring(stop.name) }), 6)
  goPlay()
  publish()
end

function M.uiCancelArmed(silent)
  if not S.armed then return end
  S.armed = nil
  world.gpsClear()
  if not silent then
    world.toast(texts.t('cancelled'), 3)
    guihooks.trigger('EarthBusRoutesHud', { idle = true })
  end
  publish()
end

local function armedFrame(dt)
  local a = S.armed
  local pose = world.pose()
  if not pose then return end
  local d = geo.dist(pose.lat, pose.lon, a.stop.lat, a.stop.lon)
  a.hudTimer = a.hudTimer - dt
  if a.hudTimer <= 0 then
    a.hudTimer = 0.5
    guihooks.trigger('EarthBusRoutesHud', { armed = { ref = a.ref, colour = a.colour, to = a.to, stop = a.stop.name, dist = d, units = S.opts.units or 'km/h' } })
  end
  local arrived = d <= M.ARRIVE_M
  local route = S.routes[a.routeId]
  if not arrived and route and route.path and a.stop.along then
    -- on the road, level with the stop (a platform across a wide street is not within 60 m as the crow flies)
    local al, off = geo.along(route.path, route.cum, pose.lat, pose.lon, a.stop.along - 200, a.stop.along + 200)
    arrived = al ~= nil and off <= trip.ZONE_OFF_M and math.abs(al - a.stop.along) <= trip.ZONE_ALONG_M
  end
  if arrived and (pose.speed or 0) <= M.ARRIVE_SPEED then
    -- the first departure after we got here, with a little time to board
    local armed = a
    S.armed = nil
    world.gpsClear()
    S.sel = armed.sel
    S.sel.routeId, S.sel.timeSec, S.sel.dep = armed.routeId, (world.nowSec() + M.BOARD_GAP_S) % 86400, 1
    local plan, why = buildPlan()
    if not plan then
      S.err = why
      world.toast(texts.t('couldNotStart', { why = tostring(why) }), 5)
      guihooks.trigger('EarthBusRoutesHud', { idle = true })
      publish()
      return
    end
    beginTrip(plan)
  end
end

-- ---- finishing -----------------------------------------------------------------------------------------------------

-- The trip's numbers go into the profile (career.lua): the totals, the record of the line, and (career on) the driven line, the visits,
-- the pay and the achievements. Returns record, previous points, { trips, passengers, points }, news.
local function saveStats(t, res)
  local ok, record, previous, stats, news = pcall(careersvc.finish, t, res, careerOn())
  if not ok then
    log('W', TAG, 'profile not saved: ' .. tostring(record))
    return false, nil, S.stats or { trips = 0, passengers = 0, points = 0 }, nil
  end
  return record, previous, stats, news
end

local function endClockAndGps()
  pcall(ghostrun.cancel)
  world.clearMarkers()
  pcall(paxrun.stop)                                  -- the people at the stops go, the cabin falls quiet
  S.doneStop = nil
  world.clockEnd()
  world.gpsClear()
end

local function finishTrip(t)
  local res = trip.result(t)
  pcall(specialrun.onResult, t, res)           -- a special trip (plan 014): its pay replaces the fares, res.special for the page
  -- for the career's achievements: connections waited for (stage C) and the time won on the ghost (stage D, + = faster)
  res.transfersWaited = res.counts and res.counts.connections or 0
  local okGs, gs = pcall(ghostrun.state)
  res.ghostDeltaSec = okGs and gs and gs.delta and -gs.delta or nil
  local record, previous, stats, careerNews = saveStats(t, res)
  local okGhost, ghostNew = pcall(ghostrun.finish, t, res)      -- a better trip replaces the ghost (also in a shift)
  if shiftrun.onTripFinished(t, res) then return end          -- a shift takes the trip over: the dispatcher, not the result page
  local back = S.reverseOf[t.route.id]
  S.result = {
    show = true, points = res.points, grade = res.grade, stars = res.stars, parts = res.parts, passengers = res.passengers,
    revenue = res.revenue, tickets = res.tickets, counts = res.counts, served = res.served, planned = res.planned, missed = res.missed, notes = res.notes,
    ref = t.route.ref, colour = t.route.colour, from = t.route.from, to = t.route.to, record = record, previous = previous,
    minutes = math.floor((t.clock - t.clock0) / 60 + 0.5), canReverse = back ~= nil and back ~= false,
    totals = { trips = stats.trips, passengers = stats.passengers, points = stats.points },
    scheduled = t.entry ~= nil, canContinue = #t.route.stops > 0, custom = t.route.custom or false,
    special = res.special,
  }
  S.result.ghostNew = (okGhost and ghostNew == true) or nil
  S.result.career = careerNews          -- { earned (credits), unlocked (achievement ids), rankUp }
  S.stats = { trips = stats.trips, passengers = stats.passengers, points = stats.points }
  S.finishedRouteId = t.route.id
  local lastStop = t.route.stops[#t.route.stops]
  S.finishedLast = lastStop and { name = lastStop.name, lat = lastStop.lat, lon = lastStop.lon, station = lastStop.station } or nil
  S.finishedStation = S.sel.station
  S.trip = nil
  pcall(voice.stop)
  pcall(world.busDisplay, t.veh, {}, {}, { state = 'off', lang = texts.lang() })          -- the trip is over: the screens say so
  endClockAndGps()
  S.screen = 'result'
  publish()
  datasvc.watching = true world.navigate('earthBusRoutes')
  guihooks.trigger('EarthBusRoutesHud', { finished = true, result = S.result })
end

-- ---- the career (profile tab, driven-lines layer) --------------------------------------------------------------------------

-- The profile tab or the map's driven-lines layer is open: the model carries the profile from now on
function M.uiProfileOpen()
  S.profileOpen = true
  publish()
end

-- For stage B (shifts): a shift is running (its trips are paid with the shift, not one by one) ...
function M.careerSetShift(on) careersvc.inShift = on == true end

-- ... and its summary: { hours, trips, passengers, punctuality, grade, revenue, smooth }. Returns { earned, unlocked, rankUp, rank } or nil.
function M.careerShiftDone(rec)
  if not careerOn() then return nil end
  local r = careersvc.shiftDone(rec)
  if S.profileOpen then publish() end
  return r
end

-- The rank and what it opens: { id, index, hours, avgLetter, next, hoursNeed, gradeNeed, progress, unlocks = { lines, shiftHours, depot, night, heavyEvents } }
function M.careerRank() return careersvc.rank() end

-- What the running trip is (the tests drive it): { route, idx, phase } or nil
function M.tripState()
  local t = S.trip
  return t and { route = t.route, idx = t.idx, phase = t.phase, startIndex = t.startIndex } or nil
end

function M.uiCancelTrip()
  if not S.trip then return end
  if shiftrun.onCancel() then return end                       -- cancelling a trip of a shift ends the shift
  pcall(world.busDisplay, S.trip.veh, {}, {}, { state = 'off', lang = texts.lang() })
  S.trip = nil
  pcall(voice.stop)
  endClockAndGps()
  S.screen = 'nearby'
  S.result = nil
  publish()
  guihooks.trigger('EarthBusRoutesHud', { idle = true })
  world.toast(texts.t('tripCancelled'), 3)
end

-- After a trip: the way back (opposite direction, from here), when the data has it
function M.uiReverseTrip()
  local id = S.finishedRouteId and S.reverseOf[S.finishedRouteId]
  if not id then return end
  if id == 'custom' then return M.uiCustomReverseTrip() end
  if id == 'synthetic' then
    local cur = S.routes[S.finishedRouteId]
    if not cur then return end
    id = M.syntheticReverse(cur)
  end
  S.sel = { station = S.finishedStation, mode = 'first', routeId = id, reversed = true, lines = S.sel.lines }
  S.result = nil
  loadRoute(id, function(route, why)
    if not route then S.err = why S.screen = 'nearby' publish() return end
    S.sel.timeSec = world.nowSec() + M.REVERSE_GAP_S
    S.sel.dep = 1
    M.uiStart()
  end)
end

-- After a trip: another route from this place
function M.uiAnotherRoute()
  S.result = nil
  S.sel = {}
  S.cell = nil
  S.screen = 'nearby'
  loadNearby(false)
end

function M.uiDismissResult()
  if S.result then S.result.show = false end
  S.screen = 'nearby'
  guihooks.trigger('EarthBusRoutesHud', { idle = true })
  publish()
end

-- ---- every frame -----------------------------------------------------------------------------------------------------

-- The HUD's payload (units come from the player's option)
local function hudOf(t)
  local h = trip.hud(t)
  h.units = S.opts.units or 'km/h'
  h.shift = shiftrun.hud(t)
  local okG, gh = pcall(ghostrun.hud, S.opts)
  if okG then h.ghost = gh end
  pcall(detour.hud, t, h)                   -- the detour's banner, the closed stops of the list (plan 012)
  h.breakdown = breakrun.hud(t)
  h.inspection = inspection.hud(t)
  h.special = specialrun.hud(t)
  return h
end

-- The HUD app asks when it mounts (it may have been added after the trip started)
function M.sendHud()
  if S.trip then guihooks.trigger('EarthBusRoutesHud', hudOf(S.trip))
  elseif shiftrun.sendHud() then -- (a shift's layover or empty run)
  elseif S.armed then S.armed.hudTimer = 0
  elseif S.result and S.result.show then guihooks.trigger('EarthBusRoutesHud', { finished = true, result = S.result })
  else guihooks.trigger('EarthBusRoutesHud', { idle = true }) end
end

local function handleEvents(t)
  for _, e in ipairs(trip.takeEvents(t)) do
    if e.name == 'arrived' then
      careersvc.arrived(e.data.stop)
      world.busDisplay(t.veh, t.route, stopsAhead(t), displayExtra(t, 'atStop'))
    elseif e.name == 'departed' then
      world.busDisplay(t.veh, t.route, stopsAhead(t), displayExtra(t))
      gpsAhead(t)
      S.doneStop = { index = e.data.index, at = S.markerClock or 0, state = 'done' }     -- its bay turns green and fades
      pcall(askConnections, t)
    elseif e.name == 'missed' then
      S.doneStop = { index = e.data.index, at = S.markerClock or 0, state = 'missed' }   -- purple, fading
      world.toast(texts.t('missedStop', { name = tostring(e.data.stop.name) }), 4)
      gpsAhead(t)
      pcall(askConnections, t)
    elseif e.name == 'passed' then
      S.doneStop = { index = e.data.index, at = S.markerClock or 0, state = 'passed' }   -- nobody wanted it: pale blue, fading
      world.busDisplay(t.veh, t.route, stopsAhead(t), displayExtra(t))
      gpsAhead(t)
    elseif e.name == 'bell' then
      world.stopBell()
    elseif e.name == 'say' then
      pcall(voice.say, e.data)
    elseif e.name == 'detourAsk' then          -- a closure ahead: the road round it is asked for (plan 012)
      pcall(detourrun.ask, t, e.data.event, function() return S.trip == t end)
    elseif e.name == 'detour' then             -- ... and it came: the GPS, the screens, the toast, the announcer follow it
      pcall(ghostrun.cancel)                   -- (the ghost's road is not this one any more)
      gpsAhead(t)
      pcall(world.busDisplay, t.veh, t.route, stopsAhead(t), displayExtra(t))
      local A, B = t.route.stops[e.data.from], t.route.stops[e.data.to]
      world.toast(texts.t('detour', { from = tostring(A and A.name or ''), to = tostring(B and B.name or '') }), 7)
      if datasvc.has('saydetour') == true and A then
        pcall(voice.say, { kind = 'detour', index = e.data.from, stop = { name = table.concat(e.data.names, ', '), lat = A.lat, lon = A.lon } })
      end
    elseif e.name == 'finished' then
      finishTrip(t)
      return true
    end
  end
end

local function tripFrame(dt)
  local t = S.trip
  local pose = world.pose()
  if not pose then return end
  local veh = world.vehicle()
  if not veh then return end
  if breakrun.frame(t, dt, veh) then return end          -- the driver is changing to the replacement bus: the trip waits
  if t.veh and veh:getID() ~= t.veh:getID() then
    M.uiCancelTrip()
    world.toast(texts.t('cancelledVehicle'), 4)
    return
  end
  local aL, aR = world.accel(veh, dt)
  trip.update(t, dt, { lat = pose.lat, lon = pose.lon, speed = pose.speed or 0, aLong = aL, aLat = aR, doorsOpen = world.doorsOpen(veh),
    signalL = world.signal(veh, 'L'), signalR = world.signal(veh, 'R'), kneeling = world.kneeling(veh) })
  pcall(ghostrun.update, t)
  if not t.finished then
    local okZ, p = pcall(function() return veh:getPosition() end)
    pcall(paxrun.frame, t, dt, pose, okZ and p and p.z or nil)
  end
  careersvc.sample(pose.lat, pose.lon)
  if handleEvents(t) then return end
  world.clockSet(t.clock)
  S.hudTimer = S.hudTimer - dt
  if S.hudTimer <= 0 then
    S.hudTimer = 0.25
    guihooks.trigger('EarthBusRoutesHud', hudOf(t))
  end
end

local function startingFrame(dt)
  local st = S.starting
  st.t = st.t + dt
  local api = earthApi()
  -- the teleport shows as "not ready" for a while, then the world is there again
  if api and not api.ready() then st.seenTeleport = true end
  if (st.seenTeleport and api and api.ready()) or st.t > 45 then
    S.starting = nil
    if api and api.ready() then
      if st.after then st.after() else beginTrip(st.plan, true) end
    else
      S.err = 'The world did not load in time'
      publish()
    end
  end
end

-- The markers of the next stops (every frame: the debug drawer shows what is drawn in the frame)
function M.onPreRender()
  if not S.earth then return end
  if S.trip and not S.trip.finished then pcall(ghostrun.draw, S.trip, S.opts) end
  if S.shift then pcall(dutyrun.draw) end
  if S.trip then breakrun.draw() end
  if S.trip and not S.trip.finished then
    local veh = world.vehicle()
    local okZ, p = pcall(function() return veh and veh:getPosition() end)
    pcall(paxrun.draw, okZ and p and p.z or nil)      -- (only when the figures are drawn, not placed)
  end
  if S.opts.markers == 'off' then world.drawMarkers({}) return end
  local items
  if S.trip and not S.trip.finished then
    items = markers.plan(S.trip, S.doneStop, S.markerClock or 0)
  elseif S.armed then
    local route = S.routes[S.armed.routeId]
    if route and S.armed.stop.along then
      items = markers.planStart(route, { along = S.armed.stop.along, name = S.armed.stop.name, index = 1 })
    end
  end
  if not items or #items == 0 then world.drawMarkers({}) return end
  local veh = world.vehicle()
  local z
  if veh and veh.getPosition then
    local ok, p = pcall(function() return veh:getPosition() end)
    if ok and p then z = p.z end
  end
  world.drawMarkers(items, z)
end

-- The next stops on the game's minimap (its app calls this hook every frame it draws), with the same option as the markers
function M.onDrawOnMinimap()
  if not S.earth or S.opts.markers == 'off' then return end
  local list
  if S.trip and not S.trip.finished then
    list = markers.minimap(S.trip)
  elseif S.armed and S.armed.stop and S.armed.stop.lat then
    list = { { lat = S.armed.stop.lat, lon = S.armed.stop.lon, kind = 'next', colour = markers.COLOURS.approach } }
  end
  if list and #list > 0 then world.drawMinimap(list) end
end

function M.onUpdate(dtReal, dtSim)
  if not S.earth then return end
  S.markerClock = (S.markerClock or 0) + (dtReal or 0)
  datasvc.update(dtReal or 0)
  if S.starting then startingFrame(dtReal or 0) end
  if S.trip then tripFrame(dtSim or 0) elseif paxrun.busy() then pcall(paxrun.stop) end
  -- the stops ahead, sent to the bus's screens again (a reset of the bus, by the player or by BeamNG.Earth's rescue off a bridge,
  -- clears the route on some of them: 2026-11-29, the SOR's terminal was empty all the way to the terminus)
  if S.trip and S.trip.veh and (S.trip.idx or 1) <= #S.trip.route.stops then
    S.displayAgain = (S.displayAgain or M.DISPLAY_AGAIN_S) - (dtReal or 0)
    if S.displayAgain <= 0 then
      S.displayAgain = M.DISPLAY_AGAIN_S
      pcall(world.busDisplay, S.trip.veh, S.trip.route, stopsAhead(S.trip), displayExtra(S.trip))
    end
  end
  if S.armed and not S.trip and not S.starting then armedFrame(dtReal or 0) end
  shiftrun.frame(dtReal or 0, dtSim or 0)
  dutyrun.frame(dtReal or 0)
  breakrun.update(dtReal or 0)
  specialrun.frame(dtReal or 0, dtSim or 0)
  busnetrun.frame(dtReal or 0)
  voice.frame(dtReal or 0)
  fleetrun.frame(dtReal or 0)
  boardrun.frame(dtReal or 0)
  -- a partial answer of the stops round you: asked again while the menu is open
  if S.nearbyAgain then
    if not datasvc.watching or S.trip then S.nearbyAgain = nil
    else
      S.nearbyAgain = S.nearbyAgain - (dtReal or 0)
      if S.nearbyAgain <= 0 then S.nearbyAgain = nil loadNearby(true) end
    end
  end
  -- keep the cell around the player ready while the menu is open (never in the background: 0.10.3)
  S.prefetchTimer = S.prefetchTimer - (dtReal or 0)
  if S.prefetchTimer <= 0 and datasvc.watching and not S.trip and not S.starting then
    S.prefetchTimer = 5
    local pose = world.pose()
    if pose and datasvc.state.up ~= false then
      local p = S.prefetchAt
      if not p or geo.dist(p.lat, p.lon, pose.lat, pose.lon) > M.PREFETCH_MOVE_M then
        S.prefetchAt = { lat = pose.lat, lon = pose.lon }
        local lat, lon = pose.lat, pose.lon
        datasvc.nearby(lat, lon, function(data)
          if data and not S.cell then pcall(onNearby, data, lat, lon) end
        end, 'low')
      end
    end
  end
end

-- ---- game hooks ------------------------------------------------------------------------------------------------------

-- The menu tells which language it shows (a code, or 'auto' for the game's): the toasts use it too
function M.uiLang(code)
  texts.set(code)
end

function M.onExtensionLoaded()
  pcall(texts.load)
  pcall(datasvc.loadPrefs)
  pcall(voice.load)
  pcall(paxopts.load)
  pcall(boardrun.load)
  refreshEarth()
  readOptions()
  datasvc.ping(function() end)            -- which features the service has (instant searches, progress)
end

-- BeamNG.Earth's world loads after the level: check again then (the API may not have been there at mount time).
function M.onBeamNGEarthWorldReady()
  refreshEarth()
  readOptions()
end

function M.onBeamNGEarthAddonOptions(info)
  if info and info.values then
    S.opts = info.values
    if tonumber(S.opts.dataPort) then datasvc.PORT = tonumber(S.opts.dataPort) end
    publish()
  end
end

-- A teleport the player asked for during a trip ends it (the bus is no longer where the trip is)
function M.onBeamNGEarthTeleported()
  if S.armed then M.uiCancelArmed(true) world.toast(texts.t('driveCancelledTeleport'), 4) guihooks.trigger('EarthBusRoutesHud', { idle = true }) end
  if S.trip then M.uiCancelTrip() world.toast(texts.t('cancelledTeleport'), 4) end
  shiftrun.onTeleport()
  specialrun.onTeleport()
  busnetrun.onTeleport()
  fleetrun.onTeleport()
  pcall(boardrun.clear)
end

-- The bus of the trip was reset (the player's recovery, BeamNG.Earth's rescue): its screens get the route again a moment later
function M.onVehicleResetted(vehId)
  local veh = S.trip and S.trip.veh
  local ok, id = pcall(function() return veh and veh:getID() end)
  if ok and id ~= nil and id == vehId then S.displayAgain = 1 end
end

function M.onVehicleSwitched()
  if S.trip and not breakrun.allowSwitch() then M.uiCancelTrip() world.toast(texts.t('cancelledVehicle'), 4) end
end

-- The vehicle-side driver of an AI bus reports (extensions.hook('onEarthBusDriverEvent', vehId, name, data), busdriver.lua)
function M.onEarthBusDriverEvent(vehId, name, data)
  fleetrun.onBusDriverEvent(vehId, name, data)
end

-- (if the game or Earth tells the graph was loaded again: the fleet also notices a change by itself)
function M.onNavgraphReloaded() fleetrun.onGraphReload() end

-- the level ends: the boards are objects of it
function M.onClientEndMission() pcall(boardrun.clear) end

function M.onExtensionUnloaded()
  pcall(fleetrun.shutdown)
  pcall(boardrun.shutdown)
  endClockAndGps()
  datasvc.reset()
  S.trip, S.starting, S.shift = nil, nil, nil
end

-- Shifts with a dispatcher (plan 006 B): the logic is in shift.lua, the game side in shiftrun.lua; main lends it what it needs.
busnetrun.attach(M, S, { publish = publish })
breakrun.attach(M, S, { busDisplay = function(t, veh) world.busDisplay(veh, t.route, stopsAhead(t), displayExtra(t)) end })
boardrun.attach(M, S)
fleetrun.attach(M, S, { publish = publish })
shiftrun.attach(M, S, { publish = publish, loadRoute = loadRoute, beginTrip = beginTrip, buildPlan = buildPlan, currentTrips = currentTrips,
  goPlay = goPlay, endClockAndGps = endClockAndGps, dutySwap = function(sh, nxt) dutyrun.swap(sh, nxt) end,
  dutyEnd = function(sh) dutyrun.onShiftEnd(sh) end,
  dutyWalk = function(sh, dtReal, dtSim) dutyrun.walkFrame(sh, dtReal, dtSim) end,
  dutyWalkHud = function(sh) return dutyrun.walkHud(sh) end,
  dutySwapInfo = function() return dutyrun.swapInfo() end })
specialrun.attach(M, S, { publish = publish, makeRoute = makeRoute, beginTrip = beginTrip, goPlay = goPlay, stationsAround = stationsAround,
  mainStation = mainStation, tripOpts = tripOpts })
dutyrun.attach(M, S, { publish = publish, loadRoute = loadRoute, currentTrips = currentTrips, beginTrip = beginTrip, goPlay = goPlay,
  stationsAround = stationsAround, mainStation = mainStation, tripOpts = tripOpts,
  shiftStartDuty = function(plan, d, go) shiftrun.startDuty(plan, d, go) end })

return M
