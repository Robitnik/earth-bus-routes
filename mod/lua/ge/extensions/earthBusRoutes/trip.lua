-- One bus trip: stops, doors, passengers, timetable and score. A state machine fed with samples of the bus
-- ({lat, lon, speed, aLong, aLat, doorsOpen}) every frame; it never touches the game, so the tests drive it with a
-- simulated bus. Times are seconds; `clock` is the time of day (s from midnight) the trip runs on.
local geo = require('earthBusRoutes/geomath')
local demand = require('earthBusRoutes/demand')
local scoring = require('earthBusRoutes/scoring')
local cabin = require('earthBusRoutes/cabin')
local schedule = require('earthBusRoutes/schedule')
local dispatch = require('earthBusRoutes/dispatch')
local connections = require('earthBusRoutes/connections')
local informer = require('earthBusRoutes/informer')
local rules = require('earthBusRoutes/rules')
local speedlimit = require('earthBusRoutes/speedlimit')
local markers = require('earthBusRoutes/markers')
local special = require('earthBusRoutes/special')    -- wheelchairs, prams and bicycles (plan 011)
local M = {}

M.ZONE_M = 35            -- the bus is "at" a stop this near its platform ...
M.ZONE_ALONG_M = 35      -- ... or this far along the road from it, while on the road (a platform across a wide street)
M.ZONE_OFF_M = 45        -- on the road: this near the route's line
M.LOST_M = 60            -- farther from the line than this: the place on the road is looked for again
M.ALONG_BACK_M = 40      -- the place along the road moves on from here: a little back ...
M.ALONG_AHEAD_M = 400    -- ... and this far ahead (the same road out and back: the way back is not taken for the way out)
M.START_NEAR_M = 120     -- a trip that begins this near its first stop begins standing there
M.APPROACH_M = 200       -- the crowd of a stop is made when the bus gets this near
M.PASSED_M = 60          -- farther than this after the zone without having stopped: the stop was passed
M.ZONE_FAR_M = 25        -- this much farther along the road than the zone: not at the stop, however near in a straight line
M.ZONE_BAY_M = 18        -- a stop off the line: this near the middle of its bay is at it
M.ZONE_SURE_M = 15       -- this near the stop's object is at it, wherever the place along the road says the bus is
M.OFF_LINE_PASS_M = 300  -- a stop off the line: passed once the line's road went on this far beyond it
M.STOP_SPEED = 1.0       -- m/s: slower than this the bus stands
M.GO_SPEED = 2.0         -- m/s: faster than this after standing it has left
M.NO_DOORS_DWELL_S = 3   -- a vehicle without doors: standing this long counts as doors open
M.END_DWELL_S = 3        -- at the terminus the trip ends this long after the last passenger is out
-- tickets sold by the driver (suburban and intercity lines only; short on purpose, no mini-game)
M.TICKET_SHARE = 0.25    -- of those who board buy a ticket from the driver
M.TICKET_S = 1.5         -- each one holds the doors this much longer
M.TICKET_MAX_S = 12      -- the dwell at one stop grows by at most this much
M.TICKET_FARE_K = 2      -- the price of a ticket in fares
M.PRESS_MIN_M, M.PRESS_MAX_M = 120, 350   -- a passenger for the next stop presses the button somewhere this far before it ...
M.PRESS_SHARE = 0.7      -- ... never sooner than this share of the way from the stop before ...
M.PRESS_AFTER_S = 6      -- ... nor in the first seconds after leaving it
M.PASS_PLAUSIBLE = 0.6   -- a stop counts as driven past only after the bus covered this share of the road to it (a jump of the
                         -- place along the road onto another part of it near by is not a miss)

-- plan = { route, trips (timetable) or nil, entry (the chosen scheduled trip) or nil, startIndex, day, clock (s),
--          opts = { density, difficulty, timeScale, weather }, vehicle = { bus, seats, standing } }
function M.new(plan)
  local route = plan.route
  local w, central = demand.stopWeights(route, plan.ctx)
  local capacity, seats = demand.capacity(plan.vehicle)
  local t = {
    route = route, entry = plan.entry, trips = plan.trips, day = plan.day or 2, opts = plan.opts or {},
    w = w, central = central, capacity = capacity, seats = seats,
    clock = plan.clock, clock0 = plan.clock, elapsed = 0,
    idx = plan.startIndex or 1, startIndex = plan.startIndex or 1,
    phase = 'approach', onboard = {}, requested = false,
    waiting = nil, boarded = 0, alighted = 0, lastBoard = 0, lastAlight = 0, leftBehind = 0,
    timer = 0, standing = 0, doorWasOpen = false, doorOpenedHere = false, minDist = math.huge, inZone = false,
    arrivedAt = nil, finished = false, along = (route.stops[plan.startIndex or 1] or {}).along or 0, off = 0, alongTimer = 0, dist = nil, lastDeparture = nil,
    events = {}, departedStops = 0, notes = {},
    outcome = {},                    -- index -> 'served' | 'missed' | 'passed' (driven by, nobody needed it): the markers' colours
    conn = {}, offered = {}, announced = {}, connCount = 0, connOffers = 0, waived = 0,   -- transfers (connections.lua)
    ticketExtra = 0,                                                                      -- seconds of ticket selling at this stop
    odo = 0, odoMark = 0, alongMark = (route.stops[plan.startIndex or 1] or {}).along,    -- metres driven; where they were counted from
    pressed = false, leftAt = nil,                                                        -- the stop button
  }
  t.score = scoring.new({ difficulty = t.opts.difficulty, bus = not plan.vehicle or plan.vehicle.bus ~= false,
    planned = #route.stops - t.startIndex + 1, weights = plan.weights })
  t.group = plan.group                -- a fixed group (specials.lua: a tour, a school run, a charter) instead of the passenger model
  t.phase = 'start'                                     -- begins standing at the chosen first stop
  local kind = schedule.kindOf(route, plan.ctx)
  t.kind = kind
  t.tickets = t.opts.tickets ~= false and kind ~= 'city' and kind ~= 'main' and not plan.group
  t.stayed = {}                                         -- stop index -> people left standing there (the figures stay, crowd.lua)
  dispatch.start(t, plan.ctx, function(i) return M.scheduledArrival(t, i) end)
  t.rules = rules.new({ on = t.opts.rules ~= false, left = speedlimit.leftHand(route.limitInfo and route.limitInfo.cc) })
  return t
end

-- Where the bus is along the route's road (t.along) and how far off the line (t.off, nil: nowhere near). A road driven out and
-- back (or a loop crossing itself) passes the same place twice: of the places the bus could be, the one that keeps the trip
-- moving on from where it was wins (a short step ahead, a little back), unless another is clearly nearer the line.
M.ALONG_PULL = 0.02      -- metres of distance from the line one metre of jump along the road is worth
function M.trackAlong(t, lat, lon)
  local best, bestScore
  for _, c in ipairs(geo.alongCandidates(t.route.path, t.route.cum, lat, lon, M.LOST_M, 10)) do
    if c.off <= M.LOST_M then
      local d = c.along - t.along
      local score = c.off + M.ALONG_PULL * math.abs(d) + ((d >= -M.ALONG_BACK_M and d <= M.ALONG_AHEAD_M) and 0 or 1000)
      if not bestScore or score < bestScore then best, bestScore = c, score end
    end
  end
  if best then t.along, t.off = best.along, best.off else t.off = nil end
end

-- metres along the road between the bus and the stop, while the bus is on the road; else nil
local function alongDelta(t, stop)
  if t.off ~= nil and t.off <= M.ZONE_OFF_M and stop.along then return math.abs(t.along - stop.along) end
end

-- a stop whose object (platform, pole) stands off the route's line: on a parallel road, in a bay, at a station
local function offLine(stop) return (tonumber(stop.off) or 0) > markers.NEAR_LINE_M end

-- the middle of a stop's bay, where the bus stands (markers.zone): kept on the stop
local function bayOf(t, stop)
  if stop.bayLat == nil then
    local z = markers.zone(t.route, stop.along or 0, stop)
    stop.bayLat, stop.bayLon = z and z.centre[1] or false, z and z.centre[2] or false
  end
  if stop.bayLat then return stop.bayLat, stop.bayLon end
end

local function inStopZone(t, stop)
  if offLine(stop) then
    -- the line's road only passes by (or the timetable's place of the stop is off the road): at the bay beside the object is there
    local la, lo = bayOf(t, stop)
    if la and t.busLat and geo.dist(t.busLat, t.busLon, la, lo) <= M.ZONE_BAY_M then return true end
  end
  if t.dist <= M.ZONE_SURE_M then return true end
  local d = alongDelta(t, stop)
  -- near in a straight line but far along the road: another part of it (a loop round to a stop on the road beside), not the stop
  if d ~= nil and d > M.ZONE_ALONG_M + M.ZONE_FAR_M then return false end
  if t.dist <= M.ZONE_M then return true end
  return d ~= nil and d <= M.ZONE_ALONG_M
end

-- has the bus driven far enough since the last stop to be past this one? (the road from the stop before, by the odometer)
local function couldBePast(t, stop)
  if not (stop.along and t.alongMark) then return true end
  return (t.odo - t.odoMark) >= M.PASS_PLAUSIBLE * (stop.along - t.alongMark) - 80
end

local function passedStop(t, stop)
  if not couldBePast(t, stop) then return false end
  local onLine = t.off ~= nil and stop.along ~= nil
  local stillAhead = onLine and t.along < stop.along - M.ZONE_ALONG_M      -- the road still leads to it
  -- a stop off the line is reached off it (round a block, by the road beside): room to get there before it counts as passed
  local far = offLine(stop) and M.OFF_LINE_PASS_M or M.PASSED_M
  if t.inZone and not stillAhead and t.dist > far and t.dist > t.minDist + 20 then return true end   -- drove away from it
  return onLine and t.along > stop.along + far and t.dist > math.max(M.PASSED_M, far * 0.5)   -- the road went on past it
end

local function mark(t, stop)
  t.odoMark, t.alongMark = t.odo, stop and stop.along or t.along
  t.pressed = false
end

-- how near the stop a passenger presses the button: a fixed draw per stop and trip, shorter when the stops are close together
local function pressDist(t, i)
  local stops = t.route.stops
  local here, before = stops[i], stops[i - 1]
  local rand = demand.rng(demand.hashSeed(t.route.id or t.route.ref, t.entry and t.entry.trip.id or 0, i, 'press', t.day))
  local d = M.PRESS_MIN_M + (M.PRESS_MAX_M - M.PRESS_MIN_M) * rand()
  if here and before and here.along and before.along then d = math.min(d, math.max(40, M.PRESS_SHARE * (here.along - before.along))) end
  return d
end

local function emit(t, name, data) t.events[#t.events + 1] = { name = name, data = data } end
function M.takeEvents(t) local e = t.events t.events = {} return e end

local function hour(t) return (t.clock / 3600) % 24 end
local function weekend(t) return t.day >= 6 end

function M.stop(t, i) return t.route.stops[i or t.idx] end

-- Scheduled arrival / departure (s from midnight) at stop i for the chosen trip, nil when driving free
function M.scheduledArrival(t, i)
  if not t.entry then return nil end
  return t.entry.trip.start + (t.entry.trip.arr[i or t.idx] or 0)
end

function M.scheduledDeparture(t, i)
  if not t.entry then return nil end
  return t.entry.trip.start + (t.entry.trip.dep[i or t.idx] or 0)
end

-- seconds since the previous bus left here: the headway, longer when we are late (people pile up)
local function sinceLast(t, i)
  local headway = 600
  if t.trips and t.entry then
    local id = t.entry.trip.id
    local prev = t.trips[id - 1]
    if prev then headway = math.max(60, (t.entry.trip.start + (t.entry.trip.dep[i] or 0)) - (prev.start + (prev.dep[i] or 0))) end
  end
  local late = 0
  local sched = M.scheduledArrival(t, i)
  if sched then late = math.max(0, t.clock - sched) end
  -- an AI bus of the same line that took the people of this stop a moment ago leaves fewer (demand.lua, shared stops)
  local stop = t.route.stops[i]
  return demand.sharedSince(demand.book, stop and stop.lat, stop and stop.lon, demand.lineKey(t.route), t.clock, headway + late)
end

local function makeWaiting(t)
  local i = t.idx
  if t.group then t.waiting = t.group.board[i] or 0 return end      -- a fixed group: exactly these get on here
  local n = demand.waiting(t.route, t.w, t.central, i, hour(t), weekend(t), sinceLast(t, i),
    { tripId = t.entry and t.entry.trip.id or 0, day = t.day, density = t.opts.density, weather = t.opts.weather })
  t.waiting = dispatch.adjustWaiting(t, i, n)
  t.waiting = t.waiting + special.make(t, i, t.kind)     -- who of them has a wheelchair, a pram, a bicycle
end

local function onboardFor(t, i)
  local n = 0
  for _, d in ipairs(t.onboard) do if d == i then n = n + 1 end end
  return n
end

-- Does the next stop need the bus? (somebody gets off, or people wait)
local function needed(t)
  if dispatch.closed(t, t.idx) then return false end             -- a stop out of service: driving past is no fault
  return dispatch.requested(t, t.idx) or onboardFor(t, t.idx) > 0 or (t.waiting or 0) > 0 or t.idx == #t.route.stops
end

local function startStopping(t, sample)
  t.phase = 'atStop'
  t.arrivedAt = t.clock
  t.timer, t.timerA, t.standing, t.doorOpenedHere = 0, 0, 0, false
  t.ticketExtra = 0
  t.alightLeft = onboardFor(t, t.idx)
  if t.idx == #t.route.stops then t.alightLeft = #t.onboard end
  if t.waiting == nil then makeWaiting(t) end
  local specials = special.arrive(t)                     -- (they board at the middle door, special.lua)
  t.boardLeft = (t.waiting or 0) - specials
  t.lastBoard, t.lastAlight = 0, 0
  local sched = M.scheduledArrival(t, t.idx)
  local delta = sched and (t.clock - sched) or nil
  if t.waitStart and t.departedStops == 0 and t.idx == t.startIndex then delta = 0 end      -- began early on purpose: waits here for the departure
  if delta and delta > 0 then delta = math.max(0, delta - t.waived) end   -- time spent waiting for a connection is not lateness
  t.arrivalDelta = delta
  scoring.arrived(t.score, delta)
  local due = t.group and t.group.due and t.group.due[t.idx]       -- a school run after the bell
  if due and t.clock > due then scoring.adjust(t.score, t.group.dueNote or 'Late', { service = -(t.group.duePenalty or 0.2) }) end
  t.requested = false
  connections.arrive(t)
  emit(t, 'arrived', { index = t.idx, stop = M.stop(t), delta = delta })
end

local function finish(t)
  t.finished, t.phase = true, 'finished'
  t.result = scoring.result(t.score)
  emit(t, 'finished', t.result)
end

local function depart(t)
  local i = t.idx
  local sched = M.scheduledDeparture(t, i)
  local early = sched and math.max(0, sched - t.clock) or 0
  connections.leave(t)
  local leftSpecial = special.leave(t, i)
  dispatch.leave(t, i)
  t.stayed[i] = math.max(0, t.boardLeft or 0)
  scoring.departed(t.score, early, t.lastBoard, t.lastAlight, math.max(0, t.boardLeft or 0) + leftSpecial)
  t.outcome[i] = 'served'
  emit(t, 'departed', { index = i, stop = M.stop(t, i), early = early, boarded = t.lastBoard, alighted = t.lastAlight })
  local here = M.stop(t, i)
  if here then demand.markServed(demand.book, here.lat, here.lon, demand.lineKey(t.route), t.clock, t.lastBoard) end
  t.lastDeparture = t.clock
  t.departedStops = t.departedStops + 1
  mark(t, here)
  t.leftAt = t.elapsed
  t.idx = i + 1
  t.waiting, t.phase, t.inZone, t.minDist = nil, 'approach', false, math.huge
  t.doorOpenedHere = false
end

-- While the doors are open people get off (the back doors) and board (the front door) at the same time, one by one on each side.
-- A full bus takes the waiting in as the leaving make room; only when nobody is left to get off are the rest left behind.
local function serve(t, dt, doorsOpen)
  if t.idx < #t.route.stops then special.serve(t, dt, doorsOpen, t.kneeling) end    -- the middle door (plan 011)
  if not doorsOpen then return end
  t.doorOpenedHere = true
  local last = t.idx == #t.route.stops
  -- off
  if t.alightLeft > 0 then
    t.timerA = (t.timerA or 0) + dt
    while t.alightLeft > 0 and t.timerA >= demand.ALIGHT_S do
      t.timerA = t.timerA - demand.ALIGHT_S
      -- the person nearest to getting off here leaves (any with this destination; at the terminus everybody)
      local removed = false
      for k = #t.onboard, 1, -1 do
        if t.onboard[k] == t.idx or last then table.remove(t.onboard, k) removed = true break end
      end
      t.alightLeft = t.alightLeft - 1
      if removed then t.alighted = t.alighted + 1 t.lastAlight = t.lastAlight + 1 end
    end
  else
    t.timerA = 0
  end
  -- a group's visit (a tour's sight): all of them off, the look round (the clock moves on by it), only then on again
  local visit = t.group and t.group.visit and t.group.visit[t.idx]
  if visit and t.boardLeft > 0 then
    if t.alightLeft > 0 then return end
    t.group.seen = t.group.seen or {}
    if not t.group.seen[t.idx] then t.group.seen[t.idx] = t.elapsed t.clock0 = t.clock0 + visit t.clock = t.clock + visit end
  end
  -- on
  if t.boardLeft > 0 and not last then
    if #t.onboard >= t.capacity then
      if t.alightLeft > 0 then t.timer = math.min(t.timer, 0) return end     -- they wait at the door for room
      t.leftBehind = t.leftBehind + t.boardLeft
      t.boardLeft = 0
      return
    end
    t.timer = t.timer + dt
    while t.boardLeft > 0 and t.timer >= demand.BOARD_S and #t.onboard < t.capacity do
      t.timer = t.timer - demand.BOARD_S
      local rand = demand.rng(demand.hashSeed(t.route.id or t.route.ref, t.entry and t.entry.trip.id or 0, t.idx, 'p', t.boarded, t.day))
      t.onboard[#t.onboard + 1] = t.group and t.group.destOf(t.idx, t.lastBoard + 1)
        or demand.destination(t.route, t.w, t.central, t.idx, hour(t), weekend(t), rand)
      t.boardLeft = t.boardLeft - 1
      t.boarded = t.boarded + 1
      t.lastBoard = t.lastBoard + 1
      -- some of them buy a ticket from the driver: a moment longer at the front door, capped per stop
      if t.tickets and t.ticketExtra < M.TICKET_MAX_S and rand() < M.TICKET_SHARE then
        local s = math.min(M.TICKET_S, M.TICKET_MAX_S - t.ticketExtra)
        t.ticketExtra = t.ticketExtra + s
        t.timer = t.timer - s
        scoring.ticket(t.score, t.score.fare * M.TICKET_FARE_K)
      end
    end
  elseif last then
    t.boardLeft = 0
  end
  -- the last buyer's ticket: sold while the doors stay open (leaving before it is done lets them ride without one: inspection.lua)
  if t.boardLeft <= 0 and t.timer < 0 then t.timer = math.min(0, t.timer + dt) end
end

-- Advance by dt with the bus sample. Returns nothing; read t.phase, events (M.takeEvents) and M.hud(t).
function M.update(t, dt, s)
  if t.finished then return end
  t.elapsed = t.elapsed + dt
  t.clock = t.clock0 + t.elapsed * (t.opts.timeScale or 1)
  local stop = M.stop(t)
  if not stop then return finish(t) end
  local speed = s.speed or 0
  local doorsOpen = s.doorsOpen
  t.standing = (speed < M.STOP_SPEED) and (t.standing + dt) or 0
  t.odo = t.odo + speed * dt
  if doorsOpen == nil then doorsOpen = (t.phase == 'atStop' or t.phase == 'start') and t.standing >= M.NO_DOORS_DWELL_S end
  local over = s.overLimit
  if over == nil then over = rules.speeding(t.rules, t.route, t.along, t.off, speed) end
  t.doorsMoving = doorsOpen == true and speed > 2
  t.kneeling = s.kneeling                                   -- true / false; nil: the bus cannot kneel (or does not say)
  rules.signals(t.rules, t.elapsed, s.signalL, s.signalR)
  scoring.sample(t.score, dt, speed, s.aLong, s.aLat, doorsOpen, over)

  t.dist = geo.dist(s.lat, s.lon, stop.lat, stop.lon)
  t.busLat, t.busLon = s.lat, s.lon
  t.alongTimer = t.alongTimer - dt
  if t.alongTimer <= 0 then
    t.alongTimer = 0.5
    M.trackAlong(t, s.lat, s.lon)
  end

  if t.phase == 'start' then
    -- standing at the chosen first stop (the player was set down there): boarding opens as for any arrival; a trip that
    -- begins away from it waits for the bus to get there, like for any other stop
    if inStopZone(t, stop) or t.dist <= M.START_NEAR_M then startStopping(t, s) else t.phase = 'approach' end
  elseif t.phase == 'approach' then
    local near = alongDelta(t, stop)
    if (t.dist <= M.APPROACH_M or (near ~= nil and near <= M.APPROACH_M)) and t.waiting == nil then makeWaiting(t) end
    if inStopZone(t, stop) then
      t.inZone = true
      t.minDist = math.min(t.minDist, t.dist)
      if speed < M.STOP_SPEED then startStopping(t, s) end
    elseif passedStop(t, stop) then
      -- drove through the stop's zone, or past it, without standing
      if needed(t) then
        scoring.missed(t.score, t.waiting)
        t.outcome[t.idx] = 'missed'
        emit(t, 'missed', { index = t.idx, stop = stop, waiting = t.waiting or 0 })
        t.leftBehind = t.leftBehind + (t.waiting or 0)
        t.stayed[t.idx] = math.max(0, (t.waiting or 0) - special.pending(t, t.idx))
        special.leave(t, t.idx, true)
      else
        t.outcome[t.idx] = 'passed'                 -- nobody wanted it: no fault, the marker turns grey
        emit(t, 'passed', { index = t.idx, stop = stop })
      end
      mark(t, stop)
      t.idx = t.idx + 1
      t.waiting, t.inZone, t.minDist = nil, false, math.huge
      if t.idx > #t.route.stops then finish(t) return end
    end
    -- the stop button: pressed on the way by somebody who gets off there (not at once when the doors close)
    local closed = dispatch.closed(t, t.idx)
    if not t.pressed and not closed and t.idx < #t.route.stops and onboardFor(t, t.idx) > 0 then
      local d = alongDelta(t, M.stop(t)) or t.dist
      if d and d <= pressDist(t, t.idx) and t.elapsed - (t.leftAt or -1e9) >= M.PRESS_AFTER_S then t.pressed = true end
    end
    t.requested = not closed and (t.pressed or dispatch.requested(t, t.idx))
  elseif t.phase == 'atStop' then
    serve(t, dt, doorsOpen)
    local done = t.alightLeft <= 0 and t.boardLeft <= 0 and special.pending(t) == 0
    if t.idx == #t.route.stops then
      if done and (t.doorOpenedHere or #t.onboard == 0) then
        t.endTimer = (t.endTimer or 0) + dt
        if t.endTimer >= M.END_DWELL_S and dispatch.canFinish(t) then finish(t) end
      end
    elseif speed > M.GO_SPEED then
      if rules.noSignal(t.rules, t.elapsed) then scoring.noSignal(t.score) end
      depart(t)
    end
  end
  dispatch.step(t, dt, doorsOpen)
  connections.step(t, dt, doorsOpen)
  informer.step(t, dt, doorsOpen)              -- the stop announcer: 'say' events
end

-- The numbers the HUD shows
function M.hud(t)
  local stops = t.route.stops
  local nextStop = stops[t.idx]
  local list = {}
  for i = t.idx, math.min(#stops, t.idx + 9) do
    local sched = M.scheduledArrival(t, i)
    list[#list + 1] = { name = stops[i].name, sched = sched, current = (i == t.idx), index = i, station = stops[i].station or false }
  end
  local delta = nil
  if nextStop and t.entry then
    local sched = M.scheduledArrival(t, t.idx)
    if sched then delta = t.clock - sched end
  end
  local remaining = nextStop and math.max(0, (nextStop.along or 0) - t.along) or 0
  local total = t.route.length > 0 and t.route.length or 1
  return {
    route = { ref = t.route.ref, colour = t.route.colour, from = t.route.from, to = t.route.to, name = t.route.name,
      network = t.route.network, operator = t.route.operator, kind = t.route.kind },
    clock = t.clock, phase = t.phase, index = t.idx, count = #stops,
    next = nextStop and { name = nextStop.name, dist = t.dist, remaining = remaining, sched = M.scheduledArrival(t, t.idx),
      delta = delta } or nil,
    stops = list,
    onboard = #t.onboard, capacity = t.capacity, seats = t.seats,
    waitingNext = t.waiting, requested = t.requested,
    boarded = t.boarded, alighted = t.alighted, lastBoard = t.lastBoard, lastAlight = t.lastAlight,
    leftBehind = t.leftBehind,
    progress = math.max(0, math.min(1, t.along / total)),
    left = math.max(0, total - t.along),                                         -- metres to the end of the line
    -- the stop just behind the bus and what became of it: served, missed (people were left), passed (nobody wanted it)
    past = (t.idx > 1 and stops[t.idx - 1]) and { name = stops[t.idx - 1].name, index = t.idx - 1,
      outcome = (t.outcome and t.outcome[t.idx - 1]) or 'served' } or nil,
    scheduled = t.entry ~= nil,
    score = M.liveScore(t),
    notes = M.recentNotes(t), noteSeq = t.score.noteSeq or 0,
    atStop = t.phase == 'atStop' and { alightLeft = t.alightLeft, boardLeft = t.boardLeft, doorsHint = not t.doorOpenedHere,
      specialLeft = special.pending(t) } or nil,
    special = special.hud(t),                                                    -- wheelchairs, prams, bicycles of the next stop
    kneeling = t.kneeling,
    finished = t.finished,
    dispatch = dispatch.current(t),                                              -- the dispatcher's message: { key, params, kind, seq }
    hold = t.hold and { ref = t.hold.ref, left = math.max(0, t.hold.at - t.clock), approx = t.hold.approx } or nil,
    selling = t.ticketExtra > 0 and t.timer < 0 and t.phase == 'atStop' or nil,   -- the driver is selling tickets
    rules = M.rulesHud(t),
  }
end

-- What the HUD shows of the rules: the limit sign, the doors hint, the indicator hint; nil when the rules are off
function M.rulesHud(t)
  local r = t.rules
  if not r or not r.on then return nil end
  return { limit = r.limit, over = r.over, doorsMoving = t.doorsMoving or false,
    signal = r.seen and { side = rules.side(r), on = rules.signalOn(r) } or nil }
end

-- The inside of the bus rides along with the trip: the LED board and the live comfort (cabin.lua), and a trip that waits at its
-- first stop for the scheduled departure (plan.waitStart, set by quick.lua).
local baseNew, baseUpdate, baseHud = M.new, M.update, M.hud
function M.new(plan)
  local t = baseNew(plan)
  t.waitStart = plan.waitStart or nil
  return t
end
function M.update(t, dt, s)
  baseUpdate(t, dt, s)
  cabin.update(t, dt, s)
end
function M.hud(t)
  local h = baseHud(t)
  h.cabin = cabin.hud(t)
  return h
end

function M.liveScore(t)
  local r = scoring.result(t.score)
  return { points = r.points, grade = r.grade, parts = r.parts }
end

function M.recentNotes(t)
  local n = t.score.notes
  local out = {}
  for i = math.max(1, #n - 2), #n do out[#out + 1] = n[i] end
  return out
end

function M.result(t) return t.result or scoring.result(t.score) end

return M
