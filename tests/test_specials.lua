-- Special trips (plan 014): tours (tour.lua), school runs (school.lua), charters (charter.lua) and what they share (specials.lua)
local H = dofile('tests/harness.lua')
local geo = require('earthBusRoutes/geomath')
local specials = require('earthBusRoutes/specials')
local tour = require('earthBusRoutes/tour')
local school = require('earthBusRoutes/school')
local charter = require('earthBusRoutes/charter')
local demand = require('earthBusRoutes/demand')
local T = {}

local START = { name = 'Náchod, aut. nádraží', lat = 50.4157, lon = 16.1626, station = true }

-- a point `km` from the start towards `deg` (north 0, east 90)
local function at(km, deg)
  local r = math.rad(deg)
  return START.lat + km * math.cos(r) / 111.32, START.lon + km * math.sin(r) / (111.32 * math.cos(math.rad(START.lat)))
end

local function sight(id, km, deg, rank, kind, extra)
  local lat, lon = at(km, deg)
  local s = { id = 'n' .. id, name = 'Sight ' .. id, lat = lat, lon = lon, rank = rank, kind = kind or 'castle', say = 'Text ' .. id, credit = 'osm' }
  for k, v in pairs(extra or {}) do s[k] = v end
  return s
end

local SIGHTS = {
  sight(1, 3, 0, 9, 'palace'), sight(2, 5, 90, 7, 'church'), sight(3, 4, 200, 6, 'museum'), sight(4, 6, 300, 5, 'viewpoint'),
  sight(5, 3.3, 5, 9, 'castle'),            -- too near sight 1: never both
  sight(6, 15, 45, 9, 'castle'), sight(7, 12, 135, 6, 'ruins'), sight(8, 0.1, 0, 9, 'memorial'),   -- 8: at the start
  sight(9, 30, 0, 12, 'castle'),            -- too far for any tour
}

-- a route as builder.toRoute gives it: one stop per point, along the straight line between them
local function routeOf(points)
  local path, stops, along = {}, {}, 0
  for i, p in ipairs(points) do
    if i > 1 then along = along + geo.dist(points[i - 1].lat, points[i - 1].lon, p.lat, p.lon) end
    path[i] = { lat = p.lat, lon = p.lon }
    stops[i] = { id = 'w' .. i, name = p.name, lat = p.lat, lon = p.lon, along = along, off = 0, index = i, role = '' }
  end
  local cum, len = geo.cumulative(path)
  return { id = -1, ref = 'Tour', stops = stops, path = path, cum = cum, length = len, kind = 'regional', tags = {}, custom = true }
end

-- ---- specials ------------------------------------------------------------------------------------------------------------

function T.a_group_tells_who_gets_off_where()
  local g = specials.group({ board = { [1] = 3, [2] = 2 }, dest = { [1] = { 2, 3, 3 }, [2] = 3 }, last = 3 })
  assert(g.destOf(1, 1) == 2 and g.destOf(1, 3) == 3 and g.destOf(2, 1) == 3)
  local off = specials.alighting(g, 3)
  assert(off[2] == 1 and off[3] == 4)
end

function T.the_timetable_waits_for_the_group_and_the_visit()
  local la, lo = at(5, 0)
  local r = routeOf({ START, { name = 'A', lat = la, lon = lo }, START })
  local g = specials.group({ board = { [1] = 40, [2] = 40 }, dest = { [1] = 2, [2] = 3 }, visit = { [2] = 1200 }, last = 3 })
  local tr = specials.timetable(r, 9 * 3600, g)
  assert(tr.start == 9 * 3600 and tr.arr[1] == 0)
  assert(tr.dep[1] >= 40 * demand.BOARD_S + specials.SETTLE_S, 'the group gets on first: ' .. tr.dep[1])
  assert(tr.dep[2] - tr.arr[2] >= 1200 + 40 * (demand.BOARD_S + demand.ALIGHT_S) - 1, 'off, the visit, on again')
  assert(tr.arr[3] > tr.dep[2] and tr.dep[3] == tr.arr[3])
end

function T.pay_falls_with_lateness_and_a_rough_ride()
  local p = specials.settle(100, 0, 1)
  assert(p.pay == 100 and p.lateMin == 0)
  assert(specials.settle(100, 120, 1).pay == 100, 'two minutes are on time')
  local late = specials.settle(100, 120 + 600, 1)
  assert(late.pay == 60 and late.lateMin == 10 and late.latePct == 40, late.pay)
  assert(specials.settle(100, 999999, 1).pay == 40, 'never below the floor')
  assert(specials.settle(100, 0, 0).pay == 60 and specials.settle(100, 0, 0.5).pay == 80)
  assert(specials.basePay('charter', { km = 10, people = 40 }) == 25 + 25 + 24)
end

local CAT = {
  { model = 'sprinter', config = 'a', name = 'Sprinter', class = 'mini', capacity = 20, seats = 14, own = true },
  { model = 'citybus', config = 'city', name = 'City', class = 'city', capacity = 95, seats = 30, own = false },
  { model = 'tourliner', config = 'c', name = 'Tourliner', class = 'coach', capacity = 50, seats = 50, own = true },
  { model = 'urbino', config = '18', name = 'Urbino 18', class = 'artic', capacity = 150, seats = 45, own = true },
}

function T.the_bus_of_a_job()
  local rand = demand.rng(7)
  assert(specials.pickBus(CAT, 'tour', 40, rand).class == 'coach', 'a tour takes a coach')
  assert(specials.pickBus(CAT, 'charter', 15, rand).class == 'mini', 'a small group the smallest bus')
  assert(specials.pickBus(CAT, 'charter', 45, rand).class == 'coach')
  assert(specials.pickBus(CAT, 'charter', 80, rand).class == 'city')
  assert(specials.pickBus(CAT, 'charter', 400, rand).class == 'artic', 'none carries them: the biggest')
  assert(specials.findBus(CAT, 'citybus', 'city').name == 'City' and specials.findBus(CAT, 'citybus', 'x').name == 'City')
  assert(specials.findBus(CAT, 'pickup', 'x') == nil)
  assert(specials.fits(CAT[1], 20) and not specials.fits(CAT[1], 21) and specials.fits(nil, 99))
end

-- ---- tour --------------------------------------------------------------------------------------------------------------------

function T.a_tour_takes_spread_sights_within_reach_and_visits_the_best()
  local p = assert(tour.plan(SIGHTS, START, 60))
  local ids = {}
  for _, s in ipairs(p.sights) do ids[s.id] = true end
  assert(not ids.n9 and not ids.n8 and not ids.n6, 'too far, at the start, beyond a short tour')
  assert(not (ids.n1 and ids.n5), 'two sights 300 m apart are not both taken')
  assert(#p.sights >= 3 and #p.sights <= 5, #p.sights)
  local visits = 0
  for _, s in ipairs(p.sights) do if s.visit then visits = visits + 1 end end
  assert(visits == 1, 'a one-hour tour stops at one sight')
  local long = assert(tour.plan(SIGHTS, START, 120))
  local lids, lv = {}, 0
  for _, s in ipairs(long.sights) do lids[s.id] = true if s.visit then lv = lv + 1 end end
  assert(lids.n6 and not lids.n9 and lv == 2, 'a two-hour tour goes farther and stops twice')
  assert(SIGHTS[1].visit == nil, 'the list of the service is left as it was')
  assert(tour.plan({ SIGHTS[1] }, START, 60) == nil)
end

function T.the_order_is_a_round_without_crossings()
  local list = { sight(11, 4, 0, 5), sight(12, 4, 180, 5), sight(13, 4, 90, 5), sight(14, 4, 270, 5) }
  local o = tour.order(START, list)
  local len = tour.loopLength(START, o)
  -- the round N-E-S-W (or the other way): no leg crosses the middle twice
  assert(len < 4 * 4000 * 1.5 + 8000, len)
  assert(#o == 4)
end

function T.a_tour_route_keeps_the_visits_as_stops_and_the_rest_for_the_guide()
  local p = assert(tour.plan(SIGHTS, START, 60))
  local r = routeOf(tour.points(START, p))
  assert(#r.stops == #p.sights + 2)
  local route, sights = tour.finish(r, p)
  assert(#route.stops == 3, 'the start, the visit, the end: ' .. #route.stops)
  assert(route.stops[1].index == 1 and route.stops[3].index == 3)
  assert(#sights == #p.sights)
  for i = 2, #sights do assert(sights[i].along >= sights[i - 1].along) end
  local vis
  for _, s in ipairs(sights) do if s.visit then vis = s end end
  assert(vis.stop == 2 and route.stops[2].name == vis.name)
  local g = tour.group(route, 30, sights)
  assert(g.board[1] == 30 and g.destOf(1, 1) == 2 and g.board[2] == 30 and g.destOf(2, 30) == 3 and g.visit[2] == vis.visit * 60)
  assert(r.stops[2].index == 2, 'the route builder.toRoute gave is not changed')
end

function T.the_guide_speaks_before_each_sight_once()
  local sights = { { along = 1000, say = 'a' }, { along = 3000, say = 'b', far = true }, { along = 5000, say = 'c' } }
  local said = {}
  assert(tour.toTell(sights, said, 500, 5) == nil)
  assert(tour.toTell(sights, said, 750, 5) == 1)
  said[1] = true
  assert(tour.toTell(sights, said, 2900, 5) == nil, 'a sight nobody sees is not told')
  assert(tour.toTell(sights, said, 4800, nil) == nil, 'off the road: wait')
  assert(tour.toTell(sights, said, 4800, 5) == 3)
  local s2 = {}
  assert(tour.toTell(sights, s2, 5000, 5) == 3 and s2[1] == 'gone', 'driven past: never told')
end

function T.the_tour_group_fits_the_bus()
  local rand = demand.rng(3)
  for _ = 1, 20 do
    local n = tour.groupSize(50, 50, rand)
    assert(n >= tour.GROUP[1] and n <= tour.GROUP[2])
  end
  assert(tour.groupSize(14, 14, rand) <= 14)
end

-- ---- school --------------------------------------------------------------------------------------------------------------

local SCHOOLS = { { id = 'w1', name = 'ZŠ Plhov', lat = 50.418, lon = 16.168 }, { id = 'w2', name = 'ZŠ Komenského', lat = 50.412, lon = 16.16 } }
local function town(name, km, deg, pop, kind)
  local lat, lon = at(km, deg)
  return { name = name, lat = lat, lon = lon, population = pop, kind = kind or 'village' }
end
local TOWNS = { town('Náchod', 0.2, 0, 20000, 'town'), town('Babí', 8, 10, 600), town('Dolní Radechová', 5, 20, 900), town('Studnice', 3, 350, 300),
  town('Kramolna', 6, 200, 700), town('Hradec Králové', 13, 250, 90000, 'city'), town('Far', 30, 0, 1000) }

function T.the_window_is_on_weekday_mornings_and_early_afternoons()
  assert(school.window(7 * 3600, 2) == 'morning' and school.window(6 * 3600 + 29 * 60, 2) == nil)
  assert(school.window(14 * 3600 + 30 * 60, 5) == 'afternoon')
  assert(school.window(7 * 3600, 6) == nil and school.window(12 * 3600, 3) == nil)
end

function T.a_school_run_from_the_farthest_village_on_one_side()
  local rand = demand.rng(11)
  local sch = school.pickSchool(SCHOOLS, START.lat, START.lon, rand)
  assert(sch and (sch.id == 'w1' or sch.id == 'w2'))
  local p = assert(school.plan(sch, TOWNS, {}, demand.rng(5), 80, 'morning'))
  local n = #p.stops
  assert(n >= 3 and p.stops[n].school and p.stops[n].name == sch.name, 'the school is last')
  for i = 1, n - 1 do
    assert(not p.stops[i].school and p.stops[i].kids >= 1)
    assert(p.stops[i].village ~= 'Náchod' and p.stops[i].village ~= 'Hradec Králové' and p.stops[i].village ~= 'Far')
    if i > 1 then
      assert(geo.dist(sch.lat, sch.lon, p.stops[i].lat, p.stops[i].lon) < geo.dist(sch.lat, sch.lon, p.stops[i - 1].lat, p.stops[i - 1].lon))
    end
  end
  local again = school.plan(sch, TOWNS, {}, demand.rng(5), 80, 'morning')
  assert(again.stops[1].name == p.stops[1].name and again.total == p.total, 'the same run all day')
  local home = school.plan(sch, TOWNS, {}, demand.rng(5), 80, 'afternoon')
  assert(home.stops[1].school and home.stops[#home.stops].name == p.stops[1].name, 'home the other way')
  assert(school.plan(sch, { TOWNS[1] }, {}, demand.rng(5), 80, 'morning') == nil)
end

function T.children_wait_at_the_stop_of_their_village_and_fit_the_bus()
  local v = { lat = 50.5, lon = 16.2, name = 'Babí' }
  local st = school.stopFor(v, { { name = 'Babí, rozc.', lat = 50.503, lon = 16.2, kind = 'stop' }, { name = 'Far', lat = 50.6, lon = 16.2 } }, 800)
  assert(st.name == 'Babí, rozc.')
  assert(school.stopFor(v, {}, 800).name == 'Babí')
  local counts, total = school.kids({ { pop = 5000 }, { pop = 100 }, { pop = 20000 } }, demand.rng(1), 20)
  assert(total <= 20 and #counts == 3)
  local c2 = school.kids({ { pop = 5000 } }, demand.rng(1))
  assert(c2[1] >= school.KIDS[1] and c2[1] <= school.KIDS[2])
end

function T.the_morning_group_is_due_before_the_bell_and_the_home_group_spreads_out()
  local p = { dir = 'morning', total = 7, stops = { { kids = 3 }, { kids = 4 }, { kids = 7, school = true } } }
  local g = school.group(p)
  assert(g.board[1] == 3 and g.board[2] == 4 and g.destOf(2, 4) == 3 and g.due[3] == school.BELL and g.dueNote == 'Late for school')
  local h = school.group({ dir = 'afternoon', total = 7, stops = { { kids = 7, school = true }, { kids = 4 }, { kids = 3 } } })
  assert(h.board[1] == 7 and h.destOf(1, 1) == 2 and h.destOf(1, 4) == 2 and h.destOf(1, 5) == 3 and h.due == nil)
  local off = specials.alighting(h, 3)
  assert(off[2] == 4 and off[3] == 3)
end

function T.the_run_leaves_to_be_at_school_before_the_bell()
  local p = { dir = 'morning' }
  local dep = school.departure(p, 6 * 3600 + 40 * 60, 1500)
  assert(dep == school.BELL - school.ARRIVE_BEFORE_S - 1500, dep)
  assert(school.departure(p, 7 * 3600 + 30 * 60, 1500) == 7 * 3600 + 32 * 60, 'late already: now')
  assert(school.departure({ dir = 'afternoon' }, 14 * 3600 + 7 * 60, 0) == 14 * 3600 + 40 * 60)
  assert(school.departure({ dir = 'afternoon' }, 14 * 3600, 0) == 14 * 3600 + 10 * 60)
end

-- ---- charter ---------------------------------------------------------------------------------------------------------------

local function venue(kind, id, km, deg)
  local lat, lon = at(km, deg)
  return { id = kind .. id, name = kind .. ' ' .. id, lat = lat, lon = lon, kind = kind }
end
local VENUES = {
  church = { venue('church', 1, 2, 0), venue('church', 2, 9, 90) },
  hall = { venue('hall', 1, 7, 180), venue('hall', 2, 1, 10) },
  stadium = { venue('stadium', 1, 3, 270) },
  station = { venue('station', 1, 0.5, 45), venue('station', 2, 12, 300) },
  hotel = { venue('hotel', 1, 6, 120) },
}

function T.the_orders_of_a_day_are_the_same_all_day_and_go_somewhere()
  local a = charter.orders(VENUES, SIGHTS, START.lat, START.lon, '20261130', 6 * 3600)
  local b = charter.orders(VENUES, SIGHTS, START.lat, START.lon, '20261130', 6 * 3600)
  assert(#a >= 2 and #a <= 4, #a)
  for i, o in ipairs(a) do
    assert(o.id == b[i].id and o.pickup == b[i].pickup and o.group == b[i].group and o.from.name == b[i].from.name)
    local km = geo.dist(o.from.lat, o.from.lon, o.to.lat, o.to.lon) / 1000
    assert(km >= 3 and km <= 25, o.kind .. ' ' .. km)
    assert(o.pickup >= 6 * 3600 + charter.SOON_S and o.due > o.pickup and o.pay > 25)
    local K = charter.KINDS[o.kind]
    assert(o.group >= K.group[1] and o.group <= K.group[2])
    if i > 1 then assert(o.pickup >= a[i - 1].pickup) end
  end
  local other = charter.orders(VENUES, SIGHTS, START.lat, START.lon, '20261201', 6 * 3600)
  local same = #other == #a
  if same then for i = 1, #a do if other[i].id ~= a[i].id or other[i].pickup ~= a[i].pickup then same = false end end end
  assert(not same, 'another day, other orders')
end

function T.late_in_the_day_there_is_still_something_to_do()
  local list = charter.orders(VENUES, SIGHTS, START.lat, START.lon, '20261130', 23 * 3600)
  assert(#list >= 1)
  for _, o in ipairs(list) do assert(o.pickup >= 23 * 3600 + charter.SOON_S) end
  assert(#charter.orders({}, {}, START.lat, START.lon, '20261130', 8 * 3600) == 0, 'nothing round: no orders')
end

function T.the_charter_group_gets_off_at_the_end()
  local g = charter.group({ group = 40 }, 2)
  assert(g.board[1] == 40 and g.destOf(1, 40) == 2)
  local s = charter.settle({ pay = 80 }, 0, 1)
  assert(s.pay == 80)
end

-- ---- the group on a trip (trip.lua with t.group) -------------------------------------------------------------------------------

local osm = require('earthBusRoutes/osm')
local trip = require('earthBusRoutes/trip')

-- the line 305 with only three of its stops: the first, one in the middle, the last
local function threeStops()
  local r = assert(osm.parseRoute(H.fixture('route_6964117')))
  local n = #r.stops
  local keep = { r.stops[1], r.stops[math.floor(n / 2)], r.stops[n] }
  for i, st in ipairs(keep) do st.index = i end
  r.stops = keep
  return r
end

local function drive(t, r, onStop)
  local along = 0
  local function frame(speed, doors)
    local lat, lon = geo.pointAt(r.path, r.cum, along)
    along = along + speed * 0.1
    trip.update(t, 0.1, { lat = lat, lon = lon, speed = speed, doorsOpen = doors, aLong = 0.3, aLat = 0.3 })
  end
  for i = 1, #r.stops do
    while along < r.stops[i].along - 0.5 do frame(math.min(12, (r.stops[i].along - along) * 10 + 0.1), false) end
    along = r.stops[i].along
    for _ = 1, 30 do frame(0, false) end
    local guard = 0
    repeat frame(0, true) guard = guard + 1 until t.finished or (t.alightLeft <= 0 and t.boardLeft <= 0 and t.phase == 'atStop') or guard > 3000
    if onStop then onStop(i) end
    for _ = 1, 20 do frame(0, false) end
    if t.finished then return end
    for _ = 1, 30 do frame(3, false) end
  end
  for _ = 1, 100 do if t.finished then return end frame(0, true) end
end

function T.a_tour_group_rides_the_whole_way_and_looks_round_at_the_visit()
  local r = threeStops()
  local g = specials.group({ board = { [1] = 10, [2] = 10 }, dest = { [1] = 2, [2] = 3 }, visit = { [2] = 1200 }, size = 10, last = 3 })
  local tr = specials.timetable(r, 9 * 3600, g)
  local t = trip.new({ route = r, trips = { tr }, entry = { trip = tr, at = tr.start + tr.dep[1] }, startIndex = 1, day = 2, clock = 9 * 3600,
    opts = { events = false, transfers = false, tickets = true }, vehicle = { bus = true, seats = 50, standing = 0 }, group = g,
    weights = specials.WEIGHTS.tour })
  assert(t.tickets == false, 'a group sells no tickets')
  local clockAt2
  drive(t, r, function(i) if i == 2 then clockAt2 = t.clock end end)
  assert(t.finished, 'the tour ends')
  assert(t.boarded == 20 and t.alighted == 20, 'ten on, off and on at the visit, off at the end: ' .. t.boarded .. '/' .. t.alighted)
  assert(g.seen and g.seen[2], 'the visit happened')
  assert(clockAt2 - tr.start >= 1200, 'the clock moved on by the visit')
  assert(t.score.weights == specials.WEIGHTS.tour)
  local res = trip.result(t)
  local sum = 0
  for k, w in pairs(specials.WEIGHTS.tour) do sum = sum + w * res.parts[k] end
  assert(math.abs(res.points - sum) <= 1, 'the tour weighs comfort more')
end

function T.a_school_run_after_the_bell_gets_a_note()
  local r = threeStops()
  local g = school.group({ dir = 'morning', total = 7, bell = 9 * 3600 + 60, stops = { { kids = 3 }, { kids = 4 }, { kids = 7, school = true } } })
  local tr = specials.timetable(r, 9 * 3600, g)
  local t = trip.new({ route = r, trips = { tr }, entry = { trip = tr, at = tr.start + tr.dep[1] }, startIndex = 1, day = 2, clock = 9 * 3600,
    opts = { events = false, transfers = false }, vehicle = { bus = true }, group = g, weights = specials.WEIGHTS.school })
  drive(t, r)
  assert(t.finished and t.boarded == 7 and t.alighted == 7, t.boarded)
  local late = false
  for _, n in ipairs(t.score.notes) do if n.text == 'Late for school' then late = true assert(n.points < 0) end end
  assert(late, 'the bus came after the bell')
end

return T
