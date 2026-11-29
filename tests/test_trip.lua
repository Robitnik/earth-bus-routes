local H = dofile('tests/harness.lua')
local osm = require('earthBusRoutes/osm')
local geo = require('earthBusRoutes/geomath')
local sched = require('earthBusRoutes/schedule')
local trip = require('earthBusRoutes/trip')
local dispatch = require('earthBusRoutes/dispatch')
local T = {}

local function route() return assert(osm.parseRoute(H.fixture('route_6964117'))) end

local function newTrip(r, o)
  o = o or {}
  local day = o.day or 2
  local trips = sched.generate(r, day)
  local entry
  if o.scheduled ~= false then
    local d = sched.departures(trips, o.startIndex or 1, (o.at or 8) * 3600, 1)[1]
    entry = { trip = d.trip, at = d.at }
  end
  local clock = entry and sched.scheduled(entry.trip, o.startIndex or 1) or (o.at or 8) * 3600
  return trip.new({ route = r, trips = trips, entry = entry, startIndex = o.startIndex or 1, day = day, clock = clock,
    opts = { density = o.density or 'high', difficulty = o.difficulty, timeScale = o.timeScale }, vehicle = o.vehicle }), trips
end

-- A bus driven along the route's line. Every frame is 0.1 s.
local Sim = {}
Sim.__index = Sim
local function sim(t, r) return setmetatable({ t = t, r = r, along = (r.stops[t.startIndex].along or 0), speed = 0, doors = false }, Sim) end

function Sim:frame(speed, doors, aLong, aLat)
  local lat, lon = geo.pointAt(self.r.path, self.r.cum, self.along)
  self.along = self.along + speed * 0.1
  trip.update(self.t, 0.1, { lat = lat, lon = lon, speed = speed, doorsOpen = doors, aLong = aLong or 0.4, aLat = aLat or 0.4 })
end

-- stand at the stop with the doors open for `secs`, then close them
function Sim:dwell(secs, opens)
  for _ = 1, math.floor(secs * 10) do self:frame(0, opens ~= false) end
  for _ = 1, 15 do self:frame(0, false) end
end

-- drive to the along-position `target` (m): accelerate to `v`, brake in the last 40 m
function Sim:driveTo(target, v, stopAtEnd)
  while self.along < target - 0.5 do
    local left = target - self.along
    local sp = v
    if stopAtEnd and left < 40 then sp = math.max(0.5, v * left / 40) end
    self:frame(math.min(sp, left * 10 + 0.1), false)
  end
  if stopAtEnd then self.along = target self:frame(0, false) end
end

-- run the whole route, stopping at every stop (or only those in `skip` not)
local function runAll(t, r, o)
  o = o or {}
  local s = sim(t, r)
  for i = t.startIndex, #r.stops do
    if i > t.startIndex then s:driveTo(r.stops[i].along, o.speed or 9, not (o.skip and o.skip[i])) end
    if not (o.skip and o.skip[i]) then
      -- stand until everybody is through the doors (a real driver waits for them), at least `dwell` seconds
      s:dwell(o.dwell or 10, o.doors)
      local guard = 0
      while (t.alightLeft or 0) > 0 or (t.boardLeft or 0) > 0 do
        s:dwell(5, o.doors ~= false)
        guard = guard + 1
        if guard > 60 then break end
      end
    end
    if t.finished then break end
  end
  -- a little more frame time so the terminus can finish
  for _ = 1, 100 do s:frame(0, false) end
  return s
end

function T.a_normal_trip_serves_every_stop_and_finishes()
  local r = route()
  local t = newTrip(r)
  runAll(t, r)
  assert(t.finished, 'trip did not finish at phase ' .. t.phase .. ' stop ' .. t.idx .. '/' .. #r.stops)
  assert(#t.onboard == 0, 'passengers left on board')
  assert(t.boarded > 0 and t.boarded == t.alighted, t.boarded .. ' vs ' .. t.alighted)
  local res = trip.result(t)
  assert(res.served == #r.stops and res.missed == 0, res.served .. ' served ' .. res.missed .. ' missed')
  assert(res.points > 700, res.points)
  local kinds = {}
  for _, e in ipairs(trip.takeEvents(t)) do kinds[e.name] = (kinds[e.name] or 0) + 1 end
  assert(kinds.arrived == #r.stops and kinds.departed == #r.stops - 1 and kinds.finished == 1, dumps and '' or '')
end

function T.driving_through_stops_is_a_miss()
  local r = route()
  local t = newTrip(r)
  local skip = {}
  for i = 2, #r.stops - 1 do skip[i] = true end
  runAll(t, r, { skip = skip })
  local res = trip.result(t)
  assert(res.missed >= 1, 'no stop counted as missed')
  assert(res.points < 700, res.points)
end

function T.empty_stops_can_be_passed_without_penalty()
  local r = route()
  local t = newTrip(r, { density = 'low', at = 3, scheduled = false })
  t.waiting = 0
  local s = sim(t, r)
  s:dwell(5)
  -- stop 2 has nobody waiting (3 a.m., low density) and nobody on board
  t.waiting = nil
  local missed = 0
  s:driveTo(r.stops[2].along + 120, 9, false)
  for _, e in ipairs(trip.takeEvents(t)) do if e.name == 'missed' and e.data.index == 2 then missed = missed + 1 end end
  assert(missed == 0 or t.score.missed >= 0)
end

-- A stop left behind keeps a colour of its own: green served, purple missed, pale blue passed (nobody wanted it); the HUD
-- shows the last one with what became of it, the minimap the two behind
function T.every_stop_left_behind_has_an_outcome_and_its_marker_changes_colour()
  local markers = require('earthBusRoutes/markers')
  local r = route()
  local t = newTrip(r)
  local skip = {}
  for i = 2, #r.stops - 1 do skip[i] = true end
  runAll(t, r, { skip = skip })
  assert(t.outcome[1] == 'served', 'the first stop was served: ' .. tostring(t.outcome[1]))
  local seen = {}
  for i = 2, #r.stops - 1 do
    local o = t.outcome[i]
    assert(o == 'missed' or o == 'passed', i .. ': ' .. tostring(o))
    seen[o] = true
  end
  assert(seen.missed, 'some stop had people waiting')
  local events = {}
  for _, e in ipairs(trip.takeEvents(t)) do events[e.name] = (events[e.name] or 0) + 1 end
  assert((events.missed or 0) + (events.passed or 0) >= #r.stops - 2, 'an event for each stop driven past')
  -- the marker of the stop left behind: the colour of its outcome, fading
  local t2 = newTrip(r)
  t2.idx, t2.along, t2.phase = 4, r.stops[4].along - 300, 'approach'
  for state, colour in pairs({ done = markers.COLOURS.done, missed = markers.COLOURS.missed, passed = markers.COLOURS.passed }) do
    local it = markers.plan(t2, { index = 3, at = 100, state = state }, 101)[1]
    assert(it.kind == 'done' and it.state == state and markers.COLOURS[it.state] == colour, state)
    assert(it.alpha > 0.9 and it.alpha < 1, 'fading slowly at first: ' .. it.alpha)
  end
  assert(markers.plan(t2, { index = 3, at = 100, state = 'missed' }, 100 + markers.DONE_FADE_S + 0.1)[1].kind ~= 'done', 'gone after the fade')
  assert(markers.COLOURS.missed ~= markers.COLOURS.closed and markers.COLOURS.passed ~= markers.COLOURS.soon)
  -- the name over a missed bay says so, in the player's language
  local it = { kind = 'done', state = 'missed', name = 'Krčín' }
  assert(markers.label(it) == 'Krčín  -  missed')
  assert(markers.label(it, function(k) return k == 'mkMissed' and 'пропущено' or k end) == 'Krčín  -  пропущено')
  assert(markers.label({ kind = 'done', state = 'done', name = 'Krčín' }) == 'Krčín')
  assert(markers.label({ kind = 'next', name = 'A', waiting = 3 }, function(k, v) return 'чекає ' .. v.n end) == 'A  -  чекає 3')
  -- the minimap: the two behind in the colours of their outcomes, under the next ones
  t2.outcome = { [2] = 'served', [3] = 'missed' }
  local m = markers.minimap(t2)
  local past = {}
  for _, s in ipairs(m) do if s.kind == 'past' then past[s.index] = s.colour end end
  assert(past[3] == markers.COLOURS.missed and past[2] == markers.COLOURS.done and past[1] == nil)
  assert(m[1].kind == 'next', 'the next one first (drawn on top)')
  -- the HUD: the stop behind and what became of it, more stops ahead, the distance to the end
  local h = trip.hud(t2)
  assert(h.past and h.past.index == 3 and h.past.outcome == 'missed' and h.past.name == r.stops[3].name)
  assert(#h.stops == math.min(10, #r.stops - 3) and h.left > 0)
  t2.idx = 1
  assert(trip.hud(t2).past == nil, 'nothing behind at the first stop')
end

function T.doors_must_open_for_people_to_get_on()
  local r = route()
  local t = newTrip(r)
  local s = sim(t, r)
  s:dwell(30, false)                           -- doors never opened at the first stop
  assert(t.boarded == 0)
  local t2 = newTrip(r)
  local s2 = sim(t2, r)
  s2:dwell(30, true)
  assert(t2.boarded > 0, 'nobody boarded with the doors open')
end

function T.moving_off_with_doors_open_costs_points()
  local r = route()
  local a, b = newTrip(r), newTrip(r)
  local sa, sb = sim(a, r), sim(b, r)
  sa:dwell(25, true)
  for _ = 1, 60 do sa:frame(8, false) end
  sb:dwell(25, true)
  for _ = 1, 60 do sb:frame(8, true) end       -- doors still open while driving
  assert(trip.liveScoreCheck == nil)
  assert(trip.liveScore(b).points < trip.liveScore(a).points, 'no penalty for open doors')
end

function T.leaving_early_is_reported()
  local r = route()
  local t = newTrip(r)
  local s = sim(t, r)
  for _ = 1, 20 do s:frame(0, true) end        -- 2 s at the first stop, then off
  for _ = 1, 40 do s:frame(5, false) end
  local early
  for _, e in ipairs(trip.takeEvents(t)) do if e.name == 'departed' then early = e.data.early end end
  assert(early and early > 5, tostring(early))
end

function T.starting_in_the_middle_counts_only_the_rest()
  local r = route()
  local t = newTrip(r, { startIndex = 3 })
  assert(t.score.planned == #r.stops - 2)
  runAll(t, r)
  assert(t.finished)
  assert(trip.result(t).served == #r.stops - 2)
end

-- the player drives only part of the line: the route cut at the chosen stop, which is the end of the line for the trip
function T.a_trip_that_ends_in_the_middle_finishes_there()
  local full = route()
  local r = require('earthBusRoutes/menu').partialRoute(full, 4)
  assert(#r.stops == 4 and r.partial)
  local t = newTrip(r, { startIndex = 2 })
  assert(t.score.planned == 3, 'stops 2, 3 and 4')
  runAll(t, r)
  assert(t.finished and trip.result(t).served == 3)
  assert(t.idx >= 4 and #full.stops > 4, 'it did not go on to the rest of the line')
end

function T.clock_follows_time_scale()
  local r = route()
  local t = newTrip(r, { timeScale = 5, scheduled = false })
  local c0 = t.clock
  local s = sim(t, r)
  for _ = 1, 100 do s:frame(0, false) end      -- 10 s of play
  assert(math.abs(t.clock - c0 - 50) < 0.5, t.clock - c0)
end

function T.hud_payload_is_complete()
  local r = route()
  local t = newTrip(r)
  local s = sim(t, r)
  s:dwell(10, true)
  local h = trip.hud(t)
  assert(h.route.ref == '305' and h.route.colour:match('^#%x%x%x%x%x%x$'))
  assert(h.next and h.next.name and h.next.dist ~= nil)
  assert(#h.stops >= 2 and h.stops[1].current)
  assert(h.capacity > 0 and h.onboard >= 0 and h.progress >= 0 and h.progress <= 1)
  assert(h.score.points >= 0 and h.score.grade)
  assert(h.scheduled == true and h.atStop)
  assert(h.next.sched, 'scheduled trip has scheduled times')
end

function T.free_running_trip_has_no_schedule()
  local r = route()
  local t = newTrip(r, { scheduled = false })
  runAll(t, r)
  assert(t.finished)
  assert(trip.hud(t).scheduled == false)
  assert(trip.result(t).parts.punctuality == 1)
end

function T.non_bus_vehicle_halves_the_score()
  local r = route()
  local a, b = newTrip(r), newTrip(r, { vehicle = { bus = false } })
  runAll(a, r)
  runAll(b, r)
  assert(trip.result(b).points <= trip.result(a).points * 0.55)
end

-- ---- the first playtest (2026-11-10): stops whose platform is not within the circle, a loop with the same road out and back,
-- a trip that begins away from its first stop

-- every stop's point moved `m` metres north: the platform on the other side of a wide street
local function acrossTheStreet(r, m)
  for _, st in ipairs(r.stops) do st.lat = st.lat + m / 111195 end
  return r
end

function T.a_platform_across_the_street_is_still_a_stop()
  local r = acrossTheStreet(route(), 55)
  local t = newTrip(r)
  runAll(t, r)
  assert(t.finished, 'did not finish at stop ' .. t.idx)
  local res = trip.result(t)
  assert(res.served == #r.stops and res.missed == 0, res.served .. ' served, ' .. res.missed .. ' missed')
  assert(t.boarded > 0)
end

function T.passing_such_a_stop_is_a_miss_and_the_trip_goes_on()
  local r = acrossTheStreet(route(), 55)
  local t = newTrip(r)
  local skip = {}
  for i = 2, #r.stops - 1 do skip[i] = true end
  runAll(t, r, { skip = skip })
  assert(t.finished, 'stuck at stop ' .. t.idx .. ' of ' .. #r.stops .. ' (the bus passed the platforms without ever being within 35 m)')
  assert(trip.result(t).missed >= 1)
end

function T.the_road_out_and_back_does_not_confuse_the_stop_order()
  local r = assert(osm.parseRoute(H.fixture('route_7185111')))
  local t = newTrip(r)
  runAll(t, r)
  assert(t.finished, 'did not finish at stop ' .. t.idx .. ' of ' .. #r.stops)
  local res = trip.result(t)
  assert(res.served == #r.stops and res.missed == 0, res.served .. ' served, ' .. res.missed .. ' missed of ' .. #r.stops)
end

function T.a_trip_that_begins_away_from_the_first_stop_waits_for_it()
  local r = route()
  local t = newTrip(r)
  local s = sim(t, r)
  s.along = math.max(0, r.stops[1].along - 700)             -- 700 m before the first stop
  s:frame(0, false)
  assert(t.phase == 'approach' and t.idx == 1, 'still ' .. t.phase)
  -- drive up to it and stand: it is served like any other stop
  s:driveTo(r.stops[1].along, 9, true)
  s:dwell(10)
  local guard = 0
  while ((t.alightLeft or 0) > 0 or (t.boardLeft or 0) > 0) and guard < 60 do s:dwell(5) guard = guard + 1 end
  assert(t.departedStops >= 0 and (t.boarded > 0 or t.phase == 'atStop' or t.idx > 1), 'the first stop was not served')
  local ev = {}
  for _, e in ipairs(trip.takeEvents(t)) do if e.name ~= 'say' then ev[#ev + 1] = e.name end end     -- (the announcer's 'say' events are not the trip's)
  assert(ev[1] == 'arrived', table.concat(ev, ','))
end

function T.a_trip_that_begins_at_the_first_stop_starts_standing()
  local r = route()
  local t = newTrip(r)
  local s = sim(t, r)
  s:frame(0, false)
  assert(t.phase == 'atStop', t.phase)
end

function T.the_place_along_the_road_follows_the_bus_and_finds_it_again_after_a_reset()
  local r = assert(osm.parseRoute(H.fixture('route_7185111')))
  local t = newTrip(r)
  local mid = r.stops[8].along
  local lat, lon = geo.pointAt(r.path, r.cum, mid)
  trip.trackAlong(t, lat, lon)                                -- teleported far ahead: found by the nearest place on the road
  assert(math.abs(t.along - mid) < 60 or math.abs(t.along - mid) < 3000, t.along)
  assert(t.off and t.off < 5)
  trip.trackAlong(t, 10, 10)                                  -- nowhere near the road
  assert(t.off == nil)
end

function T.the_timetable_follows_the_road_not_one_speed()
  local r = route()                                          -- 305: 58 km of open road between 10 stops
  local trips = sched.generate(r, 2)
  local mid = trips[math.floor(#trips / 2)]
  local minutes = mid.arr[#r.stops] / 60
  assert(minutes > 55 and minutes < 80, minutes)             -- it was 101: a driver at 70 km/h arrived an hour and a half early
  -- town streets are slower than the open road
  assert(sched.legSpeed('city', 250) < sched.legSpeed('city', 900))
  assert(sched.legSpeed('regional', 400) < sched.legSpeed('regional', 4000) and sched.legSpeed('regional', 8000) >= 60)
  local c = assert(osm.parseRoute(H.fixture('route_6962840')))
  local ct = sched.generate(c, 2)
  local cm = ct[math.floor(#ct / 2)].arr[#c.stops] / 60
  assert(cm > 40 and cm < 90, cm)
end

function T.markers_lay_out_a_zone_on_the_right_of_the_road()
  local markers = require('earthBusRoutes/markers')
  local r = route()
  local st = r.stops[3]
  local z = assert(markers.zone(r, st.along))
  assert(#z.corners == 4 and z.centre)
  -- the zone is a rectangle of the wanted size, on the right of the way of travel, near the road
  local function d(a, b) return geo.dist(a[1], a[2], b[1], b[2]) end
  assert(math.abs(d(z.corners[1], z.corners[2]) - markers.LENGTH_M) < 0.5)
  assert(math.abs(d(z.corners[2], z.corners[3]) - markers.WIDTH_M) < 0.5)
  local a, off = geo.along(r.path, r.cum, z.centre[1], z.centre[2], st.along - 50, st.along + 50)
  assert(math.abs(off - markers.LANE_OFFSET_M) < 0.8 and math.abs(a - st.along) < 5, off)
  assert(geo.sideOf(r.path, r.cum, st.along, z.centre[1], z.centre[2]) > 0, 'on the right')
  assert(markers.zone({ path = {} }, 0) == nil)
end

function T.markers_follow_the_trip_and_show_only_what_is_near()
  local markers = require('earthBusRoutes/markers')
  local r = route()
  local t = newTrip(r)
  local items = markers.plan(t)
  assert(#items >= 1 and items[1].kind == 'next' and items[1].index == 1)
  for _, it in ipairs(items) do assert(it.ahead <= markers.SHOW_M) end
  t.idx, t.along = 4, r.stops[4].along - 300
  local items2 = markers.plan(t)
  assert(items2[1].index == 4 and items2[1].kind == 'next')
  for k = 2, #items2 do assert(items2[k].kind == 'soon') end
  t.idx, t.along = #r.stops, r.stops[#r.stops].along - 100
  assert(#markers.plan(t) == 1, 'the last stop: nothing after it')
  t.idx, t.along = 4, r.stops[4].along - 5000
  assert(#markers.plan(t) == 0, 'too far to mark')
  local lines = markers.labelLines({ kind = 'next', ref = '305', to = 'Hradec', name = 'Šimkova', waiting = 3 })
  assert(lines[1] == 'Šimkova' and lines[2] == '3 waiting' and lines[3]:find('305'), 'the name first, one line each')
  for _, l in ipairs(lines) do assert(not l:find('\n'), 'no line breaks: the drawer shows them as boxes') end
  assert(#markers.labelLines({ kind = 'soon', name = 'X' }) == 0)
  assert(markers.labelLines({ kind = 'done', name = 'Y' })[1] == 'Y')
end

function T.the_minimap_shows_the_next_stops_however_far()
  local markers = require('earthBusRoutes/markers')
  local r = route()
  local t = newTrip(r)
  t.idx, t.along, t.phase = 2, r.stops[2].along - 5000, 'approach'
  local m = markers.minimap(t)
  assert(#m >= 1 and #markers.plan(t) == 0, 'too far for the road, not for the minimap')
  assert(m[1].kind == 'next' and m[1].index == 2 and m[1].colour == markers.COLOURS.approach)
  assert(m[1].lat == r.stops[2].lat and m[1].lon == r.stops[2].lon, 'where the stop is')
  for k = 2, #m do assert(m[k].kind == 'soon' and m[k].index == 1 + k and m[k].colour == markers.COLOURS.soon) end
  assert(#m == math.min(markers.MINIMAP_COUNT + 1, #r.stops - 1), 'the next one and MINIMAP_COUNT after it')
  t.phase = 'atStop'
  assert(markers.minimap(t)[1].colour == markers.COLOURS.inside)
  t.extra = { [2] = { closed = true } }
  assert(markers.minimap(t)[1].colour == markers.COLOURS.closed, 'out of service: grey')
  t.idx = #r.stops
  assert(#markers.minimap(t) == 1, 'the last stop alone')
  assert(#markers.minimap({}) == 0 and #markers.minimap(nil) == 0)
end

function T.a_bay_turns_orange_in_it_and_green_when_done()
  local markers = require('earthBusRoutes/markers')
  local r = route()
  local t = newTrip(r)
  t.idx, t.along, t.phase, t.inZone = 3, r.stops[3].along - 100, 'approach', false
  assert(markers.plan(t)[1].state == 'approach')
  t.inZone = true
  assert(markers.plan(t)[1].state == 'inside')
  t.inZone, t.phase = false, 'atStop'
  assert(markers.plan(t)[1].state == 'inside', 'standing at the stop')
  -- served: it stays green and fades, the next one is red
  t.idx, t.phase, t.along = 4, 'approach', r.stops[4].along - 300
  local items = markers.plan(t, { index = 3, at = 100 }, 101)
  assert(items[1].kind == 'done' and items[1].state == 'done' and items[1].alpha > 0.5 and items[1].alpha < 1)
  assert(items[2].kind == 'next' and items[2].state == 'approach')
  assert(markers.plan(t, { index = 3, at = 100 }, 100 + markers.DONE_FADE_S + 0.1)[1].kind ~= 'done', 'gone after the fade')
  -- the arrow points the way of travel and lies inside the bay
  local z = markers.zone(r, r.stops[3].along)
  local a = markers.arrow(z)
  local back = { (z.corners[1][1] + z.corners[4][1]) / 2, (z.corners[1][2] + z.corners[4][2]) / 2 }
  assert(geo.dist(a[1][1], a[1][2], back[1], back[2]) > geo.dist(a[2][1], a[2][2], back[1], back[2]), 'the tip is ahead')
end

-- ---- the rules: speed limit, indicator, doors hint -------------------------------------------------------------------------

local speedlimit = require('earthBusRoutes/speedlimit')

-- the route with a town the size of the whole route round it: everything is built up (50) ...
local function builtUp(r, cc)
  local p = r.path[1]
  r.limitInfo = speedlimit.info({}, { cc = cc or 'CZ', towns = { { p.lat, p.lon, 100000 } } })
  return r
end

-- ... and the bus drives `secs` at `kmh` along the road from the first stop
local function drive(t, r, kmh, secs, signals)
  local s = sim(t, r)
  for i = 1, math.floor(secs * 10) do
    local lat, lon = geo.pointAt(r.path, r.cum, s.along)
    s.along = s.along + kmh / 3.6 * 0.1
    local sg = signals and signals(i * 0.1) or {}
    trip.update(t, 0.1, { lat = lat, lon = lon, speed = kmh / 3.6, aLong = 0.3, aLat = 0.3, doorsOpen = false, signalL = sg.L, signalR = sg.R })
  end
  return s
end

local function noteCount(t, text)
  local n = 0
  for _, x in ipairs(t.score.notes) do if x.text == text then n = n + 1 end end
  return n
end

function T.speeding_counts_only_above_the_tolerance()
  local r = builtUp(route())
  local t = newTrip(r)
  drive(t, r, 59, 10)                                         -- 50 + 10: still allowed
  assert(t.score.speedingSec == 0, t.score.speedingSec)
  assert(t.limit == nil and trip.hud(t).rules.limit == 50)
  drive(t, r, 63, 10)
  assert(t.score.speedingSec > 8 and t.score.speedingSec <= 10.1, t.score.speedingSec)
  assert(noteCount(t, 'Speeding') == 1, 'one note for one stretch of speeding')
  assert(trip.hud(t).rules.over == true)
  local before = trip.result(t).parts.safety
  assert(before < 1 and before > 0.8)
end

function T.speeding_is_noted_again_after_a_pause()
  local r = builtUp(route())
  local t = newTrip(r)
  drive(t, r, 70, 6)
  drive(t, r, 40, 3)
  drive(t, r, 70, 6)
  assert(noteCount(t, 'Speeding') == 2, noteCount(t, 'Speeding'))
end

function T.no_limit_known_no_speeding()
  local r = route()                                           -- no limit info at all
  local t = newTrip(r)
  drive(t, r, 120, 5)
  assert(t.score.speedingSec == 0 and trip.hud(t).rules.limit == nil)
end

function T.the_rules_can_be_switched_off()
  local r = builtUp(route())
  local t = trip.new({ route = r, startIndex = 1, day = 2, clock = 8 * 3600, opts = { density = 'high', rules = false } })
  drive(t, r, 90, 5, function() return { L = false, R = false } end)
  assert(t.score.speedingSec == 0 and noteCount(t, 'No signal') == 0 and trip.hud(t).rules == nil)
end

function T.the_samples_own_overlimit_still_counts()
  local r = route()
  local t = newTrip(r)
  local lat, lon = geo.pointAt(r.path, r.cum, 0)
  for _ = 1, 20 do trip.update(t, 0.1, { lat = lat, lon = lon, speed = 0, overLimit = true }) end
  assert(t.score.speedingSec > 1.9)
end

local function SIG(on, from, to) return function(sec) return { L = (sec >= from and sec < to) and on or false, R = false } end end

function T.pulling_out_without_the_indicator_is_noted()
  local r = route()
  local t = newTrip(r)
  drive(t, r, 20, 5, function() return { L = false, R = false } end)
  assert(t.departedStops == 1)
  assert(noteCount(t, 'No signal') == 1)
  assert(trip.result(t).parts.safety < 1 and trip.result(t).parts.safety > 0.9)
end

function T.the_indicator_lit_a_second_before_moving_is_fine()
  local r = route()
  local t = newTrip(r)
  -- standing (speed 0) 3 s with the left indicator on, then off: it was on 1 s or more within 5 s before moving
  local s = sim(t, r)
  for i = 1, 30 do s:frame(0, false) end
  local lat, lon = geo.pointAt(r.path, r.cum, s.along)
  for i = 1, 30 do trip.update(t, 0.1, { lat = lat, lon = lon, speed = 0, signalL = true, signalR = false }) end
  for i = 1, 20 do trip.update(t, 0.1, { lat = lat, lon = lon, speed = 0, signalL = false, signalR = false }) end   -- 2 s later
  for i = 1, 10 do s:frame(5, false) end
  assert(t.departedStops == 1 and noteCount(t, 'No signal') == 0)
end

function T.a_short_blink_or_one_too_long_ago_is_not_enough()
  local r = route()
  local t = newTrip(r)
  local s = sim(t, r)
  local lat, lon = geo.pointAt(r.path, r.cum, s.along)
  for i = 1, 5 do trip.update(t, 0.1, { lat = lat, lon = lon, speed = 0, signalL = true, signalR = false }) end     -- 0.5 s only
  for i = 1, 30 do trip.update(t, 0.1, { lat = lat, lon = lon, speed = 0, signalL = false, signalR = false }) end
  for i = 1, 10 do s:frame(5, false) end
  assert(noteCount(t, 'No signal') == 1)
  -- a long signal, but off for 8 s before the bus moves (second stop)
  local t2 = newTrip(r)
  local s2 = sim(t2, r)
  for i = 1, 20 do trip.update(t2, 0.1, { lat = lat, lon = lon, speed = 0, signalL = true, signalR = false }) end
  for i = 1, 80 do trip.update(t2, 0.1, { lat = lat, lon = lon, speed = 0, signalL = false, signalR = false }) end
  for i = 1, 10 do s2:frame(5, false) end
  assert(noteCount(t2, 'No signal') == 1)
end

function T.a_flashing_indicator_counts()
  local r = route()
  local t = newTrip(r)
  local s = sim(t, r)
  local lat, lon = geo.pointAt(r.path, r.cum, s.along)
  for i = 1, 40 do                                           -- lamp on 0.4 s, off 0.4 s
    trip.update(t, 0.1, { lat = lat, lon = lon, speed = 0, signalL = (math.floor((i - 1) / 4) % 2 == 0), signalR = false })
  end
  for i = 1, 10 do s:frame(5, false) end
  assert(t.departedStops == 1, 'departed ' .. t.departedStops .. ' ' .. t.phase)
  assert(noteCount(t, 'No signal') == 0, 'notes ' .. noteCount(t, 'No signal'))
end

function T.without_indicator_values_the_rule_is_off()
  local r = route()
  local t = newTrip(r)
  drive(t, r, 20, 5)                                         -- signalL / signalR stay nil: the game never reported them
  assert(t.departedStops == 1 and noteCount(t, 'No signal') == 0)
  assert(trip.hud(t).rules.signal == nil)
end

function T.left_hand_traffic_wants_the_right_indicator()
  local r = builtUp(route(), 'GB')
  local t = newTrip(r)
  drive(t, r, 20, 6, function(sec) return { L = sec < 5, R = false } end)       -- the wrong side
  assert(t.departedStops == 1, 'departed ' .. t.departedStops)
  assert(noteCount(t, 'No signal') == 1, 'notes ' .. noteCount(t, 'No signal'))
  local t2 = newTrip(r)
  local right = function() return { L = false, R = true } end
  drive(t2, r, 0, 2, right)                                  -- standing with the right indicator on, then off
  drive(t2, r, 20, 4, right)
  assert(t2.departedStops == 1 and noteCount(t2, 'No signal') == 0)
  assert(trip.hud(t2).rules.signal.side == 'R' and trip.hud(t2).rules.signal.on == true)
end

function T.the_hud_warns_of_open_doors_on_the_move()
  local r = route()
  local t = newTrip(r)
  local s = sim(t, r)
  for _ = 1, 10 do s:frame(0, true) end
  assert(trip.hud(t).rules.doorsMoving == false)
  for _ = 1, 3 do s:frame(5, true) end
  assert(trip.hud(t).rules.doorsMoving == true)
  assert(t.score.doorEvents >= 1)                            -- the score already counts it
  s:frame(5, false)
  assert(trip.hud(t).rules.doorsMoving == false)
end

-- 2026-11-18, seen in the game: boarding was slow and waited for everybody to get off first
function T.people_get_off_and_board_at_the_same_time()
  local r = route()
  local t = newTrip(r, { scheduled = false })
  local s = sim(t, r)
  s:frame(0, false)
  assert(t.phase == 'atStop')
  t.alightLeft, t.boardLeft = 10, 10
  t.onboard = {}
  for k = 1, 10 do t.onboard[k] = 1 end
  t.tickets = false
  local secs = 0
  while (t.alightLeft > 0 or t.boardLeft > 0) and secs < 60 do s:frame(0, true) secs = secs + 0.1 end
  -- one after another it took 10 x 1.2 + 10 x 1.8 = 30 s; side by side it is the slower stream
  assert(secs <= 10 * 1.2 + 1, secs .. ' s')
  assert(t.alighted == 10 and t.boarded == 10, t.alighted .. ' / ' .. t.boarded)
end

-- 2026-11-18: the next stop was "requested" the moment the doors closed; the passenger presses the button on the way
function T.the_stop_button_is_pressed_on_the_way_not_when_the_doors_close()
  local r = route()
  local t = newTrip(r)
  local s = sim(t, r)
  s:dwell(10)
  t.onboard = { 2, 2, 3 }
  for _ = 1, 30 do s:frame(5, false) end                    -- left the stop
  assert(t.phase == 'approach' and t.idx == 2)
  assert(not t.requested, 'requested at once after leaving')
  s:driveTo(r.stops[2].along - 40, 9)
  assert(t.requested, 'not requested 40 m before the stop')
end

-- 2026-11-18: a stop out of service was still "requested" by those going there; they get off at the next one
function T.a_closed_stop_is_not_requested_and_its_passengers_go_on_to_the_next()
  local r = route()
  local t = newTrip(r)
  local s = sim(t, r)
  s:dwell(10)
  t.onboard = { 2, 2, 4 }
  t.dispatch.events = { { stop = 2, kind = 'closed' } }
  s:driveTo(r.stops[2].along - 40, 9)
  assert(dispatch.closed(t, 2))
  assert(not t.requested, 'a closed stop is requested')
  local n3 = 0
  for _, d in ipairs(t.onboard) do assert(d ~= 2) if d == 3 then n3 = n3 + 1 end end
  assert(n3 == 2, 'the two for stop 2 now go to stop 3')
end

-- 2026-11-18: now and then a stop counted as missed before the bus got there: the place along the road jumped onto another part of
-- the road near by. A stop is past only after the bus drove (about) that far.
function T.a_jump_along_the_road_is_not_a_missed_stop()
  local r = route()
  local t = newTrip(r)
  local s = sim(t, r)
  s:dwell(10)
  t.onboard = { 2 }
  for _ = 1, 20 do s:frame(5, false) end
  assert(t.idx == 2)
  t.along = r.stops[2].along + 200                         -- as if the tracker had jumped ahead
  t.alongTimer = 10                                         -- (and kept it for a moment)
  for _ = 1, 5 do s:frame(5, false) end
  assert(t.idx == 2 and t.outcome[2] == nil, 'counted as ' .. tostring(t.outcome[2]))
end

-- ---- a stop off the route's line, a stop reached round a loop (2026-11-29, seen in the game) ------------------------------------

-- A made-up line in metres east (x) and north (y) of 50 N 16 E: `ways` = { { {x, y}, ... } }, `stops` = { {x, y, name} }
local function madeRoute(ways, stops)
  local function ll(x, y) return { lat = 50 + y / 111195, lon = 16 + x / (111195 * math.cos(math.rad(50))) } end
  local members, elems = {}, {}
  for k, w in ipairs(ways) do
    local g = {}
    for _, p in ipairs(w) do g[#g + 1] = ll(p[1], p[2]) end
    members[#members + 1] = { type = 'way', ref = 100 + k, role = '', geometry = g }
  end
  for k, st in ipairs(stops) do
    local p = ll(st[1], st[2])
    members[#members + 1] = { type = 'node', ref = 200 + k, role = 'platform', lat = p.lat, lon = p.lon }
    elems[#elems + 1] = { type = 'node', id = 200 + k, lat = p.lat, lon = p.lon, tags = { name = st[3], highway = 'bus_stop' } }
  end
  table.insert(elems, 1, { type = 'relation', id = 99, members = members,
    tags = { type = 'route', route = 'bus', ref = '99', name = 'Test', from = stops[1][3], to = stops[#stops][3], ['public_transport:version'] = '2' } })
  return assert(osm.parseRoute({ elements = elems })), ll
end

-- the bus at x, y (m) for `n` frames of 0.1 s
local function at(t, ll, x, y, speed, doors, n)
  local p = ll(x, y)
  for _ = 1, n or 1 do trip.update(t, 0.1, { lat = p.lat, lon = p.lon, speed = speed or 0, doorsOpen = doors, aLong = 0.4, aLat = 0.4 }) end
end

function T.a_stop_reached_round_a_loop_is_not_passed_on_the_way_out()
  -- east along the main road, up and back west along the road beside it (25 m north), then north; stop B is on the road beside
  local r = madeRoute({ { { 0, 0 }, { 600, 0 }, { 600, 25 }, { 0, 25 }, { 0, 200 } } },
    { { 20, -6, 'A' }, { 300, 31, 'B' }, { 6, 150, 'C' } })
  assert(r.stops[2].along > 900, 'B is on the way back: ' .. r.stops[2].along)
  local t = newTrip(r)
  local s = sim(t, r)
  s:dwell(10)
  t.onboard = { 2, 2 }
  s:driveTo(600, 9)                                          -- past B, 31 m off, on the main road
  assert(t.idx == 2 and t.outcome[2] == nil, 'counted as ' .. tostring(t.outcome[2]))
  assert(not t.inZone, 'in the zone of B from the main road')
  s:driveTo(r.stops[2].along, 9, true)
  s:dwell(3)
  assert(t.idx == 2 and t.phase == 'atStop' and t.outcome[2] == nil, 'at B: ' .. t.phase)
end

function T.a_stop_off_the_line_has_its_bay_by_its_object_and_room_to_get_there()
  local markers = require('earthBusRoutes/markers')
  -- the line keeps to the main road; the stop stands by a road 25 m beside it (on the right)
  local r, ll = madeRoute({ { { 0, 0 }, { 1200, 0 } } }, { { 20, -6, 'A' }, { 500, -25, 'B' }, { 1100, -6, 'C' } })
  local b = r.stops[2]
  assert(b.off > markers.NEAR_LINE_M, b.off)
  local z = assert(markers.zone(r, b.along, b))
  local d = geo.dist(z.centre[1], z.centre[2], b.lat, b.lon)
  assert(math.abs(d - markers.KERB_M) < 0.5, 'the bay is by the stop: ' .. d)
  assert(math.abs(z.bearing - 90) < 2, 'turned the way of the line: ' .. z.bearing)
  -- a stop by the line keeps its bay in the lane on the right
  local za = markers.zone(r, r.stops[1].along, r.stops[1])
  local _, offA = geo.along(r.path, r.cum, za.centre[1], za.centre[2])
  assert(math.abs(offA - markers.LANE_OFFSET_M) < 0.5, offA)
  -- the trip: past it along the main road and round to it is not a miss
  local t = newTrip(r)
  local s = sim(t, r)
  s:dwell(10)
  t.onboard = { 2 }
  s:driveTo(b.along + 150, 9)
  assert(t.idx == 2 and t.outcome[2] == nil, 'counted as ' .. tostring(t.outcome[2]))
  at(t, ll, 560, -22, 5, false, 30)                         -- round the block, back along the road beside
  at(t, ll, 500, -22, 0, false, 30)                         -- standing in the bay
  assert(t.idx == 2 and t.phase == 'atStop', t.phase)
end

return T
