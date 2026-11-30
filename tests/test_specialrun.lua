-- Special trips in main.lua (plan 014), with the game and the data service stubbed: the page, a tour with its guide, a school run,
-- a charter with its empty run, the pay on the result page.
local H = dofile('tests/harness.lua')
local geo = require('earthBusRoutes/geomath')
local T = {}

local START = { lat = 50.4157, lon = 16.1626 }
local function at(km, deg)
  local r = math.rad(deg)
  return START.lat + km * math.cos(r) / 111.32, START.lon + km * math.sin(r) / (111.32 * math.cos(math.rad(START.lat)))
end
local function poi(id, km, deg, extra)
  local lat, lon = at(km, deg)
  local p = { id = 'n' .. id, name = 'Place ' .. id, lat = lat, lon = lon }
  for k, v in pairs(extra or {}) do p[k] = v end
  return p
end

local POIS = {
  sights = {
    poi(1, 2.5, 0, { kind = 'palace', rank = 10, say = 'Před námi Place 1. Zámek nad městem.', credit = 'wikipedia' }),
    poi(2, 3, 120, { kind = 'church', rank = 6, say = 'Před námi Place 2, kostel.', credit = 'osm' }),
    poi(3, 3, 240, { kind = 'museum', rank = 5, say = 'Před námi Place 3, muzeum.', credit = 'osm' }),
  },
  schools = { poi(20, 0.5, 90, { kind = 'school', name = 'ZŠ Plhov' }) },
  venues = {
    church = { poi(30, 1, 0, { kind = 'church' }) }, hall = { poi(31, 6, 180, { kind = 'hall' }) }, station = { poi(32, 0.4, 45, { kind = 'station' }) },
    hotel = { poi(33, 7, 90, { kind = 'hotel' }) }, stadium = { poi(34, 2, 270, { kind = 'stadium' }) },
  },
  lang = 'cs', wiki = { lang = 'cs', asked = 1, got = 1 },
}

local function towns()
  local out = {}
  for i, v in ipairs({ { 'Babí', 8, 100, 600 }, { 'Studnice', 5, 95, 400 }, { 'Kramolna', 3, 80, 700 } }) do
    local lat, lon = at(v[2], v[3])
    out[i] = { name = v[1], lat = lat, lon = lon, kind = 'village', population = v[4] }
  end
  return out
end

local function setup(o)
  o = o or {}
  H.reset()
  H.earth()
  local env = { pose = { lat = START.lat, lon = START.lon, speed = 0 }, toasts = {}, clock = o.clock or 10 * 3600, hud = {}, ready = true,
    gps = {}, replaced = {}, teleports = {}, weekday = o.weekday or 2 }
  local ds = {
    state = { up = true, features = {} },
    has = function(f) return f ~= 'voice' end,
    update = function() end, reset = function() end, forget = function() end, busy = function() return false end, drop = function() end,
    ping = function(cb) cb({}) end, get = function() end,
    nearby = function(lat, lon, cb) cb(H.fixture('nachod_around_slim3'), {}) end,
    stations = function(lat, lon, cb) cb({ elements = {} }, {}) end,
    pois = function(lat, lon, ui, cb) env.poisAsked = (env.poisAsked or 0) + 1 cb(POIS, {}) end,
    towns = function(lat, lon, cb) cb({ towns = towns() }, {}) end,
    mapStops = function(lat, lon, r, cb) cb({ stops = {} }, {}) end,
    path = function(pts, cb)
      local points, legs, prev = {}, {}, nil
      for la, lo in pts:gmatch('([%-%d%.]+),([%-%d%.]+)') do
        local p = { tonumber(la), tonumber(lo) }
        if prev then
          local d = geo.dist(prev[1], prev[2], p[1], p[2])
          legs[#legs + 1] = { dist = d, dur = d / 10 }
          for k = 1, 9 do points[#points + 1] = { prev[1] + (p[1] - prev[1]) * k / 10, prev[2] + (p[2] - prev[2]) * k / 10 } end
        end
        points[#points + 1] = p
        prev = p
      end
      cb({ points = points, legs = legs, source = 'osrm' }, {})
    end,
  }
  local veh = { getID = function() return 7 end }
  local world = setmetatable({
    pose = function() return { lat = env.pose.lat, lon = env.pose.lon, speed = env.pose.speed } end,
    place = function() return { place = 'Náchod' } end, weekday = function() return env.weekday end, nowSec = function() return env.clock end,
    options = function() return {} end, navigate = function() end,
    toast = function(text) env.toasts[#env.toasts + 1] = text end,
    gpsRoute = function(points) env.gps[#env.gps + 1] = points return true end,
    teleport = function(lat, lon, name) env.teleports[#env.teleports + 1] = name env.pose.lat, env.pose.lon = lat, lon return true end,
    vehicleInfo = function() return { bus = true, name = 'bus', id = 7 } end,
    vehicle = function() return veh end,
    vehicleModel = function() return 'citybus', 'city' end,
    busConfigs = function()
      return { { model = 'citybus', config = 'city', name = 'City Bus', bodyStyle = 'Bus', source = 'BeamNG - Official' },
        { model = 'neoplan_tourliner_yura', config = 'c', name = 'Tourliner', bodyStyle = 'Bus', source = 'mine' },
        { model = 'cds_sprinter_yura', config = 'base', name = 'Sprinter', bodyStyle = 'Bus', source = 'mine' } }
    end,
    replaceBus = function(model, config) env.replaced[#env.replaced + 1] = model return veh end,
    clockSet = function(sec) env.clockSet = sec end,
  }, { __index = function() return function() end end })
  package.loaded['earthBusRoutes/datasvc'] = ds
  package.loaded['earthBusRoutes/world'] = world
  for _, n in ipairs({ 'shiftrun', 'dutyrun', 'specialrun', 'voice' }) do package.loaded['earthBusRoutes/' .. n] = nil end
  _G.jsonReadFile = function() error('no file') end
  _G.jsonWriteFile = function() return true end
  _G.guihooks = { trigger = function(name, data) if name == 'EarthBusRoutesHud' then env.hud[#env.hud + 1] = data end end }
  _G.beamngEarth_api.ready = function() return env.ready end
  local m = H.load('mod/lua/ge/extensions/earthBusRoutes/main.lua')
  m.onExtensionLoaded()
  m.onBeamNGEarthWorldReady()
  m.uiOpen()
  return m, env
end

local function cleanup()
  for _, n in ipairs({ 'datasvc', 'world', 'shiftrun', 'dutyrun', 'specialrun', 'voice' }) do package.loaded['earthBusRoutes/' .. n] = nil end
  pcall(function() require('earthBusRoutes/careersvc').reset() end)
  _G.jsonReadFile, _G.jsonWriteFile = nil, nil
end

local function lastHud(env, key)
  for i = #env.hud, 1, -1 do if env.hud[i][key] then return env.hud[i][key] end end
end

-- drives the running trip along its road (40 m a frame), standing at each stop until the group is through the doors
local function drive(m, env, seen)
  for _ = 1, 100 do
    local ts = m.tripState()
    if not ts then return true end
    local r, idx = ts.route, ts.idx
    local stop = r.stops[idx]
    local here = select(1, geo.along(r.path, r.cum, env.pose.lat, env.pose.lon)) or 0
    local a = here
    while a < (stop.along or 0) - 1 do
      a = math.min(stop.along, a + 40)
      env.pose.lat, env.pose.lon = geo.pointAt(r.path, r.cum, a)
      env.pose.speed = 10
      m.onUpdate(0.5, 0.5)
      if seen then local h = env.hud[#env.hud] if h and h.special and h.special.say then seen[h.special.say.name] = h.special.say end end
      if not m.tripState() then return true end
    end
    env.pose.lat, env.pose.lon, env.pose.speed = stop.lat, stop.lon, 0
    for _ = 1, 2000 do
      m.onUpdate(0.5, 0.5)
      local now = m.tripState()
      if not now or now.idx ~= idx then break end
      local h = env.hud[#env.hud]
      if h and h.phase == 'atStop' and h.atStop and h.atStop.alightLeft <= 0 and h.atStop.boardLeft <= 0 and idx < #r.stops then break end
    end
    local now = m.tripState()
    if now and now.idx == idx then env.pose.speed = 6 m.onUpdate(0.5, 0.5) end
  end
  return m.tripState() == nil
end

function T.the_page_offers_a_tour_the_school_run_and_orders()
  local m, env = setup({ clock = 7 * 3600 })
  m.uiSpecialsOpen()
  local md = m.model()
  assert(md.screen == 'specials' and md.specials, 'the page')
  local sp = md.specials
  assert(sp.start and sp.start.name, 'it starts at a station round you')
  assert(sp.tour and sp.tour.sights and #sp.tour.sights >= 2, 'a tour: ' .. tostring(sp.tour and sp.tour.err))
  assert(sp.school and sp.school.window == 'morning' and sp.school.school == 'ZŠ Plhov' and #sp.school.stops >= 3, 'the school run: ' .. tostring(sp.school.err))
  assert(#sp.orders >= 2, 'orders')
  assert(sp.own.known and sp.own.class == 'city')
  m.uiSpecialSet('minutes', 120)
  assert(m.model().specials.tour.minutes == 120)
  m.uiSpecialsOpen()
  assert(env.poisAsked == 1, 'the same place is not asked again')
  cleanup()
end

function T.a_tour_carries_its_group_the_guide_speaks_and_it_pays()
  local m, env = setup()
  m.uiSpecialsOpen()
  m.uiSpecialSet('given', true)
  m.uiTourStart()
  for _ = 1, 6 do m.onUpdate(0.5, 0.5) end
  local md = m.model()
  assert(md.tripActive, 'the tour began: ' .. tostring(md.specials and md.specials.err))
  assert(env.replaced[1] == 'neoplan_tourliner_yura', 'a coach was given: ' .. tostring(env.replaced[1]))
  assert(md.specials.active and md.specials.active.kind == 'tour')
  local seen = {}
  assert(drive(m, env, seen), 'the tour ends')
  local told = 0
  for name, say in pairs(seen) do told = told + 1 assert(say.text and say.credit) end
  assert(told >= 2, 'the guide told about the sights: ' .. told)
  md = m.model()
  assert(md.screen == 'result' and md.result.special and md.result.special.kind == 'tour', 'the result page')
  local sp = md.result.special
  assert(sp.pay > 0 and md.result.revenue == sp.pay and sp.group >= 12 and sp.told >= 2)
  assert(md.result.passengers >= sp.group * 2, 'on at the start and again after the visit: ' .. md.result.passengers)
  assert(md.specials.active == nil)
  cleanup()
end

function T.a_school_run_outside_its_hours_moves_the_clock_and_ends_at_the_school()
  local m, env = setup({ clock = 11 * 3600 })
  m.uiSpecialsOpen()
  local s = m.model().specials.school
  assert(s.window == nil and s.dir == 'morning' and s.stops, 'planned for the morning')
  m.uiSchoolStart()
  assert(#env.teleports == 1, 'taken to the farthest village')
  for _ = 1, 100 do if m.model().tripActive then break end m.onUpdate(0.5, 0.5) end
  assert(m.model().tripActive, 'the run began: ' .. tostring(m.model().specials.err))
  local h = env.hud[#env.hud]
  assert(h.clock < 8 * 3600 and h.special and h.special.bell == '07:55', 'a morning run: ' .. tostring(h.clock))
  assert(drive(m, env))
  local res = m.model().result
  assert(res.special and res.special.kind == 'school' and res.special.school == 'ZŠ Plhov' and res.passengers == s.total)
  cleanup()
end

function T.no_school_at_the_weekend()
  local m = setup({ weekday = 6 })
  m.uiSpecialsOpen()
  local s = m.model().specials.school
  assert(s.weekend and s.err == 'weekend' and not s.stops)
  cleanup()
end

function T.a_charter_runs_empty_to_the_pick_up_then_carries_the_group()
  local m, env = setup({ clock = 6 * 3600 })
  m.uiSpecialsOpen()
  local orders = m.model().specials.orders
  local pick
  for _, o in ipairs(orders) do if o.fits then pick = o break end end
  if not pick then m.uiSpecialSet('given', true) pick = m.model().specials.orders[1] end
  m.uiCharterAccept(pick.i)
  local md = m.model()
  assert(md.specials.active and md.specials.active.state == 'run' and not md.tripActive, 'the empty run: ' .. tostring(md.specials.err))
  m.onUpdate(0.5, 0.5)
  local svc = lastHud(env, 'service')
  assert(svc and svc.stop == pick.from and svc.dist > 0, 'the HUD leads to the pick-up')
  assert(env.gps[#env.gps][1].name == pick.from)
  -- at the pick-up: the group gets on
  local o
  for _, x in ipairs(m.model().specials.orders) do if x.id == pick.id then o = x end end
  local sp = require('earthBusRoutes/specialrun')
  env.pose.lat, env.pose.lon = env.gps[#env.gps][1].lat, env.gps[#env.gps][1].lon
  m.onUpdate(0.5, 0.5)
  assert(m.model().tripActive, 'the trip began at the pick-up')
  assert(drive(m, env))
  local res = m.model().result
  assert(res.special and res.special.kind == 'charter' and res.special.from == pick.from and res.passengers == pick.group)
  assert(res.special.pay <= pick.pay and res.special.pay > 0)
  cleanup()
end

function T.a_charter_too_big_for_the_bus_is_refused_and_cancelling_the_run_ends_it()
  local m, env = setup({ clock = 6 * 3600 })
  package.loaded['earthBusRoutes/world'].vehicleModel = function() return 'cds_sprinter_yura', 'base' end
  m.uiSpecialsOpen()
  local orders = m.model().specials.orders
  local big
  for _, o in ipairs(orders) do if o.group > 20 then big = o end end
  assert(big and not big.fits)
  m.uiCharterAccept(big.i)
  assert(m.model().specials.err == 'small' and not m.model().specials.active)
  m.uiSpecialSet('given', true)
  m.uiCharterAccept(big.i)
  assert(m.model().specials.active and env.replaced[1], 'a bus that fits was given')
  m.uiSpecialCancel()
  assert(not m.model().specials.active)
  cleanup()
end

return T
