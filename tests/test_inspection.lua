-- Plan 013 B: tickets on board and the ticket inspectors (inspection.lua and its hooks in dispatch.lua / trip.lua / scoring.lua).
local H = dofile('tests/harness.lua')
local osm = require('earthBusRoutes/osm')
local geo = require('earthBusRoutes/geomath')
local sched = require('earthBusRoutes/schedule')
local trip = require('earthBusRoutes/trip')
local inspection = require('earthBusRoutes/inspection')
local T = {}

local function route(kind)
  local r = assert(osm.parseRoute(H.fixture('route_6964117')))
  r.kind = kind or r.kind
  return r
end

local function newTrip(r, o)
  o = o or {}
  local trips = sched.generate(r, 2)
  local start = o.startIndex or 1
  local d = sched.departures(trips, start, (o.at or 8) * 3600, 1)[1]
  local opts = { density = o.density or 'high' }
  for k, v in pairs(o.opts or {}) do opts[k] = v end
  local t = trip.new({ route = r, trips = trips, entry = { trip = d.trip, at = d.at }, startIndex = start, day = 2,
    clock = sched.scheduled(d.trip, start), opts = opts })
  t.dispatch.events = {}                        -- (the other events of the dispatcher stay out of these tests)
  return t
end

local Sim = {}
Sim.__index = Sim
local function sim(t) return setmetatable({ t = t, r = t.route, along = (t.route.stops[t.startIndex].along or 0) }, Sim) end
function Sim:frame(speed, doors)
  local lat, lon = geo.pointAt(self.r.path, self.r.cum, self.along)
  self.along = self.along + speed * 0.1
  trip.update(self.t, 0.1, { lat = lat, lon = lon, speed = speed, doorsOpen = doors, aLong = 0.4, aLat = 0.4 })
end
function Sim:stand(secs, doors) for _ = 1, math.floor(secs * 10) do self:frame(0, doors ~= false) end end
function Sim:leave() for _ = 1, 30 do self:frame(6, false) if self.t.phase == 'approach' then return end end end
-- drives to stop i and stands there with the doors open until everybody is in and out, then (unless `stay`) leaves
function Sim:serve(i, stay)
  local target = self.r.stops[i].along
  while self.along < target - 0.5 do self:frame(math.min(9, (target - self.along) * 10 + 0.1), false) end
  self.along = target
  self:stand(2)
  local n = 0
  while (self.t.phase ~= 'atStop' or self.t.alightLeft > 0 or self.t.boardLeft > 0 or self.t.timer < 0) and n < 3000 do
    self:frame(0, true) n = n + 1
  end
  if not stay then self:stand(1, false) self:leave() end
end

local function notes(t)
  local out = {}
  for _, n in ipairs(t.score.notes) do out[#out + 1] = n.text end
  return table.concat(out, '|')
end

-- ---- planning ---------------------------------------------------------------------------------------------------------------------------

function T.inspectors_are_drawn_from_a_seed_ride_two_to_four_stops_and_leave_before_the_terminus()
  local r = route('city')
  local seen = 0
  for seed = 1, 300 do
    local o = { route = r, startIndex = 1, kind = 'city', clock0 = seed * 61, tripId = seed }
    local a, b = inspection.plan(o), inspection.plan(o)
    assert((a == nil) == (b == nil) and (not a or (a.board == b.board and a.off == b.off)), 'the same seed, the same inspectors')
    if a then
      seen = seen + 1
      assert(a.board >= 1 and a.off > a.board and a.off <= #r.stops - 1, ('board %d off %d of %d'):format(a.board, a.off, #r.stops))
      assert(a.off - a.board >= inspection.RIDE_MIN and a.off - a.board <= inspection.RIDE_MAX)
    end
  end
  assert(seen > 50 and seen < 140, 'about a third of the city trips: ' .. seen)
  local reg = 0
  for seed = 1, 300 do if inspection.plan({ route = r, startIndex = 1, kind = 'regional', clock0 = seed * 61, tripId = seed }) then reg = reg + 1 end end
  assert(reg < seen, ('fewer on regional lines: %d vs %d'):format(reg, seen))
  assert(inspection.plan({ route = r, startIndex = #r.stops - 3, kind = 'city', clock0 = 1 }) == nil, 'too few stops left: none')
end

function T.no_inspectors_with_the_events_or_the_tickets_switched_off_but_the_fares_are_still_kept()
  for seed = 1, 40 do
    local off = newTrip(route('city'), { at = 6 + seed * 0.25, opts = { events = false } })
    assert(off.fares and off.fares.insp == nil)
    local off2 = newTrip(route('city'), { at = 6 + seed * 0.25, opts = { tickets = false } })
    assert(off2.fares and off2.fares.insp == nil)
  end
end

-- ---- who rides without a ticket ---------------------------------------------------------------------------------------------------------

-- a big queue at the first stop of a suburban line; the bus leaves while the last buyer still pays (cut) or after (waited)
local function sale(cut)
  local t = newTrip(route('regional'))
  t.fares.insp = nil
  local s = sim(t)
  s:stand(1)
  t.boardLeft = 40
  local n = 0
  while n < 4000 do
    s:frame(0, true) n = n + 1
    if t.boardLeft <= 0 and (cut and t.timer < 0 or not cut and t.timer >= 0) then break end
    if cut and t.boardLeft > 0 and t.timer < -1 and t.ticketExtra >= 3 then break end      -- (a sale in the middle of the queue)
  end
  local revenueBefore, ticketsBefore = t.score.revenue, t.score.tickets or 0
  s:leave()
  return t, revenueBefore, ticketsBefore
end

function T.closing_the_doors_on_a_ticket_sale_leaves_a_passenger_without_a_ticket_and_its_price_out_of_the_till()
  local t, rev, sold = sale(true)
  assert(t.idx == 2, 'the bus left')
  local c = inspection.counts(t)
  assert(c.cut == 1 and c.unpaid == 1, ('one passenger rides without a ticket: cut %d unpaid %d'):format(c.cut, c.unpaid))
  local price = t.score.fare * trip.TICKET_FARE_K
  -- (departing adds the base fares of those who boarded; the ticket of the cut sale comes out)
  assert((t.score.tickets or 0) == sold - 1, 'one ticket fewer sold')
  local boarded = t.score.passengers
  assert(math.abs(t.score.revenue - (rev + boarded * t.score.fare - price)) < 1e-6, 'its price is not in the revenue')
  local w = sale(false)
  assert(inspection.counts(w).cut == 0, 'waiting for the sale: everybody has a ticket')
  assert(not trip.hud(w).selling, 'the last sale finished while the doors stayed open')
end

function T.on_a_city_line_a_few_never_validate_and_the_count_is_the_same_each_run()
  local function run()
    local t = newTrip(route('city'))
    t.fares.insp = nil
    local s = sim(t)
    s:stand(1)
    t.boardLeft = 80
    for _ = 1, 4000 do s:frame(0, true) if t.boardLeft <= 0 then break end end
    s:leave()
    return inspection.counts(t)
  end
  local a, b = run(), run()
  assert(a.dodgers == b.dodgers and a.cut == 0, 'deterministic, and the driver sold nothing')
  assert(a.dodgers >= 0 and a.dodgers <= 12, 'a small share: ' .. a.dodgers)
end

function T.those_without_a_ticket_get_off_with_the_others()
  local t = newTrip(route('city'))
  t.fares.insp = nil
  t.onboard = { 3, 3, 5 }
  t.lastBoard = 0
  t.fares.dodge = { [3] = 2, [5] = 1 }
  t.fares.unpaid = { [3] = 1 }
  t.onboard = { 5 }                               -- the two riding to stop 3 got off there
  inspection.leave(t, 3)
  local c = inspection.counts(t)
  assert(c.dodgers == 1 and c.unpaid == 0, ('only the one riding on is left: %d %d'):format(c.dodgers, c.unpaid))
end

-- ---- the inspectors -----------------------------------------------------------------------------------------------------------------------

local function said(t)
  local out = {}
  local d = t.dispatch
  if d.cur then out[#out + 1] = d.cur.key end
  for _, m in ipairs(d.queue) do out[#out + 1] = m.key end
  return table.concat(out, '|')
end

function T.inspectors_fine_the_dodgers_for_the_operator_without_a_penalty_for_the_driver()
  local t = newTrip(route('city'), { density = 'low' })
  t.fares.insp = { board = 2, off = 4, on = false, done = false }
  local s = sim(t)
  s:stand(1) s:serve(1)
  s:serve(2)
  assert(inspection.hud(t) == true and said(t):find('inspectors'), 'they boarded at stop 2: ' .. said(t))
  assert(trip.hud(t).dispatch.key == 'inspectors')
  t.fares.dodge[6] = 2                          -- two dodgers ride on to stop 6
  s:serve(3)
  assert(inspection.hud(t), 'still on board after stop 3')
  local rev = t.score.revenue
  s:serve(4)
  assert(not inspection.hud(t), 'they got off at stop 4')
  local c = inspection.counts(t)
  assert(c.fined == 2 and c.dodgers == 0, 'two fined: ' .. c.fined)
  assert(t.score.revenue - rev >= 2 * inspection.FINE_FARES * t.score.fare - 1e-6, 'the fines are revenue')
  assert(notes(t):find('Fare dodgers fined') and not notes(t):find('Passengers without tickets'), notes(t))
  assert(said(t):find('inspectorsOff'), said(t))
  assert(not t.score.adj or t.score.adj.service >= 0, 'the driver loses nothing for dodgers')
  assert((trip.result(t).counts.fines or 0) == 2)
end

function T.a_passenger_the_driver_let_on_without_a_ticket_costs_points_when_found()
  local t = newTrip(route('regional'), { density = 'low' })
  t.fares.insp = { board = 2, off = 3, on = false, done = false }
  t.fares.unpaid[5] = 1
  t.onboard[#t.onboard + 1] = 5
  local s = sim(t)
  s:stand(1) s:serve(1)
  s:serve(2)
  s:serve(3)
  assert(notes(t):find('Passengers without tickets'), notes(t))
  local n = t.score.notes[#t.score.notes]
  assert(n.text == 'Passengers without tickets' and n.points == -5, 'five points: ' .. tostring(n.points))
  assert(t.score.adj.service < 0, 'the service part lost')
  local clean = newTrip(route('regional'), { density = 'low' })
  clean.fares.insp = { board = 2, off = 3, on = false, done = false }
  local s2 = sim(clean)
  s2:stand(1) s2:serve(1) s2:serve(2) s2:serve(3)
  assert(said(clean):find('inspectorsClean') and not notes(clean):find('Passengers without tickets'), said(clean))
end

function T.inspectors_whose_stop_was_driven_past_do_not_board_and_late_ones_leave_at_the_terminus()
  local t = newTrip(route('city'))
  t.fares.insp = { board = 2, off = 3, on = false, done = false }
  inspection.leave(t, 3)                        -- (stop 2 was never served)
  assert(t.fares.insp.done and not inspection.hud(t))
  local r = route('city')
  local e = newTrip(r, { startIndex = #r.stops - 2, density = 'low' })
  e.fares.insp = { board = #r.stops - 2, off = #r.stops - 1, on = false, done = false }
  local s = sim(e)
  s:stand(1) s:serve(#r.stops - 2)
  assert(inspection.hud(e))
  local target = r.stops[#r.stops - 1].along
  while s.along < target + 200 do s:frame(9, false) end          -- their stop is driven past
  assert(inspection.hud(e), 'still on board')
  s:serve(#r.stops, true)
  assert(not inspection.hud(e) and e.fares.insp.done, 'they got off at the terminus')
end

return T
