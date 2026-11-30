-- Plan 013 A in main.lua: the bus of a running trip is damaged, the dispatcher sends a replacement, the driver walks to it (or gets it
-- in place) and the trip goes on in it. The game, Earth and the data service are stubbed (as in test_shift.lua).
local H = dofile('tests/harness.lua')
local osm = require('earthBusRoutes/osm')
local breakdown = require('earthBusRoutes/breakdown')
local T = {}

local function vehObj(env, id)
  return { getID = function() return id end, jbeam = id == 50 and 'unicycle' or 'citybus', partConfig = 'vehicles/citybus/base.pc',
    queueLuaCommand = function() end }
end

local function setup(o)
  o = o or {}
  H.reset()
  H.earth()
  local env = { pose = { lat = 50.4157, lon = 16.1626, speed = 0 }, toasts = {}, clock = 8 * 3600, hud = {}, ready = true,
    vehId = 7, damage = 0, displays = {}, spawned = {}, removed = {}, walk = o.walk ~= false, visible = true, opts = {} }
  local relation = H.fixture('route_6964117')
  local ds = {
    state = { up = true, features = { path = true, along = true, search = true, stations = true } },
    has = function() return true end,
    update = function() end, reset = function() end, forget = function() end, busy = function() return false end,
    ping = function(cb) cb({}) end,
    nearby = function(lat, lon, cb) cb(H.fixture('nachod_around_slim3'), {}) end,
    stations = function(lat, lon, cb) cb({ elements = {} }, {}) end,
    route = function(id, cb) cb(relation, {}) end,
  }
  local alive = { [7] = true }
  local world = setmetatable({
    pose = function() return { lat = env.pose.lat, lon = env.pose.lon, speed = env.pose.speed } end,
    place = function() return 'Náchod' end, weekday = function() return 2 end, nowSec = function() return env.clock end,
    options = function() return env.opts end, navigate = function() end,
    toast = function(text) env.toasts[#env.toasts + 1] = text end,
    gpsRoute = function() return true end,
    teleport = function() return true end,
    vehicleInfo = function() return { bus = true, name = 'Citybus', id = env.vehId } end,
    vehicle = function() return env.vehId and vehObj(env, env.vehId) or nil end,
    vehicleId = function() return env.vehId end,
    vehicleById = function(id) return alive[id] and vehObj(env, id) or nil end,
    vehicleExists = function(id) return alive[id] == true end,
    vehicleHealth = function(id) return id == 7 and { damage = env.damage, upZ = 1 } or { damage = 0, upZ = 1 } end,
    vehicleLatLon = function() return env.pose.lat, env.pose.lon end,
    vehicleConfig = function(veh) return veh.partConfig end,
    busConfigs = function() return {} end,
    walkAvailable = function() return env.walk end,
    spawnParkedBus = function(model, config, lat, lon) env.spawned[#env.spawned + 1] = { model = model, config = config, lat = lat, lon = lon }
      alive[99] = true return 99 end,
    startWalking = function(lat, lon, la, lo, keep) env.keep = keep env.vehId = 50 alive[50] = true return true end,
    replaceBus = function(model, config) alive[7] = nil alive[77] = true env.vehId = 77 env.replaced = { model, config } return vehObj(env, 77) end,
    removeVehicle = function(id) alive[id] = nil env.removed[#env.removed + 1] = id return true end,
    fleetPos = function(id) return 1, 2, 3 end,
    fleetVisibleToPlayer = function() return env.visible end,
    busDisplay = function(veh, route, stops) env.displays[#env.displays + 1] = veh and veh:getID() end,
    clockSet = function(sec) env.clockSet = sec end,
  }, { __index = function() return function() end end })
  package.loaded['earthBusRoutes/datasvc'] = ds
  package.loaded['earthBusRoutes/world'] = world
  for _, k in ipairs({ 'shiftrun', 'dutyrun', 'breakrun' }) do package.loaded['earthBusRoutes/' .. k] = nil end
  _G.jsonReadFile = function() error('no file') end
  _G.jsonWriteFile = function() return true end
  _G.guihooks = { trigger = function(name, data) if name == 'EarthBusRoutesHud' then env.hud[#env.hud + 1] = data end end }
  _G.beamngEarth_api.ready = function() return env.ready end
  local m = H.load('mod/lua/ge/extensions/earthBusRoutes/main.lua')
  m.onExtensionLoaded()
  m.onBeamNGEarthWorldReady()
  local r = osm.parseRoute(relation)
  -- a trip from the first stop of the first line
  m.uiOpen()
  for _, st in ipairs(m.model().stations) do if st.lineCount > 0 then m.uiSelectStation(st.id) break end end
  m.uiSelectRoute(m.model().lines[1].variants[1].id)
  env.pose.lat, env.pose.lon = r.stops[1].lat, r.stops[1].lon
  m.uiSetStartMode('first')
  m.uiStart()
  assert(m.model().tripActive, 'the trip began')
  return m, env, r, alive
end

local function cleanup()
  for _, k in ipairs({ 'datasvc', 'world', 'shiftrun', 'dutyrun', 'breakrun' }) do package.loaded['earthBusRoutes/' .. k] = nil end
  pcall(function() require('earthBusRoutes/careersvc').reset() end)
  _G.jsonReadFile, _G.jsonWriteFile = nil, nil
end

local function lastHud(env) return env.hud[#env.hud] or {} end
local function frames(m, n) for _ = 1, n do m.onUpdate(0.5, 0.5) end end
local function noteSeen(env, text)
  for _, h in ipairs(env.hud) do for _, n in ipairs(h.notes or {}) do if n.text == text then return n end end end
end

function T.a_crash_brings_a_replacement_the_driver_walks_to_and_the_trip_goes_on_in_it()
  local m, env, r = setup()
  frames(m, 2)
  env.damage = breakdown.CRASH_J + 5000
  frames(m, 1)
  local h = lastHud(env)
  assert(h.breakdown and h.breakdown.state == 'damaged', 'the HUD says the bus is damaged')
  frames(m, 11)                                    -- standing: the dispatcher is called by itself
  assert(lastHud(env).breakdown.state == 'called', tostring(lastHud(env).breakdown and lastHud(env).breakdown.state))
  local clock0 = lastHud(env).clock
  frames(m, 44)                                     -- twenty seconds and the replacement is here
  assert(#env.spawned == 1 and env.spawned[1].model == 'citybus' and env.spawned[1].config == 'vehicles/citybus/base.pc',
    'the same bus, since the catalogue cannot tell')
  assert(env.keep == 7, 'the broken bus stays while the driver walks')
  assert(env.vehId == 50)
  m.onVehicleSwitched(7, 50, 0)
  assert(m.model().tripActive, 'walking to the replacement does not end the trip')
  frames(m, 4)
  h = lastHud(env)
  assert(h.breakdown and h.breakdown.state == 'walk' and h.breakdown.no, 'the HUD leads to the new bus')
  assert(h.clock >= clock0 + breakdown.WAIT_MIN_S - 30, 'the wait was wound forward')
  env.vehId = 99
  m.onVehicleSwitched(50, 99, 0)
  frames(m, 2)
  assert(m.model().tripActive, 'the trip goes on')
  h = lastHud(env)
  assert(not h.breakdown, 'over')
  assert(env.displays[#env.displays] == 99, 'the new bus shows the line')
  assert(noteSeen(env, 'Bus damaged: replaced'), 'the penalty note')
  -- the broken bus goes once out of sight
  env.visible = true
  frames(m, 4)
  assert(#env.removed == 0, 'not while seen')
  env.visible = false
  frames(m, 4)
  assert(env.removed[1] == 7, 'then removed')
  -- and another vehicle still ends the trip
  env.vehId = 123
  m.onVehicleSwitched(99, 123, 0)
  assert(not m.model().tripActive)
  cleanup()
end

function T.without_walking_the_broken_bus_becomes_the_replacement_where_it_stands()
  local m, env = setup({ walk = false })
  frames(m, 2)
  env.damage = breakdown.CRASH_J * 2
  local before = #env.toasts
  frames(m, 60)
  assert(env.replaced and env.vehId == 77, 'replaced in place')
  m.onVehicleSwitched(7, 77, 0)
  frames(m, 2)
  assert(m.model().tripActive, "the trip goes on in the new bus: " .. table.concat(env.toasts, "|") .. " / " .. table.concat(H.logs, " / "))
  assert(#env.toasts > before)
  assert(env.displays[#env.displays] == 77)
  cleanup()
end

function T.the_call_button_and_a_replacement_that_vanished()
  local m, env, _, alive = setup()
  frames(m, 2)
  env.damage = breakdown.CRASH_J * 2
  env.pose.speed = 5                               -- still rolling: only the button calls
  frames(m, 3)
  assert(lastHud(env).breakdown.state == 'damaged')
  m.uiBreakdownCall()
  frames(m, 1)
  assert(lastHud(env).breakdown.state == 'called')
  env.pose.speed = 0
  frames(m, 50)
  assert(env.vehId == 50)
  alive[99] = nil                                   -- somebody deleted the new bus
  frames(m, 2)
  assert(not m.model().tripActive, 'nothing to change to: the trip ends')
  cleanup()
end

return T
