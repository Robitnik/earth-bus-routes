-- The game side of the passengers one sees and hears (plan 011): the figures at the stops (crowd.lua places them, world.lua makes
-- them) and the sounds of the cabin (cabinsound.lua). main.lua calls frame from the trip's frame, draw from onPreRender (only the
-- debug-drawer figures need that) and clear when a trip ends, is cancelled, the player teleports or the mod unloads.
-- Cost: the stops' crowds are looked at SYNC_S often (a few distances), figures are made once per stop and deleted as people
-- board; the only work every frame is moving the few who walk away from the doors (WALKERS_MAX) and the sound's counters.
local crowd = require('earthBusRoutes/crowd')
local cabinsound = require('earthBusRoutes/cabinsound')
local paxopts = require('earthBusRoutes/paxopts')
local world = require('earthBusRoutes/world')
local M = {}
local TAG = 'earthBusRoutes'

M.SYNC_S = 0.2

local S = { trip = nil, groups = {}, walkers = {}, timer = 0, alighted = 0, alightIdx = nil }

local function removeGroup(g)
  for _, obj in pairs(g.objs) do world.figureRemove(obj) end
  g.objs = {}
end

local function removeWalker(w) if w.obj then world.figureRemove(w.obj) w.obj = nil end end

-- Every figure gone (the trip ended, the crowd was switched off, a teleport)
function M.clear()
  for _, g in pairs(S.groups) do removeGroup(g) end
  for _, w in ipairs(S.walkers) do removeWalker(w) end
  S.groups, S.walkers = {}, {}
end

-- anything in the world? (main.lua clears only then, when no trip runs)
function M.busy() return next(S.groups) ~= nil or #S.walkers > 0 end

function M.stop()
  M.clear()
  cabinsound.stop()
  S.trip = nil
end

local function seedOf(t) return t.entry and t.entry.trip and t.entry.trip.id or 0 end

-- the crowds the trip wants against what stands: new stops get their figures, boarded people go, stops left far behind go
local function sync(t, lat, lon, refZ)
  local mode = world.peopleMode()
  local showing = {}
  for i in pairs(S.groups) do showing[i] = true end
  local want = crowd.want(t, lat, lon, showing)
  for i, g in pairs(S.groups) do
    if not want[i] then removeGroup(g) S.groups[i] = nil end
  end
  if not mode then return end
  for i, w in pairs(want) do
    local g = S.groups[i]
    if not g then
      g = { items = crowd.layout(t.route, i, w.total, w.specials, seedOf(t)), objs = {}, gone = {} }
      S.groups[i] = g
      local vis = crowd.visible(g.items, w.left, w.specials)
      for k, it in ipairs(g.items) do
        if vis[k] then
          if mode == 'objects' then g.objs[k] = world.figure(it, refZ) end
        else
          g.gone[k] = true                                 -- (already on board when the bus came near: a trip that began here)
        end
      end
    else
      local vis = crowd.visible(g.items, w.left, w.specials)
      for k in ipairs(g.items) do
        if not vis[k] and not g.gone[k] then
          g.gone[k] = true
          if g.objs[k] then world.figureRemove(g.objs[k]) g.objs[k] = nil end
        end
      end
    end
  end
end

-- those who got off since the last frame step out of the doors (at most WALKERS_MAX walk at once)
local function walkers(t, dt, refZ, mode)
  if t.phase == 'atStop' then
    if S.alightIdx ~= t.idx then S.alightIdx, S.alighted = t.idx, t.alighted or 0 end
    local n = (t.alighted or 0) - S.alighted
    S.alighted = t.alighted or 0
    for k = 1, n do
      if #S.walkers >= crowd.WALKERS_MAX then break end
      local w = crowd.walker(t.route, t.idx, t.along, S.alighted - n + k, seedOf(t))
      if w then
        w.z0, w.z2 = world.groundZ(w.from[1], w.from[2], refZ), world.groundZ(w.to[1], w.to[2], refZ)
        w.lat, w.lon, w.heading = w.from[1], w.from[2], w.out
        if mode == 'objects' then w.obj = world.figure(w, refZ, w.z0) end
        S.walkers[#S.walkers + 1] = w
      end
    end
  end
  for k = #S.walkers, 1, -1 do
    local w = S.walkers[k]
    w.t = w.t + dt
    local la, lo, hd = crowd.walkerAt(w, w.t)
    if not la then
      removeWalker(w)
      table.remove(S.walkers, k)
    else
      local total = w.d1 + w.d2
      local z = (w.z0 and w.z2) and (w.z0 + (w.z2 - w.z0) * math.min(1, w.t * crowd.WALK_SPEED / math.max(0.1, total))) or nil
      w.lat, w.lon, w.heading, w._zKnown, w._moving = la, lo, hd, z, true
      if w.obj then world.figureMove(w.obj, la, lo, hd, refZ, z) end
    end
  end
end

-- Every frame of a trip (dtSim s): t the trip, pose = BeamNG.Earth's pose of the bus, refZ the bus's height
function M.frame(t, dt, pose, refZ)
  if S.trip ~= t then
    M.stop()
    S.trip = t
    S.timer, S.alightIdx = 0, nil
    cabinsound.begin(t)
  end
  local ok, err = pcall(cabinsound.frame, t, dt)
  if not ok then log('W', TAG, 'cabin sounds: ' .. tostring(err)) end
  if not paxopts.wants('crowd') or not pose then
    if M.busy() then M.clear() end
    return
  end
  local mode = world.peopleMode()
  S.timer = S.timer - dt
  if S.timer <= 0 then
    S.timer = M.SYNC_S
    local okS, e2 = pcall(sync, t, pose.lat, pose.lon, refZ)
    if not okS then log('W', TAG, 'people at the stops: ' .. tostring(e2)) end
  end
  local okW, e3 = pcall(walkers, t, dt, refZ, mode)
  if not okW then log('W', TAG, 'people getting off: ' .. tostring(e3)) end
end

-- onPreRender: the figures drawn with the debug drawer when the game's objects could not be made
function M.draw(refZ)
  if world.peopleMode() ~= 'drawn' or not paxopts.wants('crowd') then return end
  local list = {}
  for _, g in pairs(S.groups) do
    for k, it in ipairs(g.items) do if not g.gone[k] then list[#list + 1] = it end end
  end
  for _, w in ipairs(S.walkers) do list[#list + 1] = w end
  world.drawFigures(list, refZ)
end

-- (tests) what stands now: { groups = { [stop] = { shown = n } }, walkers = n }
function M.state()
  local out = { groups = {}, walkers = #S.walkers }
  for i, g in pairs(S.groups) do
    local n = 0
    for k in ipairs(g.items) do if not g.gone[k] then n = n + 1 end end
    out.groups[i] = { shown = n, objects = (function() local c = 0 for _ in pairs(g.objs) do c = c + 1 end return c end)() }
  end
  return out
end

return M
