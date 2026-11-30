-- Earth Bus Routes: a fault of the player's bus (plan 013 A). A VEHICLE-side Lua extension, loaded into the bus of a trip only when
-- the dispatcher's event "the bus breaks down" happens (world.busFault). It makes the fault real with the game's own powertrain and
-- wheel code, nothing drawn or pretended:
--   engine : limp mode: the engine (or electric motor) gives LIMP_TORQUE of its torque and revs no higher than LIMP_RPM of its
--            top (device.outputTorqueState, device:setTempRevLimiter, as the game's own damage and rev limiters use them). Undone by
--            clear(): the torque state and the limiter as they were. A reset of the bus (the player's recovery) puts it back.
--   tyre   : a slow puncture of one rear tyre with the game's own puncture (wheels.lua: wd.isPunctured, the leak, its sound, the
--            tyre softening): it loses air at LEAK_PA_S, then the game deflates it. clear() stops the leak and pumps it back to
--            its pressure, but a tyre the game already softened stays so until the game's own repair (a reset): a puncture is a
--            puncture. The bus is replaced and removed anyway.
-- GE -> bus:  be:queueObjectLua(id, "extensions.load('earthBusRoutes_busfault')")  then  earthBusRoutes_busfault.fault('engine' | 'tyre')
--             earthBusRoutes_busfault.clear()
-- Lua 5.1 (LuaJIT). core.* takes the game as an `env` table (the tests hand in a fake one); the adapter at the bottom builds it.
local M = {}
local core = {}
M.core = core

M.LIMP_TORQUE = 0.35      -- of the engine's torque
M.LIMP_RPM = 0.55         -- of its top revs
M.LEAK_PA_S = 1500        -- a slow leak (the game's spike strip lets out 20000 Pa/s): about a minute to flat

local function isMotor(d)
  return type(d) == 'table' and (d.type == 'combustionEngine' or d.type == 'electricMotor') and d.outputTorqueState ~= nil
end

-- the engines of the bus (a hybrid may have more than one), sorted by name so that the same one is always taken first
function core.motors(env)
  local out = {}
  for name, d in pairs(env.devices() or {}) do if isMotor(d) then out[#out + 1] = { name = name, dev = d } end end
  table.sort(out, function(a, b) return tostring(a.name) < tostring(b.name) end)
  return out
end

-- a rear wheel with air in it (the rear axle of a bus: the farthest back along its length), or nil
function core.rearWheel(env)
  local best, bestY
  for _, w in pairs(env.wheels() or {}) do
    if w.pressureGroup and env.hasAir(w) and not w.isTireDeflated and not w.isBroken and not w.isPunctured then
      local y = env.wheelBack(w)
      if y and (not bestY or y > bestY) then best, bestY = w, y end
    end
  end
  return best
end

function core.new(env) return { env = env, kind = nil, saved = nil } end

local function limp(st)
  local saved = {}
  for _, m in ipairs(core.motors(st.env)) do
    local d = m.dev
    saved[#saved + 1] = { dev = d, torque = d.outputTorqueState, limiter = d.isTempRevLimiterActive and d.tempRevLimiterAV or nil }
    if not d.isBroken then
      d.outputTorqueState = math.min(d.outputTorqueState, M.LIMP_TORQUE)
      if d.maxAV and d.setTempRevLimiter then d:setTempRevLimiter(d.maxAV * M.LIMP_RPM) end
    end
  end
  return #saved > 0 and saved or nil
end

-- true when the fault took hold
function core.fault(st, kind)
  if st.kind then return true end
  if kind == 'engine' then
    st.saved = limp(st)
    if not st.saved then return false end
  elseif kind == 'tyre' then
    local w = core.rearWheel(st.env)
    if not w then return false end
    st.saved = { wheel = w, pressure = st.env.pressure(w), leak = w.punctureLeakRate }
    w.punctureLeakRate = M.LEAK_PA_S
    w.isPunctured = true
    w.punctureAngle = 0
    st.env.punctureSound(w, true)
  else
    return false
  end
  st.kind = kind
  return true
end

function core.clear(st)
  local s = st.saved
  if st.kind == 'engine' and s then
    for _, x in ipairs(s) do
      local d = x.dev
      if not d.isBroken then
        d.outputTorqueState = x.torque or 1
        if x.limiter and d.setTempRevLimiter then d:setTempRevLimiter(x.limiter)
        elseif d.resetTempRevLimiter then d:resetTempRevLimiter() end
      end
    end
  elseif st.kind == 'tyre' and s and s.wheel then
    local w = s.wheel
    if w.isPunctured then
      w.isPunctured = false
      st.env.punctureSound(w, false)
      if s.pressure then st.env.setPressure(w, s.pressure) end
    end
    w.punctureLeakRate = s.leak
  end
  st.kind, st.saved = nil, nil
end

-- the bus was reset (the game rebuilt its engine): a fault of the engine is still there
function core.onReset(st)
  if st.kind == 'engine' then
    st.saved = limp(st) or st.saved
  elseif st.kind == 'tyre' then
    st.kind, st.saved = nil, nil              -- the reset mended the tyre
  end
end

-- ---- the adapter: the game's globals -----------------------------------------------------------------------------------------

local function buildEnv()
  local env = {}
  env.devices = function() return powertrain and powertrain.getDevices and powertrain.getDevices() or {} end
  env.wheels = function() return wheels and wheels.wheels or {} end
  -- how far back a wheel is: its node's place in the bus's own JBeam frame, where -y is forward
  env.wheelBack = function(w)
    local n = w.node1 and v and v.data and v.data.nodes and v.data.nodes[w.node1]
    return n and n.pos and n.pos.y or nil
  end
  local function group(w) return v and v.data and v.data.pressureGroups and v.data.pressureGroups[w.pressureGroup] end
  env.hasAir = function(w) return group(w) ~= nil end
  env.pressure = function(w)
    local g = group(w)
    return g and obj:getGroupPressure(g) or w.startingPressure
  end
  env.setPressure = function(w, p)
    local g = group(w)
    if g then obj:setGroupPressure(g, p) end
  end
  env.punctureSound = function(w, on)
    if on then
      if w.tirePunctureSoundEvent and not w.tirePunctureLoop then
        w.tirePunctureLoop = obj:createSFXSource2(w.tirePunctureSoundEvent, 'AudioDefaultLoop3D', '', w.node1, 0)
        obj:playSFX(w.tirePunctureLoop)
      end
    elseif w.tirePunctureLoop then
      obj:stopSFX(w.tirePunctureLoop)
    end
  end
  return env
end

local st

local function state()
  if not st then st = core.new(buildEnv()) end
  return st
end

function M.fault(kind)
  local ok, res = pcall(core.fault, state(), kind)
  if not ok and log then log('E', 'busfault', 'fault failed: ' .. tostring(res)) end
  return ok and res
end

function M.clear()
  if not st then return end
  local ok, err = pcall(core.clear, st)
  if not ok and log then log('E', 'busfault', 'clear failed: ' .. tostring(err)) end
end

function M.onReset()
  if st then pcall(core.onReset, st) end
end

function M.onExtensionUnloaded()
  M.clear()
  st = nil
end

return M
