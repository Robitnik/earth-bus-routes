-- Plan 011, idea 1: the people at the stops (crowd.lua: where they stand, who is still there, who walks away; paxrun.lua with a
-- stubbed game: made once per stop, deleted as they board, all gone with the trip; world.lua's figures with stubbed objects).
local H = dofile('tests/harness.lua')
local osm = require('earthBusRoutes/osm')
local geo = require('earthBusRoutes/geomath')
local sched = require('earthBusRoutes/schedule')
local trip = require('earthBusRoutes/trip')
local crowd = require('earthBusRoutes/crowd')
local markers = require('earthBusRoutes/markers')
local demand = require('earthBusRoutes/demand')
local special = require('earthBusRoutes/special')
local T = {}

local function route() return assert(osm.parseRoute(H.fixture('route_6964117'))) end

-- metres from the route's line at stop i, signed (+ right of the way of travel) and along it
local function place(r, i, lat, lon)
  local stop = r.stops[i]
  local la, lo, b = geo.pointAt(r.path, r.cum, stop.along)
  local x, y = geo.toXY(la, lo, lat, lon)
  local rb = math.rad(b)
  return x * math.cos(rb) - y * math.sin(rb), x * math.sin(rb) + y * math.cos(rb)
end

-- ---- where they stand -----------------------------------------------------------------------------------------------------

function T.they_stand_on_the_pavement_beyond_the_bay_spread_along_it_facing_the_road()
  local r = route()
  local items = crowd.layout(r, 3, 12, nil, 1)
  assert(#items == 12)
  local o = markers.lateral(r, r.stops[3].along, r.stops[3])
  local edge = math.abs(o) + markers.WIDTH_M / 2
  local side = o >= 0 and 1 or -1
  local _, _, bearing = geo.pointAt(r.path, r.cum, r.stops[3].along)
  local minF, maxF = math.huge, -math.huge
  for _, it in ipairs(items) do
    local across, along = place(r, 3, it.lat, it.lon)
    assert(across * side > edge + 0.4, 'beyond the bay, on the kerb side: ' .. across)
    assert(across * side < edge + crowd.KERB_M + crowd.ROWS * crowd.ROW_M + 0.5, 'not far into the town: ' .. across)
    assert(math.abs(along) <= markers.LENGTH_M / 2 + crowd.SPREAD_M + 0.5, 'along the bay: ' .. along)
    minF, maxF = math.min(minF, along), math.max(maxF, along)
    assert(it.model and it.colour and it.scale > 0.9 and it.scale < 1.1)
    local towardsRoad = (bearing - 90 * side) % 360
    local fromBus = (bearing + 180) % 360
    local function diff(a, b) return math.abs(((a - b + 540) % 360) - 180) end
    assert(diff(it.heading, towardsRoad) <= 31 or diff(it.heading, fromBus) <= 36, 'looks at the road or the coming bus')
  end
  assert(maxF - minF > 3, 'spread along the pavement, not in a heap')
  -- nobody on top of anybody
  for a = 1, #items do for b = a + 1, #items do
    assert(geo.dist(items[a].lat, items[a].lon, items[b].lat, items[b].lon) > 0.35, 'too close: ' .. a .. ' ' .. b)
  end end
end

function T.at_most_twenty_five_figures_and_the_same_each_time()
  local r = route()
  local a, b = crowd.layout(r, 3, 60, nil, 7), crowd.layout(r, 3, 60, nil, 7)
  assert(#a == crowd.CAP)
  for k = 1, #a do assert(a[k].lat == b[k].lat and a[k].model == b[k].model and a[k].heading == b[k].heading) end
  assert(#crowd.layout(r, 3, 0, nil, 7) == 0)
end

function T.the_specials_wait_by_the_middle_door_as_their_own_models()
  local r = route()
  local items = crowd.layout(r, 3, 4, { { kind = 'wheelchair', state = 'waiting' }, { kind = 'bike', state = 'waiting' } }, 3)
  assert(#items == 6)
  local models = {}
  for _, it in ipairs(items) do if it.special then models[#models + 1] = it.model end end
  assert(models[1] == 'ebr_wheelchair' and models[2] == 'ebr_bike')
end

function T.those_who_board_go_first_from_the_front_and_the_specials_when_aboard()
  local items = crowd.layout(route(), 3, 5, { { kind = 'pram', state = 'waiting' } }, 3)
  local sp = { { kind = 'pram', state = 'waiting' } }
  local function count(set) local n = 0 for _ in pairs(set) do n = n + 1 end return n end
  assert(count(crowd.visible(items, 5, sp)) == 6)
  local v = crowd.visible(items, 3, sp)
  assert(count(v) == 4)
  for idx, it in ipairs(items) do
    if not it.special and it.order <= 2 then assert(not v[idx], 'the first two in the queue went in') end
  end
  sp[1].state = 'aboard'
  assert(count(crowd.visible(items, 0, sp)) == 0)
end

-- ---- which stops ------------------------------------------------------------------------------------------------------------

local function newTrip(r)
  local trips = sched.generate(r, 2)
  local d = sched.departures(trips, 1, 10 * 3600, 1)[1]
  return trip.new({ route = r, trips = trips, entry = { trip = d.trip, at = d.at }, startIndex = 1, day = 2,
    clock = sched.scheduled(d.trip, 1), opts = { density = 'high', events = false, tickets = false } })
end

function T.only_the_next_stop_near_the_bus_and_where_people_stayed()
  local r = route()
  local t = newTrip(r)
  t.idx, t.phase, t.waiting = 3, 'approach', 7
  local s = r.stops[3]
  local la, lo = geo.pointAt(r.path, r.cum, s.along - 400)
  assert(next(crowd.want(t, la, lo)) == nil, 'far away: nobody')
  la, lo = geo.pointAt(r.path, r.cum, s.along - 100)
  local w = crowd.want(t, la, lo)
  assert(w[3] and w[3].left == 7 and w[3].total == 7)
  -- at the stop: those not yet aboard
  t.phase, t.boardLeft = 'atStop', 2
  assert(crowd.want(t, la, lo)[3].left == 2)
  -- the margin: shown at 160 m once shown, not before
  local back = 150
  repeat
    back = back + 2
    la, lo = geo.pointAt(r.path, r.cum, s.along - back)
  until geo.dist(la, lo, s.crowdLat, s.crowdLon) > crowd.SHOW_M + 3
  assert(crowd.want(t, la, lo)[3] == nil and crowd.want(t, la, lo, { [3] = true })[3] ~= nil)
  -- left behind at stop 2, the bus 60 m past it: they still stand there
  t.stayed[2] = 3
  la, lo = geo.pointAt(r.path, r.cum, r.stops[2].along + 60)
  local w2 = crowd.want(t, la, lo)
  assert(w2[2] and w2[2].left == 3 and w2[2].stayed)
  t.finished = true
  assert(next(crowd.want(t, la, lo)) == nil)
end

function T.one_who_gets_off_steps_out_of_the_door_and_walks_away_then_is_gone()
  local r = route()
  local w = crowd.walker(r, 3, r.stops[3].along, 1, 5)
  local la, lo = crowd.walkerAt(w, 0)
  local o = markers.lateral(r, r.stops[3].along, r.stops[3])
  local side = o >= 0 and 1 or -1
  local a0 = place(r, 3, la, lo)
  local la2, lo2 = crowd.walkerAt(w, 3)
  local a1 = place(r, 3, la2, lo2)
  assert(a1 * side > a0 * side + 1, 'onto the pavement')
  assert(geo.dist(la, lo, la2, lo2) <= 3 * crowd.WALK_SPEED + 0.2)
  assert(crowd.walkerAt(w, 30) == nil, 'gone after the walk')
end

-- ---- the game side, stubbed -------------------------------------------------------------------------------------------------

local function stubWorld(mode)
  local made, removed, moved = {}, 0, 0
  local world = require('earthBusRoutes/world')
  local saved = {}
  for _, k in ipairs({ 'peopleMode', 'figure', 'figureRemove', 'figureMove', 'groundZ', 'drawFigures', 'playSound' }) do saved[k] = world[k] end
  world.peopleMode = function() return mode end
  world.figure = function(it) local o = { it = it } made[#made + 1] = o return o end
  world.figureRemove = function(o) o.deleted = true removed = removed + 1 end
  world.figureMove = function() moved = moved + 1 return true end
  world.groundZ = function() return 300 end
  world.drawFigures = function(list) saved.drawn = #list end
  world.playSound = function() return true end
  local function restore() for k, v in pairs(saved) do if k ~= 'drawn' then world[k] = v end end end
  return { made = made, removed = function() return removed end, moved = function() return moved end, restore = restore, saved = saved }
end

function T.the_figures_are_made_once_per_stop_deleted_as_people_board_and_all_go_with_the_trip()
  H.reset()
  local g = stubWorld('objects')
  local ok, err = pcall(function()
    local paxrun = require('earthBusRoutes/paxrun')
    local paxopts = require('earthBusRoutes/paxopts')
    paxopts.on.crowd = true
    local r = route()
    local t = newTrip(r)
    t.idx, t.phase, t.waiting = 3, 'approach', 6
    local la, lo = geo.pointAt(r.path, r.cum, r.stops[3].along - 50)
    for _ = 1, 10 do paxrun.frame(t, 0.1, { lat = la, lon = lo }, 300) end
    assert(#g.made == 6, 'six figures: ' .. #g.made)
    for _ = 1, 10 do paxrun.frame(t, 0.1, { lat = la, lon = lo }, 300) end
    assert(#g.made == 6, 'made once, not every frame')
    t.phase, t.boardLeft = 'atStop', 2
    for _ = 1, 3 do paxrun.frame(t, 0.1, { lat = la, lon = lo }, 300) end
    assert(g.removed() == 4 and paxrun.state().groups[3].shown == 2)
    -- two get off: they walk, then they are gone
    t.alighted = (t.alighted or 0) + 2
    paxrun.frame(t, 0.1, { lat = la, lon = lo }, 300)
    assert(paxrun.state().walkers == 2 and #g.made == 8)
    for _ = 1, 200 do paxrun.frame(t, 0.1, { lat = la, lon = lo }, 300) end
    assert(paxrun.state().walkers == 0 and g.moved() > 10)
    -- the switch off: everything goes at once
    paxopts.on.crowd = false
    paxrun.frame(t, 0.1, { lat = la, lon = lo }, 300)
    assert(not paxrun.busy())
    paxopts.on.crowd = true
    paxrun.frame(t, 0.3, { lat = la, lon = lo }, 300)
    assert(paxrun.busy())
    paxrun.stop()
    assert(not paxrun.busy())
    for _, o in ipairs(g.made) do assert(o.deleted, 'every figure deleted') end
  end)
  g.restore()
  assert(ok, err)
end

function T.without_the_objects_they_are_drawn_each_frame_instead()
  H.reset()
  local g = stubWorld('drawn')
  local ok, err = pcall(function()
    local paxrun = require('earthBusRoutes/paxrun')
    require('earthBusRoutes/paxopts').on.crowd = true
    local r = route()
    local t = newTrip(r)
    t.idx, t.phase, t.waiting = 3, 'approach', 4
    local la, lo = geo.pointAt(r.path, r.cum, r.stops[3].along - 50)
    paxrun.frame(t, 0.3, { lat = la, lon = lo }, 300)
    paxrun.draw(300)
    assert(#g.made == 0 and g.saved.drawn == 4)
    paxrun.stop()
  end)
  g.restore()
  assert(ok, err)
end

-- world.lua's own figure: a TSStatic of our mesh, no collision, its colour, turned by Earth's coordinates
function T.a_figure_is_a_tsstatic_of_our_mesh_with_its_colour_and_no_collision()
  H.reset()
  local objects = {}
  _G.vec3 = function(x, y, z) return { x = x, y = y, z = z } end
  _G.quatFromAxisAngle = function(axis, a) return { x = 0, y = 0, z = math.sin(a / 2), w = math.cos(a / 2), a = a } end
  _G.FS = { fileExists = function(_, p) return p:find('ebr_person_a') ~= nil end }
  local loaded
  _G.loadJsonMaterialsFile = function(p) loaded = p end
  _G.scenetree = { findObject = function() return nil end }
  _G.createObject = function(kind)
    local o = { kind = kind, fields = {} }
    function o:setField(k, _, v) self.fields[k] = v end
    function o:registerObject(n) self.name = n end
    function o:setPosRot(x, y, z, qx, qy, qz, qw) self.pos = { x, y, z } self.q = { qx, qy, qz, qw } end
    function o:delete() self.deleted = true end
    objects[#objects + 1] = o
    return o
  end
  _G.be = nil
  _G.beamngEarth_api = { has = function(n) return n == 'transform' end,
    toGame = function(lat, lon) return (lon - 16) * 70000, (lat - 50) * 111000, 300 end }
  package.loaded['earthBusRoutes/world'] = nil
  local world = H.load('mod/lua/ge/extensions/earthBusRoutes/world.lua')
  assert(world.peopleMode() == 'objects')
  assert(loaded == world.PEOPLE_MATERIALS, 'our materials loaded once')
  local obj = world.figure({ lat = 50.001, lon = 16.001, heading = 90, model = 'ebr_child', colour = { 0.2, 0.3, 0.4 }, scale = 1.02 }, 300)
  assert(obj and #objects == 1, table.concat(H.logs, " | "))
  assert(obj.fields.shapeName == '/art/shapes/earthBusRoutes/ebr_child.dae')
  assert(obj.fields.collisionType == 'None' and obj.fields.instanceColor == '0.200 0.300 0.400 1')
  assert(math.abs(obj.pos[1] - 70) < 0.01 and math.abs(obj.pos[2] - 111) < 0.01)
  -- facing east: +Y of the model turned to +x of the game: -90 degrees about z
  local a = 2 * math.atan(obj.q[3], obj.q[4])
  assert(math.abs(a + math.pi / 2) < 0.01, 'turned to the east: ' .. a)
  world.figureRemove(obj)
  assert(obj.deleted)
  package.loaded['earthBusRoutes/world'] = nil
  _G.createObject, _G.FS, _G.loadJsonMaterialsFile, _G.scenetree, _G.vec3, _G.quatFromAxisAngle = nil, nil, nil, nil, nil, nil
end

return T
