-- A school run (plan 014), pure: in the morning of a weekday the children of the villages round a school wait at their stops and must
-- be at school before the bell; in the early afternoon they go home the same way back. Which school (one of the nearest, the same
-- all day), which villages (2-5 on one side of it, the farthest first), how many children at each stop (fixed for the day), the
-- timetable to the bell. specialrun.lua asks the data service for the schools (/v1/pois), the towns (/v1/towns) and the stops
-- (/v1/mapstops) and runs the trip.
local geo = require('earthBusRoutes/geomath')
local demand = require('earthBusRoutes/demand')
local specials = require('earthBusRoutes/specials')
local M = {}

M.MORNING = { 6 * 3600 + 30 * 60, 7 * 3600 + 45 * 60 }     -- the run to school is offered then ...
M.AFTERNOON = { 14 * 3600, 15 * 3600 }                     -- ... and the way home then (weekdays only)
M.BELL = 7 * 3600 + 55 * 60
M.ARRIVE_BEFORE_S = 600     -- the timetable has the bus at the school this long before the bell
M.LATE_PENALTY = 0.25       -- after the bell: this share of the service part (a note "Late for school")
M.HOME_AT = { 10, 40 }      -- the way home leaves at these minutes of the hour
M.MORNING_DEFAULT = 7 * 3600 + 5 * 60    -- "plan the morning run" outside its window: it leaves about then (the clock moves)
M.AFTERNOON_DEFAULT = 14 * 3600 + 10 * 60
M.SCHOOLS_NEAR = 4          -- the school of the day is one of this many nearest
M.SCHOOL_MAX_M = 12000
M.VILLAGE_MIN_M, M.VILLAGE_MAX_M = 2000, 14000
M.SAME_TOWN_M = 1800        -- a place this near the school is the school's own town
M.CORRIDOR_DEG = 60         -- the villages of a run lie within this angle of the farthest one, seen from the school
M.SPREAD_M = 1200           -- two villages of a run are at least this far apart
M.COUNT = { 2, 5 }
M.STOP_NEAR_M = 800         -- a village's stop: the nearest one this near its centre (else the centre on the road)
M.SCHOOL_STOP_M = 350
M.KIDS = { 2, 28 }

local function d(a, b) return geo.dist(a.lat, a.lon, b.lat, b.lon) end

-- 'morning' | 'afternoon' | nil for a clock (s) on weekday `day` (1 Monday .. 7 Sunday)
function M.window(sec, day)
  if (day or 1) >= 6 then return nil end
  sec = (sec or 0) % 86400
  if sec >= M.MORNING[1] and sec <= M.MORNING[2] then return 'morning' end
  if sec >= M.AFTERNOON[1] and sec <= M.AFTERNOON[2] then return 'afternoon' end
  return nil
end

-- The school of the day: one of the nearest (the same all day: `rand` is seeded with the day and the place)
function M.pickSchool(schools, lat, lon, rand)
  local near = {}
  for _, s in ipairs(schools or {}) do
    if s.lat and s.lon and s.name and s.name ~= '' then
      local dist = geo.dist(lat, lon, s.lat, s.lon)
      if dist <= M.SCHOOL_MAX_M then near[#near + 1] = { s = s, d = dist } end
    end
  end
  table.sort(near, function(a, b) if a.d ~= b.d then return a.d < b.d end return tostring(a.s.id) < tostring(b.s.id) end)
  if #near == 0 then return nil end
  local k = math.min(#near, M.SCHOOLS_NEAR)
  return near[1 + math.floor(rand() * k) % k].s
end

local function angle(a, b) return math.abs((a - b + 540) % 360 - 180) end

-- The villages of the run, the farthest first: { { name, lat, lon, pop } }. towns = /v1/towns' places (kind, population).
function M.villages(school, towns, rand)
  local cands = {}
  for _, p in ipairs(towns or {}) do
    if p.lat and p.lon and p.name then
      local dist = d(school, p)
      if dist >= math.max(M.VILLAGE_MIN_M, M.SAME_TOWN_M) and dist <= M.VILLAGE_MAX_M and p.kind ~= 'city' then
        cands[#cands + 1] = { name = p.name, lat = p.lat, lon = p.lon, pop = tonumber(p.population) or 0, d = dist,
          b = geo.bearing(school.lat, school.lon, p.lat, p.lon) }
      end
    end
  end
  if #cands == 0 then return {} end
  table.sort(cands, function(a, b) if a.d ~= b.d then return a.d > b.d end return a.name < b.name end)
  -- the farthest: one of the three farthest (the day decides); the rest on its side of the school, nearer, spread
  local k = math.min(3, #cands)
  local far = cands[1 + math.floor(rand() * k) % k]
  local out = { far }
  for _, c in ipairs(cands) do
    if #out >= M.COUNT[2] then break end
    if c ~= far and c.d < far.d and angle(c.b, far.b) <= M.CORRIDOR_DEG then
      local ok = true
      for _, x in ipairs(out) do if d(c, x) < M.SPREAD_M then ok = false break end end
      if ok then out[#out + 1] = c end
    end
  end
  table.sort(out, function(a, b) return a.d > b.d end)
  return out
end

-- The stop of a place: the nearest of `stops` (/v1/mapstops) within maxM, named as it is; else the place itself
function M.stopFor(place, stops, maxM)
  local best, bd
  for _, s in ipairs(stops or {}) do
    if s.lat and s.lon and s.name and s.name ~= '' then
      local dist = d(place, s)
      if dist <= maxM and (not bd or dist < bd) then best, bd = s, dist end
    end
  end
  if best then return { name = best.name, lat = best.lat, lon = best.lon, station = best.kind == 'station' or nil } end
  return { name = place.name, lat = place.lat, lon = place.lon }
end

-- Children at each village stop: more in a bigger village, fixed for the day; all of them fit `room`
function M.kids(villages, rand, room)
  local out, sum = {}, 0
  for i, v in ipairs(villages) do
    local base = 3 + math.sqrt(math.max(0, v.pop or 0)) / 5
    local n = math.floor(base * (0.7 + 0.6 * rand()) + 0.5)
    out[i] = math.max(M.KIDS[1], math.min(M.KIDS[2], n))
    sum = sum + out[i]
  end
  if room and sum > room then
    local k = room / sum
    sum = 0
    for i = 1, #out do out[i] = math.max(1, math.floor(out[i] * k)) sum = sum + out[i] end
  end
  return out, sum
end

-- The run: { dir, school, stops = { { name, lat, lon, kids } } (the farthest first in the morning, the school last; the other way
-- round in the afternoon), total } or nil, why. stops = the bus stops round the school (/v1/mapstops).
function M.plan(school, towns, stops, rand, room, dir)
  if not school then return nil, 'noschool' end
  local vs = M.villages(school, towns, rand)
  if #vs < M.COUNT[1] then return nil, 'novillages' end
  local counts, total = M.kids(vs, rand, room)
  local list = {}
  for i, v in ipairs(vs) do
    local st = M.stopFor(v, stops, M.STOP_NEAR_M)
    st.kids, st.village = counts[i], v.name
    list[#list + 1] = st
  end
  local sch = M.stopFor(school, stops, M.SCHOOL_STOP_M)
  sch.name, sch.kids, sch.school = school.name, total, true
  local out = {}
  if dir == 'afternoon' then
    out[1] = sch
    for i = #list, 1, -1 do out[#out + 1] = list[i] end
  else
    for _, s in ipairs(list) do out[#out + 1] = s end
    out[#out + 1] = sch
  end
  return { dir = dir == 'afternoon' and 'afternoon' or 'morning', school = { name = school.name, lat = school.lat, lon = school.lon },
    stops = out, total = total }
end

-- The group of a run of n stops: to school every child gets on at the village stop and off at the school (late after the bell: a
-- note); home they all get on at the school and off at their own stop
function M.group(p)
  local n = #p.stops
  if p.dir == 'afternoon' then
    local dest = {}
    for i = 2, n do for _ = 1, p.stops[i].kids do dest[#dest + 1] = i end end
    return specials.group({ board = { [1] = p.total }, dest = { [1] = dest }, size = p.total, last = n })
  end
  local board, dest = {}, {}
  for i = 1, n - 1 do board[i], dest[i] = p.stops[i].kids, n end
  return specials.group({ board = board, dest = dest, size = p.total, last = n, due = { [n] = p.bell or M.BELL },
    dueNote = 'Late for school', duePenalty = M.LATE_PENALTY })
end

-- When the run leaves its first stop. Morning: it is at the school ARRIVE_BEFORE_S before the bell (runSec = the timetable's time
-- from the first stop to the school), but not before `now`. Afternoon: the next :10 / :40 at least 5 minutes from now.
function M.departure(p, now, runSec)
  if p.dir == 'afternoon' then
    local h = math.floor(now / 3600)
    for hh = h, h + 2 do
      for _, m in ipairs(M.HOME_AT) do
        local t = hh * 3600 + m * 60
        if t >= now + 300 then return t end
      end
    end
    return now + 300
  end
  local want = (p.bell or M.BELL) - M.ARRIVE_BEFORE_S - (runSec or 0)
  want = math.floor(want / 60) * 60
  return math.max(want, math.floor((now + 120) / 60) * 60)
end

-- The pay of a run (specials.basePay): its km and children
function M.pay(km, kids) return specials.basePay('school', { km = km, people = kids }) end

M.rng = demand.rng
return M
