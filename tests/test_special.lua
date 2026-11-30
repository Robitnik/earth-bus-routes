-- Plan 011, idea 2: passengers with a wheelchair, a pram or a bicycle (special.lua and its hooks in trip.lua / dispatch.lua).
local H = dofile('tests/harness.lua')
local osm = require('earthBusRoutes/osm')
local geo = require('earthBusRoutes/geomath')
local sched = require('earthBusRoutes/schedule')
local trip = require('earthBusRoutes/trip')
local special = require('earthBusRoutes/special')
local demand = require('earthBusRoutes/demand')
local T = {}

local function route() return assert(osm.parseRoute(H.fixture('route_6964117'))) end

local function newTrip(r, o)
  o = o or {}
  local day = o.day or 2
  local trips = sched.generate(r, day)
  local d = sched.departures(trips, 1, (o.at or 10) * 3600, 1)[1]
  local opts = { density = o.density or 'high', events = false, tickets = false }
  for k, v in pairs(o.opts or {}) do opts[k] = v end
  return trip.new({ route = r, trips = trips, entry = { trip = d.trip, at = d.at }, startIndex = 1, day = day,
    clock = sched.scheduled(d.trip, 1), opts = opts, vehicle = o.vehicle })
end

-- the bus driven along the route's line; `kneel` is what the bus reports (true / false / nil: it cannot tell)
local Sim = {}
Sim.__index = Sim
local function sim(t, r) return setmetatable({ t = t, r = r, along = (r.stops[t.startIndex].along or 0), kneel = nil }, Sim) end
function Sim:frame(speed, doors)
  local lat, lon = geo.pointAt(self.r.path, self.r.cum, self.along)
  self.along = self.along + speed * 0.1
  trip.update(self.t, 0.1, { lat = lat, lon = lon, speed = speed, doorsOpen = doors, aLong = 0.2, aLat = 0.2, kneeling = self.kneel })
end
function Sim:stand(secs, doors) for _ = 1, math.floor(secs * 10 + 0.5) do self:frame(0, doors ~= false) end end
function Sim:driveTo(target, v)
  while self.along < target - 0.5 do
    local left = target - self.along
    local sp = left < 40 and math.max(0.5, v * left / 40) or v
    self:frame(math.min(sp, left * 10 + 0.1), false)
  end
  self.along = target
  self:frame(0, false)
end

local function notes(t)
  local out = {}
  for _, n in ipairs(t.score.notes) do out[#out + 1] = n.text end
  return table.concat(out, '|')
end

-- four people wait at stop 3 and nobody anywhere else; the specials among them are all of this kind
local function forced(kind, fn)
  local shares, waiting = special.shares, demand.waiting
  special.shares = function() return { [kind] = 1 } end
  demand.waiting = function(route, w, central, i) return i == 3 and 4 or 0 end
  local ok, err = pcall(fn)
  special.shares, demand.waiting = shares, waiting
  if not ok then error(err, 0) end
end

local function toStop3(t, r, kneel)
  local s = sim(t, r)
  s.kneel = kneel
  s:driveTo(r.stops[2].along, 9) s:stand(8)
  s:driveTo(r.stops[3].along, 9)
  return s
end

local function specialsAt(t, i) return special.list(t, i) or {} end

-- ---- who they are ---------------------------------------------------------------------------------------------------------

function T.a_wheelchair_is_rare_prams_ride_in_the_day_and_bicycles_in_summer_out_of_town()
  local noon = special.shares(10.5, false, 7, 'regional')
  local peak = special.shares(7.5, false, 7, 'regional')
  assert(noon.wheelchair < 0.01 and noon.wheelchair > 0)
  assert(noon.pram > peak.pram * 2, 'prams outside the rush hour')
  local july, jan = special.shares(10.5, false, 7, 'regional'), special.shares(10.5, false, 1, 'regional')
  assert(july.bike > jan.bike * 5, 'bicycles in summer')
  assert(july.bike > special.shares(10.5, false, 7, 'city').bike, 'more bicycles out of town')
  assert(special.shares(11, true, 7, 'regional').bike > july.bike, 'more at the weekend')
end

function T.at_most_two_at_a_stop_and_one_wheelchair_drawn_from_a_seed()
  local a = special.draw(40, { wheelchair = 1 }, demand.rng(5))
  assert(#a == 1 and a[1].kind == 'wheelchair', 'one wheelchair, however many want one')
  local b = special.draw(40, { pram = 1 }, demand.rng(5))
  assert(#b == special.MAX_PER_STOP)
  local c1 = special.draw(300, { pram = 0.05, bike = 0.05 }, demand.rng(77))
  local c2 = special.draw(300, { pram = 0.05, bike = 0.05 }, demand.rng(77))
  assert(#c1 == #c2 and (c1[1] or {}).kind == (c2[1] or {}).kind, 'the same seed, the same people')
  assert(#special.draw(0, { pram = 1 }, demand.rng(1)) == 0)
end

function T.the_same_trip_meets_the_same_special_passengers()
  local r = route()
  local seen = {}
  local shares, waiting = special.shares, demand.waiting
  special.shares = function() return { wheelchair = 0.02, pram = 0.05, bike = 0.05 } end
  demand.waiting = function() return 12 end
  local ok, err = pcall(function()
    for k = 1, 2 do
      local t = newTrip(r, { opts = { month = 7 } })
      local s = sim(t, r)
      for i = 2, 6 do s:driveTo(r.stops[i].along, 9) s:stand(30) end
      local list = {}
      for i = 2, 6 do for _, x in ipairs(specialsAt(t, i)) do list[#list + 1] = i .. x.kind end end
      seen[k] = table.concat(list, ',')
    end
  end)
  special.shares, demand.waiting = shares, waiting
  assert(ok, err)
  assert(seen[1] ~= '' and seen[1] == seen[2], seen[1] .. ' / ' .. seen[2])
end

function T.switched_off_nobody_is_special()
  forced('pram', function()
    local r = route()
    local t = newTrip(r, { opts = { special = false } })
    toStop3(t, r)
    assert(#specialsAt(t, 3) == 0 and trip.hud(t).special == nil)
  end)
end

-- ---- boarding them -----------------------------------------------------------------------------------------------------------

function T.a_wheelchair_waits_for_the_bus_to_kneel_then_boards_in_fifteen_seconds()
  forced('wheelchair', function()
    local r = route()
    local t = newTrip(r)
    local s = toStop3(t, r, false)
    assert(#specialsAt(t, 3) == 1, 'one wheelchair user at stop 3')
    local before = #t.onboard
    s:stand(20)                                            -- doors open, the bus not knelt
    local h = trip.hud(t)
    assert(h.special and h.special[1].kind == 'wheelchair' and h.special[1].need == 'kneel', 'the HUD asks to kneel')
    assert(h.atStop.specialLeft == 1)
    assert(not notes(t):find('Wheelchair'), 'nobody boarded yet')
    s.kneel = true
    s:stand(14)
    assert(special.pending(t) == 1, 'not yet at 14 s')
    s:stand(1.5)
    assert(special.pending(t) == 0, 'aboard after 15 s knelt')
    assert(notes(t):find('Wheelchair passenger helped'), notes(t))
    assert(#t.onboard >= before + 1)
  end)
end

function T.a_bus_that_cannot_kneel_unfolds_the_ramp_by_hand()
  forced('wheelchair', function()
    local r = route()
    local t = newTrip(r)
    local s = toStop3(t, r, nil)
    s:stand(special.BOARD_S.wheelchair + 2)
    assert(special.pending(t) == 1, 'the ramp takes longer')
    s:stand(special.RAMP_S)
    assert(special.pending(t) == 0)
  end)
end

function T.a_pram_is_slower_when_the_bus_could_kneel_and_does_not()
  forced('pram', function()
    local r = route()
    local t1, t2 = newTrip(r), newTrip(r)
    local s1, s2 = toStop3(t1, r, true), toStop3(t2, r, false)
    s1:stand(special.BOARD_S.pram + 0.5) s2:stand(special.BOARD_S.pram + 0.5)
    assert(#specialsAt(t1, 3) == 2, 'two prams at most')
    local function aboard(t) local n = 0 for _, x in ipairs(specialsAt(t, 3)) do if x.state == 'aboard' then n = n + 1 end end return n end
    assert(aboard(t1) == 1 and aboard(t2) == 0, aboard(t1) .. ' ' .. aboard(t2))
    assert(notes(t1):find('Pram helped aboard'))
  end)
end

function T.closing_the_doors_on_one_costs_and_they_start_again()
  forced('bike', function()
    local r = route()
    local t = newTrip(r)
    local s = toStop3(t, r)
    s:stand(4)                                             -- half way
    s:stand(1, false)                                      -- doors shut on the cyclist
    assert(notes(t):find('Doors closed on a passenger'), notes(t))
    assert(specialsAt(t, 3)[1].progress == 0 and trip.hud(t).special[1].need == 'doors')
    s:stand(special.BOARD_S.bike + 0.5)
    assert(specialsAt(t, 3)[1].state == 'aboard' and notes(t):find('Cyclist on board'))
  end)
end

function T.leaving_without_them_leaves_them_behind_with_a_note()
  forced('pram', function()
    local r = route()
    local t, base = newTrip(r), newTrip(r)
    local s, sb = toStop3(t, r), toStop3(base, r)
    s:stand(2)
    sb:stand(40)
    for _ = 1, 60 do s:frame(6, false) sb:frame(6, false) end
    assert(t.idx == 4 and base.idx == 4, 'both left stop 3')
    assert(notes(t):find('Pram left behind'), notes(t))
    assert(specialsAt(t, 3)[1].state == 'left')
    assert(trip.result(t).parts.service < trip.result(base).parts.service)
    assert(not notes(base):find('left behind'), notes(base))
  end)
end

function T.a_full_bus_leaves_them_without_a_fault()
  forced('pram', function()
    local r = route()
    local t = newTrip(r, { vehicle = { seats = 1, standing = 0 } })
    local s = toStop3(t, r)
    s:stand(30)
    assert(trip.hud(t).special[1].need == 'room' or #t.onboard < t.capacity)
    for _ = 1, 60 do s:frame(6, false) end
    assert(not notes(t):find('Pram left behind'), notes(t))
  end)
end

function T.the_announced_wheelchair_user_is_served_here_not_twice()
  local r = route()
  local t = newTrip(r, { opts = { events = true }, density = 'low' })
  t.dispatch.events = { { kind = 'wheelchair', stop = 3, eta = 0 } }
  local s = toStop3(t, r, true)
  local wheel = 0
  for _, x in ipairs(specialsAt(t, 3)) do if x.kind == 'wheelchair' then wheel = wheel + 1 end end
  assert(wheel == 1, 'the dispatcher\'s wheelchair user is one of the specials')
  s:stand(special.BOARD_S.wheelchair + 1)
  local _, n = notes(t):gsub('Wheelchair passenger helped', '')
  assert(n == 1, notes(t))
end

return T
