-- A bus that breaks down, in the game (plan 013 A): breakdown.lua decides, this module does it. It puts the fault in the bus
-- (world.busFault: busfault.lua on the vehicle side), reads the bus's damage, parks the replacement ahead (world.spawnParkedBus, as a
-- duty's bus change), puts the driver on foot beside the broken bus (world.startWalking, the broken bus kept) and, once they sit in the
-- new bus, carries the trip over to it (t.veh, the doors, the indicators, the screens; a duty's bus). Where walking or the spawn fails:
-- the broken bus becomes the replacement where it stands (world.replaceBus). The broken bus goes once the player does not see it.
-- Every entry point runs under pcall: a failure ends the breakdown (the trip goes on in the bus it has), never the trip.
local breakdown = require('earthBusRoutes/breakdown')
local fleetcat = require('earthBusRoutes/fleetcat')
local demand = require('earthBusRoutes/demand')
local geo = require('earthBusRoutes/geomath')
local world = require('earthBusRoutes/world')
local texts = require('earthBusRoutes/texts')
local dispatch = require('earthBusRoutes/dispatch')
local M = {}
local TAG = 'earthBusRoutes'

M.HUD_S = 0.5               -- the HUD while the driver walks to the new bus
M.REMOVE_CHECK_S = 1        -- a bus left behind is looked at this often (gone when out of sight)

local S, H, main
local R = { leftovers = {} }   -- { trip, fault = { trip, veh }, watched, cat, hudTimer, leftovers = { { id, check } } }

local function idOf(veh)
  if not veh then return nil end
  local ok, id = pcall(function() return veh:getID() end)
  return ok and id or nil
end

local function clockLabel(sec)
  sec = math.floor((tonumber(sec) or 0) % 86400)
  return ('%02d:%02d'):format(math.floor(sec / 3600), math.floor(sec % 3600 / 60))
end

-- a replacement of the same class as the broken bus from the game's buses (fleetcat), another one than it when there is one; else the
-- same model and configuration. { model, config, name } or nil
local function chooseBus(t, veh)
  local model = veh and (veh.jbeam or veh.JBeam)
  local cfg = world.vehicleConfig(veh)
  local key = type(cfg) == 'string' and cfg:match('([^/\\]+)%.pc$') or nil
  if not R.cat then R.cat = fleetcat.build(world.busConfigs() or {}) end      -- (once a session: the game reads its model files)
  local cur
  for _, e in ipairs(R.cat) do if e.model == model and e.config == key then cur = e break end end
  if cur then
    local rand = demand.rng(demand.hashSeed(t.clock0 or 0, t.route.id or t.route.ref or '', 'replacementBus', t.breakdown.count))
    local cc = t.route.limitInfo and t.route.limitInfo.cc or nil
    local e = fleetcat.pick(R.cat, cur.class, cur.gearbox, rand, cc, cur, t.route.operator)
    if e then return e end
  end
  if model then
    local info = world.vehicleInfo(veh)
    return { model = model, config = cfg, name = info and info.name or tostring(model) }
  end
  return nil
end

local function leaveBehind(id)
  if id then R.leftovers[#R.leftovers + 1] = { id = id, check = 0 } end
end

-- no replacement: the trip goes on in this bus (its fault mended, so that it can)
local function fail(t, why)
  log('W', TAG, 'breakdown: no replacement (' .. tostring(why) .. '): the trip goes on in this bus')
  if R.fault and R.fault.trip == t then world.busFaultClear(R.fault.veh) R.fault = nil end
  breakdown.failed(t)
  world.toast(texts.t('breakdownFailed'), 7)
end

-- the driver sits in the new bus: the trip is its trip from now on
local function resume(t, nv)
  local b = t.breakdown
  local newId = idOf(nv)
  local oldId, no = b.oldId, b.no
  t.veh = nv
  world.watchDoors(nv)
  world.watchSignals(nv)
  world.resetAccel()
  R.watched = nil
  H.busDisplay(t, nv)
  local sh = S.shift
  if sh then sh.vehId, sh.veh, sh.busNo = newId, nv, no end        -- a duty: the duty's bus for the rest of this part
  if oldId and oldId ~= newId then leaveBehind(oldId) end
  R.fault, R.trip = nil, nil
  breakdown.resumed(t)
  dispatch.say(t, 'replaced', { no = no }, 'good')
  main.sendHud()
end

-- the replacement comes: parked ahead and the driver on foot beside the broken bus; else given in place. true when the player's vehicle
-- changed (the rest of main's frame is skipped: it still holds the old one)
local function arrive(t, veh)
  local b = t.breakdown
  local oldId = idOf(veh)
  local entry = chooseBus(t, veh)
  if not entry then return fail(t, 'no bus') end
  local sh = S.shift
  if sh and sh.busNo == b.no then b.no = b.no % 98 + 1 end
  b.name, b.oldId = entry.name, oldId
  local oLat, oLon = world.vehicleLatLon(oldId)
  if not oLat then
    local pose = world.pose()
    if pose then oLat, oLon = pose.lat, pose.lon end
  end
  local spot = world.walkAvailable() and breakdown.spot(t, oLat, oLon) or nil
  if spot then
    local newId, why = world.spawnParkedBus(entry.model, entry.config, spot.bus.lat, spot.bus.lon, spot.bus.aheadLat, spot.bus.aheadLon)
    if newId then
      b.newId, b.busLat, b.busLon = newId, spot.bus.lat, spot.bus.lon
      breakdown.arrived(t)                    -- ('walk' before the walk: the switch to the legs must not end the trip)
      local ok, why2 = world.startWalking(spot.walker.lat, spot.walker.lon, spot.walker.lookLat, spot.walker.lookLon, oldId)
      if ok then
        R.trip, R.hudTimer = t, 0
        H.busDisplay(t, world.vehicleById(newId))
        world.clockSet(t.clock)
        world.toast(texts.t('breakdownWalk', { no = b.no, name = entry.name }), 8)
        dispatch.say(t, 'replacementHere', { no = b.no }, 'info')
        main.sendHud()
        return true
      end
      log('W', TAG, 'breakdown: no walking (' .. tostring(why2) .. '): the bus is given in place')
      world.removeVehicle(newId)
      b.newId = nil
    else
      log('W', TAG, 'breakdown: the replacement could not be parked (' .. tostring(why) .. '): given in place')
    end
  end
  if b.state ~= 'walk' then breakdown.arrived(t) end
  local nv, why3 = world.replaceBus(entry.model, entry.config)
  if not nv then return fail(t, why3) end
  b.oldId = nil                              -- (the broken bus became the new one)
  world.clockSet(t.clock)
  world.toast(texts.t('breakdownGiven', { no = b.no, name = entry.name }), 8)
  resume(t, nv)
  return true
end

-- the driver walks to the new bus: the trip waits, its clock goes on
local function transfer(t, dt)
  local b = t.breakdown
  breakdown.idle(t, dt)
  dispatch.step(t, dt, false)                -- (the radio's messages go by)
  world.clockSet(t.clock)
  if not world.vehicleExists(b.newId) then
    R.trip = nil
    breakdown.failed(t)
    world.toast(texts.t('breakdownGone'), 6)
    main.uiCancelTrip()
    return true
  end
  if world.vehicleId() == b.newId then
    resume(t, world.vehicleById(b.newId) or world.vehicle())
    return true
  end
  R.hudTimer = (R.hudTimer or 0) - dt
  if R.hudTimer <= 0 then R.hudTimer = M.HUD_S main.sendHud() end
  return true
end

-- main's trip frame, before anything else: true when the frame is taken (the driver is between two buses)
function M.frame(t, dt, veh)
  local b = t.breakdown
  if b and b.state == 'walk' then return transfer(t, dt) end
  if t.opts.events == false or (b and b.state == 'failed') then return false end
  local id = idOf(veh)
  if t.veh and id ~= idOf(t.veh) then return false end           -- another vehicle: main ends the trip
  if R.watched ~= id then world.watchThrottle(veh) R.watched = id end
  local pose = world.pose()
  local h = world.vehicleHealth(id) or {}
  local act = breakdown.step(t, dt, { speed = pose and pose.speed or 0, damage = h.damage, upZ = h.upZ,
    throttle = world.throttle(veh), doorsOpen = world.doorsOpen(veh) })
  b = t.breakdown
  if act == 'fault' then
    if world.busFault(veh, b.kind) then
      R.fault = { trip = t, veh = veh }
      dispatch.say(t, b.kind == 'tyre' and 'faultTyre' or 'faultEngine', {}, 'bad')
      world.toast(texts.t('breakdownFault'), 8)
    else
      breakdown.cancelFault(t)
    end
  elseif act == 'damaged' then
    dispatch.say(t, 'damaged', {}, 'bad')
    world.toast(texts.t('breakdownDamaged'), 8)
  elseif act == 'called' then
    dispatch.say(t, 'replacementCalled', { time = clockLabel(b.due) }, 'info')
  elseif act == 'arrive' then
    return arrive(t, veh) == true
  end
  return false
end

-- the HUD's part: nil or { state, kind, why, due, ready, no, name, dist (m to the new bus while walking) }
function M.hud(t)
  local h = breakdown.hud(t)
  if h and h.state == 'walk' then
    local b = t.breakdown
    local pose = world.pose()
    if pose and b.busLat then h.dist = math.floor(geo.dist(pose.lat, pose.lon, b.busLat, b.busLon) + 0.5) end
  end
  return h
end

-- "Call the dispatcher" (the HUD's button)
function M.call()
  local t = S.trip
  if t and breakdown.ask(t) then main.sendHud() end
end

-- may the player's vehicle change without ending the trip? (the walk to the new bus, or back into the trip's own bus)
function M.allowSwitch()
  local t = S.trip
  if not t then return true end
  local b = t.breakdown
  if b and b.state == 'walk' then return true end
  local cur = world.vehicleId()
  return cur ~= nil and t.veh ~= nil and cur == idOf(t.veh)
end

-- the number over the new bus while the driver walks to it (main.onPreRender)
function M.draw()
  local t = S.trip
  local b = t and t.breakdown
  if b and b.state == 'walk' and b.newId then world.drawBusTag(b.newId, '№ ' .. tostring(b.no)) end
end

-- every frame (main.onUpdate): what a breakdown leaves behind
function M.update(dtReal)
  -- a fault of a trip that ended before the replacement came: mended (the add-on never leaves a bus limping)
  if R.fault and S.trip ~= R.fault.trip then world.busFaultClear(R.fault.veh) R.fault = nil end
  -- a trip that ended while the driver walked: both buses stay until they are out of sight (unless the player sits in one)
  if R.trip and S.trip ~= R.trip then
    local b = R.trip.breakdown
    if b then leaveBehind(b.newId) leaveBehind(b.oldId) end
    R.trip = nil
  end
  if #R.leftovers == 0 then return end
  local me = world.vehicleId()
  for i = #R.leftovers, 1, -1 do
    local l = R.leftovers[i]
    l.check = l.check - (dtReal or 0)
    if l.check <= 0 then
      l.check = M.REMOVE_CHECK_S
      if not world.vehicleExists(l.id) then table.remove(R.leftovers, i)
      elseif me ~= l.id then
        local x, y, z = world.fleetPos(l.id)
        if not x or not world.fleetVisibleToPlayer(x, y, z) then
          world.removeVehicle(l.id)
          table.remove(R.leftovers, i)
        end
      end
    end
  end
end

local function guard(name, fn, default)
  return function(...)
    local ok, a = pcall(fn, ...)
    if ok then return a end
    log('E', TAG, 'breakdown: ' .. name .. ' failed: ' .. tostring(a))
    local t = S and S.trip
    if t and t.breakdown and t.breakdown.state ~= 'walk' then t.breakdown.state = 'failed' end
    return default
  end
end

-- host = { busDisplay = function(t, veh) }  (main's screens of the bus: the line, the stops ahead)
function M.attach(mainModule, st, host)
  main, S, H = mainModule, st, host
  mainModule.uiBreakdownCall = guard('call', M.call, nil)
  M.frame = guard('frame', M.frame, false)
  M.hud = guard('hud', M.hud, nil)
  M.allowSwitch = guard('allowSwitch', M.allowSwitch, true)
  M.draw = guard('draw', M.draw, nil)
  M.update = guard('update', M.update, nil)
end

-- (tests)
function M._state() return R end
function M._reset() R = { leftovers = {} } end

return M
