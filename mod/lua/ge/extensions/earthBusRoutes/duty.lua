-- A duty (plan 010, stage B): the sheet a depot gives a driver for the day. Trips of several lines out of one station (the hub),
-- full or cut short, a break, and the buses: the smallest class that carries the people of its trips, changed at the hub (a bigger
-- one for a peak, a smaller one after it, another one when the player asks for more changes). Pure: main.lua / dutyrun.lua hand in
-- the lines of the hub with their timetables of the day and the bus catalogue (fleetcat.lua); the tests hand in their own.
-- Times are seconds on one continuous clock (a duty may run past midnight).
local geo = require('earthBusRoutes/geomath')
local schedule = require('earthBusRoutes/schedule')
local demand = require('earthBusRoutes/demand')
local fleetcat = require('earthBusRoutes/fleetcat')
local markers = require('earthBusRoutes/markers')
local M = {}

M.DURATIONS = { 120, 240, 360, 480 }  -- minutes a duty lasts
M.SWAPS = { 0, 1, 2, 3, 4 }            -- how many times the player is given another bus (the most; the hub must be passed)
M.PRIORITIES = { 'any', 'known', 'new' }
M.HUB_M = 300               -- a stop this near the hub is the hub (a big station's platforms lie apart)
M.NEAR_M = 200              -- a line leaves from where the last trip ended when one of its stops is this near
M.REPORT_S = 720            -- from reporting for duty to the first departure: find the bus, get ready
M.FIRST_WINDOW_S = 3600     -- the first trip leaves at most this long after the report time (then twice that)
M.MIN_TURN_S = 300          -- the bus needs at least this long at a terminus
M.MAX_WAIT_S = 2400         -- ... and waits at most this long for its next trip
M.LONG_WAITS = { 4800, 7200 }   -- when nothing leaves in that time (a regional terminus at noon): these, before the duty ends there
M.OVERRUN_S = 1200          -- the last trip may end this much after the duty's end
M.HOME_S = 5400             -- this near the end, a trip that brings the bus back to the hub is wanted
M.BREAK_AFTER_MIN = 270     -- a duty longer than this has a break ...
M.BREAK_S = 1800            -- ... this long, wound forward in the game
M.MAX_TRIPS = 24
M.MIN_LEFT_STOPS = 3        -- a trip drives at least this many stops
M.SAME_LINE_W = 2           -- the way back of the same line is this many times likelier than another line from the terminus
M.PRIORITY_W = 3            -- a known (or new) line, as the player asked, is this many times likelier
M.SHORT_SHARE = 0.25        -- of the trips in a peak of a generated timetable, this share ends at a station half way (a reinforcement)
-- The bus a depot sends: the line's usual one (by the kind of the line and the size of the town), a step bigger in the peaks of a
-- weekday, a step smaller in the quiet hours (the player, 2026-11-29: "not a peak, a smaller bus; a peak, a bigger one"). The people
-- model alone does not show it: the peaks have more buses, so each carries about as many as at noon.
M.CITY_BASE = { { 8000, 'mini' }, { 30000, 'midi' }, { math.huge, 'city' } }   -- a town's population -> its city lines' bus
M.COACH_M = 50000           -- a regional line longer than this runs coaches
M.QUIET = { [1] = true, [6] = true, [7] = true }   -- schedule.PERIODS: 05-06, 21-24, 00-05

local function rngOf(...) return demand.rng(demand.hashSeed(...)) end

-- the nearest stop of a route to a place within maxM, from index `from` on (nil when none)
local function nearIndex(route, lat, lon, maxM, from)
  local best, bestD
  for i = from or 1, #route.stops do
    local s = route.stops[i]
    local d = geo.dist(lat, lon, s.lat, s.lon)
    if d <= maxM and (not bestD or d < bestD) then best, bestD = i, d end
  end
  return best
end
M.nearIndex = nearIndex

local function weekend(day) return (tonumber(day) or 1) >= 6 end
local function peakAt(clock, day) return not weekend(day) and schedule.PEAK[schedule.periodAt(clock)] == true end

-- the departure (continuous clock) of trip `tr` from stop `i`, the day of the timetable laid on the midnight `base`
local function depAt(tr, i, base) return base + tr.start + (tr.dep[i] or tr.arr[i] or 0) end
local function arrAt(tr, i, base) return base + tr.start + (tr.arr[i] or tr.dep[i] or 0) end

-- a copy of a timetable trip moved onto the midnight `base` (the trip clock is continuous)
local function shifted(tr, base)
  if base == 0 then return tr end
  local c = {}
  for k, v in pairs(tr) do c[k] = v end
  c.start = tr.start + base
  return c
end

-- The most people on board, on average, of a trip from stop i to stop e at its hour (the people model of the trips: the mean, not
-- one draw of it; a depot plans for the usual crowd)
function M.loadOf(route, tr, i, e, headwayS, day, density)
  local w, central = demand.stopWeights(route, nil)
  local we = weekend(day)
  local onboard, most = 0, 0
  local off = {}
  for k = i, e - 1 do
    onboard = onboard - (off[k] or 0)
    local hour = ((tr.start + (tr.dep[k] or 0)) / 3600) % 24
    local n = demand.expected(route, w, central, k, hour, we, headwayS or 1800, { day = day, density = density })
    for j, share in pairs(demand.destinationShares(route, w, central, k, hour, we)) do
      local d = math.min(e, j)
      off[d] = (off[d] or 0) + n * share
    end
    onboard = onboard + n
    if onboard > most then most = onboard end
  end
  return math.floor(most + 0.5)
end

-- the population of the biggest town the route's data has round a place (nil: the data service sent none)
local function townPop(route, lat, lon)
  local best
  for _, tw in ipairs(route.limitInfo and route.limitInfo.towns or {}) do
    local pop = tonumber(tw[4])
    if pop and geo.dist(lat, lon, tw[1], tw[2]) <= (tonumber(tw[3]) or 0) and (not best or pop > best) then best = pop end
  end
  return best
end
M.townPop = townPop

-- The class a depot runs on a line: by its kind and the town it serves (the hub's)
function M.usualClass(route, kind, hubPop)
  if kind == 'regional' then
    if (route.length or 0) > M.COACH_M then return 'coach' end
    return 'regional'
  end
  if not hubPop then return 'city' end
  for _, b in ipairs(M.CITY_BASE) do if hubPop < b[1] then return b[2] end end
  return 'city'
end

-- the class a step bigger (+1) or smaller (-1) than `cls` among the kind's own classes
local function stepClass(kind, cls, step)
  local order = fleetcat.FOR_KIND[kind == 'regional' and 'regional' or 'city']
  for i, c in ipairs(order) do
    if c == cls then return order[math.max(1, math.min(#order, i + step))] end
  end
  return cls
end
M.stepClass = stepClass

-- the headway of a trip at stop i (from the trip before it in the timetable), default 30 min
local function headwayOf(trips, tr, i)
  local prev
  for k, t in ipairs(trips) do if t == tr then prev = trips[k - 1] break end end
  if prev and prev.dep[i] and tr.dep[i] then return math.max(300, (tr.start + tr.dep[i]) - (prev.start + prev.dep[i])) end
  return 1800
end

-- a station half way or more along the rest of the line, where a reinforcement trip turns (nil when there is none)
local function shortEnd(route, i)
  local n = #route.stops
  local a0, a1 = route.stops[i].along or 0, route.stops[n].along or 0
  for j = i + M.MIN_LEFT_STOPS, n - 2 do
    local s = route.stops[j]
    if s.station and (s.along or 0) - a0 >= 0.5 * (a1 - a0) then return j end
  end
end

-- Every trip of the pool that leaves the place (lat, lon) between lo and hi: the earliest of each line variant.
-- { v (pool item), i (start stop), tr, at (departure), base }
local function departures(pool, lat, lon, lo, hi, near)
  local out = {}
  for _, v in ipairs(pool) do
    local r = v.route
    local i = nearIndex(r, lat, lon, near)
    if i and i <= #r.stops - M.MIN_LEFT_STOPS + 1 then
      local best
      local b0 = math.floor(lo / 86400) * 86400
      for _, base in ipairs({ b0, b0 + 86400 }) do
        for _, tr in ipairs(v.trips or {}) do
          local at = depAt(tr, i, base)
          if at >= lo and at <= hi and (not best or at < best.at) then best = { v = v, i = i, tr = tr, at = at, base = base } end
        end
      end
      if best then out[#out + 1] = best end
    end
  end
  table.sort(out, function(a, b) if a.at ~= b.at then return a.at < b.at end return tostring(a.v.route.id) < tostring(b.v.route.id) end)
  return out
end

local function chooseFrom(cands, weights, rand)
  local total = 0
  for k = 1, #cands do total = total + weights[k] end
  if total <= 0 then return nil end
  local r = rand() * total
  for k, c in ipairs(cands) do
    r = r - weights[k]
    if r < 0 then return c end
  end
  return cands[#cands]
end

-- The sheet. o = { hub = {name, lat, lon}, pool = { { route, trips (the day's timetable), key (ref|network) } }, startClock,
-- day, minutes, gearbox ('manual' | 'auto' | 'any'), swaps (0..4), priority ('any' | 'known' | 'new'), known = { key = true },
-- catalog (fleetcat.build), cc, density, variant ("another sheet": the same choices, other trips) }.
-- Returns duty = { hub, startClock, endClock, reportClock, minutes, trips = { item }, buses = { bus }, breakAt, runHome, seed } or nil,
-- why ('nolines' | 'notrips' | 'nobus').
-- item = { no, routeId, route, ref, colour, from, to, head, start (departure from startIndex), arrive, startIndex, endIndex, total,
--          partial, short (a reinforcement), peak, load, kind, bus (index into buses), swapBefore, breakBefore (s), entryTrip, known }
-- bus = { no (fleet number), entry (catalogue), class, gearboxMissed, from (first trip index), to (last trip index) }
function M.build(o)
  if not o.pool or #o.pool == 0 then return nil, 'nolines' end
  local minutes = tonumber(o.minutes) or 240
  local start = tonumber(o.startClock) or 0
  local endClock = start + minutes * 60
  local seed = demand.hashSeed(o.hub.name or '', math.floor(start / 60), o.day or 1, minutes, o.gearbox or 'any', o.swaps or 0,
    o.priority or 'any', o.variant or 0)
  local rand = demand.rng(seed)
  local known = o.known or {}
  local priority = o.priority or 'any'
  local hub = o.hub

  local function weight(c, prevRef)
    local w = 1
    if prevRef and c.v.route.ref == prevRef then w = w * M.SAME_LINE_W end
    local isKnown = known[c.v.key] == true
    if priority == 'known' and isKnown then w = w * M.PRIORITY_W end
    if priority == 'new' and not isKnown then w = w * M.PRIORITY_W end
    return w
  end

  local hubPop
  for _, v in ipairs(o.pool) do
    local p = townPop(v.route, hub.lat, hub.lon)
    if p and (not hubPop or p > hubPop) then hubPop = p end
  end
  local trips = {}
  local function choose(cands, weights) return chooseFrom(cands, weights, rand) end
  local lat, lon = hub.lat, hub.lon
  local now = start + M.REPORT_S
  local prevRef, breakAt, needBreak, breakPending = nil, nil, minutes > M.BREAK_AFTER_MIN, false
  local atHub = true
  while #trips < M.MAX_TRIPS do
    local lo, hi
    if #trips == 0 then
      lo, hi = now, now + M.FIRST_WINDOW_S
    else
      -- the break: at the hub once half of the duty is done (at the latest after 4.5 h, wherever the bus is)
      local elapsed = now - start
      if needBreak and not breakAt and ((atHub and elapsed >= minutes * 30) or elapsed >= M.BREAK_AFTER_MIN * 60) then
        breakAt, breakPending = now, true
        now = now + M.BREAK_S
      end
      lo, hi = now + M.MIN_TURN_S, now + M.MAX_WAIT_S
    end
    if lo > endClock - 600 then break end
    -- the trips that leave here between lo and hi: each with where it ends (the line's end, the hub near the end of the duty, a
    -- station half way in a peak), when, and how likely it is taken
    local function fitting(hiAt)
      local cands = departures(o.pool, lat, lon, lo, math.min(hiAt, endClock - 600), #trips == 0 and M.HUB_M or M.NEAR_M)
      if #trips == 0 and #cands == 0 then cands = departures(o.pool, lat, lon, lo, now + 2 * M.FIRST_WINDOW_S, M.HUB_M) end
      local fit, w = {}, {}
      local homeTime = endClock - lo <= M.HOME_S
      for _, c in ipairs(cands) do
        local r = c.v.route
        local n = #r.stops
        local e, short = n, false
        local h = nearIndex(r, hub.lat, hub.lon, M.HUB_M, c.i + 1)
        if homeTime and h and h > c.i then e = h end
        if e == n and peakAt(c.at, o.day) and r.timetable ~= 'gtfs' then
          local sEnd = shortEnd(r, c.i)
          local rr = rngOf(seed, r.id or r.ref, c.at, 'short')
          if sEnd and rr() < M.SHORT_SHARE then e, short = sEnd, true end
        end
        local arrive = arrAt(c.tr, e, c.base)
        if arrive <= endClock + M.OVERRUN_S and e - c.i >= M.MIN_LEFT_STOPS - 1 then
          c.e, c.short, c.arrive, c.home = e, short, arrive, h ~= nil and e == h
          fit[#fit + 1] = c
          local wt = weight(c, prevRef) / (1 + (c.at - lo) / 900)
          if homeTime and c.home then wt = wt * 10 end
          w[#w + 1] = wt
        end
      end
      return fit, w
    end
    local c = choose(fitting(hi))
    -- nothing leaves soon: wait longer at this terminus (a regional line at noon runs once an hour or two)
    if not c and #trips > 0 then
      for _, wait in ipairs(M.LONG_WAITS) do
        c = choose(fitting(now + wait))
        if c then break end
      end
    end
    if not c then break end
    local r = c.v.route
    local kind = schedule.kindOf(r, nil)
    local load = M.loadOf(r, c.tr, c.i, c.e, headwayOf(c.v.trips, c.tr, c.i), o.day, o.density)
    local usual = M.usualClass(r, kind, hubPop)
    local want = usual
    if peakAt(c.at, o.day) then want = stepClass(kind, usual, 1)
    elseif M.QUIET[schedule.periodAt(c.at)] then want = stepClass(kind, usual, -1) end
    trips[#trips + 1] = {
      no = #trips + 1, routeId = r.id, route = r, ref = r.ref, colour = r.colour, from = r.stops[c.i].name, to = r.stops[c.e].name,
      head = r.to, start = c.at, arrive = c.arrive, startIndex = c.i, endIndex = c.e, total = #r.stops,
      partial = c.i > 1 or c.e < #r.stops, short = c.short, peak = peakAt(c.at, o.day), kind = kind,
      load = load, want = want, usual = usual,
      entryTrip = shifted(c.tr, c.base), known = known[c.v.key] == true, key = c.v.key,
      operator = r.operator or (r.tags and r.tags.operator) or r.network,
      breakBefore = breakPending and M.BREAK_S or nil,
    }
    breakPending = false
    local last = r.stops[c.e]
    lat, lon, now, prevRef = last.lat, last.lon, c.arrive, r.ref
    atHub = geo.dist(lat, lon, hub.lat, hub.lon) <= M.HUB_M
  end
  if #trips == 0 then return nil, 'notrips' end

  local buses, why = M.assignBuses(trips, o, seed)
  if not buses then return nil, why end
  local lastStop = trips[#trips].route.stops[trips[#trips].endIndex]
  return {
    no = 10 + math.floor(demand.rng(demand.hashSeed(seed, 'no'))() * 89),     -- the duty's number on the sheet ("výkon 14")
    hub = hub, startClock = start, reportClock = start, endClock = endClock, minutes = minutes, trips = trips, buses = buses,
    breakAt = breakAt, seed = seed, gearbox = o.gearbox or 'any', swaps = o.swaps or 0, priority = priority,
    runHome = geo.dist(lastStop.lat, lastStop.lon, hub.lat, hub.lon) > M.HUB_M and { name = hub.name, lat = hub.lat, lon = hub.lon } or nil,
  }
end

-- The buses of a duty: the trips are split at the hub (the only place a bus is changed) into parts, each part gets the smallest class
-- that carries its people. The changes the player allows go first where the class changes most, then (if they asked for more) at
-- other passes of the hub, spread over the duty.
function M.assignBuses(trips, o, seed)
  local cat = o.catalog or {}
  if #cat == 0 then return nil, 'nobus' end
  local hub = o.hub
  -- the trips after which the bus is at the hub
  local cuts = {}
  for k = 1, #trips - 1 do
    local t = trips[k]
    local s = t.route.stops[t.endIndex]
    if geo.dist(s.lat, s.lon, hub.lat, hub.lon) <= M.HUB_M then cuts[#cuts + 1] = k end
  end
  -- what each trip needs
  for _, t in ipairs(trips) do t.need = (fleetcat.needClass(cat, t.kind, t.load, o.gearbox, t.want)) end
  -- the segments between the hub passes and the class each needs (the biggest any of its trips needs)
  local function cap(cls) return cls and fleetcat.CLASSES[cls].capacity or 0 end
  local segs, a = {}, 1
  for _, k in ipairs(cuts) do segs[#segs + 1] = { a = a, b = k } a = k + 1 end
  segs[#segs + 1] = { a = a, b = #trips }
  for _, s in ipairs(segs) do
    s.load, s.kind, s.cls = 0, trips[s.a].kind, trips[s.a].need
    for k = s.a, s.b do
      local t = trips[k]
      if t.load > s.load then s.load = t.load end
      if cap(t.need) > cap(s.cls) then s.cls, s.kind = t.need, t.kind end
    end
  end
  -- where to change: the boundaries between segments, the biggest change of class first, then even spacing
  local want = math.max(0, math.min(tonumber(o.swaps) or 0, #segs - 1))
  local chosen, picked = {}, 0
  local bounds = {}
  for j = 1, #segs - 1 do
    bounds[#bounds + 1] = { j = j, diff = math.abs(cap(segs[j].cls) - cap(segs[j + 1].cls)) + (segs[j].cls ~= segs[j + 1].cls and 1000 or 0) }
  end
  table.sort(bounds, function(x, y) if x.diff ~= y.diff then return x.diff > y.diff end return x.j < y.j end)
  for _, b in ipairs(bounds) do
    if picked >= want or b.diff == 0 then break end
    chosen[b.j] = true picked = picked + 1
  end
  if picked < want then
    -- more changes asked for than the classes need: spread the rest over the duty
    local free = {}
    for j = 1, #segs - 1 do if not chosen[j] then free[#free + 1] = j end end
    local left = want - picked
    for q = 1, left do
      local idx = math.floor((q - 0.5) * #free / left) + 1
      if free[idx] then chosen[free[idx]] = true end
    end
  end
  -- the parts and their buses
  local rand = demand.rng(demand.hashSeed(seed, 'buses'))
  local buses, cur = {}, nil
  local usedNo = {}
  local function fleetNo()
    for _ = 1, 50 do
      local n = 1 + math.floor(rand() * 98)
      if not usedNo[n] then usedNo[n] = true return n end
    end
    return #buses + 1
  end
  for j, s in ipairs(segs) do
    if not cur or chosen[j - 1] then
      cur = { from = s.a, to = s.b, load = s.load, kind = s.kind, cls = s.cls }
      buses[#buses + 1] = cur
    else
      cur.to = s.b
      if s.load > cur.load then cur.load = s.load end
      if cap(s.cls) > cap(cur.cls) then cur.cls, cur.kind = s.cls, s.kind end
    end
  end
  local prev
  for bi, b in ipairs(buses) do
    -- the operator most of the part's trips belong to: its livery is likelier
    local ops, operator, most = {}, nil, 0
    for k = b.from, b.to do
      local op = trips[k].operator
      if op then
        ops[op] = (ops[op] or 0) + 1
        if ops[op] > most then operator, most = op, ops[op] end
      end
    end
    b.operator = operator
    local cls, missed = fleetcat.needClass(cat, b.kind, b.load, o.gearbox, b.cls)
    local e, missed2 = fleetcat.pick(cat, cls, o.gearbox, rand, o.cc, prev, operator)
    if not e then return nil, 'nobus' end
    b.class, b.entry, b.gearboxMissed, b.no = cls, e, missed or missed2, fleetNo()
    prev = e
    for k = b.from, b.to do trips[k].bus = bi end
    if bi > 1 then trips[b.from].swapBefore = true end
  end
  return buses
end

-- ---- where the buses stand and where the player walks from (stage C) -------------------------------------------------------

M.WALK_M = 75               -- the player starts this far from the bus (50-100 m, the player asked) ...
M.WALK_SIDE_M = 7           -- ... beside the road (the pavement), on the side of the stop
M.SWAP_CLEAR_M = 25         -- the next bus is not put this near the one the player stands in ...
M.SWAP_SHIFT_M = 35         -- ... it stands this much further along the line then

local function offset(lat, lon, bearing, fwd, right)
  local b = math.rad(bearing or 0)
  local e = math.sin(b) * fwd + math.cos(b) * right
  local n = math.cos(b) * fwd - math.sin(b) * right
  return lat + n / 111195, lon + e / (111195 * math.cos(math.rad(lat)))
end

-- a bus parked at `along` m on the route, in the bay of `stop` (markers.zone): { lat, lon, aheadLat, aheadLon }
local function parkAt(route, along, stop)
  local z = markers.zone(route, along, stop)
  if not z then return nil end
  local lat, lon = z.centre[1], z.centre[2]
  local aLat, aLon = offset(lat, lon, z.bearing, 10, 0)
  return { lat = lat, lon = lon, aheadLat = aLat, aheadLon = aLon, bearing = z.bearing }
end

-- The start of a duty on foot: the bus in the bay of the stop its first trip leaves from, the player WALK_M from it along the road
-- (behind it when the road goes back that far, else ahead), on the pavement, looking at it.
-- Returns { bus = { lat, lon, aheadLat, aheadLon }, walker = { lat, lon, lookLat, lookLon } } or nil.
function M.parkSpots(route, startIndex)
  local stop = route.stops[startIndex]
  if not (stop and route.path and #route.path >= 2) then return nil end
  local a = stop.along or 0
  local bus = parkAt(route, a, stop)
  if not bus then return nil end
  local wa = (a - M.WALK_M >= 0) and (a - M.WALK_M) or math.min(route.length or (a + M.WALK_M), a + M.WALK_M)
  local plat, plon, bearing = geo.pointAt(route.path, route.cum, wa)
  local side = markers.lateral(route, a, stop) >= 0 and 1 or -1
  local wlat, wlon = offset(plat, plon, bearing, 0, side * M.WALK_SIDE_M)
  return { bus = bus, walker = { lat = wlat, lon = wlon, lookLat = bus.lat, lookLon = bus.lon } }
end

-- A bus change at the hub: the next bus in the bay of the stop the next trip leaves from, moved along the line when the bus the
-- player stands in (oldLat, oldLon; nil when unknown) is there. { lat, lon, aheadLat, aheadLon } or nil.
function M.swapSpot(route, startIndex, oldLat, oldLon)
  local stop = route.stops[startIndex]
  if not (stop and route.path and #route.path >= 2) then return nil end
  local a = stop.along or 0
  local spot = parkAt(route, a, stop)
  if spot and oldLat and geo.dist(spot.lat, spot.lon, oldLat, oldLon) < M.SWAP_CLEAR_M then
    local len = route.length or a
    local a2 = (a + M.SWAP_SHIFT_M <= len) and (a + M.SWAP_SHIFT_M) or math.max(0, a - M.SWAP_SHIFT_M)
    spot = parkAt(route, a2, stop) or spot
  end
  return spot
end

-- What the summary of a finished duty adds: its number, the station, the buses with the trips each drove, how late the player got in
-- the first time. `records` = the shift's trip records (shift.lua), in the duty's order.
function M.summary(d, records)
  local buses = {}
  for bi, b in ipairs(d.buses) do buses[bi] = { no = b.no, name = b.entry.name, class = b.class, trips = 0 } end
  for k = 1, #(records or {}) do
    local t = d.trips[k]
    if t and buses[t.bus] then buses[t.bus].trips = buses[t.bus].trips + 1 end
  end
  local first = records and records[1]
  return { no = d.no, place = d.hub.name, from = M.clockLabel(d.startClock), to = M.clockLabel(d.endClock), planned = #d.trips, buses = buses,
    reportLate = first and first.late or 0 }
end

-- The duty's trips as the shift (shift.lua, source 'duty') chains them
function M.chain(d)
  local out = {}
  for k, t in ipairs(d.trips) do
    out[k] = { id = t.routeId, start = t.start, ref = t.ref, from = t.from, to = t.to, head = t.head, startIndex = t.startIndex,
      endIndex = t.endIndex, entryTrip = t.entryTrip, bus = t.bus, swapBefore = t.swapBefore, breakBefore = t.breakBefore, no = t.no }
  end
  return out
end

local function clock(sec)
  sec = math.floor(sec % 86400)
  return ('%02d:%02d'):format(math.floor(sec / 3600), math.floor(sec % 3600 / 60))
end
M.clockLabel = clock

-- The sheet as the menu shows it: { title fields, rows = { { kind = 'report' | 'trip' | 'swap' | 'break' | 'run' | 'end', ... } } }
function M.sheet(d)
  local rows = {}
  local b1 = d.buses[1]
  local function busOf(b)
    return { no = b.no, name = b.entry.name, class = b.class, gearbox = b.entry.gearbox, own = b.entry.own, gearboxMissed = b.gearboxMissed,
      livery = fleetcat.ofOperator(b.entry, b.operator) and b.operator or nil }
  end
  rows[#rows + 1] = { kind = 'report', at = clock(d.reportClock), bus = busOf(b1), place = d.hub.name }
  for k, t in ipairs(d.trips) do
    if t.swapBefore then
      local prevT = d.trips[k - 1]
      rows[#rows + 1] = { kind = 'swap', at = clock(prevT and prevT.arrive or t.start), bus = busOf(d.buses[t.bus]),
        old = d.buses[t.bus - 1] and d.buses[t.bus - 1].no or nil, place = d.hub.name }
    end
    if t.breakBefore then
      rows[#rows + 1] = { kind = 'break', at = clock(t.start - t.breakBefore - M.MIN_TURN_S), minutes = math.floor(t.breakBefore / 60) }
    end
    rows[#rows + 1] = { kind = 'trip', no = k, at = clock(t.start), arrive = clock(t.arrive), ref = t.ref, colour = t.colour, from = t.from,
      to = t.to, partial = t.partial, short = t.short, stops = t.endIndex - t.startIndex + 1, total = t.total, peak = t.peak,
      load = t.load, known = t.known, bus = d.buses[t.bus].no }
  end
  local last = d.trips[#d.trips]
  if d.runHome then rows[#rows + 1] = { kind = 'run', at = clock(last.arrive), place = d.runHome.name } end
  rows[#rows + 1] = { kind = 'end', at = clock(math.max(last.arrive, d.endClock)), place = d.runHome and d.runHome.name or last.to }
  return { no = d.no, place = d.hub.name, from = clock(d.startClock), to = clock(d.endClock), minutes = d.minutes, trips = #d.trips,
    buses = #d.buses, gearbox = d.gearbox, rows = rows }
end

return M
