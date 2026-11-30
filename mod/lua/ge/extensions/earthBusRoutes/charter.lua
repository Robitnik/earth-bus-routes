-- Charters, private hire (plan 014), pure: the orders of the day round the player (a wedding from the church to the hall, football
-- fans from the stadium to the station, a company's outing to a sight, a transfer from the station to a hotel). The same orders all
-- day round the same place (seeded with the day and the ~5 km cell); each has its group, pick-up time, pay and the time it must be
-- there. specialrun.lua shows them, gives a bus that fits when the player wants one, runs the empty run to the pick-up and the trip.
local geo = require('earthBusRoutes/geomath')
local demand = require('earthBusRoutes/demand')
local specials = require('earthBusRoutes/specials')
local M = {}

-- kind -> where from and to (the venue kinds of /v1/pois; 'sight' = a sight of its list), the group, the hours of the pick-up
M.KINDS = {
  wedding = { from = { 'church' }, to = { 'hall', 'hotel' }, group = { 30, 55 }, hours = { 11, 15.5 } },
  fans = { from = { 'stadium' }, to = { 'station' }, group = { 35, 60 }, hours = { 14, 21.5 } },
  company = { from = { 'hotel', 'station' }, to = { 'sight' }, group = { 20, 45 }, hours = { 7.5, 10.5 } },
  transfer = { from = { 'station' }, to = { 'hotel' }, group = { 12, 35 }, hours = { 6, 22.5 } },
}
M.ORDER = { 'wedding', 'fans', 'company', 'transfer' }
M.FROM_MAX_M = 20000        -- the pick-up is this near the player ...
M.TRIP_M = { 3000, 25000 }  -- ... and the destination this far from it
M.SPEED_KMH = 38
M.DETOUR = 1.3
M.SOON_S = 25 * 60          -- an order whose pick-up is sooner than this cannot be taken any more
M.SLACK_S = 600             -- the destination is due this long after the planned arrival
M.SHOW = { 2, 4 }

local function d(a, b) return geo.dist(a.lat, a.lon, b.lat, b.lon) end

local function pool(venues, sights, kinds)
  local out = {}
  for _, k in ipairs(kinds) do
    local list = (k == 'sight') and sights or (venues and venues[k])
    for _, v in ipairs(list or {}) do
      if v.lat and v.lon and v.name and v.name ~= '' then out[#out + 1] = { name = v.name, lat = v.lat, lon = v.lon, kind = k, id = v.id } end
    end
  end
  table.sort(out, function(a, b) return tostring(a.id) < tostring(b.id) end)
  return out
end

local function pickOne(list, rand, ok)
  local cands = {}
  for _, v in ipairs(list) do if ok(v) then cands[#cands + 1] = v end end
  if #cands == 0 then return nil end
  return cands[1 + math.floor(rand() * #cands) % #cands]
end

-- one order of `kind` (or nil when the place has nothing for it)
local function make(kind, venues, sights, here, rand, pickup)
  local K = M.KINDS[kind]
  local from = pickOne(pool(venues, sights, K.from), rand, function(v) return d(here, v) <= M.FROM_MAX_M end)
  if not from then return nil end
  local to = pickOne(pool(venues, sights, K.to), rand, function(v)
    local dist = d(from, v)
    return dist >= M.TRIP_M[1] and dist <= M.TRIP_M[2]
  end)
  if not to then return nil end
  local group = K.group[1] + math.floor(rand() * (K.group[2] - K.group[1] + 1))
  if not pickup then
    local q = math.floor(K.hours[1] * 4 + rand() * (K.hours[2] - K.hours[1]) * 4 + 0.5)
    pickup = q * 900
  end
  local km = math.floor(d(from, to) * M.DETOUR / 100 + 0.5) / 10
  local minutes = math.floor(km / M.SPEED_KMH * 60 + 0.5)
  local board = demand.dwellTime(0, group) + specials.SETTLE_S
  return { kind = kind, group = group, from = from, to = to, pickup = pickup, km = km, minutes = minutes,
    due = pickup + math.floor(board + minutes * 60 + M.SLACK_S), pay = specials.basePay('charter', { km = km, people = group }) }
end

-- The orders open to the player at `now` (s), round (lat, lon), on the day `dayKey`: 2-4, the soonest first. venues / sights =
-- /v1/pois' lists. Each: { id, kind, group, from = { name, lat, lon, kind }, to, pickup (s), km, minutes, due (s), pay }.
function M.orders(venues, sights, lat, lon, dayKey, now)
  local here = { lat = lat, lon = lon }
  local out = {}
  for _, kind in ipairs(M.ORDER) do
    local rand = demand.rng(specials.seed(dayKey, lat, lon, 'charter', kind))
    for n = 1, 2 do                                 -- two of each kind a day at most
      local o = make(kind, venues, sights, here, rand)
      if o and o.pickup >= now + M.SOON_S then o.id = kind .. n out[#out + 1] = o end
    end
  end
  table.sort(out, function(a, b) if a.pickup ~= b.pickup then return a.pickup < b.pickup end return a.id < b.id end)
  while #out > M.SHOW[2] do table.remove(out) end
  -- too few left today (late in the day): a transfer an hour from now
  local tries = 0
  while #out < M.SHOW[1] and tries < 4 do
    tries = tries + 1
    local rand = demand.rng(specials.seed(dayKey, lat, lon, 'charter', 'late', tries))
    local at = math.floor((now + 3600) / 900 + tries) * 900
    local o = make(tries % 2 == 1 and 'transfer' or 'company', venues, sights, here, rand, at)
    if o then o.id = 'late' .. tries out[#out + 1] = o end
  end
  return out
end

-- The pay of a done order: its pay, less for lateness (the later of the pick-up and the arrival) and a rough ride
function M.settle(order, lateSec, comfort) return specials.settle(order.pay, lateSec, comfort) end

-- The group of a charter route of n stops: all on at the pick-up, off at the end
function M.group(order, n)
  return specials.group({ board = { [1] = order.group }, dest = { [1] = n }, size = order.group, last = n })
end

return M
