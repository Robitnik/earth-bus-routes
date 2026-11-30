-- Passengers who need more than an open door (plan 011, idea 2): a wheelchair user, somebody with a pram, a cyclist with a bicycle.
-- A few of those who wait at a stop are one of them, drawn from a seed (the line, the trip, the stop, the day), so the same trip
-- meets the same people. They board through the middle door, one at a time, beside the stream at the front door:
--   * a wheelchair needs the bus knelt (a bus that can kneel: the stock bus controller's electrics.values.kneel); a bus that
--     cannot kneel gets its ramp unfolded by hand, which takes RAMP_S longer;
--   * a pram boards slower into a bus that could kneel and does not;
--   * a bicycle just takes its time.
-- Each one boards only while the doors are open (and, the wheelchair, the bus knelt); closing the doors in the middle of it sends
-- them back (a note and a few comfort points); driving off without them leaves them behind (a note and some service points),
-- helping them on is worth a few. A bus with no room left leaves them without a fault: there was no room.
-- Pure logic (tests/test_special.lua): trip.lua calls make / arrive / serve / leave, the HUD gets M.hud.
local demand = require('earthBusRoutes/demand')
local scoring = require('earthBusRoutes/scoring')
local M = {}

M.KINDS = { 'wheelchair', 'pram', 'bike' }
M.MAX_PER_STOP = 2          -- the middle door's space: at most this many at one stop (and one wheelchair)
M.BOARD_S = { wheelchair = 15, pram = 6, bike = 8 }   -- seconds at the open middle door (the same 15 s as the dispatcher's event)
M.RAMP_S = 10               -- a bus that cannot kneel: the driver unfolds the ramp by hand
M.SLOW_K = 0.6              -- a pram into a bus that could kneel and does not: this fast

-- What each outcome is worth (fractions of the score's parts, as scoring.adjust takes them): about +10 / +5 / +4 points for
-- helping, -15 / -8 / -5 for leaving them, -6 for the doors closed on one
M.HELPED = { wheelchair = { service = 0.03, comfort = 0.02 }, pram = { service = 0.02 }, bike = { service = 0.015 } }
M.LEFT = { wheelchair = { service = -0.04, comfort = -0.02 }, pram = { service = -0.03 }, bike = { service = -0.02 } }
M.DOORS = { comfort = -0.03 }
-- the notes (English; the HUD and the menu translate them). The wheelchair's are the dispatcher's own (dispatch.lua).
M.TEXT = {
  wheelchair = { helped = 'Wheelchair passenger helped', left = 'Wheelchair passenger left behind' },
  pram = { helped = 'Pram helped aboard', left = 'Pram left behind' },
  bike = { helped = 'Cyclist on board', left = 'Cyclist left behind' },
  doors = 'Doors closed on a passenger',
}

local URBAN = { city = true, main = true, night = true }

-- The share of those who board at this hour that are each kind (a person's chance). Rough figures: a wheelchair user is rare
-- (well under 1 % of trips), prams ride outside the rush hours on weekdays and in the day at the weekend, bicycles in the warm
-- months and more on the lines out of town.
function M.shares(hour, weekend, month, kind)
  local day = hour >= 8 and hour < 19
  local wheel = day and 0.004 or 0.0015
  local pram
  if weekend then pram = (hour >= 9 and hour < 18) and 0.03 or 0.004
  elseif (hour >= 6.5 and hour < 8.5) or (hour >= 15.5 and hour < 17.5) then pram = 0.01
  elseif hour >= 8.5 and hour < 18 then pram = 0.035
  elseif hour >= 18 and hour < 20 then pram = 0.012
  else pram = 0.002 end
  local urban = URBAN[kind or 'city'] == true
  if urban then pram = pram * 1.2 else pram = pram * 0.6 end
  month = tonumber(month) or 6
  local bike
  if month >= 5 and month <= 9 then bike = urban and 0.008 or 0.022
  elseif month == 4 or month == 10 then bike = urban and 0.004 or 0.01
  else bike = 0.0015 end
  if weekend then bike = bike * 1.5 end
  if hour < 6 or hour >= 22 then bike = bike * 0.5 end
  return { wheelchair = wheel, pram = pram, bike = bike }
end

-- Who of `n` waiting people are special: a list of { kind } (at most MAX_PER_STOP, one wheelchair), from `rand`
function M.draw(n, shares, rand)
  local out, wheel = {}, false
  for _ = 1, n do
    if #out >= M.MAX_PER_STOP then break end
    local r, acc = rand(), 0
    for _, kind in ipairs(M.KINDS) do
      acc = acc + (shares[kind] or 0)
      if r < acc then
        if kind ~= 'wheelchair' or not wheel then
          out[#out + 1] = { kind = kind }
          if kind == 'wheelchair' then wheel = true end
        end
        break
      end
    end
  end
  return out
end

local function on(t) return t.opts == nil or t.opts.special ~= false end
local function hourOf(t) return (t.clock / 3600) % 24 end

-- The crowd of stop i has just been made (t.waiting): who of them is special. A wheelchair user the dispatcher announced for
-- this stop (dispatch.lua) is one of them, and from now on this module serves them (the dispatcher's own count stops).
-- Returns how many people were added to the crowd (the announced wheelchair user, when the crowd had nobody like that).
function M.make(t, i, kind)
  if not on(t) then return 0 end
  t.specials = t.specials or {}
  local n = t.waiting or 0
  local rand = demand.rng(demand.hashSeed(t.route.id or t.route.ref, t.entry and t.entry.trip.id or 0, i, 'special', t.day))
  local list = M.draw(n, M.shares(hourOf(t), t.day >= 6, t.opts and t.opts.month, kind), rand)
  for k, s in ipairs(list) do s.state, s.progress, s.n = 'waiting', 0, k end
  t.specials[i] = list
  return M.adopt(t, i)
end

-- A wheelchair user the dispatcher announced for stop i (dispatch.lua, its event fires 700 m before the stop: before or after the
-- crowd is made) becomes one of the specials, and from then on this module serves them. Returns 1 when the crowd got one more
-- person (the crowd had nobody in a wheelchair), else 0.
function M.adopt(t, i)
  local ex = t.extra and t.extra[i]
  local list = t.specials and t.specials[i]
  if not (list and ex and ex.wheelchair and not ex.wheelDone and not ex.special) then return 0 end
  ex.special = true
  for _, s in ipairs(list) do if s.kind == 'wheelchair' then return 0 end end
  table.insert(list, 1, { kind = 'wheelchair', announced = true, state = 'waiting', progress = 0, n = 0 })
  if #list > M.MAX_PER_STOP then table.remove(list) end
  return 1
end

-- the specials of stop i (or the current one) still to board
function M.list(t, i) return t.specials and t.specials[i or t.idx] or nil end

function M.pending(t, i)
  local n = 0
  for _, s in ipairs(M.list(t, i) or {}) do if s.state == 'waiting' or s.state == 'boarding' then n = n + 1 end end
  return n
end

-- The bus stands at the stop: the crowd may have shrunk since it was made (a stop closed by the dispatcher): no more specials
-- than people. Returns how many of the waiting are specials (the rest board at the front door).
function M.arrive(t)
  local list = M.list(t)
  if not list then return 0 end
  t.waiting = (t.waiting or 0) + M.adopt(t, t.idx)
  local n = t.waiting
  while #list > n do table.remove(list) end
  return M.pending(t)
end

local function needOf(s, kneeling)
  if s.kind == 'wheelchair' and kneeling == false then return 'kneel' end
  return nil
end

-- Every frame at the stop, beside the stream at the front door (trip.lua: serve). kneeling: true / false, nil when the bus
-- cannot tell (no kneeling: the ramp by hand).
function M.serve(t, dt, doorsOpen, kneeling)
  local list = M.list(t)
  if not list then return end
  local s
  for _, x in ipairs(list) do if x.state == 'waiting' or x.state == 'boarding' then s = x break end end
  if not s then return end
  s.need = nil
  if not doorsOpen then
    if s.state == 'boarding' and s.progress > 0 and not s.closedOn then
      s.closedOn = true
      scoring.adjust(t.score, M.TEXT.doors, M.DOORS)
    end
    if s.state == 'boarding' then s.state, s.progress = 'waiting', 0 end
    s.need = 'doors'
    return
  end
  if #t.onboard >= t.capacity then s.need = 'room' return end
  local need = needOf(s, kneeling)
  if need then s.need = need return end
  s.state = 'boarding'
  local total = M.BOARD_S[s.kind] or 8
  if s.kind == 'wheelchair' and kneeling == nil then total = total + M.RAMP_S end
  local rate = (s.kind == 'pram' and kneeling == false) and M.SLOW_K or 1
  s.total = total
  s.progress = s.progress + dt * rate
  if s.progress >= total then
    s.state = 'aboard'
    local rand = demand.rng(demand.hashSeed(t.route.id or t.route.ref, t.entry and t.entry.trip.id or 0, t.idx, 'sp', s.n, t.day))
    t.onboard[#t.onboard + 1] = demand.destination(t.route, t.w, t.central, t.idx, hourOf(t), t.day >= 6, rand)
    t.boarded = t.boarded + 1
    t.lastBoard = t.lastBoard + 1
    scoring.adjust(t.score, M.TEXT[s.kind].helped, M.HELPED[s.kind])
    if s.kind == 'wheelchair' then
      local ex = t.extra and t.extra[t.idx]
      if ex and ex.wheelchair then ex.wheelDone = true end
    end
    t.events[#t.events + 1] = { name = 'specialAboard', data = { kind = s.kind, index = t.idx } }
  end
end

-- The bus leaves stop i (or drove past it: `missed`, the stop's own fault is noted already): who did not get on stays.
-- Returns how many were left behind.
function M.leave(t, i, missed)
  local list = M.list(t, i)
  if not list then return 0 end
  local left = 0
  local full = #t.onboard >= (t.capacity or math.huge)
  for _, s in ipairs(list) do
    if s.state == 'waiting' or s.state == 'boarding' then
      s.state = 'left'
      left = left + 1
      if not missed and not full then scoring.adjust(t.score, M.TEXT[s.kind].left, M.LEFT[s.kind]) end
    end
  end
  local ex = t.extra and t.extra[i]
  if ex and ex.special and ex.wheelchair then ex.wheelDone = true end
  return left
end

-- For the HUD's line at the stop: { { kind, state, need = 'kneel' | 'doors' | 'room' | nil, left = s } } of the current stop,
-- or nil. Before the bus is there: who waits (the list without states).
function M.hud(t)
  local list = M.list(t)
  if not list or #list == 0 then return nil end
  local out = {}
  for _, s in ipairs(list) do
    if s.state ~= 'left' then
      local left
      if s.state == 'boarding' and s.total then left = math.max(0, math.ceil(s.total - s.progress)) end
      out[#out + 1] = { kind = s.kind, state = s.state, need = s.need, left = left }
    end
  end
  return #out > 0 and out or nil
end

return M
