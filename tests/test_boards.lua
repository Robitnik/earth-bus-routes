-- boards.lua (what the stop boards show, where they stand, when they are made) and boardimg.lua (the pictures: font, PNG).
local H = dofile('tests/harness.lua')
local boards = require('earthBusRoutes/boards')
local img = require('earthBusRoutes/boardimg')
local geo = require('earthBusRoutes/geomath')
local sched = require('earthBusRoutes/schedule')
local T = {}

-- a straight east-west road at lat 50, 1 stop every 500 m; the stops stand 6 m to the right (south) of the road going east
local function route(over)
  local path = { { lat = 50.0, lon = 16.0 }, { lat = 50.0, lon = 16.05 } }
  local cum, len = geo.cumulative(path)
  local r = { id = 100, ref = '363', colour = '#d03030', from = 'A', to = 'Hronov', length = len, path = path, cum = cum, stops = {}, kind = 'city' }
  for i = 1, 5 do
    local along = (i - 1) * 500
    local lat, lon = geo.pointAt(path, cum, along)
    r.stops[i] = { id = 1000 + i, name = 'Stop ' .. i, lat = lat - 6 / 111195, lon = lon, along = along, off = 6, index = i }
  end
  for k, v in pairs(over or {}) do r[k] = v end
  return r
end

local function tripsOf(route_, day, busy) return (sched.generate(route_, day, { busy = busy })) end
local CENTRE = { lat = 50.0, lon = 16.0 }

-- ---- language --------------------------------------------------------------------------------------------------------------------

function T.the_board_speaks_the_language_of_the_country_then_the_players()
  assert(boards.langFor('CZ', 0, 0, 'en') == 'cs')
  assert(boards.langFor('cz', 0, 0, 'en') == 'cs', 'case does not matter')
  assert(boards.langFor('UA', 0, 0, 'en') == 'uk')
  assert(boards.langFor('AT', 0, 0, 'en') == 'de')
  assert(boards.langFor('BE', 51.2, 4.4, 'en') == 'nl', 'Flanders')
  assert(boards.langFor('BE', 50.5, 4.4, 'en') == 'fr', 'Wallonia')
  assert(boards.langFor('BE', 50.85, 4.35, 'en') == 'fr', 'Brussels')
  assert(boards.langFor(nil, 0, 0, 'ru') == 'ru', 'no country: the player')
  assert(boards.langFor('RS', 0, 0, 'pt_BR') == 'pt', 'a country without a table: the player')
  assert(boards.langFor('RS', 0, 0, 'ja') == 'en', 'the font draws no Japanese: English')
  assert(boards.langFor(nil, 0, 0, nil) == 'en')
end

function T.every_caption_language_is_complete_and_the_font_draws_all_of_it()
  local keys = { 'dep', 'line', 'to', 'plat', 'min', 'now', 'none', 'tt', 'wd', 'sat', 'sun' }
  local n = 0
  for lang, c in pairs(boards.CAPTIONS) do
    n = n + 1
    for _, k in ipairs(keys) do
      assert(type(c[k]) == 'string' and c[k] ~= '', lang .. ' lacks ' .. k)
      assert(img.canDraw(c[k]), lang .. '.' .. k .. ' has a letter the font lacks: ' .. c[k])
    end
    assert(boards.captions(lang) == c, lang .. ' is used as it is')
  end
  assert(n >= 25, 'the countries of the announcer need their languages: ' .. n)
  -- every language a country maps to has captions
  for cc, lang in pairs(boards.COUNTRY_LANG) do assert(boards.CAPTIONS[lang], cc .. ' -> ' .. lang) end
  assert(boards.captions('zz') == boards.CAPTIONS.en)
end

function T.day_types()
  assert(boards.dayType(1) == 'wd' and boards.dayType(5) == 'wd' and boards.dayType(6) == 'sat' and boards.dayType(7) == 'sun')
  assert(boards.dayFor('wd', 2) == 2, 'today when it is of the type')
  assert(boards.dayFor('wd', 7) == 3 and boards.dayFor('sat', 2) == 6 and boards.dayFor('sun', 2) == 7)
end

-- ---- which stops -----------------------------------------------------------------------------------------------------------------

function T.stops_of_the_routes_near_the_player_become_spots_nearest_first()
  local sp = boards.spots({ route() }, CENTRE, 1200)
  assert(#sp == 3, 'stops 1-3 within 1200 m: ' .. #sp)
  assert(sp[1].name == 'Stop 1' and sp[2].name == 'Stop 2' and sp[3].name == 'Stop 3')
  assert(sp[1].dist < sp[2].dist and sp[2].dist < sp[3].dist)
  assert(sp[1].kind == 'stop' and sp[1].lines == 1)
  assert(sp[1].key:match('^p:'), sp[1].key)
end

function T.two_routes_at_one_stop_are_one_spot_and_many_lines_make_a_station()
  local rs = {}
  for i = 1, 8 do rs[i] = route({ id = 100 + i, ref = tostring(300 + i) }) end
  local sp = boards.spots(rs, CENTRE, 300)
  assert(#sp == 1, 'one stop 1: ' .. #sp)
  assert(#sp[1].members == 8 and sp[1].lines == 8)
  assert(sp[1].kind == 'station' and sp[1].key:match('^b:'), 'eight or more lines: an electronic board')
  assert(sp[1].small == true, 'a street stop, not a mapped station: the small board on its post')
  local seven = boards.spots({ table.unpack(rs, 1, 7) }, CENTRE, 300)
  assert(seven[1].kind == 'stop', 'seven lines of a city street: still the paper sheet')
  local two = boards.spots({ route({ id = 1 }), route({ id = 2, ref = '364' }) }, CENTRE, 300)
  assert(two[1].kind == 'stop' and two[1].lines == 2)
  -- the same line twice (two variants) is one line
  local same = boards.spots({ route({ id = 1 }), route({ id = 2 }) }, CENTRE, 300)
  assert(same[1].lines == 1)
end

function T.a_mapped_bus_station_makes_its_stops_a_station()
  local st = { name = 'Stop 1', lat = 50.0, lon = 16.0, station = true, platforms = {} }
  local sp = boards.spots({ route() }, CENTRE, 300, { st })
  assert(sp[1].kind == 'station' and not sp[1].small, 'a mapped bus station: the big board')
  local far = boards.spots({ route() }, CENTRE, 300, { { name = 'x', lat = 50.1, lon = 16.0, station = true, platforms = {} } })
  assert(far[1].kind == 'stop', 'a station 11 km away is no concern of this stop')
  local plain = boards.spots({ route() }, CENTRE, 300, { { name = 'x', lat = 50.0, lon = 16.0, station = false, platforms = {} } })
  assert(plain[1].kind == 'stop', 'a platform group of fewer than three is not a station')
end

-- seen in the game (Vinnytsia, 2026-11-30): one line had the stop by its name, another the same stop without one ("Stop 1"),
-- and the stop got two big boards side by side
function T.a_stop_without_a_name_joins_the_named_stop_it_stands_at()
  local named = route({ id = 1, ref = '29A' })
  named.stops[1].name = 'Vul. Mykoly Vashchuka'
  local bare = route({ id = 2, ref = '10' })
  bare.stops[1].lat = bare.stops[1].lat + 8 / 111195     -- 8 m away, no name of its own
  local sp = boards.spots({ named, bare }, CENTRE, 300)
  assert(#sp == 1, 'one stop: ' .. #sp)
  assert(sp[1].name == 'Vul. Mykoly Vashchuka' and sp[1].lines == 2)
  -- a stop without a name far from any other stays a stop of its own
  bare.stops[1].lat = bare.stops[1].lat + 60 / 111195
  local apart = boards.spots({ named, bare }, CENTRE, 300)
  assert(#apart == 2)
  assert(boards.generic('Stop 12') and boards.generic('') and boards.generic(nil) and not boards.generic('Stop Hronov'))
end

function T.one_electronic_board_per_place()
  -- eight lines on each side of the street, 20 m apart, under two names: one small board, a paper sheet on the other side
  local rs = {}
  for i = 1, 8 do
    local a = route({ id = 100 + i, ref = tostring(300 + i) })
    a.stops[1].name = 'Market'
    local b = route({ id = 200 + i, ref = tostring(300 + i) })
    b.stops[1].name = 'Market square'
    b.stops[1].lat = b.stops[1].lat + 20 / 111195
    rs[#rs + 1] = a rs[#rs + 1] = b
  end
  local sp = boards.spots(rs, CENTRE, 300)
  assert(#sp == 2, #sp)
  local led, paper = 0, 0
  for _, s in ipairs(sp) do
    if s.kind == 'station' then led = led + 1 assert(s.key:match('^b:')) else paper = paper + 1 assert(s.key:match('^p:')) end
  end
  assert(led == 1 and paper == 1, led .. ' ' .. paper)
  -- at a mapped station the station's own board is the one, the busy stop next to it gets paper
  local st = { name = 'Bus station', lat = 50.0, lon = 16.0, station = true, platforms = {} }
  local withStation = boards.spots(rs, CENTRE, 300, { st })
  local big = 0
  for _, s in ipairs(withStation) do if s.kind == 'station' then big = big + 1 assert(not s.small) end end
  assert(big == 1, big)
end

function T.the_small_board_is_smaller_than_the_stations()
  local small = boards.mesh('board', 0, 1, 'p', 'm', true)
  local big = boards.mesh('board', 0, 1, 'p', 'm')
  assert(small.w < big.w / 2 and small.h < big.h / 2, small.w .. ' ' .. big.w)
end

function T.the_two_sides_of_a_road_stay_two_spots()
  local a = route()
  local b = route({ id = 101, ref = '364' })
  for _, s in ipairs(b.stops) do s.lat = s.lat + 13 / 111195 end        -- the stop across the road, 13 m north: 2 x 6 m + 1 m
  b.stops[1].name = a.stops[1].name
  local sp = boards.spots({ a, b }, CENTRE, 100)
  assert(#sp == 1 and #sp[1].members == 2, 'within 30 m of the same name: one stop of two platforms')
  b.stops[1].lat = b.stops[1].lat + 60 / 111195
  sp = boards.spots({ a, b }, CENTRE, 200)
  assert(#sp == 2, 'a stop of the same name 70 m off is another')
end

function T.keys_are_stable_when_more_routes_become_known()
  local k1 = boards.spots({ route() }, CENTRE, 300)[1].key
  local k2 = boards.spots({ route({ id = 7, ref = '1' }), route() }, CENTRE, 300)[1].key
  assert(k1 == k2, k1 .. ' ~= ' .. k2)
end

function T.the_country_comes_from_a_loaded_route()
  assert(boards.countryOf({ route(), route({ limitInfo = { cc = 'CZ' } }) }) == 'CZ')
  assert(boards.countryOf({ route() }) == nil)
end

-- ---- what they show --------------------------------------------------------------------------------------------------------------

function T.the_board_lists_the_next_departures_in_time_order_without_trips_that_end_here()
  local r = route({ id = 5 })
  local sp = boards.spots({ r }, CENTRE, 300)[1]
  local rows = boards.departures(sp, 8 * 3600, 2, 8, tripsOf, nil)
  assert(#rows == 8, #rows)
  for i = 2, #rows do assert(rows[i].eta >= rows[i - 1].eta, 'in order') end
  assert(rows[1].ref == '363' and rows[1].dest == 'Hronov' and rows[1].colour == '#d03030')
  assert(rows[1].eta >= 8 * 3600 - boards.BACK_S)
  -- the last stop of a line has no departures of it
  local last = boards.spots({ r }, { lat = 50.0, lon = 16.0 + 2000 / (111195 * math.cos(math.rad(50))) }, 100)[1]
  assert(last.name == 'Stop 5')
  assert(#boards.departures(last, 8 * 3600, 2, 8, tripsOf, nil) == 0)
end

function T.live_delays_move_the_expected_time_and_the_order()
  local r = route({ id = 5 })
  local sp = boards.spots({ r }, CENTRE, 300)[1]
  local base = boards.departures(sp, 8 * 3600, 2, 3, tripsOf, nil)
  local late = boards.departures(sp, 8 * 3600, 2, 3, tripsOf, function(rt, tr) if tr.start + (tr.dep[1] or 0) == base[1].at then return 600 end return 0 end)
  assert(late[1].at == base[2].at or late[1].eta ~= base[1].eta, 'the delayed bus goes down the list')
  local found
  for _, row in ipairs(late) do if row.at == base[1].at then found = row end end
  if found then assert(found.delay == 600 and found.eta == found.at + 600) end
end

function T.after_midnight_the_board_shows_the_early_trips_of_the_next_day()
  local r = route({ id = 5 })
  local sp = boards.spots({ r }, CENTRE, 300)[1]
  -- (schedule.generate puts no trips after midnight into a day: a stub with a late and an early trip)
  local function trips(_, day)
    if day == 3 then return { { start = 23 * 3600 + 58 * 60, dep = { 0, 60, 120, 180, 240 }, arr = { 0, 60, 120, 180, 240 } } } end
    return { { start = 10 * 60, dep = { 0, 60, 120, 180, 240 }, arr = { 0, 60, 120, 180, 240 } } }
  end
  local rows = boards.departures(sp, 23.9 * 3600, 3, 8, trips, nil)
  assert(#rows == 2, #rows)
  assert(rows[1].at == 23 * 3600 + 58 * 60 and rows[2].at == 86400 + 600, 'the last of today, the first of tomorrow: ' .. rows[2].at)
  assert(boards.clockLabel(rows[2].at) == '00:10')
  local rows2 = boards.departures(sp, 8 * 3600, 3, 8, trips, nil)
  assert(#rows2 == 0, 'nothing within two hours at 08:00')
end

function T.the_board_model_has_the_clock_minutes_and_delays_in_the_boards_language()
  local r = route({ id = 5 })
  local sp = boards.spots({ r }, CENTRE, 300)[1]
  local caps = boards.captions('cs')
  local rows = boards.departures(sp, 8 * 3600, 2, 4, tripsOf, function() return 180 end)
  local m = boards.boardModel(sp, rows, 8 * 3600, caps)
  assert(m.clock == '08:00' and m.name == 'Stop 1' and #m.rows == #rows)
  assert(m.rows[1].late == '+3', 'delay +3')
  assert(m.caps.line == 'Linka' and m.caps.to == 'Směr')
  assert(m.rows[1].rel:match('^%d+ min$'), m.rows[1].rel)
  -- a bus due now
  local now = boards.boardModel(sp, { { at = 8 * 3600, eta = 8 * 3600 + 20, ref = '1', colour = '#fff', dest = 'x', delay = 0 } }, 8 * 3600, caps)
  assert(now.rows[1].rel == 'nyní' and now.rows[1].now == true and now.rows[1].late == nil)
  assert(boards.boardSignature(m) == boards.boardSignature(m))
  local m2 = boards.boardModel(sp, rows, 8 * 3600 + 60, caps)
  assert(boards.boardSignature(m) ~= boards.boardSignature(m2), 'another minute: another picture')
end

function T.a_platform_from_the_map_is_shown_when_known()
  local r = route({ id = 5 })
  local st = { name = 'Stop 1', lat = 50.0, lon = 16.0, station = true,
    platforms = { { id = 1001, tags = { ref = '4' } }, { id = 77, tags = { ref = '9' } } } }
  local sp = boards.spots({ r }, CENTRE, 300, { st })[1]
  local rows = boards.departures(sp, 8 * 3600, 2, 2, tripsOf, nil)
  assert(rows[1].plat == '4')
  assert(boards.boardModel(sp, rows, 8 * 3600, boards.captions('en')).hasPlat == true)
end

function T.the_paper_sheet_is_a_deterministic_table_of_hours_and_minutes_per_line()
  local a = route({ id = 5 })
  local b = route({ id = 6, ref = '12', colour = '#2060c0', to = 'Praha' })
  local sp = boards.spots({ a, b }, CENTRE, 300)[1]
  local caps = boards.captions('en')
  local m1 = boards.paperModel(sp, 'wd', 3, tripsOf, caps)
  local m2 = boards.paperModel(sp, 'wd', 3, tripsOf, caps)
  assert(boards.paperSignature(m1, 'en') == boards.paperSignature(m2, 'en'), 'deterministic')
  assert(#m1.blocks == 2 and m1.blocks[1].ref == '12' and m1.blocks[2].ref == '363', 'numbers by value: 12 before 363')
  assert(m1.caps.dayLabel == 'Workdays' and m1.caps.tt == 'Timetable' and m1.name == 'Stop 1')
  for _, b2 in ipairs(m1.blocks) do
    local prev = -1
    for _, hr in ipairs(b2.hours) do
      assert(hr.h >= 0 and hr.h <= 23 and #hr.m >= 1 and #hr.m <= boards.MAX_MINUTES)
      local pm = -1
      for _, mm in ipairs(hr.m) do assert(mm >= 0 and mm < 60 and mm > pm, 'minutes rise') pm = mm end
      local key = hr.h < 4 and hr.h + 24 or hr.h
      assert(key > prev, 'hours rise, the night last') prev = key
    end
  end
  -- Saturday has fewer buses than a workday
  local sat = boards.paperModel(sp, 'sat', 3, tripsOf, caps)
  local function count(m) local n = 0 for _, b2 in ipairs(m.blocks) do for _, hr in ipairs(b2.hours) do n = n + #hr.m end end return n end
  assert(count(sat) < count(m1), 'Saturday ' .. count(sat) .. ' vs workdays ' .. count(m1))
  assert(sat.caps.dayLabel == 'Saturday')
  assert(boards.paperSignature(sat, 'en') ~= boards.paperSignature(m1, 'en'))
  assert(boards.paperSignature(m1, 'en') ~= boards.paperSignature(m1, 'cs'), 'the language is part of the sheet')
end

function T.a_sheet_caps_its_lines()
  local rs = {}
  for i = 1, 5 do rs[i] = route({ id = 10 + i, ref = tostring(10 + i), to = 'D' .. i }) end
  local more = route({ id = 99, ref = '99', to = 'Z' })
  rs[#rs + 1] = more
  for i = 1, 3 do rs[#rs + 1] = route({ id = 20 + i, ref = tostring(50 + i), to = 'E' .. i }) end
  local sp = boards.spots(rs, CENTRE, 300)[1]
  local m = boards.paperModel(sp, 'wd', 3, tripsOf, boards.captions('en'))
  assert(#m.blocks == boards.MAX_BLOCKS and m.more == 3, #m.blocks .. ' ' .. m.more)
end

function T.a_stop_the_line_only_ends_at_has_no_sheet_lines()
  local r = route({ id = 5 })
  local last = boards.spots({ r }, { lat = 50.0, lon = 16.0 + 2000 / (111195 * math.cos(math.rad(50))) }, 100)[1]
  local m = boards.paperModel(last, 'wd', 3, tripsOf, boards.captions('en'))
  assert(#m.blocks == 0)
end

-- ---- where they stand ------------------------------------------------------------------------------------------------------------

local function dist(lat1, lon1, lat2, lon2) return geo.dist(lat1, lon1, lat2, lon2) end

function T.the_paper_post_stands_past_the_stop_beside_the_road_and_the_sheet_faces_the_road()
  local r = route()
  local p = boards.paperSpot(r, r.stops[2])
  assert(p, 'a spot')
  -- the road runs east; the stop is 6 m south of it: the post is 2.6 m east of the stop's point, still 6 m south, the sheet looks north
  local east, north = geo.toXY(r.stops[2].lat, r.stops[2].lon, p.lat, p.lon)
  assert(math.abs(east - boards.PAPER_ALONG_M) < 0.1, 'past the stop: ' .. east)
  assert(math.abs(north) < 0.1, 'as far from the road as the stop: ' .. north)
  assert(math.abs(p.fe) < 1e-6 and math.abs(p.fn - 1) < 1e-6, 'looks at the road: ' .. p.fe .. ',' .. p.fn)
  assert(math.abs(p.fe * p.fe + p.fn * p.fn - 1) < 1e-9)
end

function T.a_stop_on_the_other_side_gets_a_sheet_turned_the_other_way()
  local r = route()
  local s = r.stops[2]
  s.lat = s.lat + 12 / 111195                 -- 6 m north of the road: the left of the way east
  local p = boards.paperSpot(r, s)
  assert(math.abs(p.fn + 1) < 1e-6, 'looks south, at the road: ' .. p.fn)
  assert(p.side == -1)
end

function T.a_stop_point_on_the_carriageway_gets_a_post_on_the_right_kerb_off_the_lane()
  local r = route()
  local s = r.stops[2]
  s.lat = 50.0
  local p = boards.paperSpot(r, s)
  local _, north = geo.toXY(50.0, s.lon, p.lat, p.lon)
  assert(north < -boards.PAPER_LATERAL_MIN_M + 0.1, 'right of an eastward road is south: ' .. north)
  assert(p.fn > 0.99, 'faces the road')
  -- a near stop is pushed out to the minimum distance
  s.lat = 50.0 - 1.8 / 111195
  p = boards.paperSpot(r, s)
  local _, n2 = geo.toXY(50.0, s.lon, p.lat, p.lon)
  assert(math.abs(n2 + boards.PAPER_LATERAL_MIN_M) < 0.15, n2)
end

function T.no_post_for_a_route_without_a_road()
  assert(boards.paperSpot({ stops = {} }, { lat = 1, lon = 1, along = 0 }) == nil)
  assert(boards.paperSpot(route(), { lat = 50, lon = 16 }) == nil, 'no along')
end

function T.the_electronic_board_stands_in_the_yard_off_the_road_facing_it()
  local r = route()
  local station = { name = 'Stop 2', lat = 50.0 - 2 / 111195, lon = r.stops[2].lon, members = { { route = r, index = 2, stop = r.stops[2] } } }
  local b = boards.boardSpot(station)
  assert(b)
  local _, north = geo.toXY(50.0, station.lon, b.lat, b.lon)
  assert(math.abs(north) >= boards.BOARD_CLEAR_M - 0.2, 'off the road: ' .. north)
  assert(b.fn > 0.99, 'faces the road (north)')
  station.lat = 50.0 - 40 / 111195
  local far = boards.boardSpot(station)
  local _, n2 = geo.toXY(50.0, station.lon, far.lat, far.lon)
  assert(math.abs(n2 + 40) < 0.3, 'a board in a far yard stays where the station is: ' .. n2)
end

-- ---- what they are made of -------------------------------------------------------------------------------------------------------

function T.the_mesh_has_a_picture_quad_and_metal_boxes_with_valid_indexes()
  for _, kind in ipairs({ 'paper', 'board' }) do
    local m = boards.mesh(kind, 0, 1, 'pic', 'metal')
    assert(#m.parts == 2 and m.parts[1].material == 'pic' and m.parts[2].material == 'metal')
    for _, part in ipairs(m.parts) do
      assert(#part.verts == #part.uvs, 'one uv per vertex')
      assert(#part.faces % 3 == 0)
      for _, f in ipairs(part.faces) do
        assert(f.v >= 0 and f.v < #part.verts and f.u >= 0 and f.u < #part.uvs and f.n >= 0 and f.n < #part.normals, 'index in range')
      end
      for _, n in ipairs(part.normals) do assert(math.abs(n.x * n.x + n.y * n.y + n.z * n.z - 1) < 1e-9, 'unit normals') end
    end
    assert(#m.parts[1].faces == 12, 'both sides of one quad')
    -- the picture spans the width and rises from the bottom
    local minz, maxz = math.huge, -math.huge
    local minx, maxx = math.huge, -math.huge
    for _, v in ipairs(m.parts[1].verts) do minz, maxz = math.min(minz, v.z), math.max(maxz, v.z) minx, maxx = math.min(minx, v.x), math.max(maxx, v.x) end
    assert(math.abs((maxz - minz) - m.h) < 1e-9)
    assert(math.abs((maxx - minx) - m.w) < 0.02, 'a face turned north runs east-west: ' .. (maxx - minx))
  end
  local b, p = boards.mesh('board', 0, 1, 'a', 'b'), boards.mesh('paper', 0, 1, 'a', 'b')
  assert(b.w > p.w and b.h > p.h)
end

function T.the_picture_is_not_mirrored_for_a_viewer_in_front()
  -- face north: the viewer stands north of it looking south, his right is west: u = 1 is west
  local m = boards.mesh('paper', 0, 1, 'a', 'b')
  local v = m.parts[1].verts
  assert(v[1].x > v[2].x or v[1].x < v[2].x)
  local left, right
  for i, q in ipairs(v) do if m.parts[1].uvs[i].u == 0 then left = q elseif m.parts[1].uvs[i].u == 1 then right = q end end
  assert(left.x > right.x, 'u = 0 (the picture\'s left) is the east end for a viewer looking south: his left is east')
end

function T.the_front_looks_the_given_way_whatever_it_is()
  local m = boards.mesh('paper', 1, 0, 'a', 'b')        -- the face looks east
  local q = m.parts[1].normals[1]
  assert(math.abs(q.x - 1) < 1e-9 and math.abs(q.y) < 1e-9)
  for _, v in ipairs(m.parts[1].verts) do assert(v.x > 0 and v.x < 0.01, 'a hair in front of the case') end
end

-- ---- when ------------------------------------------------------------------------------------------------------------------------

local function spot(key, dist, kind) return { key = key, dist = dist, kind = kind or 'stop' } end

function T.the_nearest_spots_within_range_are_made_up_to_the_caps()
  local spots = {}
  for i = 1, 10 do spots[i] = spot('p' .. i, 10 + i * 20) end              -- 30 .. 210 m
  spots[#spots + 1] = spot('far', 400)
  for i = 1, 3 do spots[#spots + 1] = spot('b' .. i, 100 + i, 'station') end
  local plan = boards.plan(spots, {})
  local paper, board = 0, 0
  for _, sp in ipairs(plan.make) do if sp.kind == 'station' then board = board + 1 else paper = paper + 1 end assert(sp.dist <= boards.NEAR_M) end
  assert(paper == 6 and board == 2, paper .. ' ' .. board)
  assert(#plan.remove == 0)
  for i = 1, #plan.make - 1 do assert(plan.make[i] ~= plan.make[i + 1]) end
end

function T.a_board_is_removed_beyond_the_far_limit_or_when_its_spot_is_gone_not_at_the_near_limit()
  local live = { a = { kind = 'paper' }, b = { kind = 'paper' }, c = { kind = 'board' }, d = { kind = 'paper' } }
  local plan = boards.plan({ spot('a', 100), spot('b', 300), spot('c', 330, 'station') }, live)
  assert(#plan.remove == 2 and plan.remove[1] == 'c' and plan.remove[2] == 'd', table.concat(plan.remove, ','))
  assert(#plan.make == 0, 'b at 300 m is beyond near: nothing new, and it stays (below far)')
end

function T.a_live_board_counts_against_the_cap_and_is_not_made_twice()
  local live = {}
  for i = 1, 5 do live['x' .. i] = { kind = 'paper' } end
  local spots = { spot('x1', 20), spot('x2', 30), spot('x3', 40), spot('x4', 50), spot('x5', 60), spot('n1', 70), spot('n2', 80) }
  local plan = boards.plan(spots, live)
  assert(#plan.make == 1 and plan.make[1].key == 'n1', 'one place left: the nearer new one')
end

function T.nothing_is_made_when_everything_is_far()
  local plan = boards.plan({ spot('a', 900), spot('b', 5000) }, {})
  assert(#plan.make == 0 and #plan.remove == 0)
end

function T.the_picture_folder_is_trimmed_oldest_first()
  local files = { { path = 'a', size = 10, time = 5 }, { path = 'b', size = 10, time = 1 }, { path = 'c', size = 10, time = 3 } }
  assert(#boards.cleanupPlan(files, 30) == 0)
  local del = boards.cleanupPlan(files, 15)
  assert(#del == 2 and del[1] == 'b' and del[2] == 'c', table.concat(del, ','))
  assert(#boards.cleanupPlan(files, 0) == 3)
  assert(#boards.cleanupPlan({}, 0) == 0)
end

function T.the_hash_is_eight_hex_digits_and_stable()
  assert(boards.fnv('abc'):match('^%x%x%x%x%x%x%x%x$'))
  assert(boards.fnv('abc') == boards.fnv('abc') and boards.fnv('abc') ~= boards.fnv('abd'))
  assert(boards.fnv(''):match('^%x+$'))
end

-- ---- the font and the PNG --------------------------------------------------------------------------------------------------------

local function be(s, i) local a, b, c, d = s:byte(i, i + 3) return ((a * 256 + b) * 256 + c) * 256 + d end

function T.the_font_draws_the_letters_of_the_european_languages()
  for _, s in ipairs({ 'NÁCHOD, AUT. NÁDR.', 'Žďár nad Sázavou', 'Łódź Gdańsk Wrocław', 'Київ Ґанок Їжак Єнакієве', 'Αθήνα Θεσσαλονίκη',
    'Kraków Škofja Loka Győr Ørsted Tromsø Århus Ceské Budějovice Türkiye Ñandú São Paulo Reykjavík Besançon' }) do
    assert(img.canDraw(s), 'cannot draw ' .. s)
  end
  assert(not img.canDraw('東京'), 'Japanese is not in the font')
  assert(img.canDraw('?'))
  assert(img.textWidth('AB', 3) == 2 * img.ADVANCE * 3)
  assert(img.textWidth('A B', 2) == (2 * img.ADVANCE + img.SPACE_ADV) * 2)
  local cut = img.fit('A VERY LONG STATION NAME', 3, 100)
  assert(img.textWidth(cut, 3) <= 100 and cut:sub(-1) == '.', cut)
  assert(img.fit('SHORT', 3, 1000) == 'SHORT')
end

function T.characters_are_read_as_utf8()
  local c = img.chars('Aé東')
  assert(#c == 3 and c[1] == 'A' and c[2] == 'é' and c[3] == '東')
  assert(img.resolve('é')[1][1] == 'E' and img.resolve('é')[1][2] == 'acute')
  assert(img.resolve('ß')[1][1] == 'S' and #img.resolve('ß') == 2)
  assert(img.resolve('a')[1][1] == 'A', 'small letters as capitals')
end

function T.a_canvas_clips_and_keeps_its_palette()
  local cv = img.newCanvas(8, 4, { { 0, 0, 0 }, { 255, 255, 255 } }, 0)
  cv:rect(-5, -5, 100, 100, 1)
  cv:pixel(100, 100, 0)
  for y = 1, 4 do for x = 1, 8 do assert(cv.rows[y][x] == 1) end end
end

function T.the_png_is_valid_and_the_right_size()
  local cv = img.newCanvas(10, 6, { { 10, 20, 30 }, { 200, 100, 50 } }, 0)
  cv:rect(2, 1, 3, 2, 1)
  local png = cv:png()
  assert(png:sub(1, 8) == '\137PNG\r\n\26\n', 'signature')
  assert(png:sub(13, 16) == 'IHDR' and be(png, 17) == 10 and be(png, 21) == 6, 'size')
  assert(png:byte(25) == 8 and png:byte(26) == 2, '8-bit RGB')
  assert(png:sub(-8, -5) == 'IEND')
  -- walk the chunks: every crc matches
  local pos = 9
  local kinds = {}
  while pos < #png do
    local len = be(png, pos)
    local kind = png:sub(pos + 4, pos + 7)
    local body = png:sub(pos + 4, pos + 7 + len)
    assert(be(png, pos + 8 + len) == img.crc32(body), 'crc of ' .. kind)
    kinds[#kinds + 1] = kind
    pos = pos + 12 + len
  end
  assert(pos == #png + 1 and table.concat(kinds, ',') == 'IHDR,IDAT,IEND', table.concat(kinds, ','))
  assert(img.crc32('123456789') == 0xCBF43926, 'the standard check value')
end

function T.the_board_picture_is_a_png_of_the_boards_size()
  local model = { name = 'Náchod, aut. nádr.', clock = '14:07', hasPlat = true, caps = boards.captions('cs'),
    rows = { { time = '14:10', ref = '363', colour = '#d03030', dest = 'Hronov', plat = '4', rel = '3 min', late = '+2' },
      { time = '14:15', ref = 'N5', colour = '#2060c0', dest = 'Praha, Florenc', rel = 'nyní', now = true } } }
  local png, w, h = img.renderBoard(model)
  assert(w == img.BOARD_W and h == img.BOARD_H)
  assert(png:sub(1, 8) == '\137PNG\r\n\26\n' and be(png, 17) == w and be(png, 21) == h)
  local none = img.renderBoard({ name = 'X', clock = '00:00', rows = {}, caps = boards.captions('en') })
  assert(#none > 1000)
  -- every line of the longest departure list still draws
  local rows = {}
  for i = 1, boards.BOARD_ROWS do rows[i] = { time = '12:0' .. (i % 10), ref = 'X' .. i, colour = '#ff0000', dest = 'A very long destination name here', rel = '99 min' } end
  local p2 = img.renderBoard({ name = 'X', clock = '12:00', rows = rows, caps = boards.captions('en') })
  assert(be(p2, 17) == img.BOARD_W)
  assert(img.BOARD_H >= 76 + boards.BOARD_ROWS * 38 - 10, 'eight rows fit the picture')
end

function T.the_paper_picture_is_a_png_of_the_sheets_size_and_holds_many_lines()
  local blocks = {}
  for i = 1, boards.MAX_BLOCKS do
    local hours = {}
    for h = 4, 23 do hours[#hours + 1] = { h = h, m = { 5, 15, 25, 35, 45, 55 } } end
    blocks[i] = { ref = tostring(100 + i), colour = '#336699', dest = 'Somewhere far away', hours = hours }
  end
  local model = { name = 'Praha, Florenc', caps = { tt = 'Timetable', dayLabel = 'Workdays' }, blocks = blocks, more = 0 }
  local png, w, h = img.renderPaper(model)
  assert(w == img.PAPER_W and h == img.PAPER_H and be(png, 17) == w and be(png, 21) == h)
  local lay = img.layoutPaper(blocks)
  assert(lay.scale >= 1 and #lay.placed >= 1)
  for _, p in ipairs(lay.placed) do assert(p.y + p.h <= img.PAPER_H, 'inside the sheet') end
  -- a short sheet is drawn big
  local small = img.layoutPaper({ { ref = '1', dest = 'X', hours = { { h = 5, m = { 1, 2 } } } } })
  assert(small.scale == 3 and small.left == 0)
end

return T
