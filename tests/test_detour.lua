-- Plan 012: detours. A stretch of the line closed by the dispatcher (detour.lua: the draw, the check of the road round it, the
-- splice), its event (dispatch.lua), the request for the road (detourrun.lua with a fake data service), and the trip driven round
-- it (trip.lua, markers.lua, informer.lua, the HUD's payload).
local H = dofile('tests/harness.lua')
local geo = require('earthBusRoutes/geomath')
local trip = require('earthBusRoutes/trip')
local dispatch = require('earthBusRoutes/dispatch')
local detour = require('earthBusRoutes/detour')
local detourrun = require('earthBusRoutes/detourrun')
local markers = require('earthBusRoutes/markers')
local informer = require('earthBusRoutes/informer')
local T = {}

-- a straight city line due east: 20 stops 400 m apart (8 km), a point of the road every 50 m
local LAT0, LON0 = 50.0, 16.0
local function ll(x, y) return LAT0 + (y or 0) / 111195, LON0 + x / (111195 * math.cos(math.rad(LAT0))) end
local function line(o)
  o = o or {}
  local n, gap = o.n or 20, o.gap or 400
  local path = {}
  local len = 200 + (n - 1) * gap + 200
  for x = 0, len, 50 do local la, lo = ll(x) path[#path + 1] = { lat = la, lon = lo } end
  local cum, total = geo.cumulative(path)
  local stops = {}
  for i = 1, n do
    local x = 200 + (i - 1) * gap
    local la, lo = ll(x)
    stops[i] = { name = 'Stop ' .. i, lat = la, lon = lo, along = x }
  end
  return { id = 77, ref = o.ref or '9', kind = o.kind or 'city', from = 'Stop 1', to = 'Stop ' .. n, path = path, cum = cum, length = total,
    stops = stops }
end

-- a road round the stretch from stop a to stop b: up `side` metres (north > 0) just after a, along, back down just before b
local function around(r, a, b, side)
  local xa, xb = r.stops[a].along, r.stops[b].along
  local pts = {}
  local function add(x, y) local la, lo = ll(x, y) pts[#pts + 1] = { la, lo } end
  add(xa, 0)
  add(xa + 20, 0)
  for y = 50, side, 50 do add(xa + 20, y) end
  for x = xa + 70, xb - 70, 50 do add(x, side) end
  for y = side, 50, -50 do add(xb - 20, y) end
  add(xb - 20, 0)
  add(xb, 0)
  return pts
end

local function ev(first, count) return { kind = 'detour', stop = first, count = count or 1, reason = 'works' } end

-- a trip on the line with the detours on; the first clock from 08:00 whose draw closes a stretch
local function detourTrip(r, o)
  o = o or {}
  for k = 0, 400 do
    local clock = 8 * 3600 + k * 60
    local t = trip.new({ route = r, startIndex = 1, day = 2, clock = clock, opts = { density = 'high', detours = true } })
    for _, e in ipairs(t.dispatch.events) do
      if e.kind == 'detour' and (not o.count or e.count == o.count) and e.stop + e.count < #r.stops then return t, e end
    end
  end
  error('no clock gave a detour')
end

local Sim = {}
Sim.__index = Sim
local function sim(t) return setmetatable({ t = t, along = t.route.stops[t.startIndex].along }, Sim) end
-- the bus on the trip's road as it is now (the detour too, once it is in)
function Sim:frame(speed, doors, lat, lon)
  local r = self.t.route
  if not lat then lat, lon = geo.pointAt(r.path, r.cum, self.along) end
  self.along = self.along + speed * 0.1
  trip.update(self.t, 0.1, { lat = lat, lon = lon, speed = speed, doorsOpen = doors, aLong = 0.3, aLat = 0.3 })
end
function Sim:stand(secs, doors) for _ = 1, math.floor(secs * 10) do self:frame(0, doors ~= false) end end
function Sim:driveTo(target, v) while self.along < target - 0.5 do self:frame(math.min(v, (target - self.along) * 10 + 0.1), false) end end
-- drive to stop i, stand there with the doors open until nobody is left to get on or off, close them and leave
function Sim:serve(i)
  self:driveTo(self.t.route.stops[i].along, 12)
  self:stand(1, false)
  for _ = 1, 600 do
    self:frame(0, true)
    if self.t.phase == 'atStop' and self.t.alightLeft <= 0 and self.t.boardLeft <= 0 then break end
  end
  self:stand(0.5, false)
  self:frame(3, false)
end

-- drive on (stopping at every stop, serving it, leaving) until done() says so
function Sim:run(done)
  local t = self.t
  for _ = 1, 300000 do
    if done() then return end
    local st = t.route.stops[t.idx]
    if t.phase == 'atStop' or t.phase == 'start' then
      if t.phase == 'atStop' and t.alightLeft <= 0 and t.boardLeft <= 0 and self.opened then self:frame(3, false) self.opened = false
      else self:frame(0, true) self.opened = true end
    elseif st and self.along >= st.along - 0.5 then
      self.along = st.along
      self:frame(0, false)
    else
      self:frame(math.min(12, ((st and st.along or 1e9) - self.along) * 10 + 0.1), false)
    end
  end
  error('drove on and on')
end

local function names(list) local o = {} for _, e in ipairs(list) do o[#o + 1] = e.name end return table.concat(o, ',') end
local function noteTexts(t) local o = {} for _, n in ipairs(t.score.notes) do o[#o + 1] = n.text end return table.concat(o, '|') end

-- ---- the draw ------------------------------------------------------------------------------------------------------------------

function T.the_same_trip_meets_the_same_closure_and_a_short_one_none()
  local r = line()
  local seen = 0
  for k = 0, 200 do
    local o = { route = r, startIndex = 1, clock0 = 8 * 3600 + k * 60, kind = 'city' }
    local a, b = detour.plan(o), detour.plan(o)
    assert((a == nil) == (b == nil), 'deterministic')
    if a then
      seen = seen + 1
      assert(a.first == b.first and a.count == b.count and a.reason == b.reason)
      assert(a.count >= 1 and a.count <= detour.MAX_CLOSED)
      assert(a.first >= 3, 'the stop before the closure is not the first one')
      assert(a.first + a.count <= #r.stops, 'never the terminus')
      assert(r.stops[a.first].along - r.stops[1].along >= detour.LEAD_M + 200, 'far enough from the start')
      local len = r.stops[a.first + a.count].along - r.stops[a.first - 1].along
      assert(len >= detour.MIN_STRETCH_M and len <= detour.MAX_STRETCH_M)
    end
  end
  assert(seen > 20 and seen < 80, 'about one city trip in five: ' .. seen)
  -- a short trip (3.4 km) and one with few stops never meet one
  local short = line({ n = 9 })
  local few = line({ n = 5, gap = 1500 })
  for k = 0, 200 do
    assert(detour.plan({ route = short, startIndex = 1, clock0 = k * 60, kind = 'city' }) == nil)
    assert(detour.plan({ route = few, startIndex = 1, clock0 = k * 60, kind = 'city' }) == nil)
  end
end

function T.city_lines_meet_closures_more_often_than_country_ones()
  local r = line()
  local city, other = 0, 0
  for k = 0, 999 do
    if detour.plan({ route = r, startIndex = 1, clock0 = k * 37, kind = 'city' }) then city = city + 1 end
    if detour.plan({ route = r, startIndex = 1, clock0 = k * 37, kind = 'regional' }) then other = other + 1 end
  end
  assert(city > other * 1.5, city .. ' vs ' .. other)
end

function T.a_bus_station_is_never_closed()
  local r = line()
  for i = 2, #r.stops - 1 do r.stops[i].station = true end
  for k = 0, 300 do assert(detour.plan({ route = r, startIndex = 1, clock0 = k * 60, kind = 'city' }) == nil) end
end

-- ---- where to ask through ------------------------------------------------------------------------------------------------------

function T.the_road_is_asked_through_points_beside_the_middle_of_the_closure_right_then_left_then_farther()
  local r = line()
  local e = ev(8, 2)                                 -- stops 7 .. 10: 1200 m
  local reqs = detour.requests(r, e)
  assert(#reqs == 4)
  local x7, x10 = r.stops[7].along, r.stops[10].along
  for k, q in ipairs(reqs) do
    assert(#q == 3)
    assert(geo.dist(q[1][1], q[1][2], r.stops[7].lat, r.stops[7].lon) < 1)
    assert(geo.dist(q[3][1], q[3][2], r.stops[10].lat, r.stops[10].lon) < 1)
    local mla, mlo = ll((x7 + x10) / 2)
    local d = geo.dist(q[2][1], q[2][2], mla, mlo)
    local want = (k <= 2 and 1 or 2) * math.min(detour.VIA_MAX_M, detour.VIA_SHARE * 1200)
    assert(math.abs(d - want) < 2, k .. ': ' .. d)
    -- the way is east: right is south, left is north
    if k % 2 == 1 then assert(q[2][1] < LAT0) else assert(q[2][1] > LAT0) end
  end
  assert(detour.pts(reqs[1]):match('^%-?%d+%.%d+,%-?%d+%.%d+;'))
end

-- ---- is it a detour? -------------------------------------------------------------------------------------------------------------

function T.a_road_round_the_block_is_a_detour()
  local r = line()
  local e = ev(8, 2)
  local ok, info = detour.check(r, e, around(r, 7, 10, 300))
  assert(ok, tostring(info))
  assert(math.abs(info.extra - 600) < 30, info.extra)
end

function T.the_closed_road_itself_is_no_detour()
  local r = line()
  local e = ev(8, 2)
  local pts = {}
  for x = r.stops[7].along, r.stops[10].along, 50 do local la, lo = ll(x, 3) pts[#pts + 1] = { la, lo } end
  local ok, why = detour.check(r, e, pts)
  assert(not ok and why == 'same', tostring(why))
end

function T.a_road_into_a_dead_end_and_back_is_no_detour()
  local r = line()
  local e = ev(8, 2)
  local pts = around(r, 7, 10, 300)
  -- a spur up from the middle of the far side and back down it
  local out = {}
  for i, p in ipairs(pts) do
    out[#out + 1] = p
    if i == 10 then
      for y = 350, 600, 50 do local la, lo = ll(r.stops[7].along + 270, y) out[#out + 1] = { la, lo } end
      for y = 600, 350, -50 do local la, lo = ll(r.stops[7].along + 270, y) out[#out + 1] = { la, lo } end
    end
  end
  local ok, why = detour.check(r, e, out)
  assert(not ok and why == 'uturn', tostring(why))
end

function T.a_road_that_goes_back_along_the_line_first_or_much_too_far_is_no_detour()
  local r = line()
  local e = ev(8, 2)
  local back = {}
  for x = r.stops[7].along, r.stops[7].along - 300, -50 do local la, lo = ll(x) back[#back + 1] = { la, lo } end
  for y = 50, 300, 50 do local la, lo = ll(r.stops[7].along - 300, y) back[#back + 1] = { la, lo } end
  for x = r.stops[7].along - 250, r.stops[10].along - 20, 50 do local la, lo = ll(x, 300) back[#back + 1] = { la, lo } end
  for y = 250, 0, -50 do local la, lo = ll(r.stops[10].along - 20, y) back[#back + 1] = { la, lo } end
  local la, lo = ll(r.stops[10].along) back[#back + 1] = { la, lo }
  local ok, why = detour.check(r, e, back)
  assert(not ok and why == 'back', tostring(why))
  local ok2, why2 = detour.check(r, e, around(r, 7, 10, 2500))
  assert(not ok2 and why2 == 'long', tostring(why2))
end

function T.a_road_past_a_closed_stop_is_no_detour_round_it()
  local r = line()
  local e = ev(8, 2)
  r.stops[8].lat, r.stops[8].lon = ll(r.stops[8].along, 290)      -- its platform round the corner, by the road the detour takes
  local ok, why = detour.check(r, e, around(r, 7, 10, 300))
  assert(not ok and why == 'stop', tostring(why))
end

function T.of_several_answers_the_shortest_detour_wins()
  local r = line()
  local e = ev(8, 2)
  local pts, info = detour.best(r, e, { false, around(r, 7, 10, 500), around(r, 7, 10, 250) })
  assert(pts and math.abs(info.extra - 500) < 30, tostring(info and info.extra))
  local none, why = detour.best(r, e, { false, false })
  assert(none == nil and why == 'none')
end

-- ---- the splice ---------------------------------------------------------------------------------------------------------------

function T.the_detour_goes_into_a_copy_of_the_route_and_the_stops_after_it_move_on()
  local r = line()
  local e = ev(8, 2)
  local n0, len0 = #r.path, r.length
  local nr, sp = detour.splice(r, e, around(r, 7, 10, 300))
  assert(#r.path == n0 and r.length == len0 and r.stops[10].along == 3800, 'the menu route is untouched')
  assert(nr ~= r and nr.stops ~= r.stops and nr.detoured)
  assert(math.abs(nr.length - (len0 + sp.extra)) < 0.5)
  assert(math.abs(sp.extra - 600) < 30)
  for i = 1, 7 do assert(math.abs(nr.stops[i].along - r.stops[i].along) < 0.5, i) end
  for i = 10, 20 do assert(math.abs(nr.stops[i].along - (r.stops[i].along + sp.extra)) < 0.5, i) end
  for i = 8, 9 do assert(nr.stops[i].along == nr.stops[7].along, 'closed stops stand at the stop before') end
  -- each stop after the closure is where its along says, on the new road
  for i = 10, 20 do
    local la, lo = geo.pointAt(nr.path, nr.cum, nr.stops[i].along)
    assert(geo.dist(la, lo, r.stops[i].lat, r.stops[i].lon) < 1, i)
  end
  -- the middle of the detour is up on the other road
  local la = geo.pointAt(nr.path, nr.cum, nr.stops[7].along + (sp.toM - sp.fromM) / 2)
  assert((la - LAT0) * 111195 > 250)
end

-- ---- the trip round it ----------------------------------------------------------------------------------------------------------

function T.the_event_asks_for_the_road_when_the_bus_is_near_and_the_trip_goes_round_the_closure()
  local r = line()
  local t, e = detourTrip(r, { count = 2 })
  local a, b = e.stop - 1, e.stop + e.count
  local s = sim(t)
  local asked
  s:run(function()
    for _, x in ipairs(trip.takeEvents(t)) do if x.name == 'detourAsk' then asked = x.data.event end end
    return asked ~= nil
  end)
  assert(asked == e)
  local ahead = r.stops[e.stop].along - t.along
  assert(ahead <= detour.LEAD_M + 20 and ahead >= detour.MIN_AHEAD_M, ahead)
  -- somebody on board goes to a stop that will be closed
  t.onboard[#t.onboard + 1] = e.stop
  local planned = t.score.planned
  local menuRoute = t.route
  assert(dispatch.applyDetour(t, e, around(menuRoute, a, b, 300)))
  assert(t.route ~= menuRoute and t.route.detoured)
  assert(t.score.planned == planned - 2)
  assert(t.onboard[#t.onboard] == b, 'they get off at the stop after the closure')
  assert(dispatch.current(t) and dispatch.current(t).key == 'detour')
  assert(dispatch.current(t).params.stops == 'Stop ' .. e.stop .. ', Stop ' .. (e.stop + 1))
  local evs = trip.takeEvents(t)
  assert(names(evs):find('detour', 1, true))
  -- the HUD: the banner, the closed stops struck out
  local h = trip.hud(t)
  detour.hud(t, h)
  assert(h.detour and h.detour.from == 'Stop ' .. a and h.detour.to == 'Stop ' .. b and h.detour.reason == e.reason)
  local struck = 0
  for _, st in ipairs(h.stops) do if st.skipped then struck = struck + 1 assert(st.index >= e.stop and st.index < b) end end
  assert(struck == 2)
  -- the GPS goes through the detour's points, not the closed stops
  local g = detour.gpsPoints(t, 10)
  assert(#g <= 10)
  local up = 0
  for _, p in ipairs(g) do
    assert(p.name ~= 'Stop ' .. e.stop and p.name ~= 'Stop ' .. (e.stop + 1))
    if (p.lat - LAT0) * 111195 > 250 then up = up + 1 end
  end
  assert(up == 3, 'three guide points: ' .. up)
  -- serve the stop before, then round the detour to the stop after: no stop missed, none of the closed ones in the way
  s:run(function() return t.idx > a end)
  assert(t.idx == b, 'straight on to the stop after the closure: ' .. t.idx)
  assert(t.outcome[e.stop] == 'closed' and t.outcome[e.stop + 1] == 'closed')
  local m = markers.plan(t, nil, 0)
  for _, it in ipairs(m) do assert(it.index >= b, 'no bay for a closed stop') end
  h = trip.hud(t)
  detour.hud(t, h)
  assert(h.past and h.past.index == a, 'the stop behind is the one served')
  s:run(function() return t.idx > b end)
  assert(t.outcome[b] == 'served', tostring(t.outcome[b]))
  assert(not noteTexts(t):find('Stop skipped', 1, true), noteTexts(t))
  assert(not noteTexts(t):find('closed road', 1, true))
  h = trip.hud(t)
  detour.hud(t, h)
  assert(h.detour == nil, 'the banner goes after the stop after the closure')
end

function T.driving_the_closed_road_anyway_is_noted_once()
  local r = line()
  local t, e = detourTrip(r)
  local a, b = e.stop - 1, e.stop + e.count
  local s = sim(t)
  s.along = r.stops[a].along - 1300
  t.idx, t.along, t.phase = a, s.along, 'approach'
  assert(dispatch.applyDetour(t, e, around(r, a, b, 300)))
  s:serve(a)
  assert(t.idx == b)
  -- along the old line from the stop before the closure to the stop after it
  local x = r.stops[a].along + 5
  while x < r.stops[b].along - 5 do
    local la, lo = ll(x)
    s:frame(12, false, la, lo)
    x = x + 1.2
  end
  local n = 0
  for _, note in ipairs(t.score.notes) do if note.text == 'Drove through a closed road' then n = n + 1 assert(note.points < 0) end end
  assert(n == 1, 'one note: ' .. n)
  -- the stop after it is served as usual
  s.along = t.route.stops[b].along - 30
  s:serve(b)
  assert(t.outcome[b] == 'served', tostring(t.outcome[b]) .. ' ' .. noteTexts(t) .. ' idx ' .. t.idx .. ' b ' .. b)
end

function T.a_detour_that_comes_when_the_bus_is_past_the_stop_before_is_not_put_in()
  local r = line()
  local t, e = detourTrip(r)
  local a = e.stop - 1
  t.idx, t.along, t.off = a + 1, r.stops[a].along + 100, 0
  assert(detour.due(t, e) == 'late')
  assert(not dispatch.applyDetour(t, e, around(r, a, e.stop + e.count, 300)))
  assert(e.dropped and t.route == r and not t.detour)
end

function T.the_announcer_tells_the_stop_after_the_closure_as_the_next_one()
  local r = line()
  local t, e = detourTrip(r)
  local a, b = e.stop - 1, e.stop + e.count
  t.idx, t.along, t.phase = a, r.stops[a].along - 1300, 'approach'
  assert(dispatch.applyDetour(t, e, around(r, a, b, 300)))
  trip.takeEvents(t)
  local s = sim(t)
  s.along = t.along
  informer.enabled = true
  s:serve(a)
  local said
  for _, x in ipairs(trip.takeEvents(t)) do if x.name == 'say' and x.data.kind == 'next' then said = x.data.index end end
  assert(said == b, tostring(said) .. ' idx ' .. t.idx .. ' phase ' .. t.phase .. ' ' .. tostring(t.inf and t.inf.openAt))
end

function T.without_the_option_there_is_no_closure()
  local r = line()
  for k = 0, 100 do
    local t = trip.new({ route = r, startIndex = 1, day = 2, clock = 8 * 3600 + k * 60, opts = { density = 'high' } })
    for _, x in ipairs(t.dispatch.events) do assert(x.kind ~= 'detour') end
    local t2 = trip.new({ route = r, startIndex = 1, day = 2, clock = 8 * 3600 + k * 60, opts = { events = false, detours = true } })
    assert(#t2.dispatch.events == 0)
  end
end

function T.other_events_are_not_planned_at_the_stops_a_closure_closes()
  local r = line()
  for i = 1, #r.stops do r.stops[i].name = 'Brno, ZŠ ' .. i end      -- every stop a school: plenty of events
  for k = 0, 300 do
    local t = trip.new({ route = r, startIndex = 1, day = 2, clock = 7 * 3600 + k * 20, opts = { detours = true } })
    local d
    for _, x in ipairs(t.dispatch.events) do if x.kind == 'detour' then d = x end end
    if d then
      for _, x in ipairs(t.dispatch.events) do
        if x ~= d then assert(x.stop < d.stop or x.stop >= d.stop + d.count, x.kind .. ' at a closed stop') end
      end
    end
  end
end

-- ---- asking the data service ----------------------------------------------------------------------------------------------------

local function fakeService(answer)
  local d = { asked = {}, cbs = {} }
  detourrun.deps.has = function() return true end
  detourrun.deps.get = function(path, cb, opts)
    d.asked[#d.asked + 1] = path
    assert(opts.total == detourrun.ASK_S and opts.keep)
    d.cbs[#d.cbs + 1] = cb
    if answer then answer(path, cb, #d.asked) end
  end
  return d
end

local function readyTrip()
  local r = line()
  local t, e = detourTrip(r)
  t.idx, t.along, t.off, t.phase = e.stop - 1, r.stops[e.stop - 1].along - 1300, 0, 'approach'
  return t, e, r
end

function T.the_road_of_the_routing_server_goes_in_and_a_straight_line_does_not()
  local t, e, r = readyTrip()
  local d = fakeService(function(path, cb, k)
    if k == 1 then cb({ source = 'straight', points = { { 50, 16 }, { 50, 16.1 } } })
    else cb({ source = 'osrm', points = around(r, e.stop - 1, e.stop + e.count, 300) }) end
  end)
  detourrun.ask(t, e, function() return true end)
  assert(#d.asked == 2 and d.asked[1]:find('/v1/path?pts=', 1, true) == 1)
  assert(e.applied and t.detour and detourrun.last == 'applied')
end

function T.when_neither_side_is_a_detour_the_farther_points_are_asked_then_it_is_dropped_silently()
  local t, e = readyTrip()
  local d = fakeService(function(_, cb) cb(nil, { error = 'timeout' }) end)
  detourrun.ask(t, e, function() return true end)
  assert(#d.asked == 4, #d.asked)
  assert(e.dropped and not e.applied and not t.detour)
  assert(dispatch.current(t) == nil, 'nobody is told')
end

function T.an_answer_for_a_trip_that_ended_is_thrown_away()
  local t, e, r = readyTrip()
  local d = fakeService()
  local alive = true
  detourrun.ask(t, e, function() return alive end)
  alive = false
  for _, cb in ipairs(d.cbs) do cb({ source = 'osrm', points = around(r, e.stop - 1, e.stop + e.count, 300) }) end
  assert(not e.applied and not t.detour and t.route == r)
end

function T.an_old_service_without_roads_drops_the_closure()
  local t, e = readyTrip()
  local d = fakeService()
  detourrun.deps.has = function() return false end
  detourrun.ask(t, e, function() return true end)
  assert(#d.asked == 0 and e.dropped)
end

return T
