-- Plan 013 A: a bus that breaks down and the replacement bus (breakdown.lua, pure), and the vehicle-side fault (busfault.lua core).
local H = dofile('tests/harness.lua')
local osm = require('earthBusRoutes/osm')
local geo = require('earthBusRoutes/geomath')
local sched = require('earthBusRoutes/schedule')
local trip = require('earthBusRoutes/trip')
local breakdown = require('earthBusRoutes/breakdown')
local T = {}

local function route() return assert(osm.parseRoute(H.fixture('route_6964117'))) end

local function newTrip(o)
  o = o or {}
  local r = route()
  local trips = sched.generate(r, 2)
  local start = o.startIndex or 1
  local d = sched.departures(trips, start, (o.at or 8) * 3600, 1)[1]
  local opts = { density = 'low', timeScale = o.timeScale }
  for k, v in pairs(o.opts or {}) do opts[k] = v end
  local t = trip.new({ route = r, trips = trips, entry = { trip = d.trip, at = d.at }, startIndex = start, day = 2,
    clock = sched.scheduled(d.trip, start), opts = opts })
  t.dispatch.events = {}
  t.fares.insp = nil
  return t, r
end

-- the trip and the breakdown fed with a simulated bus
local Sim = {}
Sim.__index = Sim
local function sim(t) return setmetatable({ t = t, r = t.route, along = t.route.stops[t.startIndex].along or 0, acts = {} }, Sim) end
function Sim:frame(speed, health)
  local lat, lon = geo.pointAt(self.r.path, self.r.cum, self.along)
  self.along = self.along + speed * 0.1
  trip.update(self.t, 0.1, { lat = lat, lon = lon, speed = speed, doorsOpen = false, aLong = 0, aLat = 0 })
  local h = health or {}
  local a = breakdown.step(self.t, 0.1, { speed = speed, damage = h.damage or 0, upZ = h.upZ or 1, throttle = h.throttle, doorsOpen = false })
  if a then self.acts[#self.acts + 1] = a end
  return a
end
function Sim:run(secs, speed, health) for _ = 1, math.floor(secs * 10 + 0.5) do self:frame(speed or 0, health) end end
function Sim:has(a) for _, x in ipairs(self.acts) do if x == a then return true end end return false end

local function notes(t)
  local out = {}
  for _, n in ipairs(t.score.notes) do out[#out + 1] = n.text end
  return table.concat(out, '|')
end

-- ---- planning ---------------------------------------------------------------------------------------------------------------------------

function T.a_fault_is_rare_drawn_from_a_seed_and_comes_between_two_stops_with_stops_still_ahead()
  local r = route()
  local n = 0
  for seed = 1, 1000 do
    local o = { route = r, startIndex = 1, clock0 = seed * 37, tripId = seed }
    local a, b = breakdown.plan(o), breakdown.plan(o)
    assert((a == nil) == (b == nil))
    if a then
      n = n + 1
      assert(a.stop == b.stop and a.at == b.at and a.kind == b.kind, 'the same seed, the same fault')
      assert(a.stop >= 1 and a.stop <= #r.stops - breakdown.MIN_LEFT - 1, 'stops still ahead: ' .. a.stop)
      assert(a.kind == 'engine' or a.kind == 'tyre')
      local gap = r.stops[a.stop + 1].along - r.stops[a.stop].along
      assert(a.at >= 30 and a.at <= math.max(30, 0.6 * gap) + 1e-6, 'before the next stop')
    end
  end
  assert(n > 25 and n < 90, 'about one trip in twenty: ' .. n)
  assert(breakdown.plan({ route = r, startIndex = #r.stops - 2, clock0 = 1 }) == nil, 'not near the end')
end

function T.with_the_events_off_nothing_breaks_down()
  local t = newTrip({ opts = { events = false } })
  local s = sim(t)
  s:run(5, 0, { damage = 1e9 })
  assert(#s.acts == 0 and t.breakdown.plan == nil)
end

-- ---- the fault ---------------------------------------------------------------------------------------------------------------------------

function T.the_fault_fires_on_the_way_then_standing_calls_the_dispatcher_and_the_bus_comes_after_twenty_seconds_at_most()
  local t, r = newTrip()
  breakdown.start(t)
  t.breakdown.plan = { stop = 2, at = 100, kind = 'engine' }
  local s = sim(t)
  s:run(2)
  while t.idx <= 2 do
    local target = r.stops[t.idx].along
    while s.along < target do s:frame(9) end
    s:run(6) s:run(2, 6)
  end
  assert(not s:has('fault'), 'not before leaving stop 2')
  local from = r.stops[2].along
  while s.along < from + 120 do s:frame(9) end
  assert(s:has('fault') and t.breakdown.state == 'fault' and t.breakdown.kind == 'engine', 'the fault came 100 m after stop 2')
  assert(breakdown.hud(t).state == 'fault')
  s:run(2, 3)
  assert(t.breakdown.state == 'fault', 'still driving: not called')
  s:run(5.2)
  assert(s:has('called') and t.breakdown.state == 'called', 'standing five seconds calls the dispatcher')
  local b = t.breakdown
  assert(b.wait >= breakdown.WAIT_MIN_S and b.wait <= breakdown.WAIT_MAX_S and b.real == breakdown.REAL_MAX_S)
  assert(b.due == t.clock - 0.1 + b.wait or math.abs(b.due - (t.clock + b.wait)) < 1, 'due at the clock of the call plus the wait')
  s:run(19.5)
  assert(not s:has('arrive'), 'not yet')
  s:run(1)
  assert(s:has('arrive'), 'after twenty seconds')
  local clock = t.clock
  breakdown.arrived(t)
  assert(t.breakdown.state == 'walk' and math.abs(t.clock - b.due) < 1e-6 and t.clock > clock + 400, 'the wait was wound forward')
  local onboard = #t.onboard
  breakdown.idle(t, 30)
  assert(math.abs(t.clock - b.due - 30) < 1e-6, 'the clock goes on while the driver walks')
  breakdown.resumed(t)
  assert(t.breakdown.state == 'ok' and t.breakdown.count == 1 and #t.onboard == onboard, 'the passengers came along')
  local last = t.score.notes[#t.score.notes]
  assert(last.text == 'Bus broke down: replaced' and last.points == 0, 'a fault is nobody\'s fault')
  assert(not t.score.adj or t.score.adj.service == 0)
end

function T.the_call_button_calls_at_once_and_a_bus_still_moving_is_met_when_it_stops()
  local t = newTrip({ timeScale = 4 })
  breakdown.start(t)
  local s = sim(t)
  s:run(1)
  assert(not breakdown.ask(t), 'nothing to call for')
  t.breakdown.state, t.breakdown.cause, t.breakdown.kind = 'fault', 'fault', 'tyre'
  assert(breakdown.ask(t))
  s:frame(8)
  assert(t.breakdown.state == 'called', 'called at once, even moving')
  assert(math.abs(t.breakdown.real - math.min(breakdown.REAL_MAX_S, t.breakdown.wait / 4)) < 1e-9, 'a faster clock: a shorter real wait')
  s:run(25, 8)
  assert(not s:has('arrive') and breakdown.hud(t).ready, 'ready, but the bus does not stop')
  s:run(2.5)
  assert(s:has('arrive'))
end

function T.a_fault_the_bus_could_not_take_is_as_if_it_never_happened()
  local t = newTrip()
  breakdown.start(t)
  t.breakdown.state, t.breakdown.cause, t.breakdown.kind = 'fault', 'fault', 'engine'
  breakdown.cancelFault(t)
  assert(t.breakdown.state == 'ok' and breakdown.hud(t) == nil)
  breakdown.failed(t)
  local s = sim(t)
  s:run(3, 0, { damage = 1e9 })
  assert(#s.acts == 0, 'failed: the trip goes on as it is')
end

-- ---- damage ------------------------------------------------------------------------------------------------------------------------------

function T.a_bad_crash_is_noticed_from_the_damage_since_the_trip_began_and_costs_points()
  local t = newTrip()
  local s = sim(t)
  s:run(1, 0, { damage = 50000 })              -- (damaged before the trip: not counted)
  s:run(1, 0, { damage = 50000 + breakdown.CRASH_J - 1000 })
  assert(t.breakdown.state == 'ok', 'a knock is not a breakdown')
  s:frame(0, { damage = 50000 + breakdown.CRASH_J + 10 })
  assert(t.breakdown.state == 'damaged' and t.breakdown.why == 'crash' and breakdown.hud(t).state == 'damaged')
  s:run(5.2)
  assert(t.breakdown.state == 'called')
  breakdown.arrived(t)
  breakdown.resumed(t)
  local last = t.score.notes[#t.score.notes]
  assert(last.text == 'Bus damaged: replaced' and last.points == -15, 'the driver\'s crash: ' .. tostring(last.points))
  -- the new bus starts from its own damage
  s:run(1, 0, { damage = 0 })
  assert(t.breakdown.state == 'ok')
end

function T.a_reset_of_the_bus_starts_the_damage_count_again()
  local t = newTrip()
  local s = sim(t)
  s:run(1, 0, { damage = 90000 })
  s:run(1, 0, { damage = 0 })                   -- the player reset the bus
  s:run(1, 0, { damage = breakdown.CRASH_J - 10 })
  assert(t.breakdown.state == 'ok')
end

function T.a_bus_on_its_side_or_stuck_with_the_throttle_down_is_damaged()
  local t = newTrip()
  local s = sim(t)
  s:run(2.5, 0, { upZ = 0.1 })
  assert(t.breakdown.state == 'ok', 'not yet')
  s:run(1, 0, { upZ = 0.1 })
  assert(t.breakdown.state == 'damaged' and t.breakdown.why == 'flipped')
  local u = newTrip()
  local s2 = sim(u)
  s2:run(2) s2:run(2, 6)                        -- left the first stop
  assert(u.phase == 'approach')
  s2:run(14, 0, { throttle = 1 })
  assert(u.breakdown.state == 'ok', 'not yet')
  s2:run(2, 0, { throttle = 1 })
  assert(u.breakdown.state == 'damaged' and u.breakdown.why == 'stuck')
end

function T.at_most_two_replacements_in_a_trip()
  local t = newTrip()
  local s = sim(t)
  for _ = 1, 2 do
    s:run(0.2, 0, { damage = 0 })
    s:frame(0, { damage = 1e7 })
    assert(t.breakdown.state == 'damaged')
    breakdown.call(t) breakdown.arrived(t) breakdown.resumed(t)
  end
  s:run(0.2, 0, { damage = 0 })
  s:run(1, 0, { damage = 1e7 })
  assert(t.breakdown.state == 'ok' and t.breakdown.count == 2)
end

-- ---- where the new bus stands --------------------------------------------------------------------------------------------------------------

function T.the_new_bus_stands_ahead_in_the_lane_or_in_the_bay_of_a_near_stop_and_the_driver_gets_out_beside_the_old_one()
  local t, r = newTrip()
  local s = sim(t)
  s:run(2) s:run(2, 6)
  local mid = (r.stops[2].along + r.stops[1].along) / 2
  while s.along < mid do s:frame(9) end
  s:run(1)
  assert(t.phase == 'approach' and r.stops[2].along - t.along > breakdown.NEAR_STOP_M, 'between two stops')
  local lat, lon = geo.pointAt(r.path, r.cum, t.along)
  local sp = assert(breakdown.spot(t, lat, lon))
  local ahead = geo.dist(sp.bus.lat, sp.bus.lon, lat, lon)
  assert(ahead > 20 and ahead < 40, 'about 30 m ahead: ' .. ahead)
  local w = geo.dist(sp.walker.lat, sp.walker.lon, lat, lon)
  assert(math.abs(w - breakdown.WALK_SIDE_M) < 0.5, 'beside the old bus: ' .. w)
  assert(sp.walker.lookLat == sp.bus.lat and sp.bus.aheadLat)
  -- near the next stop: its bay
  while s.along < r.stops[2].along - 50 do s:frame(9) end
  s:run(1)
  local sp2 = assert(breakdown.spot(t, geo.pointAt(r.path, r.cum, t.along)))
  local bay = geo.dist(sp2.bus.lat, sp2.bus.lon, r.stops[2].lat, r.stops[2].lon)
  assert(bay < 40, 'in the bay of the next stop: ' .. bay)
end

-- ---- the vehicle-side fault (busfault.lua core, with a fake bus) ----------------------------------------------------------------------------

local BF = H.load('mod/lua/vehicle/extensions/earthBusRoutes/busfault.lua')

local function fakeBus()
  local limiter = {}
  local eng = { type = 'combustionEngine', outputTorqueState = 1, maxAV = 300, isTempRevLimiterActive = false,
    setTempRevLimiter = function(self, av) self.isTempRevLimiterActive = true self.tempRevLimiterAV = av limiter[#limiter + 1] = av end,
    resetTempRevLimiter = function(self) self.isTempRevLimiterActive = false self.tempRevLimiterAV = nil end }
  local pressure = { front = 800000, rear = 800000 }
  local wheels = { { name = 'FL', pressureGroup = 'front', y = -4 }, { name = 'RR', pressureGroup = 'rear', y = 3 }, { name = 'X', y = 5 } }
  local sounds = {}
  local env = {
    devices = function() return { mainEngine = eng, gearbox = { type = 'manualGearbox' } } end,
    wheels = function() return wheels end,
    wheelBack = function(w) return w.y end,
    hasAir = function(w) return pressure[w.pressureGroup] ~= nil end,
    pressure = function(w) return pressure[w.pressureGroup] end,
    setPressure = function(w, p) pressure[w.pressureGroup] = p end,
    punctureSound = function(w, on) sounds[#sounds + 1] = on end,
  }
  return env, eng, wheels, pressure, sounds
end

function T.the_engine_fault_is_limp_mode_and_clearing_it_gives_the_engine_back_as_it_was()
  local env, eng = fakeBus()
  local st = BF.core.new(env)
  assert(BF.core.fault(st, 'engine'))
  assert(eng.outputTorqueState == BF.LIMP_TORQUE and eng.isTempRevLimiterActive and math.abs(eng.tempRevLimiterAV - 300 * BF.LIMP_RPM) < 1e-9)
  eng.outputTorqueState, eng.isTempRevLimiterActive = 1, false   -- the player reset the bus
  BF.core.onReset(st)
  assert(eng.outputTorqueState == BF.LIMP_TORQUE, 'a reset does not mend the fault')
  BF.core.clear(st)
  assert(eng.outputTorqueState == 1 and not eng.isTempRevLimiterActive, 'given back')
  -- an engine the game had already cut keeps its own state
  local env2, eng2 = fakeBus()
  eng2.outputTorqueState = 0.2
  local st2 = BF.core.new(env2)
  BF.core.fault(st2, 'engine')
  assert(eng2.outputTorqueState == 0.2)
  BF.core.clear(st2)
  assert(eng2.outputTorqueState == 0.2)
end

function T.the_tyre_fault_is_the_games_own_slow_puncture_of_a_rear_tyre()
  local env, _, wheels, pressure, sounds = fakeBus()
  local st = BF.core.new(env)
  assert(BF.core.fault(st, 'tyre'))
  local rr = wheels[2]
  assert(rr.isPunctured and rr.punctureLeakRate == BF.LEAK_PA_S and not wheels[1].isPunctured, 'the rear one, the one with air')
  assert(sounds[1] == true)
  pressure.rear = 300000
  BF.core.clear(st)
  assert(not rr.isPunctured and pressure.rear == 800000 and sounds[2] == false, 'pumped back')
  assert(not BF.core.fault(BF.core.new(env), 'brakes'), 'an unknown fault: none')
end

return T
