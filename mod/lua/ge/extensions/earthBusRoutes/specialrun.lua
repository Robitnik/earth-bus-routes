-- Special trips in the game (plan 014): the "Specials" page (a sightseeing tour, the school run, charter orders), the start of
-- each, the empty run to a charter's pick-up, the guide's words before the sights and the pay at the end. The jobs are made by the
-- pure modules tour.lua, school.lua, charter.lua (with specials.lua); the trip itself is an ordinary trip (trip.lua) of a route
-- built by the route builder, carrying a fixed group (plan.group). This module only joins them to main.lua's state (S), the data
-- service and the world; every entry point runs under pcall (a failure drops the job, never the game).
-- Nothing in the background: the data is asked while the page is open (and dropped when the menu closes, as everything of the menu).
local specials = require('earthBusRoutes/specials')
local tour = require('earthBusRoutes/tour')
local school = require('earthBusRoutes/school')
local charter = require('earthBusRoutes/charter')
local builder = require('earthBusRoutes/builder')
local fleetcat = require('earthBusRoutes/fleetcat')
local demand = require('earthBusRoutes/demand')
local geo = require('earthBusRoutes/geomath')
local datasvc = require('earthBusRoutes/datasvc')
local world = require('earthBusRoutes/world')
local texts = require('earthBusRoutes/texts')
local voice = require('earthBusRoutes/voice')
local M = {}
local TAG = 'earthBusRoutes'

M.SPAWN_WAIT_S = 1.5        -- after a bus is given, the trip begins this much later (the vehicle settles)
M.SAY_SHOW_S = 30           -- the guide's words stay on the HUD this long
M.VISIT_SHOW_S = 20         -- "the group looks round ..." stays this long
M.START_M = 3000            -- a tour starts at the bus station this near, else at the nearest stop
M.SCHOOL_STOPS_M = 15000    -- the stops round the school (the villages' stops)
M.COLOURS = { tour = '#b0803a', school = '#e0b000', charter = '#5a6fb5' }

local S, H, main
local SP = nil

local function guard(name, fn, default)
  return function(...)
    local ok, a, b = pcall(fn, ...)
    if ok then return a, b end
    log('E', TAG, 'specials: ' .. name .. ' failed: ' .. tostring(a))
    if SP then SP.busy, SP.err = nil, 'failed' end
    pcall(H.publish)
    return default
  end
end

local function state()
  if not SP then SP = { form = { minutes = 60, given = false, dir = nil }, said = {} } end
  return SP
end

local function now() return world.nowSec() end
local function scale() return tonumber(S.opts.timeScale) or 1 end
local function clock(sec) return specials.clockLabel(sec) end
local function dayKey() return os.date('%Y%m%d') end
local function errOf(info) return info and info.down and 'service_down' or (info and info.error) or 'failed' end

-- ---- the bus ----------------------------------------------------------------------------------------------------------------

local function catalog()
  local sp = state()
  if not sp.cat then sp.cat = fleetcat.build(world.busConfigs()) end
  return sp.cat
end

-- the player's own vehicle as the catalogue knows it (nil: not known)
local function ownBus()
  local model, cfg = world.vehicleModel()
  return specials.findBus(catalog(), model, cfg)
end

-- the bus a job is done with: the one given (the form's choice) or the player's own. -> entry (nil: unknown), given
local function busFor(kind, need, seedKey)
  local sp = state()
  if sp.form.given then
    local rand = demand.rng(specials.seed(dayKey(), sp.here and sp.here.lat, sp.here and sp.here.lon, 'bus', kind, seedKey or ''))
    local e = specials.pickBus(catalog(), kind, need or 30, rand)
    if e then return e, true end
  end
  return ownBus(), false
end

local function vehicleOf(entry, given)
  if entry then return { bus = true, seats = entry.seats, standing = math.max(0, entry.capacity - entry.seats) }, entry.name end
  local v = world.vehicleInfo()
  return { bus = v and v.bus ~= false }, v and v.name or nil
end

local function busModel(entry, given)
  if not entry then return { known = false } end
  return { name = entry.name, class = entry.class, capacity = entry.capacity, seats = entry.seats, given = given or false, known = true }
end

-- ---- the page ------------------------------------------------------------------------------------------------------------

local function tourModel(sp)
  local p = sp.tourPlan
  if not p then return { minutes = sp.form.minutes, lengths = tour.LENGTHS, err = sp.tourErr } end
  local list = {}
  for i, s in ipairs(p.sights) do list[i] = { name = s.name, kind = s.kind, visit = s.visit, credit = s.credit, dist = math.floor(geo.dist(sp.start.lat, sp.start.lon, s.lat, s.lon) + 0.5) } end
  local bus, given = busFor('tour', 30)
  local n = tour.groupSize(bus and bus.seats or 30, bus and bus.capacity or nil, demand.rng(specials.seed(dayKey(), sp.start.lat, sp.start.lon, 'tour')))
  return { minutes = sp.form.minutes, lengths = tour.LENGTHS, sights = list, km = p.km, estimate = p.minutes, group = n,
    pay = specials.basePay('tour', { hours = p.minutes / 60, people = n }), bus = busModel(bus, given) }
end

local function schoolModel(sp)
  local w = school.window(now(), world.weekday())
  local m = { window = w, weekend = world.weekday() >= 6, dir = sp.form.dir or w or 'morning', bell = clock(school.BELL), err = sp.schoolErr,
    busy = sp.busy == 'school' or nil }
  local p = sp.schoolPlan
  if p then
    m.school = p.school.name
    m.stops = {}
    for i, s in ipairs(p.stops) do m.stops[i] = { name = s.name, kids = s.kids, school = s.school or false, village = s.village } end
    m.total = p.total
    m.dir = p.dir
    local bus, given = busFor('school', p.total)
    m.bus = busModel(bus, given)
    m.fits = specials.fits(bus, p.total)
  end
  return m
end

local function ordersModel(sp)
  local out = {}
  for i, o in ipairs(sp.orders or {}) do
    local bus, given = busFor('charter', o.group, o.id)
    out[i] = { i = i, id = o.id, kind = o.kind, group = o.group, from = o.from.name, fromKind = o.from.kind, to = o.to.name, toKind = o.to.kind,
      pickup = clock(o.pickup), due = clock(o.due), km = o.km, minutes = o.minutes, pay = o.pay, fits = specials.fits(bus, o.group),
      bus = busModel(bus, given), dist = sp.here and math.floor(geo.dist(sp.here.lat, sp.here.lon, o.from.lat, o.from.lon) + 0.5) or nil }
  end
  return out
end

function M.model()
  local sp = SP
  if not sp then return nil end
  local job = sp.job
  local m = { busy = sp.busy, err = sp.err, given = sp.form.given, supported = datasvc.has('pois') ~= false,
    start = sp.start and { name = sp.start.name, dist = sp.start.dist } or nil, own = busModel(ownBus(), false),
    active = job and { kind = job.kind, title = job.title, state = sp.run and 'run' or (S.trip and S.trip.special == job and 'trip') or 'starting' } or nil,
    wiki = sp.pois and sp.pois.wiki or nil }
  if sp.pois then
    m.tour = tourModel(sp)
    m.school = schoolModel(sp)
    m.orders = ordersModel(sp)
  end
  return m
end

-- where the jobs start from: the bus station nearest round you (the stops of the menu's cell, else the service's), else the nearest stop
local function findStart(cb)
  local pose = world.pose()
  if not pose then cb(nil, 'noworld') return end
  local here = { lat = pose.lat, lon = pose.lon }
  local cellModel = S.cell and S.cell.model
  local function of(st, dist) return { name = (st.name ~= '' and st.name) or 'Bus station', lat = st.lat, lon = st.lon, dist = dist, station = st.station or nil } end
  if cellModel and #cellModel > 0 then
    for _, st in ipairs(cellModel) do if st.station and st.dist <= M.START_M then cb(of(st.ref, st.dist), here) return end end
    cb(of(cellModel[1].ref, cellModel[1].dist), here)
    return
  end
  H.stationsAround(pose.lat, pose.lon, function(stations, why)
    local best = stations and H.mainStation(stations, pose.lat, pose.lon)
    if best then cb(of(best, best.dist), here) return end
    cb({ name = world.place() and world.place().place or 'Start', lat = pose.lat, lon = pose.lon, dist = 0 }, here)
  end)
end

local function makeTour(sp)
  local p, why = tour.plan(sp.pois.sights or {}, sp.start, sp.form.minutes)
  sp.tourPlan, sp.tourErr = p, (not p) and why or nil
end

local function makeOrders(sp)
  local here = sp.here or sp.start
  sp.orders = charter.orders(sp.pois.venues or {}, sp.pois.sights or {}, here.lat, here.lon, dayKey(), now())
end

-- the school run: the school of the day, then the towns and the stops round it (the service's own data: at once)
local function makeSchool(sp)
  sp.schoolPlan, sp.schoolErr = nil, nil
  if world.weekday() >= 6 then sp.schoolErr = 'weekend' return end
  local here = sp.here or sp.start
  local sch = school.pickSchool(sp.pois.schools or {}, here.lat, here.lon, demand.rng(specials.seed(dayKey(), here.lat, here.lon, 'school')))
  if not sch then sp.schoolErr = 'noschool' return end
  if datasvc.has('towns') == false then sp.schoolErr = 'service_old' return end
  sp.busy = 'school'
  local pending, towns, stops = 2, nil, {}
  local token = {}
  sp.schoolToken = token
  local function done()
    pending = pending - 1
    if pending > 0 or sp.schoolToken ~= token then return end
    sp.busy = nil
    local dir = sp.form.dir or school.window(now(), world.weekday()) or 'morning'
    local bus = busFor('school', 40)
    local room = bus and bus.capacity or 60
    local p, why = school.plan(sch, towns or {}, stops, demand.rng(specials.seed(dayKey(), sch.lat, sch.lon, 'kids')), room, dir)
    sp.schoolPlan, sp.schoolErr = p, (not p) and why or nil
    H.publish()
  end
  datasvc.towns(sch.lat, sch.lon, function(data) towns = data and data.towns or {} done() end)
  if datasvc.has('mapstops') == true then
    datasvc.mapStops(sch.lat, sch.lon, M.SCHOOL_STOPS_M, function(data) stops = data and data.stops or {} done() end)
  else
    done()
  end
end

-- "Specials" on the Stops tab
function M.uiSpecialsOpen()
  local sp = state()
  S.screen = 'specials'
  sp.err = nil
  if datasvc.has('pois') == false then sp.err = 'service_old' H.publish() return end
  sp.busy = 'start'
  H.publish()
  catalog()
  findStart(function(start, here)
    if not SP then return end
    if not start then sp.busy, sp.err = nil, here or 'noworld' H.publish() return end
    sp.start, sp.here = start, here
    if sp.pois and sp.poisAt and geo.dist(sp.poisAt.lat, sp.poisAt.lon, here.lat, here.lon) < 2000 then
      sp.busy = nil
      makeTour(sp) makeOrders(sp) makeSchool(sp)
      H.publish()
      return
    end
    sp.busy = 'pois'
    H.publish()
    datasvc.pois(here.lat, here.lon, texts.lang(), function(data, info)
      if not SP then return end
      sp.busy = nil
      if not data then sp.err = errOf(info) H.publish() return end
      sp.pois, sp.poisAt = data, { lat = here.lat, lon = here.lon }
      makeTour(sp) makeOrders(sp) makeSchool(sp)
      H.publish()
    end)
  end)
end

-- A choice of the page: minutes (60 | 120: the tour), given (true: a bus that fits is given for the job), dir (the school run)
function M.uiSpecialSet(key, value)
  local sp = state()
  if key == 'minutes' then
    sp.form.minutes = tour.lengthOf(value)
    if sp.pois then makeTour(sp) end
  elseif key == 'given' then
    sp.form.given = value == true or value == 'true'
  elseif key == 'dir' and (value == 'morning' or value == 'afternoon') then
    sp.form.dir = value
    if sp.pois then makeSchool(sp) end
  end
  H.publish()
end

function M.uiSpecialsBack()
  if SP then SP.busy, SP.err = nil, nil end
  S.screen = 'nearby'
  H.publish()
end

-- ---- starting a job -----------------------------------------------------------------------------------------------------------

local function later(secs, fn) state().pending = { at = (S.markerClock or 0) + secs, fn = fn } end

local function busy() return S.trip or S.shift or S.starting or (SP and (SP.run or SP.pending)) end

-- the route of the points (builder.lua: only the points are stops); cb(route) or cb(nil, why)
local function buildRoute(points, ref, colour, cb)
  local b = builder.new(points[1])
  for i = 2, #points do builder.add(b, points[i]) end
  builder.setMode(b, 'express')
  b.ref, b.colour = ref, colour
  H.makeRoute(b, function(route, why)
    if not route then cb(nil, why) return end
    S.reverseOf[route.id] = false                    -- (a job has no way back of its own)
    if #route.stops ~= #points then cb(nil, 'points') return end
    cb(route)
  end)
end

local function optsOf()
  local o = H.tripOpts()
  o.events, o.transfers, o.tickets = false, false, false       -- a hired bus: no dispatcher's events, no transfers, no tickets
  return o
end

local function planOf(job, route, startSec, clk)
  local tr = specials.timetable(route, startSec, job.group, 'regional')
  local veh, name = vehicleOf(job.bus, job.given)
  return { route = route, trips = { tr }, entry = { trip = tr, at = tr.start + tr.dep[1] }, startIndex = 1, day = world.weekday(),
    clock = clk, ctx = {}, opts = optsOf(), vehicle = veh, vehicleName = name, group = job.group, weights = specials.WEIGHTS[job.kind],
    waitStart = clk <= tr.start or nil }
end

local function begin(plan, job, rotate)
  H.beginTrip(plan, rotate)
  if S.trip then
    S.trip.special = job
    SP.job = job
  end
end

-- the bus given for a job where the player stands (as a duty gives one); false when it could not be
local function giveBus(job)
  if not job.given or not job.bus then return true end
  local veh, why = world.replaceBus(job.bus.model, job.bus.config)
  if not veh then
    world.toast(texts.t('spBusFailed', { why = tostring(why) }), 7)
    job.given, job.bus = false, ownBus()
    return false
  end
  world.toast(texts.t('spBusGiven', { name = job.bus.name }), 6)
  return true
end

-- the first stop of the job: where the player is (near enough), else taken there; the bus given there; the trip begins
local function launch(plan, job)
  local stop = plan.route.stops[1]
  SP.job = job
  local function go(rotate)
    if job.given then
      giveBus(job)
      plan.vehicle, plan.vehicleName = vehicleOf(job.bus, job.given)
      later(M.SPAWN_WAIT_S, function() begin(plan, job, true) end)
    else
      begin(plan, job, rotate)
    end
  end
  local pose = world.pose()
  if pose and geo.dist(pose.lat, pose.lon, stop.lat, stop.lon) <= main.START_NEAR_M then H.goPlay() go(false) return end
  local ok, err = world.teleport(stop.lat, stop.lon, stop.name)
  if not ok then SP.job = nil SP.err = 'teleport' log('W', TAG, 'specials: teleport: ' .. tostring(err)) H.publish() return end
  S.starting = { plan = plan, t = 0, seenTeleport = false, after = function() go(true) end }
  H.publish()
  H.goPlay()
  world.toast(texts.t('taking', { name = tostring(stop.name) }), 5)
end

function M.uiTourStart()
  local sp = state()
  local p = sp.tourPlan
  if not p or sp.busy then return end
  if busy() then sp.err = 'running' H.publish() return end
  local bus, given = busFor('tour', 30)
  local n = tour.groupSize(bus and bus.seats or 30, bus and bus.capacity or nil, demand.rng(specials.seed(dayKey(), sp.start.lat, sp.start.lon, 'tour')))
  sp.busy, sp.err = 'route', nil
  H.publish()
  local ref = texts.t('spRefTour')
  buildRoute(tour.points(sp.start, p), ref, M.COLOURS.tour, function(route, why)
    if not SP then return end
    sp.busy = nil
    if not route then sp.err = why or 'route' H.publish() return end
    local r, sights = tour.finish(route, p)
    if not r then sp.err = 'route' H.publish() return end
    r.to = texts.t('spSignTour')
    local job = { kind = 'tour', title = ref, bus = bus, given = given, sights = sights, said = {}, size = n,
      km = math.floor(route.length / 100 + 0.5) / 10 }
    job.group = tour.group(r, n, sights)
    local t0 = math.floor((now() + tour.START_IN_S) / 60 + 1) * 60
    local plan = planOf(job, r, t0, now())
    job.pay = specials.basePay('tour', { hours = (plan.entry.trip.arr[#r.stops] or 3600) / 3600, people = n })
    world.toast(texts.t('spTourStart', { n = n }), 8)
    launch(plan, job)
  end)
end

function M.uiSchoolStart()
  local sp = state()
  local p = sp.schoolPlan
  if not p or sp.busy then return end
  if busy() then sp.err = 'running' H.publish() return end
  local bus, given = busFor('school', p.total)
  if not specials.fits(bus, p.total) then sp.err = 'small' H.publish() return end
  sp.busy, sp.err = 'route', nil
  H.publish()
  local pts = {}
  for i, s in ipairs(p.stops) do pts[i] = { name = s.name, lat = s.lat, lon = s.lon, station = s.station } end
  local ref = texts.t('spRefSchool')
  buildRoute(pts, ref, M.COLOURS.school, function(route, why)
    if not SP then return end
    sp.busy = nil
    if not route then sp.err = why or 'route' H.publish() return end
    route.to = p.dir == 'afternoon' and route.stops[#route.stops].name or p.school.name
    local job = { kind = 'school', title = ref, bus = bus, given = given, size = p.total, school = p.school.name, dir = p.dir,
      km = math.floor(route.length / 100 + 0.5) / 10 }
    -- the run leaves to be at the school before the bell; outside the hours of the run the clock moves to them
    local t = now()
    local inWindow = school.window(t, world.weekday()) == p.dir
    local base = inWindow and t or (p.dir == 'afternoon' and school.AFTERNOON_DEFAULT - 300 or school.MORNING_DEFAULT - 1500)
    p.bell = school.BELL
    job.group = school.group(p)
    local probe = specials.timetable(route, base, job.group, 'regional')
    local t0 = school.departure(p, base, probe.arr[#route.stops])
    local clk = inWindow and math.max(t, t0 - 300) or (t0 - 120)
    local plan = planOf(job, route, t0, clk)
    job.bell = p.dir == 'morning' and p.bell or nil
    job.pay = school.pay(job.km, p.total)
    if math.abs(clk - t) > 60 then world.toast(texts.t('spClockMoved', { time = clock(clk) }), 6) end
    world.toast(texts.t(p.dir == 'afternoon' and 'spSchoolHome' or 'spSchoolStart', { school = p.school.name, bell = clock(p.bell) }), 8)
    launch(plan, job)
  end)
end

-- ---- charters: the empty run to the pick-up ---------------------------------------------------------------------------------------

function M.uiCharterAccept(i)
  local sp = state()
  local o = sp.orders and sp.orders[tonumber(i)]
  if not o or sp.busy then return end
  if busy() then sp.err = 'running' H.publish() return end
  local bus, given = busFor('charter', o.group, o.id)
  if not specials.fits(bus, o.group) then sp.err = 'small' H.publish() return end
  sp.busy, sp.err = 'route', nil
  H.publish()
  local ref = texts.t('spRefCharter')
  buildRoute({ { name = o.from.name, lat = o.from.lat, lon = o.from.lon }, { name = o.to.name, lat = o.to.lat, lon = o.to.lon } }, ref, M.COLOURS.charter,
    function(route, why)
      if not SP then return end
      sp.busy = nil
      if not route then sp.err = why or 'route' H.publish() return end
      local job = { kind = 'charter', title = ref, bus = bus, given = given, order = o, size = o.group, pay = o.pay, km = o.km }
      job.group = charter.group(o, #route.stops)
      if given then giveBus(job) end
      local veh = world.vehicle()
      sp.job = job
      sp.run = { job = job, route = route, stop = route.stops[1], clock0 = now(), elapsed = 0, clock = now(), hudTimer = 0, at = S.markerClock or 0 }
      world.clockBegin()
      world.clockSet(sp.run.clock)
      world.watchDoors(veh)
      world.busDisplay(veh, { to = texts.t('spSignCharter'), ref = '', colour = M.COLOURS.charter }, {})
      world.gpsRoute({ { lat = route.stops[1].lat, lon = route.stops[1].lon, name = route.stops[1].name } })
      world.toast(texts.t('spCharterRun', { stop = tostring(route.stops[1].name), time = clock(o.pickup) }), 8)
      H.goPlay()
      H.publish()
    end)
end

local function endRun(toastKey)
  local sp = SP
  if not (sp and sp.run) then return end
  sp.run, sp.job = nil, nil
  world.gpsClear()
  if not S.trip then world.clockEnd() guihooks.trigger('EarthBusRoutesHud', { idle = true }) end
  if toastKey then world.toast(texts.t(toastKey), 4) end
  H.publish()
end

function M.uiSpecialCancel() endRun('spRunCancelled') end

local function runFrame(sp, dtReal, dtSim)
  local R = sp.run
  R.elapsed = R.elapsed + (dtSim or 0)
  R.clock = R.clock0 + R.elapsed * scale()
  world.clockSet(R.clock)
  local pose = world.pose()
  if not pose then return end
  local o = R.job.order
  local d = geo.dist(pose.lat, pose.lon, R.stop.lat, R.stop.lon)
  R.hudTimer = R.hudTimer - (dtReal or 0)
  if R.hudTimer <= 0 then
    R.hudTimer = 0.5
    guihooks.trigger('EarthBusRoutesHud', { service = { ref = R.job.title, colour = M.COLOURS.charter, to = R.route.to, stop = R.stop.name,
      dist = math.floor(d + 0.5), due = o.pickup, late = math.max(0, math.floor(R.clock - o.pickup)), units = S.opts.units or 'km/h' } })
  end
  if d <= main.ARRIVE_M and (pose.speed or 0) <= main.ARRIVE_SPEED then
    local job = R.job
    sp.run = nil
    world.gpsClear()
    job.lateStart = math.max(0, R.clock - o.pickup)
    local plan = planOf(job, R.route, o.pickup, R.clock)
    begin(plan, job, false)
  end
end

-- ---- during the trip: the guide, the HUD ----------------------------------------------------------------------------------

local function tellFrame(t, job)
  if job.kind ~= 'tour' or not job.sights then return end
  local i = tour.toTell(job.sights, job.said, t.along, t.off)
  if not i then return end
  job.said[i] = true
  local s = job.sights[i]
  job.told = (job.told or 0) + 1
  SP.say = { name = s.name, text = s.say, credit = s.credit, at = S.markerClock or 0 }
  pcall(voice.sayText, s.say, { lat = s.lat, lon = s.lon })
end

-- What the trip HUD adds for a special trip (nil for any other)
function M.hud(t)
  local job = t and t.special
  if not job then return nil end
  local h = { kind = job.kind, title = job.title, group = job.size, pay = job.pay }
  local say = SP and SP.say
  if say and (S.markerClock or 0) - say.at <= M.SAY_SHOW_S then h.say = { name = say.name, text = say.text, credit = say.credit } end
  local g = t.group
  if g and g.seen then
    for idx, at in pairs(g.seen) do
      if t.elapsed - at <= M.VISIT_SHOW_S then h.visit = { name = t.route.stops[idx] and t.route.stops[idx].name, min = math.floor((g.visit[idx] or 0) / 60) } end
    end
  end
  if job.bell then h.bell = clock(job.bell) end
  if job.order then h.due = clock(job.order.due) h.to = job.order.to.name end
  return h
end

-- every frame (main.onUpdate)
function M.frame(dtReal, dtSim)
  local sp = SP
  if not sp then return end
  local p = sp.pending
  if p and (S.markerClock or 0) >= p.at then sp.pending = nil p.fn() end
  if sp.run then
    if S.trip or S.shift then endRun(nil) return end       -- another trip began: the charter is off
    runFrame(sp, dtReal, dtSim)
    return
  end
  local job = sp.job
  if not job then return end
  local t = S.trip
  if t and t.special == job then tellFrame(t, job)
  elseif not t and not S.starting and not sp.pending then sp.job = nil end      -- the trip was cancelled
end

-- ---- the end ------------------------------------------------------------------------------------------------------------------------

-- main's finishTrip: the pay of the job replaces the fares (the career pays it); res.special for the result page
function M.onResult(t, res)
  local job = t and t.special
  if not job then return end
  local late = 0
  if job.kind == 'charter' then
    late = math.max(job.lateStart or 0, (t.arrivedAt or t.clock) - job.order.due)
  elseif job.kind == 'school' and job.bell then
    late = math.max(0, (t.arrivedAt or t.clock) - job.bell)
  else
    late = math.max(0, t.arrivalDelta or 0)
  end
  local s = specials.settle(job.pay or 0, late, res.parts and res.parts.comfort or 1)
  res.revenue = s.pay
  res.special = { kind = job.kind, title = job.title, pay = s.pay, base = s.base, lateMin = s.lateMin, latePct = s.latePct,
    comfortPct = s.comfortPct, group = job.size, km = job.km, school = job.school, dir = job.dir,
    told = job.told, sights = job.sights and #job.sights or nil, from = job.order and job.order.from.name, to = job.order and job.order.to.name,
    wiki = job.sights and (function() for _, x in ipairs(job.sights) do if x.credit == 'wikipedia' then return true end end return false end)() or nil }
  if SP then SP.job, SP.say = nil, nil end
end

-- a teleport the player asked for ends the empty run
function M.onTeleport()
  if SP and SP.run and not S.starting then endRun('spRunCancelled') end
end

-- host = { publish, makeRoute, beginTrip, goPlay, stationsAround, mainStation, tripOpts }
function M.attach(mainModule, st, host)
  main, S, H = mainModule, st, host
  mainModule.uiSpecialsOpen = guard('open', M.uiSpecialsOpen, nil)
  mainModule.uiSpecialSet = guard('set', M.uiSpecialSet, nil)
  mainModule.uiSpecialsBack = guard('back', M.uiSpecialsBack, nil)
  mainModule.uiTourStart = guard('tour', M.uiTourStart, nil)
  mainModule.uiSchoolStart = guard('school', M.uiSchoolStart, nil)
  mainModule.uiCharterAccept = guard('charter', M.uiCharterAccept, nil)
  mainModule.uiSpecialCancel = guard('cancel', M.uiSpecialCancel, nil)
  M.model = guard('model', M.model, nil)
  M.frame = guard('frame', M.frame, nil)
  M.hud = guard('hud', M.hud, nil)
  M.onResult = guard('onResult', M.onResult, nil)
  M.onTeleport = guard('onTeleport', M.onTeleport, nil)
end

return M
