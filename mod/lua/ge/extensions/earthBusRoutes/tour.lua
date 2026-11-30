-- A sightseeing tour with a guide (plan 014), pure: which sights of the data service's list (/v1/pois: ranked, each with what the
-- guide says) a tour of about one or two hours takes, in which order round from the start and back, where the group gets off to
-- look round, and when the guide speaks. specialrun.lua builds the road (/v1/path) and runs the trip.
local geo = require('earthBusRoutes/geomath')
local specials = require('earthBusRoutes/specials')
local M = {}

M.LENGTHS = { 60, 120 }
M.REACH_M = { [60] = 9000, [120] = 18000 }     -- the sights a tour of that length goes to are this near the start
M.COUNT = { [60] = { 3, 5 }, [120] = { 5, 8 } }
M.SPREAD_M = 1200          -- two sights of a tour are at least this far apart
M.NEAR_START_M = 300       -- a sight this near the start is no stop of its own
M.SPEED_KMH = 30           -- a coach on a tour: town streets and the slowing for the sights included
M.DETOUR = 1.35            -- the road is this much longer than the straight line
M.VISITS = { [60] = { 20 }, [120] = { 25, 15 } }   -- minutes the group looks round the best sight (and the second best)
M.DIST_WEIGHT = 0.25       -- a sight's rank less this per km from the start: of two alike the nearer goes first
M.SAY_AHEAD_M = 300        -- the guide speaks this far before the sight (along the road) ...
M.SAY_AFTER_M = 80         -- ... and not once it is this far behind
M.SEEN_M = 600             -- a sight farther than this from the road of the tour is not told about (nobody sees it)
M.GROUP = { 12, 45 }
M.GROUP_SHARE = { 0.55, 0.9 }   -- of the bus's seats
M.START_IN_S = 180         -- the tour leaves this long after it was set up (the group gets on)

function M.lengthOf(m)
  m = tonumber(m) or 60
  return m >= 90 and 120 or 60
end

local function d(a, b) return geo.dist(a.lat, a.lon, b.lat, b.lon) end

-- the length (m, straight) of the round start -> list -> start
function M.loopLength(start, list)
  local sum, prev = 0, start
  for _, s in ipairs(list) do sum = sum + d(prev, s) prev = s end
  return sum + d(prev, start)
end

-- The order round from the start and back: the nearest next, then 2-opt (a handful of sights: plain loops are enough)
function M.order(start, list)
  local left, out, cur = {}, {}, start
  for i, s in ipairs(list) do left[i] = s end
  while #left > 0 do
    local bi, bd
    for i, s in ipairs(left) do
      local dd = d(cur, s)
      if not bd or dd < bd then bi, bd = i, dd end
    end
    cur = table.remove(left, bi)
    out[#out + 1] = cur
  end
  local better = true
  while better do
    better = false
    for i = 1, #out - 1 do
      for j = i + 1, #out do
        local cand = {}
        for k = 1, i - 1 do cand[#cand + 1] = out[k] end
        for k = j, i, -1 do cand[#cand + 1] = out[k] end
        for k = j + 1, #out do cand[#cand + 1] = out[k] end
        if M.loopLength(start, cand) < M.loopLength(start, out) - 1 then out, better = cand, true end
      end
    end
  end
  return out
end

-- km and minutes of a tour (visits and the boarding included), before the road is known
function M.estimate(start, list)
  local km = M.loopLength(start, list) * M.DETOUR / 1000
  local min = km / M.SPEED_KMH * 60 + M.START_IN_S / 60
  for _, s in ipairs(list) do min = min + (s.visit or 0) + 1 end
  return math.floor(km * 10 + 0.5) / 10, math.floor(min + 0.5)
end

local function score(s, start) return (s.rank or 0) - M.DIST_WEIGHT * d(start, s) / 1000 end

-- The sights of a tour of `minutes` (60 | 120) from `start` ({ name, lat, lon }): { sights (in driving order, each with .visit
-- minutes for the one or two the group gets off at), km, minutes } or nil, 'nosights'
function M.plan(sights, start, minutes)
  minutes = M.lengthOf(minutes)
  local reach = M.REACH_M[minutes]
  local lo, hi = M.COUNT[minutes][1], M.COUNT[minutes][2]
  local cands = {}
  for _, s in ipairs(sights or {}) do
    local dist = (s.lat and s.lon) and d(start, s) or nil
    if dist and dist >= M.NEAR_START_M and dist <= reach and s.name and s.name ~= '' then cands[#cands + 1] = s end
  end
  table.sort(cands, function(a, b)
    local sa, sb = score(a, start), score(b, start)
    if sa ~= sb then return sa > sb end
    return tostring(a.id) < tostring(b.id)
  end)
  local chosen = {}
  for _, c in ipairs(cands) do
    if #chosen >= hi then break end
    local ok = true
    for _, x in ipairs(chosen) do if d(c, x) < M.SPREAD_M then ok = false break end end
    if ok then
      local copy = {}
      for k, v in pairs(c) do copy[k] = v end
      chosen[#chosen + 1] = copy
    end
  end
  if #chosen < 2 then return nil, 'nosights' end
  -- the group looks round the best one (two on a long tour)
  local byRank = {}
  for i, s in ipairs(chosen) do byRank[i] = s end
  table.sort(byRank, function(a, b) return score(a, start) > score(b, start) end)
  for i, m in ipairs(M.VISITS[minutes]) do if byRank[i] then byRank[i].visit = m end end
  -- too long: the weakest sight that is no visit goes, while there are more than the fewest
  local ordered = M.order(start, chosen)
  local km, min = M.estimate(start, ordered)
  while min > minutes * 1.15 and #ordered > lo do
    local worst
    for i, s in ipairs(ordered) do
      if not s.visit and (not worst or score(s, start) < score(ordered[worst], start)) then worst = i end
    end
    if not worst then break end
    table.remove(ordered, worst)
    ordered = M.order(start, ordered)
    km, min = M.estimate(start, ordered)
  end
  return { sights = ordered, km = km, minutes = min, length = minutes }
end

-- The points of the road (builder.lua): the start, every sight, the start again
function M.points(start, p)
  local out = { { name = start.name, lat = start.lat, lon = start.lon, station = start.station } }
  for _, s in ipairs(p.sights) do out[#out + 1] = { name = s.name, lat = s.lat, lon = s.lon } end
  out[#out + 1] = { name = start.name, lat = start.lat, lon = start.lon, station = start.station }
  return out
end

-- The route of the trip from the route builder.toRoute made of M.points (its stops are those points in order): only the start, the
-- sights the group gets off at and the end stay stops; every sight is kept for the guide with its place along the road.
-- -> route, sights = { { name, say, credit, kind, along, off, far, visit, lat, lon, stop } } in road order
function M.finish(route, p)
  local stops = route.stops
  local n = #p.sights
  if #stops ~= n + 2 then return nil, 'stops' end
  local keep, sights = { stops[1] }, {}
  for k, s in ipairs(p.sights) do
    local st = stops[k + 1]
    local info = { name = s.name, say = s.say, credit = s.credit, kind = s.kind, along = st.along or 0, off = st.off or 0,
      far = (st.off or 0) > M.SEEN_M, visit = s.visit, lat = s.lat, lon = s.lon }
    if s.visit then
      local copy = {}
      for key, v in pairs(st) do copy[key] = v end
      copy.name = s.name
      keep[#keep + 1] = copy
      info.stop = #keep
      info.far = false
    end
    sights[#sights + 1] = info
  end
  keep[#keep + 1] = stops[#stops]
  local r = {}
  for key, v in pairs(route) do r[key] = v end
  r.stops = keep
  for i, st in ipairs(keep) do st.index = i end
  table.sort(sights, function(a, b) return a.along < b.along end)
  return r, sights
end

-- How many tourists: a share of the seats (the same for a day and a place: `rand` is seeded)
function M.groupSize(seats, capacity, rand)
  local share = M.GROUP_SHARE[1] + (M.GROUP_SHARE[2] - M.GROUP_SHARE[1]) * rand()
  local n = math.floor((seats or 30) * share + 0.5)
  n = math.max(M.GROUP[1], math.min(M.GROUP[2], n))
  if capacity then n = math.min(n, capacity) end
  return n
end

-- The group of a tour route (M.finish): all of them on at the start, off and on again at each visit, off at the end
function M.group(route, n, sights)
  local count = #route.stops
  local board, dest, visit = { [1] = n }, { [1] = 2 }, {}
  for _, s in ipairs(sights) do
    if s.stop and s.stop > 1 and s.stop < count then
      board[s.stop], dest[s.stop] = n, s.stop + 1
      visit[s.stop] = (s.visit or 15) * 60
    end
  end
  return specials.group({ board = board, dest = dest, visit = visit, size = n, last = count })
end

-- The sight the guide tells about now (its index in `sights`), or nil. `said` marks the told ones (and those driven past, 'gone').
-- along / off: the bus's place along the road (trip.lua's t.along / t.off; off nil: not on the road).
function M.toTell(sights, said, along, off)
  if off == nil or off > 60 or not along then return nil end
  for i, s in ipairs(sights) do
    if not said[i] then
      if along > s.along + M.SAY_AFTER_M then said[i] = 'gone'
      elseif not s.far and along >= s.along - M.SAY_AHEAD_M then return i end
    end
  end
  return nil
end

return M
