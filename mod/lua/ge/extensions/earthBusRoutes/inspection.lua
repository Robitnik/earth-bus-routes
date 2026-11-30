-- Tickets on board and the ticket inspectors (plan 013 B). Pure logic: dispatch.lua calls it when a trip begins, when the bus
-- leaves a stop and every frame; nothing here touches the game.
-- Who rides without a ticket:
--  * on the lines where the driver sells tickets (trip.tickets): a passenger whose sale the driver cut short (the doors closed and
--    the bus left while the HUD still said "Selling tickets"). The driver's fault: their price is taken back out of the revenue.
--  * on the lines with validators (city lines): a small share of those who board never validate (fare dodgers). Nobody's fault.
-- Both are counted by the stop they ride to (t.fares.unpaid / t.fares.dodge: stop index -> people) and leave with the others.
-- Inspectors board some trips at a stop (more often on city lines), ride RIDE_MIN..RIDE_MAX stops and get off; when they leave they
-- have checked everybody they rode with: every fine is money for the operator (the revenue), but each passenger the DRIVER let on
-- without a ticket costs the driver points. Drawn once per trip from a seed: a trip run twice meets the same inspectors.
local demand = require('earthBusRoutes/demand')
local scoring = require('earthBusRoutes/scoring')
local schedule = require('earthBusRoutes/schedule')
local M = {}

M.CHANCE = { city = 0.30, main = 0.30, night = 0.20, regional = 0.15 }   -- a trip meets inspectors this often (by the line's kind)
M.DODGE_SHARE = { city = 0.04, main = 0.04, night = 0.06, regional = 0 }  -- of those who board at a validator, this share never does
M.RIDE_MIN, M.RIDE_MAX = 2, 4     -- stops the inspectors ride
M.MIN_STOPS = 4                   -- a trip with fewer stops ahead meets none
M.FINE_FARES = 20                 -- a fine is worth this many fares to the operator
M.UNPAID_SERVICE = -0.02          -- each passenger the driver let ride without a ticket, found: this much of the service part (5 points)
M.UNPAID_MAX = 5                  -- ... counted for at most this many

local TEXT = { unpaid = 'Passengers without tickets', fined = 'Fare dodgers fined' }   -- notes (English; the HUD and the menu translate)

-- a destination of t.onboard: a stop index (a table with .dest / .to, should the passengers ever become tables)
local function destOf(p)
  if type(p) == 'table' then return p.dest or p.to end
  return p
end

local function sum(map)
  local n = 0
  for _, v in pairs(map) do n = n + v end
  return n
end

-- The inspectors of a trip, or nil: o = { route, startIndex, kind, clock0, tripId, day }. { board = stop, off = stop }.
function M.plan(o)
  local n = #o.route.stops
  local from = o.startIndex or 1
  if n - from < M.MIN_STOPS then return nil end
  local rand = demand.rng(demand.hashSeed(o.clock0 or 0, o.route.id or o.route.ref or '', o.tripId or 0, 'inspect'))
  if rand() >= (M.CHANCE[o.kind] or M.CHANCE.city) then return nil end
  local ride = M.RIDE_MIN + math.floor(rand() * (M.RIDE_MAX - M.RIDE_MIN + 1))
  local last = n - 1 - ride                   -- they get off before the terminus
  if last < from then ride, last = n - 1 - from, from end
  local board = from + math.floor(rand() * (last - from + 1))
  return { board = board, off = math.min(n - 1, board + ride) }
end

-- When the trip begins (dispatch.start). The inspectors only with the dispatcher's events and the tickets both on.
function M.start(t, ctx)
  local kind = schedule.kindOf(t.route, ctx)
  t.fares = { unpaid = {}, dodge = {}, kind = kind, cut = 0 }
  if t.opts.events == false or t.opts.tickets == false then return end
  local p = M.plan({ route = t.route, startIndex = t.startIndex, kind = kind, clock0 = t.clock0,
    tripId = t.entry and t.entry.trip and t.entry.trip.id or 0, day = t.day })
  if p then t.fares.insp = { board = p.board, off = p.off, on = false, done = false } end
end

-- the inspectors leave at stop i: everybody without a ticket they rode with is fined; the driver's ones cost points
local function settle(t, i, say)
  local F = t.fares
  local I = F.insp
  I.on, I.done = false, true
  local driver, dodgers = sum(F.unpaid), sum(F.dodge)
  local fined = driver + dodgers
  F.unpaid, F.dodge = {}, {}
  I.fined, I.driver = fined, driver
  if fined > 0 then
    scoring.fine(t.score, fined, t.score.fare * M.FINE_FARES)
    scoring.adjust(t.score, TEXT.fined, {})
  end
  if driver > 0 then scoring.adjust(t.score, TEXT.unpaid, { service = M.UNPAID_SERVICE * math.min(driver, M.UNPAID_MAX) }) end
  local stop = t.route.stops[i]
  if say then
    if fined > 0 then say(t, 'inspectorsOff', { stop = stop and stop.name or '', n = fined }, driver > 0 and 'bad' or 'info')
    else say(t, 'inspectorsClean', { stop = stop and stop.name or '' }, 'good') end
  end
end

-- The bus leaves stop i (dispatch.leave, before the stop index moves on). `say` = dispatch.say.
function M.leave(t, i, say)
  local F = t.fares
  if not F then return end
  -- the inspectors who rode here get off (they checked the people getting off here too); the ones boarding now are not checked
  if F.insp and F.insp.on and i >= F.insp.off then settle(t, i, say) end
  -- those riding to this stop got off (as many as did: a bus that left before everybody was out still has the rest)
  local left = 0
  for _, p in ipairs(t.onboard) do if destOf(p) == i then left = left + 1 end end
  if F.unpaid[i] then F.unpaid[i] = math.min(F.unpaid[i], left) end
  if F.dodge[i] then F.dodge[i] = math.min(F.dodge[i], left) end
  -- the people who boarded here: the last t.lastBoard of t.onboard (boarding appends, getting off here takes only this stop's)
  local boarded = math.min(t.lastBoard or 0, #t.onboard)
  if boarded > 0 then
    if t.tickets then
      -- the doors closed on a sale: the passenger at the driver rides without a ticket, and its price is not in the till
      if (t.ticketExtra or 0) > 0 and (t.timer or 0) < 0 then
        local trip = require('earthBusRoutes/trip')          -- (loaded by now: trip.lua loads dispatch.lua, which loads this)
        local cut = math.min(boarded, math.ceil(-t.timer / trip.TICKET_S - 1e-6))
        for k = 0, cut - 1 do
          local d = destOf(t.onboard[#t.onboard - k])
          if d then F.unpaid[d] = (F.unpaid[d] or 0) + 1 end
        end
        F.cut = F.cut + cut
        scoring.unpaid(t.score, cut, t.score.fare * trip.TICKET_FARE_K)
        t.timer = 0
      end
    else
      local share = M.DODGE_SHARE[F.kind] or 0
      if share > 0 then
        local rand = demand.rng(demand.hashSeed(t.route.id or t.route.ref or '', t.entry and t.entry.trip and t.entry.trip.id or 0, i, 'dodge', t.day))
        for k = 0, boarded - 1 do
          if rand() < share then
            local d = destOf(t.onboard[#t.onboard - k])
            if d then F.dodge[d] = (F.dodge[d] or 0) + 1 end
          end
        end
      end
    end
  end
  -- the inspectors board here (a stop driven past without stopping: they stay there)
  local I = F.insp
  if I and not I.on and not I.done and i == I.board then
    I.on = true
    if say then say(t, 'inspectors', { stop = (t.route.stops[i] or {}).name or '' }, 'event') end
  elseif I and not I.on and not I.done and i > I.board then
    I.done = true
  end
end

-- Every frame (dispatch.step): inspectors still on board at the terminus get off there
function M.step(t, say)
  local I = t.fares and t.fares.insp
  if I and I.on and t.phase == 'atStop' and t.idx == #t.route.stops then settle(t, t.idx, say) end
end

-- For the HUD: inspectors on board now
function M.hud(t)
  local I = t.fares and t.fares.insp
  return (I and I.on) or nil
end

-- For the tests and the summary: { unpaid = people the driver let on without a ticket and still aboard, dodgers, cut = all the
-- driver let on so, fined }
function M.counts(t)
  local F = t.fares
  if not F then return { unpaid = 0, dodgers = 0, cut = 0, fined = 0 } end
  return { unpaid = sum(F.unpaid), dodgers = sum(F.dodge), cut = F.cut, fined = F.insp and F.insp.fined or 0 }
end

return M
