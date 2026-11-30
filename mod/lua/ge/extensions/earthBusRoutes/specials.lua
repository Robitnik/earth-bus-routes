-- Special trips (plan 014): a sightseeing tour with a guide (tour.lua), a school run (school.lua), a charter (charter.lua). What the
-- three share, pure (the tests run it): the score's weights, the fixed group a trip carries instead of the passenger model, the
-- timetable of a route made for one trip, the bus a job needs and the pay. specialrun.lua runs the jobs in the game.
local schedule = require('earthBusRoutes/schedule')
local demand = require('earthBusRoutes/demand')
local fleetcat = require('earthBusRoutes/fleetcat')
local M = {}

M.KINDS = { 'tour', 'school', 'charter' }
-- how a trip of each kind is scored (scoring.lua, 1000 points in all): tourists mind the ride, a school run the time and safety
M.WEIGHTS = {
  tour = { punctuality = 250, service = 200, comfort = 350, safety = 200 },
  school = { punctuality = 400, service = 150, comfort = 150, safety = 300 },
  charter = { punctuality = 300, service = 200, comfort = 300, safety = 200 },
}
-- the classes of bus a job takes, the best first (fleetcat.CLASSES): a tour wants a coach, a school run a bus not too big for the
-- village roads, a charter the smallest that carries the group
M.CLASSES = {
  tour = { 'coach', 'regional', 'midi', 'city', 'mini', 'artic' },
  school = { 'midi', 'regional', 'city', 'mini', 'artic', 'coach' },
  charter = { 'mini', 'midi', 'coach', 'regional', 'city', 'artic' },
}
M.DWELL_S = 20             -- a stop where nobody of the group gets on or off
M.SETTLE_S = 60            -- at the first stop: after the group is on, a minute to sit down
-- the pay of a job (career credits; a trip of a line earns about 12 an hour plus its fares, career.lua)
M.PAY = {
  tour = { base = 20, perHour = 25, perHead = 0.4, perKm = 0 },
  school = { base = 15, perHour = 0, perHead = 0.3, perKm = 1.5 },
  charter = { base = 25, perHour = 0, perHead = 0.6, perKm = 2.5 },
}
M.LATE_GRACE_S = 120       -- this late is on time
M.LATE_PER_MIN = 0.04      -- each minute late after that takes this share of the pay ...
M.LATE_FLOOR = 0.4         -- ... down to this
M.ROUGH_SHARE = 0.4        -- a rough ride (comfort 0) takes this share of the pay

local floor = math.floor
local function clamp(x, a, b) return math.max(a, math.min(b, x)) end

-- ---- the bus ------------------------------------------------------------------------------------------------------------

-- The catalogue's entry (fleetcat.build) of a vehicle: its model and configuration, else the first of its model; nil: not a bus the
-- catalogue knows (the player's car, a bus without a Body Style)
function M.findBus(cat, model, config)
  if not model then return nil end
  local first
  for _, e in ipairs(cat or {}) do
    if e.model == model then
      if config and e.config == config then return e end
      first = first or e
    end
  end
  return first
end

-- does a group of `need` fit the bus? (nil: a bus the catalogue does not know: the player's word for it)
function M.fits(entry, need) return entry == nil or (entry.capacity or 0) >= (need or 0) end

-- The bus a job of `kind` for `need` people is given (as a duty gives one, plan 010): the first class of M.CLASSES[kind] that carries
-- them and the garage has, a bus of it picked as fleetcat.pick does (the player's mods weigh more); the biggest there is when none
-- carries them. rand() in [0, 1). Returns the catalogue entry or nil (no bus installed).
function M.pickBus(cat, kind, need, rand, cc)
  local order = M.CLASSES[kind] or M.CLASSES.charter
  for _, cls in ipairs(order) do
    local def = fleetcat.CLASSES[cls]
    if def and def.capacity >= (need or 0) then
      local e = fleetcat.pick(cat, cls, 'any', rand, cc)
      if e then return e end
    end
  end
  local best
  for _, e in ipairs(cat or {}) do if not best or e.capacity > best.capacity then best = e end end
  return best
end

-- ---- the group ----------------------------------------------------------------------------------------------------------

-- A fixed group (trip.lua's t.group) instead of the passenger model: board[i] people get on at stop i, the k-th of them gets off at
-- destOf(i, k) (dest[i]: one stop for all, or a list, one per person); visit[i] = seconds they look round at stop i (they all get
-- off, the clock moves on, they get on again); due[i] = the clock (s) the bus must be at stop i by, else dueNote and duePenalty.
function M.group(spec)
  local g = { board = spec.board or {}, dest = spec.dest or {}, visit = spec.visit, due = spec.due, dueNote = spec.dueNote,
    duePenalty = spec.duePenalty, size = spec.size, last = spec.last }
  function g.destOf(i, k)
    local d = g.dest[i]
    if type(d) == 'table' then return d[k] or d[#d] or g.last end
    return d or g.last
  end
  return g
end

-- how many of the group get off at each stop of a route of n stops: { [i] = n }
function M.alighting(g, n)
  local off = {}
  for i = 1, n do
    for k = 1, (g.board[i] or 0) do
      local j = g.destOf(i, k) or n
      off[j] = (off[j] or 0) + 1
    end
  end
  return off
end

-- ---- the timetable of one trip -----------------------------------------------------------------------------------------------

-- The timetable of a route made for one trip that leaves its first stop at startSec: schedule.runTimes' road times, the stand at each
-- stop as long as the group's getting on and off takes (a visit: off, the visit, on again). -> { id = 1, start, arr, dep }
function M.timetable(route, startSec, g, kind)
  local n = #route.stops
  local arr0, dep0 = schedule.runTimes(route, kind or 'regional', startSec)
  local board = g and g.board or {}
  local off = g and M.alighting(g, n) or {}
  local arr, dep = { 0 }, {}
  dep[1] = math.max(dep0[1] or M.DWELL_S, demand.dwellTime(0, board[1] or 0) + M.SETTLE_S)
  for i = 2, n do
    local leg = math.max(0, (arr0[i] or 0) - (dep0[i - 1] or 0))
    arr[i] = dep[i - 1] + leg
    local visit = g and g.visit and g.visit[i]
    local stand
    if visit then stand = (off[i] or 0) * demand.ALIGHT_S + visit + (board[i] or 0) * demand.BOARD_S
    else stand = math.max(M.DWELL_S, demand.dwellTime(off[i] or 0, board[i] or 0)) end
    dep[i] = (i == n) and arr[i] or (arr[i] + stand)
  end
  for i = 1, n do arr[i], dep[i] = floor(arr[i] + 0.5), floor(dep[i] + 0.5) end
  return { id = 1, start = floor(startSec + 0.5), arr = arr, dep = dep }
end

-- ---- the pay ---------------------------------------------------------------------------------------------------------------------

-- What a job of `kind` pays when it is done well: { km, people, hours }
function M.basePay(kind, info)
  local p = M.PAY[kind] or M.PAY.charter
  info = info or {}
  return floor(p.base + p.perHour * (info.hours or 0) + p.perHead * (info.people or 0) + p.perKm * (info.km or 0) + 0.5)
end

-- The pay of a done job: lateness (s) and the comfort of the ride (0..1) take their shares.
-- -> { pay, base, lateMin, latePct, comfortPct }
function M.settle(base, lateSec, comfort)
  local lateMin = math.max(0, (lateSec or 0) - M.LATE_GRACE_S) / 60
  local lateK = clamp(1 - M.LATE_PER_MIN * lateMin, M.LATE_FLOOR, 1)
  local comfortK = 1 - M.ROUGH_SHARE * (1 - clamp(comfort or 1, 0, 1))
  return { pay = floor(base * lateK * comfortK + 0.5), base = base, lateMin = floor(lateMin + 0.5),
    latePct = floor((1 - lateK) * 100 + 0.5), comfortPct = floor((1 - comfortK) * 100 + 0.5) }
end

-- the seed of a day and a place (the same jobs all day round the same ~5 km)
function M.seed(dayKey, lat, lon, ...)
  return demand.hashSeed(dayKey or 0, floor((lat or 0) * 20 + 0.5), floor((lon or 0) * 20 + 0.5), ...)
end

function M.clockLabel(sec)
  sec = floor((sec or 0) % 86400)
  return ('%02d:%02d'):format(floor(sec / 3600), floor(sec % 3600 / 60))
end

return M
