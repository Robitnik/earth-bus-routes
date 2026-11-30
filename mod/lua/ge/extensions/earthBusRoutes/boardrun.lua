-- Departure boards in the world (plan 015), wired to the mod: while a trip, a shift or a drive to the start runs, or the menu is open,
-- the stops round the player get a board: an electronic departure board at a big station, a paper timetable on a post beside the pole
-- of every other stop. What they show and where they stand is boards.lua (pure), the pictures boardimg.lua, the game calls
-- boardworld.lua. Made only near the player and only while needed; removed when far, when the trip ends, on a teleport, when the level
-- ends or the switch is turned off. The data is what the mod has in memory: the routes of the trip and of the menu, the virtual network's
-- delays. Nothing is asked of the service for it. Every step is under pcall: a failure turns the boards off for the session.
-- Not seen in the game yet (docs/new/015).
local boards = require('earthBusRoutes/boards')
local img = require('earthBusRoutes/boardimg')
local sched = require('earthBusRoutes/schedule')
local bw = require('earthBusRoutes/boardworld')
local world = require('earthBusRoutes/world')
local M = {}
local TAG = 'earthBusRoutes'

M.PREFS_PATH = '/settings/earthBusRoutes/boards.json'
M.CHECK_S = 2              -- what to make and remove is worked out this often (real seconds)
M.MAX_ROUTES = 60          -- routes looked at for stops (the nearest 60 known)
M.CLEAN_EVERY = 6          -- the picture folder is looked at after this many pictures written

M.on = true                -- the player's switch (kept in a file)

local S, main                                  -- main.lua's state and module
local st = { live = {}, free = nil, t = 0, check = 0, bad = {}, written = 0, trips = {}, routes = nil, pending = nil }

-- the pieces the tests replace
M.deps = {
  read = function(path) local r = rawget(_G, 'jsonReadFile') return r and r(path) or nil end,
  write = function(path, t) local w = rawget(_G, 'jsonWriteFile') if w then w(path, t, true) end end,
  pose = function() return world.pose() end,
  nowSec = function() return world.nowSec() end,
  weekday = function() return world.weekday() end,
  uiLang = function() return require('earthBusRoutes/texts').lang() end,
  watching = function() local ok, d = pcall(require, 'earthBusRoutes/datasvc') return ok and d.watching == true end,
  refZ = function()
    local v = world.vehicle()
    local ok, p = pcall(function() return v and v:getPosition() end)
    return ok and p and p.z or nil
  end,
  netOf = function() local ok, b = pcall(require, 'earthBusRoutes/busnetrun') return ok and b.net and b.net() or nil end,
  bw = bw,
}

local function log2(level, msg) local f = rawget(_G, 'log') if f then pcall(f, level, TAG, 'boards: ' .. msg) end end

-- ---- the player's switch ----------------------------------------------------------------------------------------------------------

function M.load()
  local ok, d = pcall(M.deps.read, M.PREFS_PATH)
  if ok and type(d) == 'table' and type(d.on) == 'boolean' then M.on = d.on end
end

function M.setOn(on)
  on = on == true
  if on == M.on then return false end
  M.on = on
  pcall(M.deps.write, M.PREFS_PATH, { format = 1, on = on })
  if not on then M.clear() else M.deps.bw.reenable() st.bad = {} end
  return true
end

function M.supported() return M.deps.bw.available() end

-- ---- state ----------------------------------------------------------------------------------------------------------------------

local function slots()
  if not st.free then
    st.free = {}
    for i = bw.POOL, 1, -1 do st.free[#st.free + 1] = i end
  end
  return st.free
end

local function count()
  local n = 0
  for _ in pairs(st.live) do n = n + 1 end
  return n
end
function M.count() return count() end
function M.counts()
  local c = { paper = 0, board = 0 }
  for _, b in pairs(st.live) do c[b.kind] = c[b.kind] + 1 end
  return c
end

local function removeOne(key)
  local b = st.live[key]
  if not b then return end
  st.live[key] = nil
  pcall(M.deps.bw.remove, b.handle)
  if b.kind == 'board' and b.file then pcall(M.deps.bw.removeFile, b.file) end
  if b.slot then local f = slots() f[#f + 1] = b.slot end
end

-- everything goes (a trip ended, a teleport, the level ended, the switch was turned off)
function M.clear()
  local keys = {}
  for k in pairs(st.live) do keys[#keys + 1] = k end
  for _, k in ipairs(keys) do removeOne(k) end
  st.trips, st.routes, st.bad, st.pending = {}, nil, {}, nil
  st.check = 0
end

function M.shutdown() pcall(M.clear) end

-- a board stays only while it is needed: a trip, a shift, a drive to the start, or the open menu
local function needed()
  if not S then return false end
  if S.trip or S.shift or S.armed or S.starting then return true end
  return M.deps.watching() == true
end

-- ---- what is known ---------------------------------------------------------------------------------------------------------------

-- the routes in memory: the trip's, the loaded ones, the virtual network's; one of each id, in a stable order
local function knownRoutes()
  local seen, list = {}, {}
  local function add(r)
    if type(r) == 'table' and r.path and r.cum and r.stops and not seen[r.id or r] then seen[r.id or r] = true list[#list + 1] = r end
  end
  if S.trip and S.trip.route then add(S.trip.route) end
  for _, r in pairs(S.routes or {}) do add(r) end
  local net = M.deps.netOf()
  if net and net.order then
    for _, id in ipairs(net.order) do local l = net.lines[id] if l then add(l.route) end end
  end
  table.sort(list, function(a, b) return tostring(a.id) < tostring(b.id) end)
  return list
end

local function tripsFor(route, day, busy)
  local key = ('%s|%d|%s'):format(tostring(route.id), day, busy and 'b' or '')
  local c = st.trips[key]
  if not c then
    c = (sched.generate(route, day, { busy = busy }))
    st.trips[key] = c
  end
  return c
end

-- how late the virtual network says a trip is (0 for one it does not know)
local function delayOf(route, trip, shift)
  local net = M.deps.netOf()
  if not net or not net.byKey then return 0 end
  local t = net.byKey[('%s@%d'):format(tostring(route.id), math.floor(trip.start + (shift or 0) + 0.5))]
  return t and t.delay or 0
end

local function language(routes, sp)
  local cc = boards.countryOf(routes)
  return boards.langFor(cc, sp.lat, sp.lon, M.deps.uiLang()), cc
end

-- ---- making and refreshing --------------------------------------------------------------------------------------------------------

local function cleanFolder()
  local files = M.deps.bw.listFiles()
  for _, p in ipairs(boards.cleanupPlan(files, boards.CACHE_BYTES)) do M.deps.bw.removeFile(p) end
end

local function wrote()
  st.written = st.written + 1
  if st.written % M.CLEAN_EVERY == 1 then pcall(cleanFolder) end
end

-- the electronic board's picture for its rows now; the file name carries a revision (the engine caches a texture by its path)
local function drawBoard(b, routes)
  local day = M.deps.weekday()
  local clock = M.deps.nowSec()
  local lang = language(routes, b.spot)
  local caps = boards.captions(lang)
  local rows = boards.departures(b.spot, clock, day, boards.BOARD_ROWS, tripsFor, delayOf)
  local model = boards.boardModel(b.spot, rows, clock, caps)
  local sig = boards.boardSignature(model)
  if sig == b.sig then return false end
  b.rev = (b.rev or 0) + 1
  local path = ('%sb_%s_%d.png'):format(bw.DIR, boards.fnv(b.spot.key), b.rev)
  local png = img.renderBoard(model)
  if not M.deps.bw.writeFile(path, png) then return false, 'write' end
  wrote()
  if not M.deps.bw.setPicture(b.slot, path, true) then return false, 'material' end
  if b.file then M.deps.bw.removeFile(b.file) end
  b.file, b.sig = path, sig
  return true
end

local function makeOne(sp, routes)
  local kind = sp.kind == 'station' and 'board' or 'paper'
  -- a station's big board stands in its yard; a street stop's small one on the stop's post, where a paper sheet would be
  local spot = (kind == 'board' and not sp.small) and boards.boardSpot(sp) or boards.paperSpotOf(sp)
  if not spot then st.bad[sp.key] = true return end
  -- the ground under the post first (the tiles round the player may not be there yet: tried again at the next check, with nothing written)
  local x, y, z = M.deps.bw.ground(spot.lat, spot.lon, M.deps.refZ())
  if not x then return end
  local f = slots()
  if #f == 0 then return end
  local slot = f[#f]
  local b = { kind = kind, spot = sp, slot = slot, nextAt = st.t + boards.REFRESH_S }
  if kind == 'paper' then
    local lang = language(routes, sp)
    local day = M.deps.weekday()
    local model = boards.paperModel(sp, boards.dayType(day), day, tripsFor, boards.captions(lang))
    if #model.blocks == 0 then st.bad[sp.key] = true return end
    local sig = boards.paperSignature(model, lang)
    local path = ('%sp_%s.png'):format(bw.DIR, sig)
    if not M.deps.bw.fileExists(path) then
      local png = img.renderPaper(model)
      if not M.deps.bw.writeFile(path, png) then st.bad[sp.key] = true return end
      wrote()
    end
    if not M.deps.bw.setPicture(slot, path, false) then st.bad[sp.key] = true return end
    b.file = path
  else
    local ok, why = drawBoard(b, routes)
    if not ok then if why then st.bad[sp.key] = true end return end
  end
  local mesh = boards.mesh(kind, spot.fe, spot.fn, bw.slotName(slot), bw.METAL, sp.small)
  if not M.deps.bw.ensureMetal() then st.bad[sp.key] = true return end
  local h, err = M.deps.bw.spawn(mesh.parts, x, y, z)
  if not h then M.deps.bw.disable(err) return end
  b.handle = h
  f[#f] = nil
  st.live[sp.key] = b
end

-- ---- the frame ----------------------------------------------------------------------------------------------------------------------

local function step()
  local pose = M.deps.pose()
  if not pose then return end
  local routes = knownRoutes()
  -- the routes nearest the player: every stop of every route is looked at, so the number of routes is capped
  if #routes > M.MAX_ROUTES then
    local near = {}
    for _, r in ipairs(routes) do
      local s = r.stops[1]
      near[#near + 1] = { r = r, d = s and require('earthBusRoutes/geomath').dist(pose.lat, pose.lon, s.lat or 0, s.lon or 0) or 1e12 }
    end
    table.sort(near, function(a, b) return a.d < b.d end)
    routes = {}
    for i = 1, M.MAX_ROUTES do routes[i] = near[i].r end
  end
  st.routes = routes
  local stations = S.cell and S.cell.stations or nil
  local spots = boards.spots(routes, pose, boards.FAR_M + 60, stations)
  local live = {}
  for k, b in pairs(st.live) do live[k] = { kind = b.kind } end
  local free = {}
  for _, sp in ipairs(spots) do if not st.bad[sp.key] then free[#free + 1] = sp end end
  local byKey = {}
  for _, sp in ipairs(spots) do byKey[sp.key] = sp end
  for k, b in pairs(st.live) do if byKey[k] then b.spot = byKey[k] end end      -- (more lines may have become known at the stop)
  local plan = boards.plan(free, live)
  for _, k in ipairs(plan.remove) do removeOne(k) end
  if plan.make[1] then pcall(makeOne, plan.make[1], routes) end       -- (one a check: a picture takes a few milliseconds)
end

-- every frame: cheap unless a check is due
function M.frame(dt)
  if not S then return end
  if bw.isOff() then if count() > 0 then M.clear() end return end
  if not (M.on and needed()) then
    if count() > 0 or next(st.bad) ~= nil then M.clear() end
    return
  end
  dt = dt or 0
  st.t = st.t + dt
  st.check = st.check - dt
  if st.check <= 0 then
    st.check = M.CHECK_S
    local ok, err = pcall(step)
    if not ok then M.deps.bw.disable(err) M.clear() return end
  end
  -- the electronic boards are drawn again when what they show changed (the clock, a bus left, a delay)
  for _, b in pairs(st.live) do
    if b.kind == 'board' and st.t >= b.nextAt then
      b.nextAt = st.t + boards.REFRESH_S
      local ok, err = pcall(drawBoard, b, st.routes or {})
      if not ok then log2('W', 'refresh: ' .. tostring(err)) end
      break                                                                   -- (one a frame)
    end
  end
end

-- a model for the menu's switch: { on, supported }
function M.model() return { on = M.on, supported = M.supported() } end

function M.attach(mainModule, state)
  S, main = state, mainModule
  local origFrame = M.frame
  M.frame = function(dt)
    local ok, err = pcall(origFrame, dt)
    if not ok then log2('E', 'frame: ' .. tostring(err)) pcall(bw.disable, err) pcall(M.clear) end
  end
end

M._state = st

return M
