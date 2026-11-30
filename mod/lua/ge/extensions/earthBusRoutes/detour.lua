-- Detours (plan 012): now and then the dispatcher closes a stretch of the line ahead (road works, an accident) and sends the bus
-- round it. Pure logic, no game calls (the tests run it): which stretch is closed (drawn once per trip from its seed, like the
-- other dispatcher events), where to ask the road round it through (a point off the line beside the closure), whether the road
-- the routing server gave is a real detour (not the closed road again, no turning round in a dead end, not absurdly long), and
-- the splice of that road into the trip's route: the path, its metres, the stops after the closure moved along it, so the place
-- along the road, the markers, the GPS, the HUD's distances and the speed limits all follow the detour.
-- dispatch.lua owns the event (plans it, says it, notes driving through the closure); detourrun.lua asks the data service.
local geo = require('earthBusRoutes/geomath')
local demand = require('earthBusRoutes/demand')
local M = {}

M.CHANCE = { city = 0.22, main = 0.22, night = 0.15, other = 0.10 }   -- a trip meets a closure this often (city streets dig more)
M.MIN_TRIP_M = 4000      -- a trip shorter than this (from its first stop to its last) never meets one ...
M.MIN_STOPS = 6          -- ... nor one with fewer stops than this
M.MAX_CLOSED = 3         -- 1..3 stops in a row are closed
M.LEAD_M = 1800          -- the dispatcher looks for the detour when the bus is this far (along the road) before the first closed stop
M.MIN_AHEAD_M = 800      -- the first closed stop is at least this far ahead of the bus when the detour is announced
M.MIN_STRETCH_M = 300    -- the road from the stop before the closure to the stop after it: at least this ...
M.MAX_STRETCH_M = 3500   -- ... and at most this (a closure of a long country road would send the bus round half a region)
M.STOP_GAP_M = 120       -- a closed stop stands at least this far along the road from either end of the stretch
M.VIA_SHARE, M.VIA_MIN_M, M.VIA_MAX_M = 0.4, 220, 650   -- the point the detour is asked through: this share of the stretch to the side
M.SAMPLE_M = 20          -- the detour is looked at every this many metres
M.NEAR_M = 14            -- a piece of the detour this near the line's road runs on it
M.EDGE_M = 60            -- the ends of the stretch (the junctions near the two stops) are shared by the line and the detour
M.MAX_SHARED = 0.25      -- the detour may run on at most this share of the closed road
M.STOP_CLEAR_M = 35      -- a closed stop is at least this far from the detour (else it is no detour round it)
M.UTURN_GAP_M = 100      -- the detour coming back within UTURN_M of where it was this much road before: it turned round
M.UTURN_M = 10
M.LONG_K, M.LONG_ADD_M, M.LONG_MIN_M = 3, 2500, 600   -- the detour is at most max(K * stretch + MIN, stretch + ADD) long
M.EXTRA_SPEED_M_S = 8    -- the extra road is allowed for in the timetable at this pace (the lateness it brings is not the driver's)
M.GUIDE = { 0.25, 0.5, 0.75 }   -- the GPS is led through the detour by these points of it
M.THROUGH_M = 150        -- driven this far on the closed road (not on the detour): a note and a small penalty, once
M.THROUGH_NEAR_M = 15
M.THROUGH_CLEAR_M = 40   -- ... where the closed road is farther than this from the detour (where they share a road it is no fault)
M.THROUGH_EVERY_S = 1
M.REASONS = { 'works', 'works', 'works', 'accident' }

local function copy(t) local o = {} for k, v in pairs(t) do o[k] = v end return o end

-- ---- which stretch -------------------------------------------------------------------------------------------------------------

-- stops a .. b with a the last served before the closure, a+1 .. b-1 closed, b the first served after it
local function fits(stops, a, b)
  local A, B = stops[a], stops[b]
  if not (A and B and A.along and B.along) then return false end
  local len = B.along - A.along
  if len < M.MIN_STRETCH_M or len > M.MAX_STRETCH_M then return false end
  for i = a + 1, b - 1 do
    local s = stops[i]
    if not s.along or s.station then return false end               -- a bus station is not closed by road works
    if s.along - A.along < M.STOP_GAP_M or B.along - s.along < M.STOP_GAP_M then return false end
  end
  return true
end

-- The closure of a trip, or nil: o = { route, startIndex, clock0, kind }. Drawn from the trip's seed (the same trip run twice meets
-- the same closure). { first = the first closed stop, count, reason }.
function M.plan(o)
  local r = o.route
  local stops = r and r.stops or {}
  local n, s0 = #stops, o.startIndex or 1
  if n - s0 + 1 < M.MIN_STOPS then return nil end
  local a0, an = stops[s0] and stops[s0].along, stops[n] and stops[n].along
  if not (a0 and an) or an - a0 < M.MIN_TRIP_M then return nil end
  local rand = demand.rng(demand.hashSeed(o.clock0 or 0, r.ref or r.id or '', 'detour'))
  if rand() >= (M.CHANCE[o.kind] or M.CHANCE.other) then return nil end
  local cands = {}
  for c = s0 + 2, n - 1 do                         -- the stop before the closure is not the first one (the bus must be on its way)
    if stops[c].along and stops[c].along - a0 >= M.LEAD_M + 200 then
      for m = 1, M.MAX_CLOSED do
        if c + m > n then break end
        if fits(stops, c - 1, c + m) then cands[#cands + 1] = { first = c, count = m } end
      end
    end
  end
  if #cands == 0 then return nil end
  local pick = cands[math.min(#cands, 1 + math.floor(rand() * #cands))]
  pick.reason = M.REASONS[math.min(#M.REASONS, 1 + math.floor(rand() * #M.REASONS))]
  return pick
end

-- ---- where to ask the road round it through -----------------------------------------------------------------------------------

local function offset(lat, lon, bearing, m)
  local b = math.rad(bearing)
  return lat + m * math.cos(b) / 111195, lon + m * math.sin(b) / (111195 * math.cos(math.rad(lat)))
end

-- The points to ask the routing server through, in the order to try them: each { {lat, lon} x3 } = the line at the stop before the
-- closure, a point beside the middle of the closed stretch (right, left; then twice as far), the line at the stop after it.
function M.requests(route, e)
  local stops = route.stops
  local aA, aB = stops[e.stop - 1].along, stops[e.stop + e.count].along
  local la, loa = geo.pointAt(route.path, route.cum, aA)
  local lb, lob = geo.pointAt(route.path, route.cum, aB)
  local lm, lom, bearing = geo.pointAt(route.path, route.cum, (aA + aB) / 2)
  local d = math.max(M.VIA_MIN_M, math.min(M.VIA_MAX_M, M.VIA_SHARE * (aB - aA)))
  local out = {}
  for _, ring in ipairs({ { d, 90 }, { d, -90 }, { 2 * d, 90 }, { 2 * d, -90 } }) do
    local vl, vo = offset(lm, lom, (bearing or 0) + ring[2], ring[1])
    out[#out + 1] = { { la, loa }, { vl, vo }, { lb, lob } }
  end
  return out
end

-- the request's points as the data service takes them
function M.pts(points)
  local t = {}
  for i, p in ipairs(points) do t[i] = ('%.6f,%.6f'):format(p[1], p[2]) end
  return table.concat(t, ';')
end

-- ---- is it a detour? ------------------------------------------------------------------------------------------------------------

local function toPath(pts)
  local out = {}
  for i, p in ipairs(pts) do out[i] = { lat = p[1] or p.lat, lon = p[2] or p.lon } end
  return out
end

-- the part of a polyline between metres `from` and `to`: { path, cum, base = the metres of its first point on the whole }
local function piece(path, cum, from, to)
  local out = {}
  local la, lo = geo.pointAt(path, cum, math.max(0, from))
  out[1] = { lat = la, lon = lo }
  for i = 1, #path do
    if cum[i] > from and cum[i] < to then out[#out + 1] = path[i] end
  end
  la, lo = geo.pointAt(path, cum, to)
  out[#out + 1] = { lat = la, lon = lo }
  local c = geo.cumulative(out)
  return { path = out, cum = c, base = math.max(0, from) }
end
M.piece = piece

-- points every `step` metres along a polyline (the ends included): { {lat, lon, s} }
local function samples(path, cum, step)
  local total = cum[#path] or 0
  local out = {}
  local n = math.max(1, math.ceil(total / step))
  for k = 0, n do
    local s = total * k / n
    local la, lo = geo.pointAt(path, cum, s)
    out[#out + 1] = { la, lo, s }
  end
  return out
end

-- the nearest distance from a point to a set of samples
local function nearest(list, lat, lon)
  local best = math.huge
  for _, p in ipairs(list) do
    local d = geo.dist(lat, lon, p[1], p[2])
    if d < best then best = d end
  end
  return best
end

-- Is the road the routing server gave (pts = { {lat, lon} ... } from the stop before the closure to the stop after it) a detour
-- round the closure? -> true, { length, extra (m more than the line), shared (m on the closed road) } or false, why
-- ('short' 'long' 'uturn' 'back' 'same' 'stop').
function M.check(route, e, pts)
  if type(pts) ~= 'table' or #pts < 2 then return false, 'short' end
  local stops = route.stops
  local aA, aB = stops[e.stop - 1].along, stops[e.stop + e.count].along
  local L0 = aB - aA
  local dp = toPath(pts)
  local dc, Ld = geo.cumulative(dp)
  if Ld < 1 then return false, 'short' end
  if Ld > math.max(M.LONG_K * L0 + M.LONG_MIN_M, L0 + M.LONG_ADD_M) then return false, 'long' end
  local smp = samples(dp, dc, M.SAMPLE_M)
  -- turning round: the road comes back to where it was a while before (a dead end round the point it was asked through)
  for i = 1, #smp do
    for j = i + 1, #smp do
      if smp[j][3] - smp[i][3] >= M.UTURN_GAP_M and geo.dist(smp[i][1], smp[i][2], smp[j][1], smp[j][2]) < M.UTURN_M then
        return false, 'uturn'
      end
    end
  end
  -- on the line's road: only near the two ends, and not much of the closed road between them
  local win = piece(route.path, route.cum, aA - 300, aB + 300)
  local shared = 0
  for _, p in ipairs(smp) do
    local a, off = geo.along(win.path, win.cum, p[1], p[2])
    if a and off <= M.NEAR_M then
      a = a + win.base
      if a < aA - M.EDGE_M or a > aB + M.EDGE_M then return false, 'back' end      -- back along the line before or past the stretch
      if a > aA + M.EDGE_M and a < aB - M.EDGE_M then shared = shared + M.SAMPLE_M end
    end
  end
  if shared > M.MAX_SHARED * math.max(1, L0 - 2 * M.EDGE_M) then return false, 'same' end
  -- the closed stops are not on it
  for i = e.stop, e.stop + e.count - 1 do
    local s = stops[i]
    local la, lo = geo.pointAt(route.path, route.cum, s.along)
    if nearest(smp, la, lo) < M.STOP_CLEAR_M then return false, 'stop' end
    if s.lat and s.lon and nearest(smp, s.lat, s.lon) < M.STOP_CLEAR_M then return false, 'stop' end
  end
  return true, { length = Ld, extra = Ld - L0, shared = shared }
end

-- Of several answers (each the points of a road, or nil), the shortest that is a detour: pts, info; or nil, the last reason
function M.best(route, e, answers)
  local bestPts, bestInfo, why = nil, nil, 'none'
  for _, pts in ipairs(answers) do
    if pts then
      local ok, info = M.check(route, e, pts)
      if ok then
        if not bestInfo or info.length < bestInfo.length then bestPts, bestInfo = pts, info end
      else
        why = info
      end
    end
  end
  return bestPts, bestInfo or why
end

-- ---- the splice -------------------------------------------------------------------------------------------------------------------

-- A new route with the detour (pts, from the stop before the closure to the stop after it) in place of the closed road: a copy of
-- `route` (the menu's route stays as it was) with its own path, metres and stops. The stops after the closure move along by the
-- difference; the closed ones stand at the stop before it (they are never driven to). -> route, { extra, fromM, toM }
function M.splice(route, e, pts)
  local a, b = e.stop - 1, e.stop + e.count
  local aA, aB = route.stops[a].along, route.stops[b].along
  local old, oc = route.path, route.cum
  local path = {}
  for i = 1, #old do if oc[i] < aA - 0.5 then path[#path + 1] = old[i] end end
  local la, lo = geo.pointAt(old, oc, aA)
  path[#path + 1] = { lat = la, lon = lo }
  local joinA = #path
  for k = 2, #pts - 1 do path[#path + 1] = { lat = pts[k][1] or pts[k].lat, lon = pts[k][2] or pts[k].lon } end
  la, lo = geo.pointAt(old, oc, aB)
  path[#path + 1] = { lat = la, lon = lo }
  local joinB = #path
  for i = 1, #old do if oc[i] > aB + 0.5 then path[#path + 1] = old[i] end end
  local cum, total = geo.cumulative(path)
  local fromM, toM = cum[joinA], cum[joinB]
  local shift = toM - aB
  local r = copy(route)
  r.path, r.cum, r.length = path, cum, total
  r._lim, r._limFor = nil, nil                      -- the speed limits are made again for the new path
  r.stops = {}
  for i, s in ipairs(route.stops) do
    local c = copy(s)
    if i == a then c.along = fromM
    elseif i > a and i < b then c.along = fromM               -- closed: never driven to
    elseif i >= b then
      c.along = (s.along or 0) + shift
      c.bayLat, c.bayLon = nil, nil                            -- the bay is found again on the new path
    end
    r.stops[i] = c
  end
  r.detoured = true
  return r, { extra = toM - fromM - (aB - aA), fromM = fromM, toM = toM, old = { path = old, cum = oc, aA = aA, aB = aB } }
end

-- Puts the detour into the trip (t from trip.lua; e the dispatcher's event { stop = first closed, count, reason }): the route,
-- the closed stops (no crowd, nobody gets off there: those going there get off at the stop after the closure; not counted as
-- planned, so no penalty), the time the extra road takes (not lateness), and t.detour for the HUD, the GPS and the note.
-- -> true, or false and why when the bus is already too near (or past) the closure.
function M.apply(t, e, pts, info)
  local stops = t.route.stops
  local a, b = e.stop - 1, e.stop + e.count
  if not M.stillAhead(t, e) then return false, 'late' end
  local r, sp = M.splice(t.route, e, pts)
  t.route = r
  t.extra = t.extra or {}
  local w = {}
  for k, v in pairs(t.w or {}) do w[k] = v end                 -- (w.daily too)
  local names = {}
  for i = a + 1, b - 1 do
    t.extra[i] = t.extra[i] or {}
    t.extra[i].closed, t.extra[i].skip = true, true
    w[i] = 0                                                   -- nobody boarding now chooses it
    names[#names + 1] = stops[i].name or ''
    for k, dst in ipairs(t.onboard or {}) do if dst == i then t.onboard[k] = b end end
  end
  t.w = w
  if t.score then t.score.planned = math.max(1, (t.score.planned or 0) - e.count) end
  t.waived = (t.waived or 0) + math.max(0, sp.extra) / M.EXTRA_SPEED_M_S
  -- the closed road (for the note when it is driven anyway) and the detour (where both share a road, driving it is no fault)
  local old = sp.old
  local closed = piece(old.path, old.cum, old.aA + M.EDGE_M, old.aB - M.EDGE_M)
  local det = piece(r.path, r.cum, sp.fromM, sp.toM)
  local guide = {}
  for _, f in ipairs(M.GUIDE) do
    local m = sp.fromM + f * (sp.toM - sp.fromM)
    local la, lo = geo.pointAt(r.path, r.cum, m)
    guide[#guide + 1] = { lat = la, lon = lo, along = m }
  end
  t.detour = { from = a, to = b, first = e.stop, count = e.count, reason = e.reason or 'works', names = names,
    fromName = stops[a].name or '', toName = stops[b].name or '', extra = sp.extra, length = sp.toM - sp.fromM,
    closed = closed, near = samples(det.path, det.cum, M.SAMPLE_M), guide = guide, active = true,
    through = 0, noted = false, timer = 0, odo = t.odo or 0 }
  return true
end

-- Is the closure still ahead with room to turn off? (the bus before the stop that leads into it, the first closed stop far enough)
function M.stillAhead(t, e)
  local stops = t.route.stops
  local A, C = stops[e.stop - 1], stops[e.stop]
  if not (A and C and A.along and C.along) then return false end
  if (t.idx or 1) > e.stop - 1 then return false end
  local along = t.along or 0
  return along <= A.along + 40 and C.along - along >= M.MIN_AHEAD_M
end

-- Has the bus come near enough to look for the detour? 'ask', 'late' (it is past the place where it could still be told), or nil
function M.due(t, e)
  local stops = t.route.stops
  local C = stops[e.stop]
  if not (C and C.along) then return 'late' end
  if (t.idx or 1) > e.stop - 1 then return 'late' end
  if t.off == nil then return nil end                          -- off the line: the place along it is not known
  if C.along - (t.along or 0) > M.LEAD_M then return nil end
  if not M.stillAhead(t, e) then return 'late' end
  return 'ask'
end

-- ---- during the detour --------------------------------------------------------------------------------------------------------------

function M.skipped(t, i) return (t.extra and t.extra[i] and t.extra[i].skip) or false end

-- Every frame (dispatch.step): the banner goes once the bus has left the stop after the closure; driving on the closed road (away
-- from the detour) for THROUGH_M metres -> true once (the dispatcher's note and penalty are dispatch.lua's)
function M.step(t, dt)
  local d = t.detour
  if not (d and d.active) then return false end
  if (t.idx or 1) > d.to then d.active = false return false end
  d.timer = d.timer + (dt or 0)
  if d.timer < M.THROUGH_EVERY_S then return false end
  d.timer = 0
  local moved = math.max(0, (t.odo or 0) - d.odo)
  d.odo = t.odo or 0
  if d.noted or (t.idx or 1) <= d.from or not t.busLat then return false end
  local a, off = geo.along(d.closed.path, d.closed.cum, t.busLat, t.busLon)
  if a and off <= M.THROUGH_NEAR_M and a > 0 and a < (d.closed.cum[#d.closed.path] or 0) and nearest(d.near, t.busLat, t.busLon) > M.THROUGH_CLEAR_M then
    d.through = d.through + moved
    if d.through >= M.THROUGH_M then d.noted = true return true end
  end
  return false
end

-- The GPS's points from the bus on: the stops still to serve (not the closed ones), with the detour's guide points before the stop
-- after the closure while the bus has not driven them yet; at most `max` (Earth takes 10 waypoints and the destination).
function M.gpsPoints(t, max)
  max = max or 10
  local pts = {}
  local d = t.detour
  local stops = t.route.stops
  for i = t.idx or 1, #stops do
    if not M.skipped(t, i) then
      if d and i == d.to then
        for _, g in ipairs(d.guide) do
          if g.along > (t.along or 0) + 30 and #pts < max - 1 then pts[#pts + 1] = { lat = g.lat, lon = g.lon } end
        end
      end
      local s = stops[i]
      pts[#pts + 1] = { lat = s.lat, lon = s.lon, name = s.name }
      if #pts >= max then break end
    end
  end
  return pts
end

-- The HUD: the banner while the detour lasts ({ reason, from, to, stops = names }) and the closed stops of the list marked skipped
function M.hud(t, h)
  local d = t.detour
  if d and d.active then
    h.detour = { reason = d.reason, from = d.fromName, to = d.toName, stops = table.concat(d.names, ', '), count = d.count }
  end
  if d and h.stops then
    for _, s in ipairs(h.stops) do if M.skipped(t, s.index) then s.skipped = true end end
  end
  -- the stop behind the bus is the last one it served, not one it never drove to
  if d and h.past and M.skipped(t, h.past.index) then
    local i = h.past.index - 1
    while i >= 1 and M.skipped(t, i) do i = i - 1 end
    local s = t.route.stops[i]
    h.past = s and { name = s.name, index = i, outcome = (t.outcome and t.outcome[i]) or 'served' } or nil
  end
  return h
end

return M
