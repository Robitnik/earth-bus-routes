-- Duties (plan 010): the bus catalogue (fleetcat.lua) and the sheet of a duty (duty.lua)
local H = dofile('tests/harness.lua')
local osm = require('earthBusRoutes/osm')
local geo = require('earthBusRoutes/geomath')
local sched = require('earthBusRoutes/schedule')
local fleetcat = require('earthBusRoutes/fleetcat')
local duty = require('earthBusRoutes/duty')
local T = {}

-- ---- the catalogue -------------------------------------------------------------------------------------------------------

function T.the_gearbox_is_read_from_the_transmission_and_the_name()
  assert(fleetcat.gearbox('6-speed manual') == 'manual')
  assert(fleetcat.gearbox('Automatic') == 'auto')
  assert(fleetcat.gearbox('8-speed DCT') == 'auto')
  assert(fleetcat.gearbox(nil, 'CN 12 CDS Náchod (6M)') == 'manual')
  assert(fleetcat.gearbox(nil, 'CN 12 P-transport (6A)') == 'auto')
  assert(fleetcat.gearbox(nil, 'Base') == nil)
end

function T.buses_are_sorted_into_classes_by_length_and_kind()
  assert(fleetcat.classOf('citybus', fleetcat.lengthOf({ { -1, -1.54, -0.3 }, { 2.11, 11.09, 2.7 } }), 'City Bus') == 'city')
  assert(fleetcat.classOf('urbinoiv', nil, 'Urbino IV 18 electric') == 'artic')
  assert(fleetcat.classOf('urbinoiv', nil, 'Urbino IV 12') == 'city')
  assert(fleetcat.classOf('sor_cn12', nil, 'CN(G) 12 CN 12 CDS (6M)') == 'regional')
  assert(fleetcat.classOf('karosa', nil, 'C735 Base') == 'regional')
  assert(fleetcat.classOf('cds_sprinter_yura', nil, 'Sprinter') == 'mini')
  assert(fleetcat.classOf('neoplan_tourliner_yura', nil, 'Tourliner C13') == 'coach')
  assert(fleetcat.classOf('somebus', 7.2, 'Minibus') == 'mini')
  assert(fleetcat.classOf('somebus', 9.5, 'Midi') == 'midi')
  assert(fleetcat.classOf('somebus', 18.1, 'Long one') == 'artic')
  assert(fleetcat.classOf('somebus', 12.2, 'Intercity line') == 'regional')
  assert(fleetcat.classOf('somebus', 12.2, 'Travel coach') == 'coach')
end

function T.only_buses_get_into_the_catalogue()
  local cat = fleetcat.build({
    { model = 'citybus', config = 'city', name = 'City Bus', bodyStyle = 'Bus', transmission = 'Automatic', source = 'BeamNG - Official' },
    { model = 'pickup', config = 'base', name = 'Pickup', bodyStyle = 'Pickup', source = 'BeamNG - Official' },
    { model = 'sor_cn12', config = 'diesel_cds_6m', name = 'SOR CN 12 CDS (6M)', bodyStyle = 'Bus', source = 'sor_cn12_private',
      country = 'Czech Republic' },
    { model = 'helper', config = 'x', name = 'Aux', bodyStyle = 'Bus', auxiliary = true },
  })
  assert(#cat == 2, #cat)
  local sor = cat[2]
  assert(sor.model == 'sor_cn12' and sor.class == 'regional' and sor.gearbox == 'manual' and sor.own and sor.cc == 'CZ')
  assert(cat[1].own == false and cat[1].class == 'city')
end

local function catalog()
  return {
    { model = 'mini', config = 'm', name = 'Mini', class = 'mini', capacity = 20, gearbox = 'manual', own = true },
    { model = 'midi', config = 'm', name = 'Midi', class = 'midi', capacity = 50, gearbox = 'manual', own = false },
    { model = 'city', config = 'a', name = 'City A', class = 'city', capacity = 95, gearbox = 'auto', own = false },
    { model = 'city', config = 'm', name = 'City M', class = 'city', capacity = 95, gearbox = 'manual', own = true, cc = 'CZ' },
    { model = 'artic', config = 'a', name = 'Artic', class = 'artic', capacity = 150, gearbox = 'auto', own = false },
    { model = 'reg', config = 'm', name = 'Regional', class = 'regional', capacity = 70, gearbox = 'manual', own = true },
    { model = 'coach', config = 'a', name = 'Coach', class = 'coach', capacity = 50, gearbox = 'auto', own = true },
  }
end

function T.the_smallest_class_that_carries_the_people_is_chosen()
  local cat = catalog()
  assert(fleetcat.needClass(cat, 'city', 10, 'any') == 'mini')
  assert(fleetcat.needClass(cat, 'city', 30, 'any') == 'midi')
  assert(fleetcat.needClass(cat, 'city', 70, 'any') == 'city')
  assert(fleetcat.needClass(cat, 'city', 120, 'any') == 'artic')
  assert(fleetcat.needClass(cat, 'city', 400, 'any') == 'artic', 'the biggest there is')
  assert(fleetcat.needClass(cat, 'regional', 55, 'any') == 'regional')
  -- no manual articulated bus: the biggest manual one of the kind, not an automatic
  local cls, missed = fleetcat.needClass(cat, 'city', 120, 'manual')
  assert(cls == 'city' and not missed, tostring(cls))
  -- nothing of the gearbox at all: any, and the sheet says so
  local only = { { model = 'city', config = 'a', class = 'city', capacity = 95, gearbox = 'auto' } }
  cls, missed = fleetcat.needClass(only, 'city', 10, 'manual')
  assert(cls == 'city' and missed)
end

function T.the_players_own_buses_and_the_countrys_come_more_often()
  local cat = catalog()
  local rand = require('earthBusRoutes/demand').rng(7)
  local own = 0
  for _ = 1, 400 do
    local e = fleetcat.pick(cat, 'city', 'any', rand, 'CZ')
    if e.own then own = own + 1 end
  end
  assert(own > 300, 'own and Czech city bus picked ' .. own .. ' of 400')
  -- never the same bus twice in a row when there is another
  local prev = cat[4]
  for _ = 1, 20 do assert(fleetcat.pick(cat, 'city', 'any', rand, nil, prev) ~= prev) end
end

-- ---- the duty ------------------------------------------------------------------------------------------------------------

local ORIGIN_LAT, ORIGIN_LON = 50.41, 16.16
local function ll(x, y) return ORIGIN_LAT + y / 111195, ORIGIN_LON + x / (111195 * math.cos(math.rad(ORIGIN_LAT))) end

-- a line from point a to point b (metres east, north of the hub), a stop every `step` m; `names` overrides some stop names
local function line(id, ref, a, b, step, names)
  local len = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
  local n = math.floor(len / step + 0.5)
  local g, members, elems = {}, {}, {}
  for k = 0, n do
    local x, y = a[1] + (b[1] - a[1]) * k / n, a[2] + (b[2] - a[2]) * k / n
    local lat, lon = ll(x, y)
    g[#g + 1] = { lat = lat, lon = lon }
  end
  members[1] = { type = 'way', ref = id * 10, role = '', geometry = g }
  for k = 0, n do
    local x, y = a[1] + (b[1] - a[1]) * k / n, a[2] + (b[2] - a[2]) * k / n
    local lat, lon = ll(x + 8, y - 8)
    local name = (names and names[k]) or (math.abs(x) < 1 and math.abs(y) < 1 and 'Hub') or (ref .. '/' .. k)
    members[#members + 1] = { type = 'node', ref = id * 1000 + k, role = 'platform', lat = lat, lon = lon }
    elems[#elems + 1] = { type = 'node', id = id * 1000 + k, lat = lat, lon = lon, tags = { name = name, highway = 'bus_stop' } }
  end
  table.insert(elems, 1, { type = 'relation', id = id, members = members,
    tags = { type = 'route', route = 'bus', ref = ref, ['public_transport:version'] = '2' } })
  local r = assert(osm.parseRoute({ elements = elems }))
  return r
end

local function town(r, pop)
  local lat, lon = ll(0, 0)
  r.limitInfo = r.limitInfo or {}
  r.limitInfo.towns = { { lat, lon, 5000, pop } }
  return r
end

-- the lines round the hub, both ways: two city lines out and back, a regional one, a city line through the hub
local function pool(pop)
  local lines = {
    line(101, '1', { 0, 0 }, { 6000, 0 }, 500),
    line(102, '2', { 0, 0 }, { 0, 5000 }, 500),
    line(103, '30', { 0, 0 }, { -22000, 2000 }, 2000),
    line(104, '4', { -3000, -3000 }, { 3000, 3000 }, 500),
  }
  local out = {}
  for _, r in ipairs(lines) do
    for _, v in ipairs({ r, osm.reversed(r) }) do
      town(v, pop or 60000)
      out[#out + 1] = { route = v, trips = (sched.generate(v, 2)), key = v.ref .. '|' }
    end
  end
  return out
end

local function hub() local lat, lon = ll(0, 0) return { name = 'Hub', lat = lat, lon = lon } end

local function build(o)
  o = o or {}
  return duty.build({ hub = hub(), pool = o.pool or pool(o.pop), startClock = (o.at or 6) * 3600, day = o.day or 2, minutes = o.minutes or 240,
    gearbox = o.gearbox or 'any', swaps = o.swaps or 0, priority = o.priority or 'any', known = o.known or {}, catalog = o.catalog or catalog(),
    cc = 'CZ', density = 'normal' })
end

function T.a_duty_is_a_chain_of_trips_out_of_the_hub_and_back()
  local d = assert(build())
  assert(#d.trips >= 3, #d.trips)
  local h = hub()
  local first = d.trips[1]
  local s1 = first.route.stops[first.startIndex]
  assert(geo.dist(s1.lat, s1.lon, h.lat, h.lon) <= duty.HUB_M, 'the first trip leaves the hub')
  assert(first.start >= d.startClock + duty.REPORT_S, 'time to find the bus')
  for k = 2, #d.trips do
    local a, b = d.trips[k - 1], d.trips[k]
    local e, s = a.route.stops[a.endIndex], b.route.stops[b.startIndex]
    assert(geo.dist(e.lat, e.lon, s.lat, s.lon) <= duty.NEAR_M, 'trip ' .. k .. ' leaves where ' .. (k - 1) .. ' ended')
    assert(b.start >= a.arrive + duty.MIN_TURN_S - 1, 'a turn at the terminus')
    assert(b.start <= a.arrive + duty.MAX_WAIT_S + (b.breakBefore or 0) + 1, 'not a long idle wait')
  end
  local last = d.trips[#d.trips]
  assert(last.arrive <= d.endClock + duty.OVERRUN_S)
  local e = last.route.stops[last.endIndex]
  assert(d.runHome == nil and geo.dist(e.lat, e.lon, h.lat, h.lon) <= duty.HUB_M, 'the duty ends at the hub')
  -- the same choices give the same sheet
  local d2 = build()
  assert(#d2.trips == #d.trips and d2.trips[2].routeId == d.trips[2].routeId and d2.buses[1].entry.name == d.buses[1].entry.name)
end

function T.a_long_duty_has_one_break_a_short_one_none()
  local d = assert(build({ minutes = 480 }))
  local n = 0
  for _, t in ipairs(d.trips) do if t.breakBefore then n = n + 1 end end
  assert(n == 1, 'breaks ' .. n)
  d = assert(build({ minutes = 240 }))
  for _, t in ipairs(d.trips) do assert(not t.breakBefore) end
end

function T.buses_are_changed_only_at_the_hub_and_no_more_often_than_asked()
  local h = hub()
  for _, n in ipairs({ 0, 1, 2, 4 }) do
    local d = assert(build({ minutes = 480, swaps = n }))
    assert(#d.buses <= n + 1, n .. ' swaps asked, ' .. #d.buses .. ' buses')
    if n == 0 then assert(#d.buses == 1) end
    for k, t in ipairs(d.trips) do
      if t.swapBefore then
        local s = t.route.stops[t.startIndex]
        assert(k > 1 and geo.dist(s.lat, s.lon, h.lat, h.lon) <= duty.HUB_M, 'a change away from the hub')
        assert(d.buses[t.bus].no ~= d.buses[t.bus - 1].no)
      end
      assert(d.buses[t.bus] and d.buses[t.bus].entry, 'every trip has a bus')
    end
  end
  local d = assert(build({ minutes = 480, swaps = 4 }))
  assert(#d.buses >= 2, 'four changes asked for and the hub passed: at least one change')
end

function T.the_bus_carries_the_people_of_its_trips()
  local d = assert(build({ swaps = 0, at = 6, pop = 150000 }))
  local most = 0
  for _, t in ipairs(d.trips) do most = math.max(most, t.load) end
  local b = d.buses[1]
  assert(most > 0, 'people on the trips')
  assert(b.entry.capacity >= most or b.class == 'artic' or b.class == 'coach', b.class .. ' for ' .. most)
end

function T.the_peak_gets_a_bigger_bus_than_midday_and_the_late_evening_a_smaller_one()
  local function cap(at, day)
    local d = assert(build({ swaps = 0, at = at, minutes = 120, pop = 120000, day = day }))
    return fleetcat.CLASSES[d.buses[1].class].capacity, d
  end
  local peak = cap(6.5)
  local noon = cap(11)
  local late = cap(21.2)
  assert(peak > noon and noon > late, 'peak ' .. peak .. ', noon ' .. noon .. ', late ' .. late)
  assert(cap(6.5, 7) <= noon, 'no peak on a Sunday')
  -- the town's size: a village's city line runs a small bus at noon
  local small = assert(build({ swaps = 0, at = 11, minutes = 120, pop = 5000 }))
  assert(small.buses[1].class == 'mini', small.buses[1].class)
end

function T.the_gearbox_asked_for_is_given_when_there_is_one()
  local d = assert(build({ gearbox = 'manual', swaps = 4, minutes = 480 }))
  for _, b in ipairs(d.buses) do assert(b.entry.gearbox == 'manual' and not b.gearboxMissed, b.entry.name) end
  d = assert(build({ gearbox = 'auto', swaps = 4, minutes = 480 }))
  for _, b in ipairs(d.buses) do assert(b.entry.gearbox == 'auto' or b.gearboxMissed, b.entry.name) end
end

function T.known_or_new_lines_come_first_as_the_player_asks()
  local known = { ['1|'] = true }
  local k, n = 0, 0
  for h = 6, 14 do
    for _, t in ipairs(assert(build({ at = h, minutes = 240, priority = 'known', known = known })).trips) do if t.ref == '1' then k = k + 1 end end
    for _, t in ipairs(assert(build({ at = h, minutes = 240, priority = 'new', known = known })).trips) do if t.ref == '1' then n = n + 1 end end
  end
  assert(k > n, 'line 1 known: ' .. k .. ' trips asked for known, ' .. n .. ' asked for new')
end

function T.some_peak_trips_are_cut_short_at_a_station_half_way()
  local p = pool()
  local one = { p[1], p[2] }                                -- line 1 out and back
  -- a station two thirds along line 1 out (and on its way back a third along)
  for _, v in ipairs(one) do
    for _, s in ipairs(v.route.stops) do if s.name == '1/8' then s.station = true end end
  end
  local shortSeen, peakOut, offPeakShort = 0, 0, 0
  for q = 5 * 4, 17 * 4 do
    for _, t in ipairs(assert(build({ pool = one, at = q / 4, minutes = 240 })).trips) do
      if t.peak and t.routeId == 101 then peakOut = peakOut + 1 end
      if t.short then
        if t.peak then shortSeen = shortSeen + 1 else offPeakShort = offPeakShort + 1 end
        assert(t.route.stops[t.endIndex].station, 'a short trip ends at a station')
        assert(t.partial)
      end
    end
  end
  assert(offPeakShort == 0, 'short trips off the peak: ' .. offPeakShort)
  assert(shortSeen >= 0.1 * peakOut and shortSeen <= 0.45 * peakOut, shortSeen .. ' short of ' .. peakOut .. ' peak trips out')
end

function T.nothing_leaves_the_hub_or_no_bus_says_why()
  local _, why = duty.build({ hub = hub(), pool = {}, startClock = 6 * 3600, day = 2, minutes = 240, catalog = catalog() })
  assert(why == 'nolines')
  _, why = build({ catalog = {} })
  assert(why == 'nobus')
  local far = { { route = line(105, '9', { 30000, 30000 }, { 36000, 30000 }, 500), key = '9|' } }
  far[1].trips = sched.generate(far[1].route, 2)
  _, why = duty.build({ hub = hub(), pool = far, startClock = 6 * 3600, day = 2, minutes = 240, catalog = catalog() })
  assert(why == 'notrips')
end

function T.the_sheet_lists_the_report_the_trips_the_changes_and_the_end()
  local d = assert(build({ minutes = 480, swaps = 2 }))
  local sh = duty.sheet(d)
  assert(sh.rows[1].kind == 'report' and sh.rows[1].bus.no == d.buses[1].no)
  assert(sh.rows[#sh.rows].kind == 'end')
  local trips, swaps, breaks = 0, 0, 0
  for _, r in ipairs(sh.rows) do
    if r.kind == 'trip' then trips = trips + 1 assert(r.ref and r.from and r.to and r.at and r.stops >= 2) end
    if r.kind == 'swap' then swaps = swaps + 1 end
    if r.kind == 'break' then breaks = breaks + 1 end
  end
  assert(trips == #d.trips and swaps == #d.buses - 1 and breaks == 1)
  local ch = duty.chain(d)
  assert(#ch == #d.trips and ch[1].id == d.trips[1].routeId and ch[1].startIndex == d.trips[1].startIndex and ch[1].entryTrip)
end

-- ---- on foot to the bus (stage C) ------------------------------------------------------------------------------------------

function T.the_bus_stands_in_the_bay_and_the_player_walks_50_to_100_m_to_it()
  local r = line(106, '6', { -2000, 0 }, { 4000, 0 }, 500)
  for _, i in ipairs({ 1, 5, #r.stops - 1 }) do
    local sp = assert(duty.parkSpots(r, i))
    local s = r.stops[i]
    assert(geo.dist(sp.bus.lat, sp.bus.lon, s.lat, s.lon) < 15, 'the bus stands at its stop')
    local d = geo.dist(sp.walker.lat, sp.walker.lon, sp.bus.lat, sp.bus.lon)
    assert(d >= 50 and d <= 100, 'stop ' .. i .. ': the walk is ' .. d .. ' m')
    -- the bus faces the way of the line
    local b = geo.bearing(sp.bus.lat, sp.bus.lon, sp.bus.aheadLat, sp.bus.aheadLon)
    assert(math.abs(((b - 90) + 180) % 360 - 180) < 5, 'heading ' .. b)
    -- the player stands off the road
    local _, off = geo.along(r.path, r.cum, sp.walker.lat, sp.walker.lon)
    assert(off >= 5, 'on the pavement: ' .. off)
  end
end

function T.the_next_bus_is_not_put_where_the_player_stands_in_the_old_one()
  local r = line(107, '7', { 0, 0 }, { 4000, 0 }, 500)
  local free = assert(duty.swapSpot(r, 1, nil, nil))
  local s = r.stops[1]
  assert(geo.dist(free.lat, free.lon, s.lat, s.lon) < 15)
  local taken = assert(duty.swapSpot(r, 1, free.lat, free.lon))
  local d = geo.dist(taken.lat, taken.lon, free.lat, free.lon)
  assert(d >= duty.SWAP_CLEAR_M and d <= 60, 'moved ' .. d .. ' m')
  assert(geo.dist(taken.lat, taken.lon, s.lat, s.lon) <= 120, 'still at its stop (a trip begins within 120 m)')
end

-- ---- stage D: liveries, the duty's number, the summary ------------------------------------------------------------------------

function T.a_bus_in_the_livery_of_the_lines_operator_is_recognised_and_likelier()
  local cds = { model = 'sor_cn12', config = 'diesel_cds_6m', name = 'SOR CN(G) 12 CN 12 CDS Náchod (6M)', class = 'regional', capacity = 70, own = true }
  local pt = { model = 'sor_cn12', config = 'diesel_ptransport_6m', name = 'SOR CN(G) 12 CN 12 P-transport Broumov (6M)', class = 'regional', capacity = 70, own = true }
  local csad = { model = 'karosa', config = 'csad_trutnov', name = 'Karosa C735 ČSAD Trutnov', class = 'regional', capacity = 70, own = true }
  assert(fleetcat.ofOperator(cds, 'CDS Náchod') and not fleetcat.ofOperator(pt, 'CDS Náchod'))
  assert(fleetcat.ofOperator(pt, 'P-Transport s.r.o.') and not fleetcat.ofOperator(cds, 'P-Transport s.r.o.'))
  assert(fleetcat.ofOperator(csad, 'CSAD Trutnov a.s.'), 'accents and case do not matter')
  assert(not fleetcat.ofOperator(cds, nil) and not fleetcat.ofOperator(cds, 'Autobusy'))
  local rand = require('earthBusRoutes/demand').rng(11)
  local n = 0
  for _ = 1, 400 do if fleetcat.pick({ cds, pt, csad }, 'regional', 'any', rand, nil, nil, 'P-Transport') == pt then n = n + 1 end end
  assert(n > 250, 'the operator\'s livery picked ' .. n .. ' of 400')
end

function T.a_duty_has_a_number_and_its_summary_names_the_buses()
  local d = assert(build({ minutes = 480, swaps = 2 }))
  local d2 = assert(build({ minutes = 480, swaps = 2 }))
  assert(type(d.no) == 'number' and d.no >= 10 and d.no < 100 and d.no == d2.no, 'a stable number: ' .. tostring(d.no))
  assert(duty.sheet(d).no == d.no)
  local records = {}
  for k = 1, #d.trips - 1 do records[k] = { late = k == 1 and 240 or 0 } end
  local sum = duty.summary(d, records)
  assert(sum.no == d.no and sum.planned == #d.trips and #sum.buses == #d.buses and sum.reportLate == 240)
  local driven = 0
  for _, b in ipairs(sum.buses) do driven = driven + b.trips assert(b.no and b.name) end
  assert(driven == #records, 'the trips of the buses add up: ' .. driven)
end

return T
