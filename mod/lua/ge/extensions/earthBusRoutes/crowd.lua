-- People at the stops, seen in the world (plan 011, idea 1): the crowd that waits for the bus stands on the pavement beside the
-- stop's bay (markers.zone), fewer as they board; those who stay when the bus leaves stay standing; those who get off appear by
-- the doors and walk away. Pure: where each figure stands, which ones are still there, the walk of one who got off. paxrun.lua
-- asks it a few times a second and world.lua places the figures (one TSStatic each, made once with the stop, never per frame).
-- Deterministic: a stop's figures come from a seed (the line, the stop, the trip), so the same trip shows the same people.
local geo = require('earthBusRoutes/geomath')
local markers = require('earthBusRoutes/markers')
local demand = require('earthBusRoutes/demand')
local M = {}

M.CAP = 25                 -- at most this many figures at a stop (more people wait: 25 stand for them)
M.SHOW_M = 150             -- a stop's crowd is shown when the bus is this near it ...
M.HIDE_M = 175             -- ... and removed this far away (a margin: no flicker at the edge)
M.KERB_M = 0.9             -- the first row stands this far beyond the bay's outer edge (the kerb)
M.ROW_M = 0.75             -- between rows
M.ROWS = 3
M.SPACING_M = 0.8          -- between people along the pavement
M.SPREAD_M = 2.5           -- the crowd reaches this far beyond each end of the bay
M.WALKERS_MAX = 8          -- people walking away from the doors at one time (more get off: the rest are not shown)
M.WALK_SPEED = 1.3         -- m/s
M.WALK_OUT_M = 2.2         -- off the kerb onto the pavement ...
M.WALK_ALONG_M = 9         -- ... then along it, and gone
-- the models (mod/art/shapes/earthBusRoutes, tools/make_people.py) and how often each stands at a stop
M.MODELS = { { 'ebr_person_a', 0.45 }, { 'ebr_person_b', 0.4 }, { 'ebr_child', 0.15 } }
M.SPECIAL_MODEL = { wheelchair = 'ebr_wheelchair', pram = 'ebr_pram', bike = 'ebr_bike' }
-- the colours of coats and jackets (r, g, b 0..1): muted, as people dress
M.COLOURS = { { 0.16, 0.2, 0.32 }, { 0.42, 0.12, 0.1 }, { 0.22, 0.3, 0.2 }, { 0.5, 0.45, 0.38 }, { 0.12, 0.12, 0.13 },
  { 0.55, 0.52, 0.5 }, { 0.6, 0.38, 0.12 }, { 0.2, 0.35, 0.5 }, { 0.45, 0.2, 0.35 }, { 0.7, 0.68, 0.62 }, { 0.3, 0.22, 0.16 } }

local function offset(lat, lon, east, north)
  return lat + north / 111195, lon + east / (111195 * math.cos(math.rad(lat)))
end

-- a point `f` metres along the way of travel and `r` to its right of the given point
local function at(lat, lon, bearing, f, r)
  local b = math.rad(bearing)
  local fx, fy = math.sin(b), math.cos(b)
  local rx, ry = math.cos(b), -math.sin(b)
  return offset(lat, lon, fx * f + rx * r, fy * f + ry * r)
end

local function pick(list, rand)
  local r, acc = rand(), 0
  for _, m in ipairs(list) do
    acc = acc + m[2]
    if r < acc then return m[1] end
  end
  return list[#list][1]
end

-- Where the pavement of a stop is: { lat, lon (the middle of the bay on the road's line), bearing, side (+1 right of the way
-- of travel, -1 left), edge (metres from the line to the bay's outer edge) } or nil
function M.kerb(route, stop)
  local z = markers.zone(route, stop.along or 0, stop)
  if not z then return nil end
  local lat, lon, bearing = geo.pointAt(route.path, route.cum, stop.along or 0)
  if not lat then return nil end
  local o = markers.lateral(route, stop.along or 0, stop)
  local side = o >= 0 and 1 or -1
  return { lat = lat, lon = lon, bearing = bearing or z.bearing, side = side, edge = math.abs(o) + markers.WIDTH_M / 2 }
end

-- The figures of stop i: `n` people waiting (at most CAP shown) and the specials (special.lua's list for the stop). Each one:
-- { lat, lon, heading (degrees, the way it faces), model, colour = {r, g, b}, scale, order (1 boards first), special = k }.
-- The ordinary ones come first in `order`: the ones nearest the front of the bay (where the front door stops) board first.
function M.layout(route, i, n, specials, seed)
  local stop = route.stops[i]
  local k = stop and M.kerb(route, stop)
  if not k then return {} end
  local rand = demand.rng(demand.hashSeed(route.id or route.ref, i, 'crowd', seed or 0))
  local half = markers.LENGTH_M / 2 + M.SPREAD_M
  -- the places: columns along the pavement from the front of the bay back, rows away from the kerb; the front and the kerb fill
  -- first, with a little disorder
  local slots = {}
  local cols = math.floor(2 * half / M.SPACING_M)
  for c = 0, cols - 1 do
    for r = 0, M.ROWS - 1 do
      slots[#slots + 1] = { f = half - 0.4 - c * M.SPACING_M, r = r, score = c * 0.6 + r * 2.2 + rand() * 3 }
    end
  end
  table.sort(slots, function(a, b) return a.score < b.score end)
  local out = {}
  local face = (k.bearing - 90 * k.side) % 360           -- towards the road
  local function place(f, row, heading, model, extra)
    local lat, lon = at(k.lat, k.lon, k.bearing, f + (rand() - 0.5) * 0.3,
      k.side * (k.edge + M.KERB_M + row * M.ROW_M + (rand() - 0.5) * 0.25))
    local item = { lat = lat, lon = lon, heading = heading % 360, model = model,
      colour = M.COLOURS[1 + math.floor(rand() * #M.COLOURS)], scale = 0.94 + rand() * 0.12 }
    for key, v in pairs(extra or {}) do item[key] = v end
    out[#out + 1] = item
    return item
  end
  local shown = math.min(M.CAP, math.max(0, n or 0))
  local taken = {}
  for o = 1, shown do
    local s = slots[o]
    if not s then break end
    taken[o] = true
    -- most look at the road; some look the way the bus comes from
    local heading = rand() < 0.65 and face + (rand() - 0.5) * 60 or (k.bearing + 180 + (rand() - 0.5) * 70)
    place(s.f, s.r, heading, pick(M.MODELS, rand), { order = o })
  end
  -- the specials wait by the middle of the bay (the middle door), on the kerb row, behind the others' first places
  for j, sp in ipairs(specials or {}) do
    local f = -1.5 - (j - 1) * 2.2
    place(f, 0, face + (rand() - 0.5) * 20, M.SPECIAL_MODEL[sp.kind] or 'ebr_person_a', { order = shown + j, special = j })
  end
  return out
end

-- Which of a stop's figures still stand there: the ordinary ones that have not boarded (`left` of them: the last in the order
-- stay, the first went in), the specials not aboard. Returns a set { [index in items] = true }.
function M.visible(items, left, specials)
  local normal = 0
  for _, it in ipairs(items) do if not it.special then normal = normal + 1 end end
  local keep = math.min(normal, math.max(0, left or 0))
  local out = {}
  for idx, it in ipairs(items) do
    if it.special then
      local s = specials and specials[it.special]
      if s and s.state ~= 'aboard' then out[idx] = true end
    elseif it.order > normal - keep then
      out[idx] = true
    end
  end
  return out
end

-- The crowds a trip wants shown now (t: trip.lua's state, the bus at busLat, busLon; `showing` = the stops shown so far, for the
-- margin): { [stop index] = { left = ordinary people still there, total = the stop's crowd, specials = list or nil } }.
--   * the next stop, once its crowd is made (trip.lua: 200 m before it) and the bus is within SHOW_M; while the bus stands there,
--     those not yet on board;
--   * stops behind the bus where people stayed (left behind, the bus did not stop), until the bus is HIDE_M away.
function M.want(t, busLat, busLon, showing)
  local out = {}
  if not (t and t.route and busLat) or t.finished then return out end
  showing = showing or {}
  local stops = t.route.stops
  -- how far the bus is from where the people stand (the bay's pavement; kept on the stop: a stop object off the road would
  -- measure from the wrong place)
  local function near(i)
    local s = stops[i]
    if not s then return false end
    if s.crowdLat == nil then
      local k = M.kerb(t.route, s)
      s.crowdLat, s.crowdLon = k and k.lat or s.lat or false, k and k.lon or s.lon or false
    end
    if not s.crowdLat then return false end
    return geo.dist(busLat, busLon, s.crowdLat, s.crowdLon) <= (showing[i] and M.HIDE_M or M.SHOW_M)
  end
  local spAll = t.specials or {}
  local i = t.idx
  if t.waiting ~= nil and i < #stops and near(i) then
    local sp = spAll[i]
    local nsp = sp and #sp or 0
    local total = math.max(0, (t.waiting or 0) - nsp)
    local left = total
    if t.phase == 'atStop' then left = math.max(0, t.boardLeft or 0) end
    if total > 0 or nsp > 0 then out[i] = { left = left, total = total, specials = sp } end
  end
  for j, n in pairs(t.stayed or {}) do
    local sp = spAll[j]
    local any = n > 0
    for _, s in ipairs(sp or {}) do if s.state == 'left' then any = true end end
    if j ~= i and any and near(j) then out[j] = { left = n, total = n, specials = sp, stayed = true } end
  end
  return out
end

-- ---- those who get off -----------------------------------------------------------------------------------------------------

-- One person who got off at stop i, the k-th there: steps from the bus's door (a little behind where the bus stands along the
-- road, `busAlong`) onto the pavement, then walks along it, away from the bus or towards the back. { from, mid, to (lat, lon),
-- out, along (headings), t = 0 } or nil
function M.walker(route, i, busAlong, k, seed)
  local stop = route.stops[i]
  local kb = stop and M.kerb(route, stop)
  if not kb then return nil end
  local rand = demand.rng(demand.hashSeed(route.id or route.ref, i, 'walker', k, seed or 0))
  local half = markers.LENGTH_M / 2
  local f = math.max(-half, math.min(half, (busAlong or stop.along or 0) - (stop.along or 0) - 1 - rand() * 3))
  local r0 = kb.side * (kb.edge - 0.4)                                  -- at the door, just outside the bus
  local r1 = kb.side * (kb.edge + M.KERB_M + M.WALK_OUT_M * (0.6 + rand() * 0.6))
  local dir = rand() < 0.5 and 1 or -1
  local f2 = f + dir * M.WALK_ALONG_M * (0.7 + rand() * 0.6)
  local a = { at(kb.lat, kb.lon, kb.bearing, f, r0) }
  local b = { at(kb.lat, kb.lon, kb.bearing, f + dir * 0.6, r1) }
  local c = { at(kb.lat, kb.lon, kb.bearing, f2, r1) }
  return { from = a, mid = b, to = c, out = (kb.bearing + 90 * kb.side) % 360, along = (kb.bearing + (dir > 0 and 0 or 180)) % 360,
    d1 = geo.dist(a[1], a[2], b[1], b[2]), d2 = geo.dist(b[1], b[2], c[1], c[2]), t = 0,
    model = pick(M.MODELS, rand), colour = M.COLOURS[1 + math.floor(rand() * #M.COLOURS)], scale = 0.94 + rand() * 0.12 }
end

-- Where the walker is `sec` seconds after stepping out: lat, lon, heading; nil once gone
function M.walkerAt(w, sec)
  local d = sec * M.WALK_SPEED
  if d <= w.d1 then
    local k = w.d1 > 0 and d / w.d1 or 1
    return w.from[1] + (w.mid[1] - w.from[1]) * k, w.from[2] + (w.mid[2] - w.from[2]) * k, w.out
  end
  d = d - w.d1
  if d <= w.d2 then
    local k = w.d2 > 0 and d / w.d2 or 1
    return w.mid[1] + (w.to[1] - w.mid[1]) * k, w.mid[2] + (w.to[2] - w.mid[2]) * k, w.along
  end
  return nil
end

return M
