-- Duties in the game (plan 010): the page that makes a duty's sheet, its start and its bus changes. duty.lua makes the sheet,
-- fleetcat.lua knows the buses, shift.lua / shiftrun.lua run the trips one after the other (source 'duty'). This module only
-- joins them to main.lua's state (S), the data service and the world; every entry point runs under pcall (a failure drops the duty,
-- never the game).
-- Stage B (0.14.0): the player is given the bus where the first trip begins (their vehicle is replaced by it) and the next bus at
-- the hub in the same way. Walking to the bus is stage C.
local duty = require('earthBusRoutes/duty')
local fleetcat = require('earthBusRoutes/fleetcat')
local osm = require('earthBusRoutes/osm')
local menu = require('earthBusRoutes/menu')
local geo = require('earthBusRoutes/geomath')
local schedule = require('earthBusRoutes/schedule')
local datasvc = require('earthBusRoutes/datasvc')
local world = require('earthBusRoutes/world')
local texts = require('earthBusRoutes/texts')
local M = {}
local TAG = 'earthBusRoutes'

M.MAX_VARIANTS = 16          -- line variants of the hub loaded for a duty (their routes are cached by the service)
M.SPAWN_WAIT_S = 1.5         -- after a bus is given, the trip begins this much later (the vehicle settles)
M.FORM = { minutes = 240, gearbox = 'any', swaps = 2, priority = 'any', startMode = 'now' }

local S, H, main
local D = nil                -- { form, hub, busy, err, duty, sheet, cat, counts, variant, pending }

local function guard(name, fn, default)
  return function(...)
    local ok, a, b = pcall(fn, ...)
    if ok then return a, b end
    log('E', TAG, 'duty: ' .. name .. ' failed: ' .. tostring(a))
    if D then D.busy, D.err = nil, 'failed' end
    pcall(H.publish)
    return default
  end
end

local function state()
  if not D then
    D = { form = {}, variant = 0 }
    for k, v in pairs(M.FORM) do D.form[k] = v end
  end
  return D
end

local function catalog()
  local d = state()
  if not d.cat then d.cat = fleetcat.build(world.busConfigs()) end
  return d.cat
end

-- ---- the page --------------------------------------------------------------------------------------------------------------

function M.model()
  if not D then return nil end
  local counts, total = fleetcat.counts(D.cat or {}, D.form.gearbox)
  local f = D.form
  return {
    form = { minutes = f.minutes, gearbox = f.gearbox, swaps = f.swaps, priority = f.priority, startMode = f.startMode,
      startLabel = duty.clockLabel(f.startSec or world.nowSec()), startSec = f.startSec },
    durations = duty.DURATIONS, swapChoices = duty.SWAPS, priorities = duty.PRIORITIES,
    hub = D.hub and { name = D.hub.name, dist = D.hub.dist } or nil,
    buses = { total = total, counts = counts, all = #(D.cat or {}) },
    busy = D.busy, err = D.err, sheet = D.sheet,
  }
end

-- The station the duty starts from: the one open in the menu, else the nearest bus station round you, else the town's main
-- station; cb(hub) or cb(nil, why)
local function findHub(cb)
  local pose = world.pose()
  if not pose then cb(nil, 'noworld') return end
  local function hubOf(st, dist)
    return { name = st.name ~= '' and st.name or 'Bus station', lat = st.lat, lon = st.lon, dist = dist }
  end
  local cellModel = S.cell and S.cell.model
  if S.sel.station and cellModel and cellModel[S.sel.station] then
    local st = cellModel[S.sel.station]
    cb(hubOf(st.ref, st.dist)) return
  end
  if cellModel then
    for _, st in ipairs(cellModel) do
      if st.station and st.lineCount > 0 then cb(hubOf(st.ref, st.dist)) return end
    end
  end
  H.stationsAround(pose.lat, pose.lon, function(stations, why)
    local best = stations and H.mainStation(stations, pose.lat, pose.lon)
    if best then cb(hubOf(best, best.dist)) return end
    -- no bus station in town: the stop round you with the most lines
    if cellModel then
      local top
      for _, st in ipairs(cellModel) do if st.lineCount > 0 and (not top or st.lineCount > top.lineCount) then top = st end end
      if top then cb(hubOf(top.ref, top.dist)) return end
    end
    cb(nil, why or 'nohub')
  end)
end

-- "Duty" on the Stops tab
function M.uiDutyOpen()
  state()
  S.screen = 'duty'
  D.sheet, D.duty, D.err = nil, nil, nil
  D.busy = 'hub'
  H.publish()
  catalog()
  findHub(function(hub, why)
    if not D then return end
    D.busy = nil
    D.hub = hub
    if not hub then D.err = why == 'service_down' and 'service_down' or 'nohub' end
    H.publish()
  end)
end

-- A choice of the form: minutes | gearbox | swaps | priority | startMode ('now' | 'at') | startSec
function M.uiDutySet(key, value)
  local f = state().form
  if key == 'minutes' then
    local m = tonumber(value)
    for _, d in ipairs(duty.DURATIONS) do if d == m then f.minutes = m end end
  elseif key == 'gearbox' and (value == 'manual' or value == 'auto' or value == 'any') then f.gearbox = value
  elseif key == 'swaps' then
    local n = math.floor(tonumber(value) or -1)
    if n >= 0 and n <= duty.SWAPS[#duty.SWAPS] then f.swaps = n end
  elseif key == 'priority' and (value == 'any' or value == 'known' or value == 'new') then f.priority = value
  elseif key == 'startMode' and (value == 'now' or value == 'at') then
    f.startMode = value
    if value == 'at' and not f.startSec then f.startSec = math.floor(world.nowSec() / 900 + 1) * 900 % 86400 end
  elseif key == 'startSec' then
    local sec = tonumber(value)
    if sec then f.startSec, f.startMode = math.floor(sec / 900 + 0.5) * 900 % 86400, 'at' end
  end
  D.sheet, D.duty, D.err = nil, nil, nil
  H.publish()
end

-- The lines of the hub with their routes and timetables of the day: cb(pool) or cb(nil, why)
local function loadPool(hub, cb)
  datasvc.nearby(hub.lat, hub.lon, function(data, info)
    if not data then cb(nil, info and info.down and 'service_down' or 'nolines') return end
    local a = osm.parseAround(data)
    local groups = osm.groupStops(a.stops)
    local near = osm.nearest(groups, hub.lat, hub.lon, duty.HUB_M)
    if #near == 0 then cb(nil, 'nolines') return end
    local ids, seen = {}, {}
    for _, g in ipairs(near) do
      for _, ln in ipairs(menu.linesAt(g, a.routes)) do
        for _, v in ipairs(ln.variants) do
          if not seen[v.id] and #ids < M.MAX_VARIANTS then seen[v.id] = true ids[#ids + 1] = v.id end
        end
      end
    end
    if #ids == 0 then cb(nil, 'nolines') return end
    local left, routes = #ids, {}
    local function done()
      left = left - 1
      if left > 0 then return end
      -- the way back of a line the map has one direction of: the same road the other way
      local all = {}
      for _, r in ipairs(routes) do all[#all + 1] = r end
      for _, r in ipairs(routes) do
        if not r.loop and not osm.reverseOf(r, routes) then
          local ok, rev = pcall(osm.reversed, r)
          if ok and rev then
            S.routes[rev.id] = S.routes[rev.id] or rev
            all[#all + 1] = S.routes[rev.id]
          end
        end
      end
      local pool = {}
      for _, r in ipairs(all) do
        pool[#pool + 1] = { route = r, trips = H.currentTrips(r).trips, key = tostring(r.ref) .. '|' .. tostring(r.network or '') }
      end
      cb(#pool > 0 and pool or nil, 'nolines')
    end
    for _, id in ipairs(ids) do
      H.loadRoute(id, function(r)
        if r and #r.stops >= 2 then routes[#routes + 1] = r end
        done()
      end, true)
    end
  end, 'urgent')
end

local function knownLines()
  local out = {}
  local ok, p = pcall(function() return require('earthBusRoutes/careersvc').profile() end)
  if ok and type(p) == 'table' then for k in pairs(p.best or {}) do out[k] = true end end
  return out
end

-- "Make the sheet" (and "Another sheet": the same choices, other trips and buses)
function M.uiDutyBuild(another)
  local d = state()
  if d.busy then return end
  if not d.hub then M.uiDutyOpen() return end
  if another == true or another == 'true' then d.variant = d.variant + 1 end
  d.busy, d.err, d.sheet, d.duty = 'lines', nil, nil, nil
  H.publish()
  loadPool(d.hub, function(pool, why)
    if not D then return end
    D.busy = nil
    if not pool then D.err = why H.publish() return end
    local f = D.form
    local start = f.startMode == 'at' and f.startSec or world.nowSec()
    local cc = pool[1].route.limitInfo and pool[1].route.limitInfo.cc or nil
    local built, why2 = duty.build({ hub = D.hub, pool = pool, startClock = start, day = world.weekday(), minutes = f.minutes,
      gearbox = f.gearbox, swaps = f.swaps, priority = f.priority, known = knownLines(), catalog = catalog(), cc = cc,
      density = S.opts.density or 'normal', variant = D.variant })
    if not built then D.err = why2 H.publish() return end
    D.duty, D.sheet = built, duty.sheet(built)
    H.publish()
  end)
end

function M.uiDutyBack()
  if D then D.busy, D.err = nil, nil end
  S.screen = 'nearby'
  H.publish()
end

-- ---- the start and the bus changes -------------------------------------------------------------------------------------------

local function later(secs, fn) state().pending = { at = (S.markerClock or 0) + secs, fn = fn } end

-- The player's vehicle becomes the bus `b` of the duty; true when it did
local function giveBus(b)
  local veh, why = world.replaceBus(b.entry.model, b.entry.config)
  if not veh then
    world.toast(texts.t('dutyBusFailed', { why = tostring(why) }), 7)
    return false
  end
  return true, veh
end

-- The first trip as a plan (as main's buildPlan makes one)
local function firstPlan(d)
  local t1 = d.trips[1]
  local full = S.routes[t1.routeId] or t1.route
  local route = full
  if t1.endIndex < #full.stops then route = menu.partialRoute(full, t1.endIndex) end
  local c = H.currentTrips(full)
  local entry = { trip = t1.entryTrip, at = t1.start }
  local b = d.buses[1]
  return { route = route, trips = c.trips, entry = entry, startIndex = t1.startIndex, day = c.day,
    clock = schedule.scheduled(entry.trip, t1.startIndex), ctx = c.ctx, opts = H.tripOpts(),
    vehicle = { bus = true, seats = b.entry.seats, standing = b.entry.capacity - b.entry.seats }, vehicleName = b.entry.name }
end

-- "Begin the duty"
function M.uiDutyStart()
  local d = D and D.duty
  if not d then return end
  if S.trip or S.shift or S.starting then S.err = 'A trip is already running' H.publish() return end
  local plan = firstPlan(d)
  local stop = plan.route.stops[plan.startIndex]
  local b1 = d.buses[1]
  local function begin()
    local ok, veh = giveBus(b1)
    if ok then world.toast(texts.t('dutyBus', { no = b1.no, name = b1.entry.name }), 8) end
    later(M.SPAWN_WAIT_S, function()
      local sh = S.shift
      if sh and veh then
        local okId, id = pcall(function() return veh:getID() end)
        if okId then sh.vehId = id end
      end
      H.beginTrip(plan, true)
    end)
  end
  H.shiftStartDuty(plan, d, function()
    local pose = world.pose()
    if pose and geo.dist(pose.lat, pose.lon, stop.lat, stop.lon) <= main.START_NEAR_M then
      H.goPlay()
      begin()
      return
    end
    local ok, err = world.teleport(stop.lat, stop.lon, stop.name)
    if not ok then
      S.shift = nil
      S.err = 'Could not take you to the stop: ' .. tostring(err)
      H.publish()
      return
    end
    S.starting = { plan = plan, t = 0, seenTeleport = false, after = begin }
    H.publish()
    H.goPlay()
    world.toast(texts.t('taking', { name = tostring(stop.name) }), 5)
  end)
end

-- shiftrun's layover: the next trip wants another bus (at the hub)
function M.swap(sh, nxt)
  local d = sh.duty
  local b = d and d.buses[nxt.bus]
  if not b then return end
  local ok, veh = giveBus(b)
  if not ok then return end
  local okId, id = pcall(function() return veh:getID() end)
  if okId then sh.vehId = id end
  sh.veh = veh
  world.toast(texts.t('dutySwap', { no = b.no, name = b.entry.name }), 8)
end

-- every frame (main.onUpdate)
function M.frame()
  local p = D and D.pending
  if p and (S.markerClock or 0) >= p.at then
    D.pending = nil
    p.fn()
  end
end

-- A duty that ends away from its hub: the way back is the player's (stage B: a message and the GPS)
function M.onShiftEnd(sh)
  local d = sh and sh.duty
  if d and d.runHome then
    world.toast(texts.t('dutyHome', { place = tostring(d.runHome.name) }), 8)
    pcall(world.gpsRoute, { { lat = d.runHome.lat, lon = d.runHome.lon, name = d.runHome.name } })
  end
end

-- host = { publish, loadRoute, currentTrips, beginTrip, goPlay, stationsAround, mainStation, tripOpts, shiftStartDuty }
function M.attach(mainModule, st, host)
  main, S, H = mainModule, st, host
  mainModule.uiDutyOpen = guard('open', M.uiDutyOpen, nil)
  mainModule.uiDutySet = guard('set', M.uiDutySet, nil)
  mainModule.uiDutyBuild = guard('build', M.uiDutyBuild, nil)
  mainModule.uiDutyStart = guard('start', M.uiDutyStart, nil)
  mainModule.uiDutyBack = guard('back', M.uiDutyBack, nil)
  M.model = guard('model', M.model, nil)
  M.frame = guard('frame', M.frame, nil)
  M.swap = guard('swap', M.swap, nil)
  M.onShiftEnd = guard('onShiftEnd', M.onShiftEnd, nil)
end

return M
