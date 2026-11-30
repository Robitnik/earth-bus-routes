-- A bus that breaks down and the replacement bus (plan 013 A). Pure logic on the trip (t.breakdown); breakrun.lua does the game's
-- side (the fault in the vehicle, the bus parked ahead, the walk to it). Two causes:
--  * a fault (a dispatcher's event, drawn once per trip from a seed, rare): on the way between two stops the engine goes into limp
--    mode or a rear tyre gets a slow puncture. Nobody's fault: the replacement costs no points (the delay counts as any delay).
--  * damage (the driver's): the bus dissipated more than CRASH_J in crashes since the trip began, lies on its side, or does not move
--    with the throttle pressed (stuck, or its engine is dead). The replacement is a penalty note.
-- Then: the HUD asks the driver to stop at the next stop or a safe place; the dispatcher is called (a HUD button, or by itself once
-- the bus has stood CALL_STAND_S); the replacement comes after WAIT_MIN_S..WAIT_MAX_S of the game's time: the player waits at most
-- REAL_MAX_S, the rest is wound forward. The passengers change with the driver (t.onboard is kept) and the trip goes on from where it
-- was, in the new bus.
-- States: ok -> fault | damaged -> called -> walk -> ok (replaced; the next damage may replace it again, at most MAX_PER_TRIP times)
--         any -> failed (no replacement could be given: the trip goes on in the bus it has).
local demand = require('earthBusRoutes/demand')
local scoring = require('earthBusRoutes/scoring')
local markers = require('earthBusRoutes/markers')
local duty = require('earthBusRoutes/duty')
local geo = require('earthBusRoutes/geomath')
local M = {}

M.CHANCE = 0.05             -- a trip has a fault this rarely (with the dispatcher's events on)
M.MIN_LEFT = 3              -- the fault comes with at least this many stops still ahead
M.AFTER_MIN_M, M.AFTER_MAX_M = 120, 500   -- this far after leaving the stop before it (at most 60 % of the way to the next one)
M.ENGINE_SHARE = 0.65       -- of the faults, this share is the engine (limp mode), the rest a slow puncture
M.CRASH_J = 120000          -- energy (J) the bus's body took in crashes since the trip began (BeamNG's beamstate.damage): badly damaged.
                            -- 120 kJ is a 12 t bus stopped dead from about 16 km/h. Not measured in the game yet.
M.FLIP_UP = 0.35            -- the bus's up vector this near the ground (z) ...
M.FLIP_S = 3                -- ... this long: it lies on its side
M.STUCK_THROTTLE = 0.6      -- the throttle pressed this far ...
M.STUCK_SPEED = 0.5         -- ... and the bus slower than this (m/s) ...
M.STUCK_S = 15              -- ... this long, away from a stop and with the doors shut: stuck (or the engine is dead)
M.STAND_SPEED = 1.0         -- slower than this (m/s) the bus stands
M.CALL_STAND_S = 5          -- a broken bus standing this long calls the dispatcher by itself
M.ARRIVE_STAND_S = 2        -- the replacement is put down once the old bus stands
M.WAIT_MIN_S, M.WAIT_MAX_S = 480, 1200    -- the replacement takes this long to come (the game's time)
M.REAL_MAX_S = 20           -- the player waits at most this long; the rest of the wait is wound forward
M.MAX_PER_TRIP = 2
M.AHEAD_M = 30              -- the replacement stands this far ahead in the lane (behind near the end of the line) ...
M.NEAR_STOP_M = 70          -- ... or in the bay of the next stop when it is this near
M.WALK_SIDE_M = 3.5         -- the driver gets out on the kerb side, this far from the line of the broken bus
M.CRASH_SERVICE = -0.06     -- a replacement after damage: this much of the service part (15 points)

local TEXT = { fault = 'Bus broke down: replaced', crash = 'Bus damaged: replaced' }   -- notes (English; the HUD and the menu translate)
M.TEXT = TEXT

local function offset(lat, lon, bearing, fwd, right)
  local b = math.rad(bearing or 0)
  local e = math.sin(b) * fwd + math.cos(b) * right
  local n = math.cos(b) * fwd - math.sin(b) * right
  return lat + n / 111195, lon + e / (111195 * math.cos(math.rad(lat)))
end

local function scale(t) return tonumber(t.opts and t.opts.timeScale) or 1 end
local function tripId(t) return t.entry and t.entry.trip and t.entry.trip.id or 0 end

-- The fault of a trip, or nil: o = { route, startIndex, clock0, tripId }. { stop = after leaving this stop, at = metres after it, kind }
function M.plan(o)
  local stops = o.route.stops
  local n = #stops
  local from = o.startIndex or 1
  local last = n - M.MIN_LEFT
  if last <= from then return nil end
  local rand = demand.rng(demand.hashSeed(o.clock0 or 0, o.route.id or o.route.ref or '', o.tripId or 0, 'breakdown'))
  if rand() >= M.CHANCE then return nil end
  local stop = from + math.floor(rand() * (last - from))          -- from .. last - 1
  local at = M.AFTER_MIN_M + rand() * (M.AFTER_MAX_M - M.AFTER_MIN_M)
  local a, b = stops[stop].along, stops[stop + 1] and stops[stop + 1].along
  if a and b then at = math.min(at, math.max(30, 0.6 * (b - a))) end
  return { stop = stop, at = at, kind = rand() < M.ENGINE_SHARE and 'engine' or 'tyre' }
end

function M.start(t)
  t.breakdown = { state = 'ok', count = 0, stand = 0, flip = 0, stuck = 0 }
  if t.opts.events ~= false then
    t.breakdown.plan = M.plan({ route = t.route, startIndex = t.startIndex, clock0 = t.clock0, tripId = tripId(t) })
  end
  return t.breakdown
end

-- The dispatcher is called: how long the replacement takes, its number
function M.call(t)
  local b = t.breakdown
  local rand = demand.rng(demand.hashSeed(t.clock0 or 0, t.route.id or t.route.ref or '', tripId(t), 'replacement', b.count))
  b.wait = M.WAIT_MIN_S + math.floor(rand() * (M.WAIT_MAX_S - M.WAIT_MIN_S + 1))
  b.real = math.min(M.REAL_MAX_S, b.wait / scale(t))
  b.left = b.real
  b.due = t.clock + b.wait
  b.no = 1 + math.floor(rand() * 98)
  b.state, b.callAsked, b.stand = 'called', nil, 0
  return 'called'
end

-- Every frame of the trip in its own bus. s = { speed, damage (J, nil: unknown), upZ, throttle (0..1, nil: unknown), doorsOpen }.
-- Returns what the game side has to do now: 'fault' (put the fault in the bus), 'damaged' (tell the driver), 'called', 'arrive'
-- (put the replacement down) or nil.
function M.step(t, dt, s)
  local b = t.breakdown or M.start(t)
  if t.opts.events == false or b.state == 'failed' then return nil end
  local speed = s.speed or 0
  if b.state == 'ok' then
    if s.damage then
      if not b.base or s.damage < b.base then b.base = s.damage end      -- (lower after a reset of the bus: counted from there)
    end
    local p = b.plan
    if p and not p.fired and t.idx > p.stop and t.phase == 'approach' then
      local from = (t.route.stops[p.stop] or {}).along or 0
      if t.idx > p.stop + 1 or (t.along or 0) - from >= p.at then
        p.fired = true
        b.state, b.cause, b.kind, b.stand = 'fault', 'fault', p.kind, 0
        return 'fault'
      end
    end
    if b.count >= M.MAX_PER_TRIP then return nil end
    local why
    if s.damage and b.base and s.damage - b.base >= M.CRASH_J then why = 'crash' end
    if s.upZ then
      b.flip = (s.upZ < M.FLIP_UP) and (b.flip + dt) or 0
      if b.flip >= M.FLIP_S then why = 'flipped' end
    end
    if s.throttle and t.phase ~= 'atStop' and t.phase ~= 'start' and not s.doorsOpen then
      b.stuck = (s.throttle >= M.STUCK_THROTTLE and speed < M.STUCK_SPEED) and (b.stuck + dt) or 0
      if b.stuck >= M.STUCK_S then why = 'stuck' end
    else
      b.stuck = 0
    end
    if why then
      b.state, b.cause, b.why, b.stand = 'damaged', 'crash', why, 0
      return 'damaged'
    end
  elseif b.state == 'fault' or b.state == 'damaged' then
    b.stand = (speed < M.STAND_SPEED) and (b.stand + dt) or 0
    if b.callAsked or b.stand >= M.CALL_STAND_S then return M.call(t) end
  elseif b.state == 'called' then
    b.left = b.left - dt
    b.stand = (speed < M.STAND_SPEED) and (b.stand + dt) or 0
    if b.left <= 0 and b.stand >= M.ARRIVE_STAND_S then return 'arrive' end
  end
  return nil
end

-- The driver pressed "Call the dispatcher": true when there was something to call for
function M.ask(t)
  local b = t.breakdown
  if b and (b.state == 'fault' or b.state == 'damaged') then b.callAsked = true return true end
  return false
end

-- The fault could not be put in the bus (the game said no): as if it never happened
function M.cancelFault(t)
  local b = t.breakdown
  if b and b.state == 'fault' then b.state, b.cause, b.kind = 'ok', nil, nil end
end

-- The replacement is here: the rest of the wait is wound forward (the trip's clock jumps to when it came), the driver changes bus
function M.arrived(t)
  local b = t.breakdown
  if b.due and b.due > t.clock then
    t.elapsed = t.elapsed + (b.due - t.clock) / scale(t)
    t.clock = t.clock0 + t.elapsed * scale(t)
  end
  b.state = 'walk'
end

-- While the driver walks to the new bus the trip stands still; only its clock goes on (the delay counts)
function M.idle(t, dt)
  t.elapsed = t.elapsed + dt
  t.clock = t.clock0 + t.elapsed * scale(t)
end

-- The driver is in the new bus: the trip goes on; the note (and after damage the penalty)
function M.resumed(t)
  local b = t.breakdown
  if b.cause == 'crash' then scoring.adjust(t.score, TEXT.crash, { service = M.CRASH_SERVICE })
  else scoring.adjust(t.score, TEXT.fault, {}) end
  b.count = b.count + 1
  b.state, b.cause, b.kind, b.why, b.base, b.flip, b.stuck, b.stand = 'ok', nil, nil, nil, nil, 0, 0, 0
  b.newId, b.oldId, b.due, b.left, b.wait = nil, nil, nil, nil, nil
end

-- No replacement could be given: the trip goes on in this bus
function M.failed(t)
  local b = t.breakdown
  if b then b.state = 'failed' end
end

-- Where the replacement stands and where the driver gets out. oldLat, oldLon: the broken bus (nil: its place on the line).
-- At a stop, or when the next one is near: in the bay of that stop (moved along when the broken bus stands in it, duty.swapSpot);
-- else AHEAD_M ahead in the lane (behind near the end of the line). The driver: beside the broken bus on the kerb side, looking at
-- the new one. { bus = { lat, lon, aheadLat, aheadLon }, walker = { lat, lon, lookLat, lookLon } } or nil.
function M.spot(t, oldLat, oldLon)
  local route = t.route
  if not (route.path and route.cum and #route.path >= 2) then return nil end
  local along = t.along or 0
  local stop = route.stops[t.idx]
  local bus
  if stop and stop.along then
    local ahead = stop.along - along
    local atStop = t.phase == 'atStop' or t.phase == 'start' or t.inZone
    if atStop or (t.off ~= nil and ahead >= 0 and ahead <= M.NEAR_STOP_M) then bus = duty.swapSpot(route, t.idx, oldLat, oldLon) end
  end
  if not bus then
    local len = route.length or route.cum[#route.cum] or 0
    local a = along + M.AHEAD_M
    if a > len - 5 then a = math.max(0, along - M.AHEAD_M) end
    local z = markers.zone(route, a, nil)
    if not z then return nil end
    local la, lo = z.centre[1], z.centre[2]
    local aLa, aLo = offset(la, lo, z.bearing, 10, 0)
    bus = { lat = la, lon = lo, aheadLat = aLa, aheadLon = aLo, bearing = z.bearing }
  end
  local plat, plon, bearing = geo.pointAt(route.path, route.cum, along)
  local side = (t.rules and t.rules.left) and -1 or 1
  local bl, bo = oldLat or plat, oldLon or plon
  local wl, wo = offset(bl, bo, bearing or 0, 0, side * (markers.LANE_OFFSET_M + M.WALK_SIDE_M))
  if oldLat then wl, wo = offset(bl, bo, bearing or 0, 0, side * M.WALK_SIDE_M) end
  return { bus = bus, walker = { lat = wl, lon = wo, lookLat = bus.lat, lookLon = bus.lon } }
end

-- What the HUD shows: nil, or { state, kind (fault), why (damage), due (clock), ready, no, name }
function M.hud(t)
  local b = t.breakdown
  if not b or b.state == 'ok' or b.state == 'failed' then return nil end
  return { state = b.state, kind = b.kind, why = b.why, due = b.due, ready = b.state == 'called' and (b.left or 1) <= 0 or nil,
    no = b.no, name = b.name }
end

return M
