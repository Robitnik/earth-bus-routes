-- Everything that touches the running game or BeamNG.Earth, in one place and behind pcall: if the game or Earth
-- changes, the feature that needs it stops, not the whole mod. The pure logic never calls any of this.
local M = {}
local TAG = 'earthBusRoutes'

local function api() return rawget(_G, 'beamngEarth_api') end
local function try(fn, ...)
  local ok, a, b, c = pcall(fn, ...)
  if ok then return a, b, c end
  log('W', TAG, 'world: ' .. tostring(a))
  return nil
end

-- ---- BeamNG.Earth ------------------------------------------------------------------------------------------------

function M.pose()
  local a = api()
  if not (a and a.ready and a.ready()) then return nil end
  return try(a.pose)
end

function M.place()
  local a = api()
  return a and a.place and try(a.place) or nil
end

function M.weather()
  local a = api()
  return a and a.has and a.has('weather') and try(a.weather) or nil
end

-- The player's own add-on options (the add-on's registry id depends on how it was added)
function M.options()
  local a = api()
  if not (a and a.addonOptions) then return {} end
  for _, id in ipairs({ 'earth-bus-routes', 'bus-routes', 'earth_bus_routes' }) do
    local o = try(a.addonOptions, id)
    if type(o) == 'table' and next(o) ~= nil then return o end
  end
  return {}
end

function M.teleport(lat, lon, name)
  local a = api()
  if not (a and a.teleport) then return false, 'BeamNG.Earth is not loaded' end
  local ok, err = a.teleport(lat, lon, name)
  return ok, err
end

-- The GPS through the given stops (at most 10 are used): { {lat, lon, name} ... }
function M.gpsRoute(points)
  local a = api()
  if not (a and a.gpsSetRoute) then return false end
  local list = {}
  for i = 1, math.min(#points, 10) do list[i] = { lat = points[i].lat, lon = points[i].lon, name = points[i].name } end
  if #list == 0 then return false end
  local ok, err = a.gpsSetRoute(list)
  return ok, err
end

function M.gpsClear()
  local a = api()
  if a and a.gpsClear then try(a.gpsClear) end
end

-- ---- markers in the world ----------------------------------------------------------------------------------------------
-- As in the game's own bus mode: the four corner markers of the stop's bay (the game's shape art/shapes/interface/
-- position_marker.dae, placed as its "Parking Markers" node does), red while you come, orange while the bus is in the bay,
-- green when the stop is done, then fading. Over them, with the debug drawer: a light fill of the same colour, the arrow of
-- the way to stand, the stop's name and how many wait. Needs BeamNG.Earth 1.6 (toGame) and the debug drawer; the corner
-- markers also need createObject (else the bay is drawn without them). A failure turns that part off, never the trip.
local markersOff, cornersOff, labelOff = false, false, false
local CORNER_SHAPE = 'art/shapes/interface/position_marker.dae'
local slots = {}             -- 'next' | 'done' -> { objs = {4 TSStatic}, shown = bool }
local LABEL_M = 350          -- the name is written over a bay this near (along the road)

function M.markersAvailable()
  local a = api()
  return not markersOff and a ~= nil and a.has ~= nil and a.has('transform') == true and rawget(_G, 'debugDrawer') ~= nil
end

local function xyz(a, b, c)
  if type(a) == 'number' then return a, b, c end
  if a ~= nil then return a.x, a.y, a.z end
end

-- lat, lon to the game's x, y and the ground under it (z)
local function toGround(lat, lon, refZ)
  local x, y, z = xyz(api().toGame(lat, lon, 0))
  if not x then return nil end
  local gz = z
  local be = rawget(_G, 'be')
  if be and be.getSurfaceHeightBelow then
    local h = be:getSurfaceHeightBelow(vec3(x, y, (refZ or z or 0) + 40))
    if type(h) == 'number' and h > -1e5 then gz = h end
  end
  return x, y, gz or 0
end

local function cornerObject(name)
  local m = createObject('TSStatic')
  m:setField('shapeName', 0, CORNER_SHAPE)
  m:setPosition(vec3(0, 0, 0))
  m.scale = vec3(1, 1, 1)
  m:setField('rotation', 0, '1 0 0 0')
  m.useInstanceRenderData = true
  m:setField('instanceColor', 0, '1 1 1 0')
  m:setField('collisionType', 0, 'None')            -- (the bus drives over them)
  m:setField('decalType', 0, 'None')
  m:setField('canSave', 0, '0')
  m:setField('meshCulling', 0, '0')
  m:setField('forceDetail', 0, '-1')
  m.canSave = false
  m:registerObject(name)
  local st = rawget(_G, 'scenetree')
  if st and st.MissionGroup then st.MissionGroup:addObject(m) end
  return m
end

local function slot(name)
  if cornersOff or rawget(_G, 'createObject') == nil then return nil end
  local sl = slots[name]
  if sl then return sl end
  local ok, objs = pcall(function()
    local t = {}
    for k = 1, 4 do t[k] = cornerObject(('earthBusRoutes_bay_%s_%d_%d'):format(name, k, os.time())) end
    return t
  end)
  if not ok then
    cornersOff = true
    log('W', TAG, 'world: corner markers off: ' .. tostring(objs))
    return nil
  end
  slots[name] = { objs = objs, shown = false }
  return slots[name]
end

local function colourText(c, a) return ('%.3f %.3f %.3f %.3f'):format(c[1], c[2], c[3], a) end

-- the corners of the bay (game x, y, z: back-left, front-left, front-right, back-right) -> the four markers, as the game's
-- Parking Markers node sets them (statically, on the ground)
local qOff
local function placeCorners(sl, pts, colour, alpha)
  qOff = qOff or (quatFromEuler(0, 0, math.pi / 2) * quatFromEuler(0, math.pi / 2, math.pi / 2))
  local fwd = (pts[2] + pts[3]) * 0.5 - (pts[1] + pts[4]) * 0.5
  fwd = vec3(fwd.x, fwd.y, 0)
  local len = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
  if len < 0.01 then return end
  fwd = fwd * (1 / len)
  local up = vec3(0, 0, 1)
  local base = qOff * quatFromDir(up, fwd)
  -- the node's corners: 1 top left (front-left), 2 top right, 3 bottom right, 4 bottom left; each turned 90 degrees more
  local order = { { pts[2], 90 }, { pts[3], 180 }, { pts[4], 270 }, { pts[1], 0 } }
  local text = colourText(colour, alpha)
  for k, obj in ipairs(sl.objs) do
    local pos, deg = order[k][1], order[k][2]
    local r = quatFromEuler(0, 0, math.rad(deg)) * base
    obj:setPosRot(pos.x, pos.y, pos.z + 0.05, r.x, r.y, r.z, r.w)
    obj:setField('instanceColor', 0, text)
  end
  sl.shown = true
end

local function hideSlot(sl)
  if not (sl and sl.shown) then return end
  for _, obj in ipairs(sl.objs) do pcall(function() obj:setField('instanceColor', 0, '1 1 1 0') end) end
  sl.shown = false
end

-- A colour as the debug drawer's solid triangles and the minimap take it: one number, r, g, b, a in 0..255 (the game's
-- color() in lua/common/utils.lua). drawTriSolid refuses a ColorI ("number expected, got userdata"): 0.9.2 to 0.10.2 passed
-- one, the first frame of a trip threw and every marker of the session went off.
local function packed(r, g, b, a)
  local f = rawget(_G, 'color')
  if type(f) == 'function' then return f(r, g, b, a) end
  local function c(v) return math.max(0, math.min(255, math.floor(v))) end
  return c(r) * 16777216 + c(g) * 65536 + c(b) * 256 + c(a or 255)
end
M.packed = packed

-- the fill of a bay or of the ghost; if the drawer refuses it, only the fills go (the edges, corners and name stay)
local fillOff = false
local function tri(dd, a, b, c, col)
  if fillOff or not dd.drawTriSolid then return end
  local ok, err = pcall(function()
    dd:drawTriSolid(a, b, c, col)
    dd:drawTriSolid(c, b, a, col)                    -- both faces: seen from either side
  end)
  if not ok then
    fillOff = true
    log('W', TAG, 'world: fills off: ' .. tostring(err))
  end
end

-- items from markers.lua; refZ: the height of the player's vehicle (the ground is looked for from above it)
function M.drawMarkers(items, refZ)
  local used = {}
  if M.markersAvailable() and #items > 0 then
    local mk = require('earthBusRoutes/markers')
    local ok, err = pcall(function()
      local dd = debugDrawer
      for _, it in ipairs(items) do
        local pts = {}
        for k, c in ipairs(it.zone.corners) do
          local x, y, z = toGround(c[1], c[2], refZ)
          if not x then return end
          pts[k] = vec3(x, y, z + 0.06)
        end
        local colour = mk.COLOURS[it.state or 'approach'] or mk.COLOURS.approach
        local a = it.alpha or 1
        local function ci(alpha) return packed(colour[1] * 255, colour[2] * 255, colour[3] * 255, alpha * a) end
        if it.kind == 'soon' then
          local edge = ColorF(colour[1], colour[2], colour[3], 0.45)
          for k = 1, 4 do dd:drawLine(pts[k], pts[k % 4 + 1], edge) end
        else
          -- the bay: a light fill, its edge, the arrow of the way to stand
          tri(dd, pts[1], pts[2], pts[3], ci(48))
          tri(dd, pts[1], pts[3], pts[4], ci(48))
          local edge = ColorF(colour[1], colour[2], colour[3], 0.9 * a)
          for k = 1, 4 do dd:drawLine(pts[k], pts[k % 4 + 1], edge) end
          local ar = {}
          for k, c in ipairs(mk.arrow(it.zone)) do
            local x, y, z = toGround(c[1], c[2], refZ)
            if not x then return end
            ar[k] = vec3(x, y, z + 0.08)
          end
          tri(dd, ar[1], ar[2], ar[3], ci(110))
          -- the corner markers of the game
          local sl = slot(it.kind)
          if sl then
            local okc, e2 = pcall(placeCorners, sl, pts, colour, a)
            if okc then used[it.kind] = true
            else cornersOff = true log('W', TAG, 'world: corner markers off: ' .. tostring(e2)) end
          end
          -- the name and who waits, over the middle of the bay
          local okTr, texts = pcall(require, 'earthBusRoutes/texts')
          local text = mk.label(it, okTr and texts.t or nil)
          if not labelOff and text ~= '' and (it.ahead or 0) <= LABEL_M and dd.drawTextAdvanced then
            local mid = (pts[1] + pts[2] + pts[3] + pts[4]) * 0.25
            local S = rawget(_G, 'String')
            local okt, e3 = pcall(function()
              dd:drawTextAdvanced(vec3(mid.x, mid.y, mid.z + 2.6), S and S(text) or text, ColorF(1, 1, 1, a), true, false,
                ColorI(0, 0, 0, math.floor(150 * a)))
            end)
            if not okt then labelOff = true log('W', TAG, 'world: stop names off: ' .. tostring(e3)) end
          end
        end
      end
    end)
    if not ok then
      markersOff = true
      log('W', TAG, 'world: markers off: ' .. tostring(err))
    end
  end
  for name, sl in pairs(slots) do
    if not used[name] then hideSlot(sl) end
  end
end

-- The corner markers removed from the world (a trip ended, the mod unloads)
function M.clearMarkers()
  for name, sl in pairs(slots) do
    for _, obj in ipairs(sl.objs) do pcall(function() obj:delete() end) end
    slots[name] = nil
  end
end

-- ---- the stops on the game's minimap -----------------------------------------------------------------------------------
-- The minimap app hooks onDrawOnMinimap(td) every frame it draws (lua/ge/extensions/ui/apps/minimap/minimap.lua); its utils
-- draw a dot at a game position (simpleCircle) and, for a place outside the minimap, a pointer on its edge
-- (simpleCircleWithEdgePointer), as the game's own mission markers do. BeamNG.Earth's own map has no way for an add-on to
-- mark a place (its GPS shows only the line and the end), so the stops are on the minimap only.
-- stops: markers.minimap's list { { lat, lon, kind = 'next' | 'soon', colour = {r, g, b} 0..1 } }, the next one first.
local minimapOff = false
local WHITE
function M.drawMinimap(stops)
  if minimapOff or type(stops) ~= 'table' or #stops == 0 then return end
  local u, a = rawget(_G, 'ui_apps_minimap_utils'), api()
  if not (u and u.simpleCircle and a and a.has and a.has('transform') == true and a.toGame) then return end
  local ok, err = pcall(function()
    WHITE = WHITE or packed(255, 255, 255, 255)
    for i = #stops, 1, -1 do                       -- the next stop last: on top of the others
      local s = stops[i]
      local x, y, z = xyz(a.toGame(s.lat, s.lon, 0))
      if x then
        local c = s.colour or { 1, 0.8, 0.1 }
        local fill = packed(c[1] * 255, c[2] * 255, c[3] * 255, 255)
        local pos = vec3(x, y, z or 0)
        if s.kind == 'next' and u.simpleCircleWithEdgePointer then
          u.simpleCircleWithEdgePointer(pos, fill, WHITE, 8)
        else
          u.simpleCircle(pos, fill, WHITE, s.kind == 'next' and 8 or (s.kind == 'past' and 4 or 5))
        end
      end
    end
  end)
  if not ok then
    minimapOff = true
    log('W', TAG, 'world: stops on the minimap off: ' .. tostring(err))
  end
end

-- ---- the ghost of the best trip --------------------------------------------------------------------------------------------
-- A translucent bus-sized rectangle lying on the road, drawn with the debug drawer as the bay fill of the markers is, with the
-- same ground lookup (toGround). spec = { back = {lat, lon}, front = {lat, lon}, width }: the middle of its back and of its
-- front edge (taken from the route, so it follows a bend); refZ as for drawMarkers. A failure turns the ghost off, never the trip.
local ghostOff = false
local GHOST_FILL, GHOST_EDGE = { 70, 150, 255, 80 }, { 0.45, 0.7, 1, 0.95 }
local GHOST_LIFT = 0.15                -- metres over the ground (over the road paint, under the bus)

function M.ghostAvailable()
  local a = api()
  return not ghostOff and a ~= nil and a.has ~= nil and a.has('transform') == true and rawget(_G, 'debugDrawer') ~= nil
end

-- the ground under a game x, y, looked for from above refZ; `fallback` when the game cannot tell
local function groundXY(x, y, refZ, fallback)
  local be = rawget(_G, 'be')
  if be and be.getSurfaceHeightBelow then
    local h = be:getSurfaceHeightBelow(vec3(x, y, (refZ or fallback or 0) + 40))
    if type(h) == 'number' and h > -1e5 then return h end
  end
  return fallback or 0
end

function M.drawGhost(spec, refZ)
  if not (spec and M.ghostAvailable()) then return end
  local ok, err = pcall(function()
    local dd = debugDrawer
    local fx, fy, fz = toGround(spec.front.lat, spec.front.lon, refZ)
    local bx, by, bz = toGround(spec.back.lat, spec.back.lon, refZ)
    if not (fx and bx) then return end
    local dx, dy = fx - bx, fy - by
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.5 then return end
    dx, dy = dx / len, dy / len
    local rx, ry = dy * (spec.width or 2.55) / 2, -dx * (spec.width or 2.55) / 2       -- half a width to the right
    local function corner(x, y, z) return vec3(x, y, groundXY(x, y, refZ, z) + GHOST_LIFT) end
    local p = { corner(bx - rx, by - ry, bz), corner(fx - rx, fy - ry, fz), corner(fx + rx, fy + ry, fz), corner(bx + rx, by + ry, bz) }
    local fill = packed(GHOST_FILL[1], GHOST_FILL[2], GHOST_FILL[3], GHOST_FILL[4])
    tri(dd, p[1], p[2], p[3], fill)
    tri(dd, p[1], p[3], p[4], fill)
    local edge = ColorF(GHOST_EDGE[1], GHOST_EDGE[2], GHOST_EDGE[3], GHOST_EDGE[4])
    for k = 1, 4 do dd:drawLine(p[k], p[k % 4 + 1], edge) end
    -- an arrow in the front half: which way it goes
    local mx, my, mz = (fx + bx) / 2, (fy + by) / 2, (fz + bz) / 2
    local function at(a, w)                    -- a metres along (from the middle), w metres to the right
      local x, y = mx + dx * a + (dy * w), my + dy * a - (dx * w)
      return vec3(x, y, groundXY(x, y, refZ, mz) + GHOST_LIFT + 0.02)
    end
    local half = len / 2
    tri(dd, at(half - 0.6, 0), at(half - 3.2, 0.7), at(half - 3.2, -0.7), packed(GHOST_FILL[1], GHOST_FILL[2], GHOST_FILL[3], 150))
  end)
  if not ok then
    ghostOff = true
    log('W', TAG, 'world: ghost off: ' .. tostring(err))
  end
end

-- length, width of the vehicle in metres, or nil when the game does not say
function M.vehicleSize(veh)
  if not veh then return nil end
  local okL, l = pcall(function() return veh:getInitialLength() end)
  local okW, w = pcall(function() return veh:getInitialWidth() end)
  if okL and type(l) == 'number' and l >= 4 and l <= 30 and okW and type(w) == 'number' and w >= 1.6 and w <= 3.5 then return l, w end
  return nil
end

function M.toast(text, seconds)
  local a = api()
  if a and a.notify then try(a.notify, text, seconds or 5) return end
  try(function() guihooks.trigger('Message', { ttl = seconds or 5, msg = text, icon = 'directions_bus' }) end)
end

-- ---- the player's vehicle ----------------------------------------------------------------------------------------

function M.vehicle()
  return getPlayerVehicle and getPlayerVehicle(0) or nil
end

-- { bus = bool, name = text, id = number } : a bus when the model says Body Style "Bus" or Commercial Class "Transit Bus"
function M.vehicleInfo(veh)
  veh = veh or M.vehicle()
  if not veh then return nil end
  local info = { bus = false, name = tostring(veh.jbeam), id = veh:getID() }
  local m = rawget(_G, 'core_vehicles') and try(core_vehicles.getModel, veh.jbeam)
  local model = m and m.model
  if model then
    info.name = model.Name or info.name
    info.bus = model['Body Style'] == 'Bus' or model['Commercial Class'] == 'Transit Bus'
  end
  return info
end

-- The model and configuration of the player's vehicle (plan 014: does a group fit it?): model key, configuration (the .pc file's name)
function M.vehicleModel(veh)
  veh = veh or M.vehicle()
  if not veh then return nil end
  local ok, model = pcall(function() return veh:getJBeamFilename() end)
  if not ok or type(model) ~= 'string' then model = veh.jbeam end
  local cfg = veh.partConfig
  if type(cfg) == 'string' then cfg = cfg:match('([^/\\]+)%.pc$') or cfg:match('([^/\\]+)$') else cfg = nil end
  return model, cfg
end

-- electrics.values.dooropen of the bus controller (citybus and the mods built on it): 1 while a door is open
function M.watchDoors(veh)
  local b = rawget(_G, 'core_vehicleBridge')
  if veh and b and b.registerValueChangeNotification then
    try(b.registerValueChangeNotification, veh, 'dooropen')
    try(b.registerValueChangeNotification, veh, 'kneel')            -- (plan 011: a wheelchair needs the bus knelt)
  end
end

-- electrics.values.kneel of the bus controller (the stock citybus's bus.lua sets it 1 while the bus kneels): true / false, nil when
-- the vehicle never reported it (it cannot kneel, or its controller does not say: a ramp by hand, special.lua)
function M.kneeling(veh)
  local b = rawget(_G, 'core_vehicleBridge')
  if not (veh and b and b.getCachedVehicleData) then return nil end
  local ok, v = pcall(b.getCachedVehicleData, veh:getID(), 'kneel')       -- (silent: it runs every frame)
  if not ok or v == nil then return nil end
  if type(v) == 'number' then return v > 0.5 end
  return v == true
end

-- true / false, or nil when the vehicle never reported the value (no doors the game knows of)
function M.doorsOpen(veh)
  local b = rawget(_G, 'core_vehicleBridge')
  if not (veh and b) then return nil end
  local v = try(b.getCachedVehicleData, veh:getID(), 'dooropen')
  if v == nil then return nil end
  if type(v) == 'number' then return v > 0.5 end
  return v == true
end

-- The indicators: electrics.values.signal_L / signal_R (the lamp, flashing) and signal_left_input / signal_right_input (the
-- lever). Which of them the citybus and the mods built on it report is NOT verified in the game: every name is asked for, and
-- a vehicle that reports none leaves the indicator rule off (rules.lua).
M.SIGNAL_KEYS = { L = { 'signal_L', 'signal_left_input' }, R = { 'signal_R', 'signal_right_input' } }

function M.watchSignals(veh)
  local b = rawget(_G, 'core_vehicleBridge')
  if not (veh and b and b.registerValueChangeNotification) then return end
  for _, keys in pairs(M.SIGNAL_KEYS) do
    for _, k in ipairs(keys) do try(b.registerValueChangeNotification, veh, k) end
  end
end

-- true / false for 'L' or 'R', nil when the vehicle never reported the value
function M.signal(veh, side)
  local b = rawget(_G, 'core_vehicleBridge')
  if not (veh and b and b.getCachedVehicleData) then return nil end
  local lit
  for _, k in ipairs(M.SIGNAL_KEYS[side] or {}) do
    local ok, v = pcall(b.getCachedVehicleData, veh:getID(), k)       -- (silent: it runs every frame)
    if ok and v ~= nil then
      local on = (type(v) == 'number' and v > 0.5) or v == true
      if on then return true end
      lit = false
    end
  end
  return lit
end

local acc = { prev = nil, aLong = 0, aLat = 0, id = nil }
function M.resetAccel() acc.prev = nil acc.aLong, acc.aLat = 0, 0 end

-- Smoothed longitudinal and lateral acceleration (m/s^2) of the vehicle from its velocity
function M.accel(veh, dt)
  if not veh or dt <= 0 then return 0, 0 end
  if acc.id ~= veh:getID() then acc.id = veh:getID() acc.prev = nil end
  local v = veh:getVelocity()
  local fwd, up = veh:getDirectionVector(), veh:getDirectionVectorUp()
  local right = fwd:cross(up)
  if acc.prev then
    local a = (v - acc.prev) / dt
    local aL, aR = a:dot(fwd), a:dot(right)
    -- a jump (a teleport, a reset) is no acceleration
    if math.abs(aL) < 40 and math.abs(aR) < 40 then
      acc.aLong = acc.aLong + (aL - acc.aLong) * 0.25
      acc.aLat = acc.aLat + (aR - acc.aLat) * 0.25
    end
  end
  acc.prev = vec3(v.x, v.y, v.z)
  return acc.aLong, acc.aLat
end

-- The bus's destination signs / stop-list screens. Two events, both only when something changed:
--  * the stock bus controller's own 'bus_onRouteChange' (the stock buses' pages: citybus, Karosa, Wentward, Solaris ...);
--  * the ebr contract 'ebr_busInfo' v1 (bus_displays/docs/API.md): everything a screen can show (number if any, from, to, via, the
--    colour, the next stops, "stop 4 of 16", the clock, the language). Any bus with the ebrBusInfo controller takes it.
-- `extra`: { state = 'driving' | 'atStop' | 'off', index, total, clock = 'HH:MM', lang }. state 'off' = not in service (sign blank).
function M.busDisplay(veh, route, stopsAhead, extra)
  if not veh then return end
  route, extra = route or {}, extra or {}
  local off = extra.state == 'off'
  local tasklist, stops = {}, {}
  for i, s in ipairs(stopsAhead or {}) do
    tasklist[i] = { 'earthstop' .. i, s.name }
    stops[i] = { name = s.name, eta = s.eta }
  end
  local data = { direction = off and 'Not in Service' or route.to or route.name or '', routeID = route.ref, routeId = route.ref,
    routeColor = route.colour, tasklist = tasklist }
  local info = { v = 1, state = extra.state or 'driving', ref = (not off and route.ref) or '', from = route.from, to = route.to or route.name,
    via = route.via or (route.tags and route.tags.via), colour = route.colour, stops = stops, index = extra.index, total = extra.total,
    clock = extra.clock, lang = extra.lang, duty = extra.duty, fleet = extra.fleet }
  try(function()
    veh:queueLuaCommand("if controller and controller.onGameplayEvent then controller.onGameplayEvent('bus_onRouteChange'," ..
      serialize(data) .. ") end")
    veh:queueLuaCommand("if controller and controller.onGameplayEvent then controller.onGameplayEvent('ebr_busInfo'," ..
      serialize(info) .. ") end")
  end)
end

-- ---- the buses of a duty (plan 010) ------------------------------------------------------------------------------------------

-- Every vehicle configuration the game knows, as plain tables for fleetcat.build: { model, config, name, transmission, bodyStyle,
-- commercialClass, type, source, country, bb, auxiliary }. The game reads every model's info files for it (as its vehicle
-- selector does): asked once when the duty page opens, never in a trip.
function M.busConfigs()
  local cv = rawget(_G, 'core_vehicles')
  if not (cv and cv.getConfigList) then return {} end
  local ok, list = pcall(cv.getConfigList, true)
  if not ok or type(list) ~= 'table' then return {} end
  local models, out = {}, {}
  for _, c in ipairs(list.configs or {}) do
    if type(c) == 'table' and c.model_key and c.key then
      local m = models[c.model_key]
      if m == nil then
        local okM, md = pcall(cv.getModel, c.model_key)
        m = okM and type(md) == 'table' and md.model or false
        models[c.model_key] = m
      end
      -- a field of the configuration, else the one value the model's aggregates have, else the model's own
      local function field(k)
        local v = c[k]
        if v == nil and type(c.aggregates) == 'table' and type(c.aggregates[k]) == 'table' then
          local first = next(c.aggregates[k])
          if first ~= nil and next(c.aggregates[k], first) == nil then v = first end
        end
        if v == nil and m then v = m[k] end
        return v
      end
      out[#out + 1] = { model = c.model_key, config = c.key, name = c.Name or c.Configuration or c.key,
        transmission = field('Transmission'), bodyStyle = field('Body Style'), commercialClass = field('Commercial Class'),
        type = field('Type'), source = c.Source, country = field('Country'), bb = c.BoundingBox or (m and m.BoundingBox) or nil,
        auxiliary = c.isAuxiliary == true }
    end
  end
  return out
end

-- The player's vehicle becomes the bus `model` / `config` where it stands (the game's own "replace vehicle": the car the player
-- came in is gone, as the player asked, 2026-11-29). Returns the new vehicle, or nil and why.
function M.replaceBus(model, config)
  local cv = rawget(_G, 'core_vehicles')
  if not (cv and cv.replaceVehicle) then return nil, 'the game cannot replace vehicles here' end
  local ok, err = pcall(cv.replaceVehicle, model, { config = config })
  if not ok then return nil, tostring(err) end
  local veh = M.vehicle()
  if not veh then return nil, 'no vehicle after the replacement' end
  return veh
end

-- Put the vehicle where it stands but turned to a true heading (degrees clockwise from north)
function M.faceHeading(veh, wantHeading)
  local a = api()
  local pose = a and a.pose and a.pose()
  if not (veh and pose and pose.heading and wantHeading) then return false end
  local delta = ((wantHeading - pose.heading + 540) % 360) - 180          -- -180..180, clockwise positive
  if math.abs(delta) < 8 then return true end
  return try(function()
    local pos = veh:getPosition()
    local rot = quat(veh:getRotation())
    local turn = quatFromAxisAngle(vec3(0, 0, 1), -math.rad(delta))        -- clockwise seen from above = about -z
    local nr = turn * rot
    spawn.safeTeleport(veh, pos, nr, nil, nil, false)
    return true
  end) == true
end

-- The stop-request bell: the sound the game's own bus mode plays when somebody asks for the stop (bus.flow.json of busMode).
-- Not heard in a game session yet; a missing event or engine call turns the bell off for the session, never the trip.
M.BELL_EVENT = 'event:>UI>Missions>Bus_Stop_Bell'
local bellOff = false
function M.stopBell()
  if bellOff then return false end
  local ok, err = pcall(function() return Engine.Audio.playOnce('AudioGui', M.BELL_EVENT) end)
  if not ok then
    bellOff = true
    log('W', TAG, 'world: the stop bell is off: ' .. tostring(err))
  end
  return ok
end

-- The stop announcer's clips: written by the mod into the game's own folder (/temp/...; the game reads no file outside it), played
-- through the intercom channel the rally co-driver speaks on (its volume is the player's "Intercom" slider); if that call is not
-- there or refuses the file, the GUI channel. Not heard in a game session yet: a call that fails turns that way off for the session.
function M.fileExists(path)
  local ok, r = pcall(function() return FS:fileExists(path) end)
  return ok and r == true
end

function M.saveBytes(path, bytes)
  return pcall(function()
    local dir = path:match('^(.*)/[^/]*$')
    if dir and FS.directoryCreate then pcall(function() FS:directoryCreate(dir, true) end) end
    local f = assert(io.open(path, 'wb'))
    f:write(bytes)
    f:close()
  end) == true and M.fileExists(path)
end

local clipWay = { intercom = true, gui = true }
function M.playClip(path)
  if clipWay.intercom then
    local ok, r = pcall(function() return Engine.Audio.intercomPlayPacenote({ filename = path }) end)
    if ok then return true end                     -- (what it returns is not the same in every version: only an error says no)
    clipWay.intercom = false
    log('W', TAG, 'world: the intercom does not play the announcer (' .. tostring(r) .. '), trying the GUI channel')
  end
  if clipWay.gui then
    local ok, r = pcall(function() return Engine.Audio.playOnce('AudioGui', path) end)
    if ok then return true end
    clipWay.gui = false
    log('W', TAG, 'world: the announcer is off: ' .. tostring(r))
  end
  return false
end

-- The passengers' sounds in the cabin (plan 011, cabinsound.lua): our own files in the mod (/art/sound/earthBusRoutes), played once
-- each through the GUI channel at a volume (the game's own Engine.Audio.playOnce takes { volume }, as its ambientSound.lua and
-- drift sounds do). Not heard in a game session yet; a call that fails turns the cabin sounds off for the session, never the trip.
local soundOff = false
function M.playSound(path, volume)
  if soundOff then return false end
  local ok, err = pcall(function() return Engine.Audio.playOnce('AudioGui', path, { volume = volume or 1 }) end)
  if not ok then
    soundOff = true
    log('W', TAG, 'world: the cabin sounds are off: ' .. tostring(err))
  end
  return ok
end

-- The month (1..12) of the computer's clock: bicycles ride in summer (special.lua)
function M.month() return tonumber(os.date('*t').month) or 6 end

-- ---- people at the stops (plan 011, crowd.lua / paxrun.lua) ---------------------------------------------------------------
-- One TSStatic per figure, of our own small meshes (tools/make_people.py: /art/shapes/earthBusRoutes/*.dae), made when a stop's
-- crowd is first shown and deleted when the people board or the stop is left behind: never made per frame. The coat's material
-- takes the object's instanceColor (instanceDiffuse), so one mesh dresses everybody differently. A mod's art/ folder is mounted
-- after the game read the materials of art/ at its start, so ours are loaded here once if the game does not know them yet.
-- Nothing here was seen in a game session yet: when the objects cannot be made, the figures are drawn with the debug drawer
-- (a body and a head) instead, and when that fails too, there are no figures (the trip goes on).
M.PEOPLE_DIR = '/art/shapes/earthBusRoutes/'
M.PEOPLE_MATERIALS = '/art/shapes/earthBusRoutes/people.materials.json'
local people = { off = false, objects = nil, drawOff = false, n = 0 }

-- 'objects' (TSStatics), 'drawn' (the debug drawer) or nil (no figures)
function M.peopleMode()
  if people.off then return nil end
  local a = api()
  if not (a and a.has and a.has('transform') == true and a.toGame and rawget(_G, 'vec3')) then return nil end
  if people.objects == nil then
    people.objects = false
    local okF, has = pcall(function() return FS:fileExists(M.PEOPLE_DIR .. 'ebr_person_a.dae') end)
    if rawget(_G, 'createObject') and okF and has then
      local st = rawget(_G, 'scenetree')
      local okK, known = pcall(function() return st and st.findObject and st.findObject('ebr_pax_cloth') end)
      known = okK and known
      local load = rawget(_G, 'loadJsonMaterialsFile')
      if not known and load then
        local okM, err = pcall(load, M.PEOPLE_MATERIALS)
        if not okM then log('W', TAG, 'world: the materials of the people did not load: ' .. tostring(err)) end
      end
      people.objects = true
    end
  end
  if people.objects then return 'objects' end
  if not people.drawOff and rawget(_G, 'debugDrawer') then return 'drawn' end
  return nil
end

-- the game's x, y, z of a place on the ground and the angle (radians, about z) that turns a model facing +Y to `heading`
-- (degrees clockwise from north): both from BeamNG.Earth's toGame, so no axis of the level is assumed; z = zKnown when given
local function groundPose(lat, lon, heading, refZ, zKnown)
  local a = api()
  local x, y, z = xyz(a.toGame(lat, lon, 0))
  if not x then return nil end
  local h = math.rad(heading or 0)
  local la2, lo2 = lat + math.cos(h) / 111195, lon + math.sin(h) / (111195 * math.cos(math.rad(lat)))
  local x2, y2 = xyz(a.toGame(la2, lo2, 0))
  local atan2 = math.atan2 or function(yy, xx) return math.atan(yy, xx) end      -- (LuaJIT; the tests run Lua 5.4)
  local ang = x2 and (atan2(y2 - y, x2 - x) - math.pi / 2) or 0
  if zKnown then z = zKnown else z = groundXY(x, y, refZ, z) end
  return x, y, z, ang
end

-- A figure stands at item = { lat, lon, heading, model, colour, scale }: returns the object (nil when it could not be made) and
-- the height it stands at
function M.figure(item, refZ, zKnown)
  if M.peopleMode() ~= 'objects' then return nil end
  local ok, obj, z = pcall(function()
    local x, y, gz, ang = groundPose(item.lat, item.lon, item.heading, refZ, zKnown)
    if not x then return nil end
    people.n = people.n + 1
    local m = createObject('TSStatic')
    m:setField('shapeName', 0, M.PEOPLE_DIR .. (item.model or 'ebr_person_a') .. '.dae')
    local sc = item.scale or 1
    m.scale = vec3(sc, sc, sc)
    m.useInstanceRenderData = true
    local c = item.colour or { 0.3, 0.3, 0.3 }
    m:setField('instanceColor', 0, ('%.3f %.3f %.3f 1'):format(c[1], c[2], c[3]))
    m:setField('collisionType', 0, 'None')               -- (the bus and the player go through them)
    m:setField('decalType', 0, 'None')
    m:setField('canSave', 0, '0')
    m.canSave = false
    m:registerObject(('earthBusRoutes_pax_%d_%d'):format(people.n, os.time()))
    local st = rawget(_G, 'scenetree')
    if st and st.MissionGroup then st.MissionGroup:addObject(m) end
    local q = quatFromAxisAngle(vec3(0, 0, 1), ang)
    m:setPosRot(x, y, gz, q.x, q.y, q.z, q.w)
    return m, gz
  end)
  if not ok then
    people.objects = false                                  -- the debug drawer from now on
    log('W', TAG, 'world: the people at the stops are drawn, not placed: ' .. tostring(obj))
    return nil
  end
  return obj, z
end

-- Moves a figure (one who got off, walking away); returns false when it cannot
function M.figureMove(obj, lat, lon, heading, refZ, zKnown)
  if not obj then return false end
  return pcall(function()
    local x, y, z, ang = groundPose(lat, lon, heading, refZ, zKnown)
    if not x then return end
    local q = quatFromAxisAngle(vec3(0, 0, 1), ang)
    obj:setPosRot(x, y, z, q.x, q.y, q.z, q.w)
  end) == true
end

function M.figureRemove(obj)
  if obj then pcall(function() obj:delete() end) end
end

-- The height of the ground at a place (a walker's start and end; it walks between them without asking again)
function M.groundZ(lat, lon, refZ)
  local a = api()
  if not (a and a.toGame) then return nil end
  local ok, z = pcall(function()
    local x, y, gz = xyz(a.toGame(lat, lon, 0))
    return groundXY(x, y, refZ, gz)
  end)
  return ok and z or nil
end

-- Without the objects: the figures drawn every frame (a coat-coloured body, a head); a standing figure's game position is kept
-- on it (it._x, _y, _z) after the first frame, a walker's (it._moving) is asked every frame
function M.drawFigures(items, refZ)
  if people.drawOff or #items == 0 then return end
  local dd = rawget(_G, 'debugDrawer')
  if not (dd and dd.drawCylinder and dd.drawSphere) then people.drawOff = true return end
  local ok, err = pcall(function()
    local a = api()
    for _, it in ipairs(items) do
      if not it._x or it._moving then
        local x, y, z = xyz(a.toGame(it.lat, it.lon, 0))
        if x then it._x, it._y, it._z = x, y, it._zKnown or groundXY(x, y, refZ, z) end
      end
      if it._x then
        local s = it.scale or 1
        local c = it.colour or { 0.3, 0.3, 0.3 }
        local tall = (it.model == 'ebr_child' and 0.7 or (it.model == 'ebr_wheelchair' and 0.75 or 1)) * s
        dd:drawCylinder(vec3(it._x, it._y, it._z + 0.05), vec3(it._x, it._y, it._z + 1.45 * tall), 0.19 * s, ColorF(c[1], c[2], c[3], 1))
        dd:drawSphere(vec3(it._x, it._y, it._z + 1.63 * tall), 0.12 * s, ColorF(0.72, 0.55, 0.45, 1))
      end
    end
  end)
  if not ok then
    people.drawOff = true
    log('W', TAG, 'world: the people at the stops are off: ' .. tostring(err))
  end
end

-- ---- the clock ---------------------------------------------------------------------------------------------------

local clock = { savedMode = nil, savedTime = nil, active = false, lastSet = -1 }

function M.clockBegin()
  if clock.active then return end
  local sky = rawget(_G, 'beamngEarth_sky')
  clock.savedMode = sky and sky.getMode and try(sky.getMode) or nil
  if sky and clock.savedMode and clock.savedMode ~= 'manual' and sky.setMode then try(sky.setMode, 'manual') end
  local env = rawget(_G, 'core_environment')
  local tod = env and env.getTimeOfDay and try(env.getTimeOfDay)
  clock.savedTime = tod and tod.time or nil
  clock.active, clock.lastSet = true, -1
end

-- Time of day as the game wants it: a day fraction with noon = 0
function M.todFraction(sec) return (sec / 86400 + 0.5) % 1 end

function M.clockSet(sec)
  if not clock.active then return end
  if math.abs(sec - clock.lastSet) < 0.9 then return end
  clock.lastSet = sec
  local env = rawget(_G, 'core_environment')
  if env and env.setTimeOfDay then try(env.setTimeOfDay, { time = M.todFraction(sec) }) end
end

-- Back to what it was: Earth's real clock if that was running, else the time the player had
function M.clockEnd()
  if not clock.active then return end
  clock.active = false
  local sky = rawget(_G, 'beamngEarth_sky')
  if clock.savedMode == 'real' and sky and sky.setMode then
    try(sky.setMode, 'real')
  elseif clock.savedTime then
    local env = rawget(_G, 'core_environment')
    if env and env.setTimeOfDay then try(env.setTimeOfDay, { time = clock.savedTime }) end
  end
end

-- The current time of day in seconds from midnight, from the game's clock
function M.nowSec()
  local env = rawget(_G, 'core_environment')
  local tod = env and env.getTimeOfDay and try(env.getTimeOfDay)
  if tod and tod.time then return ((tod.time * 24 + 12) % 24) * 3600 end
  return 12 * 3600
end

function M.weekday()
  local w = os.date('*t').wday           -- 1 = Sunday
  return (w + 5) % 7 + 1                 -- 1 = Monday .. 7 = Sunday
end

-- ---- the AI fleet (plan 007 T4) ------------------------------------------------------------------------------------------
-- The buses of the pool: spawned hidden, put on the road by the fleet, driven by the vehicle extension busdriver.lua. ALL of
-- this is unverified in the game (stage T0 checks it): the spawn call and its options, setActive for hiding, safeTeleport, the
-- camera calls of the visibility test, map.getMap().nodes as the graph the AI drives on, the serialize of a command. Every call
-- is under pcall; a missing function makes M.fleetAvailable() false and the fleet stays off.
M.FLEET_MODEL = 'citybus'
M.VISIBLE_NEAR_M = 150         -- nearer than this with a clear line of sight counts as seen
M.VISIBLE_FRUSTUM_M = 700      -- in the camera's cone and nearer than this counts as seen (walls are not looked through: conservative)
M.VISIBLE_HALF_DEG = 75        -- the cone is wider than any field of view

local function quiet(fn, ...)
  local ok, a, b, c = pcall(fn, ...)
  if ok then return a, b, c end
  return nil
end

local function gameObject(id)
  local be = rawget(_G, 'be')
  return be and id and quiet(function() return be:getObjectByID(id) end) or nil
end

function M.fleetAvailable()
  local cv, be = rawget(_G, 'core_vehicles'), rawget(_G, 'be')
  local mp, cam = rawget(_G, 'map'), rawget(_G, 'core_camera')
  return cv ~= nil and cv.spawnNewVehicle ~= nil and be ~= nil and mp ~= nil and mp.getMap ~= nil and cam ~= nil and cam.getPosition ~= nil
    and api() ~= nil and api().toGame ~= nil and rawget(_G, 'vec3') ~= nil
end

-- The graph the game's AI drives on (nodes[name] = { pos, radius, links }), or nil
function M.navgraph()
  local mp = rawget(_G, 'map')
  local gm = mp and mp.getMap and quiet(mp.getMap)
  if type(gm) == 'table' and type(gm.nodes) == 'table' then return gm.nodes end
  return nil
end

-- A cheap signature of the graph (node count and the sum of the x's): changes when the graph window moves
function M.navgraphSig()
  local g = M.navgraph()
  if not g then return nil end
  local n, sx = 0, 0
  for _, node in pairs(g) do
    n = n + 1
    local p = type(node) == 'table' and node.pos
    if p then sx = sx + (p.x or 0) end
  end
  return ('%d:%.1f'):format(n, sx)
end

-- lat, lon -> the game's x, y (z when Earth gives one)
function M.toGame(lat, lon)
  local a = api()
  if not (a and a.toGame) then return nil end
  local ok, x, y, z = pcall(function() return xyz(a.toGame(lat, lon, 0)) end)
  if ok then return x, y, z end
  return nil
end

-- The player's vehicle: { x, y, z, lat, lon, speed, id } in game metres, or nil
function M.fleetPlayer()
  local veh = M.vehicle()
  if not veh then return nil end
  local p = quiet(function() return veh:getPosition() end)
  if not p then return nil end
  local v = quiet(function() return veh:getVelocity() end)
  local pose = M.pose()
  return { x = p.x, y = p.y, z = p.z, speed = v and quiet(function() return v:length() end) or 0, lat = pose and pose.lat, lon = pose and pose.lon,
    id = quiet(function() return veh:getID() end) }
end

-- Could the player see a bus standing at (x, y, z)? Conservative: any doubt (no camera, a failed call) says yes.
function M.fleetVisibleToPlayer(x, y, z)
  local cam = rawget(_G, 'core_camera')
  if not (cam and cam.getPosition) then return true end
  local ok, seen = pcall(function()
    local cp = cam.getPosition()
    local dx, dy, dz = x - cp.x, y - cp.y, (z or cp.z) - cp.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d < 40 then return true end
    -- in the camera's cone
    local fwd = cam.getForward and cam.getForward()
    if fwd and d < M.VISIBLE_FRUSTUM_M then
      local dot = (dx * fwd.x + dy * fwd.y + dz * fwd.z) / d
      if dot > math.cos(math.rad(M.VISIBLE_HALF_DEG)) then return true end
    elseif not fwd then
      return true
    end
    -- close, behind or beside the camera: seen unless something solid is in the way
    if d < M.VISIBLE_NEAR_M then
      local ray = rawget(_G, 'castRayStatic')
      if not ray then return true end
      local hit = ray(cp, vec3(dx / d, dy / d, dz / d), d)
      return not (type(hit) == 'number' and hit < d - 3)
    end
    return false
  end)
  if not ok then return true end
  return seen == true
end

function M.fleetSpawn()
  local cv = rawget(_G, 'core_vehicles')
  if not (cv and cv.spawnNewVehicle) then return nil end
  local pl = M.fleetPlayer()
  local ok, veh = pcall(function()
    local pos = pl and vec3(pl.x, pl.y, pl.z + 400) or vec3(0, 0, 400)       -- in the sky: it is hidden at once
    return cv.spawnNewVehicle(M.FLEET_MODEL, { pos = pos, rot = quat(0, 0, 0, 1), autoEnterVehicle = false, centerRotation = false })
  end)
  if not ok or not veh then
    log('W', TAG, 'world: fleet spawn failed: ' .. tostring(veh))
    return nil
  end
  local id = quiet(function() return veh:getID() end)
  quiet(function() veh.playerUsable = false end)
  quiet(function() veh:setActive(0) end)
  return id
end

function M.fleetAlive(id) return gameObject(id) ~= nil end

function M.fleetPos(id)
  local veh = gameObject(id)
  local p = veh and quiet(function() return veh:getPosition() end)
  if p then return p.x, p.y, p.z end
  return nil
end

-- Puts the bus on the road at pose = { x, y, z, dirX, dirY } and shows it. fresh (default true): repaired and still.
function M.fleetPlace(id, pose, fresh)
  local veh = gameObject(id)
  if not (veh and pose) then return false end
  local ok, err = pcall(function()
    quiet(function() veh:setActive(1) end)
    local pos = vec3(pose.x, pose.y, (pose.z or 0) + 0.3)
    local rot = quatFromDir(vec3(pose.dirX or 0, pose.dirY or 1, 0), vec3(0, 0, 1))
    spawn.safeTeleport(veh, pos, rot, nil, nil, fresh ~= false)
  end)
  if not ok then log('W', TAG, 'world: fleet place failed: ' .. tostring(err)) end
  return ok
end

function M.fleetHide(id)
  local veh = gameObject(id)
  if not veh then return false end
  quiet(function() veh:setActive(0) end)
  return true
end

function M.fleetRemove(id)
  local veh = gameObject(id)
  if not veh then return false end
  quiet(function() veh:delete() end)
  return true
end

-- a command table to the driver extension of a bus; the extension is loaded by fleetLoad
function M.fleetSend(id, cmd)
  local be = rawget(_G, 'be')
  if not (be and id) then return false end
  local ok, err = pcall(function() be:queueObjectLua(id, 'if earthBusRoutes_busdriver then earthBusRoutes_busdriver.cmd(' .. serialize(cmd) .. ') end') end)
  if not ok then log('W', TAG, 'world: fleet send failed: ' .. tostring(err)) end
  return ok
end

function M.fleetLoad(id)
  local be = rawget(_G, 'be')
  if not (be and id) then return false end
  return pcall(function() be:queueObjectLua(id, "extensions.load('earthBusRoutes_busdriver')") end)
end

-- ---- on foot to the bus of a duty (plan 010, stage C) -----------------------------------------------------------------------
-- The bus stands parked at the station (spawned as a vehicle of its own, nobody in it); the player is put on foot 50-100 m away
-- (the game's walking mode, gameplay_walk: its "unicycle" is the player's vehicle then) and gets in with the game's own key.
-- Unverified in the game: the spawn options, setWalkingMode with a position, the car's removal, the parking brake command.

local function walkExt()
  if not rawget(_G, 'gameplay_walk') then
    local ex = rawget(_G, 'extensions')
    if ex and ex.load then pcall(ex.load, 'gameplay_walk') end
  end
  return rawget(_G, 'gameplay_walk')
end

function M.walkAvailable()
  local w = walkExt()
  local cv = rawget(_G, 'core_vehicles')
  return w ~= nil and w.setWalkingMode ~= nil and cv ~= nil and cv.spawnNewVehicle ~= nil and api() ~= nil and api().toGame ~= nil
    and rawget(_G, 'vec3') ~= nil
end

-- the player's vehicle id (the unicycle while on foot)
function M.vehicleId()
  local veh = M.vehicle()
  return veh and quiet(function() return veh:getID() end) or nil
end

function M.isWalking()
  local w = rawget(_G, 'gameplay_walk')
  return w ~= nil and w.isWalking ~= nil and quiet(w.isWalking) == true
end

-- the game's direction from a place to another (lat, lon each): a unit vec3 on the ground, or nil
local function dirBetween(lat1, lon1, lat2, lon2)
  local x1, y1 = toGround(lat1, lon1)
  local x2, y2 = toGround(lat2, lon2)
  if not (x1 and x2) then return nil end
  local dx, dy = x2 - x1, y2 - y1
  local l = math.sqrt(dx * dx + dy * dy)
  if l < 0.01 then return nil end
  return vec3(dx / l, dy / l, 0)
end

-- A bus of a duty parked at (lat, lon), its front towards (aheadLat, aheadLon), parking brake on, nobody in it. Returns its id or
-- nil and why. The spawn costs about a second of a frame (BeamNG.Earth measured 1.1 s for the citybus).
function M.spawnParkedBus(model, config, lat, lon, aheadLat, aheadLon)
  local cv = rawget(_G, 'core_vehicles')
  if not (cv and cv.spawnNewVehicle and api() and api().toGame) then return nil, 'the game cannot spawn vehicles here' end
  local x, y, z = toGround(lat, lon)
  if not x then return nil, 'no ground there' end
  local dir = dirBetween(lat, lon, aheadLat, aheadLon) or vec3(0, 1, 0)
  local ok, res = pcall(function()
    local rot = quatFromDir(dir, vec3(0, 0, 1))
    local veh = cv.spawnNewVehicle(model, { config = config, pos = vec3(x, y, z + 0.5), rot = rot, autoEnterVehicle = false,
      centerRotation = false, removeTraffic = false })
    if not veh then return nil end
    spawn.safeTeleport(veh, vec3(x, y, z + 0.3), rot, nil, nil, false)
    quiet(function() veh:queueLuaCommand('input.event("parkingbrake", 1, 1)') end)
    return veh:getID()
  end)
  if not ok then return nil, tostring(res) end
  if not res then return nil, 'the spawn gave no vehicle' end
  return res
end

-- The player on foot at (lat, lon), looking towards (lookLat, lookLon); the vehicle they were in is removed (the player, 2026-11-29:
-- "the car: remove it"), unless it is `keepId` (a bus of the duty). true, or false and why.
function M.startWalking(lat, lon, lookLat, lookLon, keepId)
  local w = walkExt()
  if not (w and w.setWalkingMode) then return false, 'no walking mode' end
  local x, y, z = toGround(lat, lon)
  if not x then return false, 'no ground there' end
  local before = M.vehicle()
  local beforeId = before and quiet(function() return before:getID() end)
  local wasWalking = M.isWalking()
  local ok, err = pcall(function()
    local front = dirBetween(lat, lon, lookLat, lookLon) or vec3(0, 1, 0)
    local rot = quatFromDir(front, vec3(0, 0, 1))
    local pos = vec3(x, y, z + 0.9)
    if wasWalking then
      spawn.safeTeleport(before, pos, rot, nil, nil, false)
    else
      local done = w.setWalkingMode(true, pos, rot, true)
      if not done then error('the game did not put the player on foot') end
    end
  end)
  if not ok then return false, tostring(err) end
  if beforeId and not wasWalking and beforeId ~= keepId then
    local now = M.vehicleId()
    if now ~= beforeId then M.removeVehicle(beforeId) end
  end
  return true
end

function M.removeVehicle(id)
  local veh = gameObject(id)
  if not veh then return false end
  if quiet(function() return veh:getJBeamFilename() end) == 'unicycle' then return false end    -- never the player's own legs
  quiet(function() veh:delete() end)
  return true
end

function M.vehicleExists(id) return gameObject(id) ~= nil end
function M.vehicleById(id) return gameObject(id) end

-- the place of a vehicle as lat, lon (nil when the world cannot say)
function M.vehicleLatLon(id)
  local veh = gameObject(id)
  local a = api()
  if not (veh and a and a.toGeo) then return nil end
  local p = quiet(function() return veh:getPosition() end)
  if not p then return nil end
  local ok, lat, lon = pcall(function()
    local la, lo = a.toGeo(p.x, p.y, p.z)
    if type(la) == 'table' then return la.lat or la[1], la.lon or la[2] end
    return la, lo
  end)
  if ok then return lat, lon end
  return nil
end

-- "No. 23" written over the bus of a duty the player walks to (every frame, the debug drawer)
function M.drawBusTag(id, text)
  local dd = rawget(_G, 'debugDrawer')
  local veh = gameObject(id)
  if not (dd and dd.drawTextAdvanced and veh) then return end
  pcall(function()
    local p = veh:getPosition()
    dd:drawTextAdvanced(vec3(p.x, p.y, p.z + 4.2), String and String(text) or text, ColorF(1, 0.85, 0.2, 1), true, false, ColorI(0, 0, 0, 170))
  end)
end

-- ---- a bus that breaks down (plan 013 A) ------------------------------------------------------------------------------------
-- Unverified in the game: map.objects' damage of the player's bus while driving normally (expected 0), the throttle_input value
-- through the vehicle bridge, the vehicle-side extension busfault.lua.

-- the configuration the vehicle was spawned with: a .pc path or the game's serialised table (as the game's "clone" uses it)
function M.vehicleConfig(veh)
  if not veh then return nil end
  return quiet(function() return veh.partConfig end)
end

-- { damage = J the body took (beamstate.damage, sent by the vehicle every frame to map.objects), upZ = the up vector's z } or nil
function M.vehicleHealth(id)
  local mp = rawget(_G, 'map')
  local o = mp and type(mp.objects) == 'table' and id and mp.objects[id]
  if type(o) ~= 'table' then return nil end
  local up = o.dirVecUp
  return { damage = tonumber(o.damage), upZ = up and tonumber(up.z) or nil }
end

M.THROTTLE_KEYS = { 'throttle_input', 'throttle' }
function M.watchThrottle(veh)
  local b = rawget(_G, 'core_vehicleBridge')
  if not (veh and b and b.registerValueChangeNotification) then return end
  for _, k in ipairs(M.THROTTLE_KEYS) do try(b.registerValueChangeNotification, veh, k) end
end

-- the driver's throttle 0..1, nil when the vehicle never reported it
function M.throttle(veh)
  local b = rawget(_G, 'core_vehicleBridge')
  if not (veh and b and b.getCachedVehicleData) then return nil end
  for _, k in ipairs(M.THROTTLE_KEYS) do
    local ok, v = pcall(function() return b.getCachedVehicleData(veh:getID(), k) end)
    if ok and type(v) == 'number' then return v end
  end
  return nil
end

-- The fault in the bus (busfault.lua, vehicle side): 'engine' | 'tyre'. true when the command was sent.
function M.busFault(veh, kind)
  if not (veh and veh.queueLuaCommand) then return false end
  return try(function()
    veh:queueLuaCommand("extensions.load('earthBusRoutes_busfault') if earthBusRoutes_busfault then earthBusRoutes_busfault.fault(" ..
      string.format('%q', tostring(kind)) .. ") end")
    return true
  end) == true
end

function M.busFaultClear(veh)
  if not (veh and veh.queueLuaCommand) then return end
  try(function() veh:queueLuaCommand('if earthBusRoutes_busfault then earthBusRoutes_busfault.clear() end') end)
end

-- ---- the HUD app and the menu page --------------------------------------------------------------------------------

M.HUD_APP = 'EarthBusHud'

-- Makes sure the HUD app is in the player's current UI layout (asked once, with a toast): returns true if it added it
function M.ensureHud()
  local L = rawget(_G, 'ui_appLayouts')
  if not (L and L.getCurrentLayout and L.addApp) then return false end
  local cur = try(L.getCurrentLayout)
  if type(cur) ~= 'table' or not cur.filename then return false end
  for _, a in ipairs(cur.apps or {}) do
    if a.appName == M.HUD_APP then return false end
  end
  local ok = try(L.addApp, cur.filename, M.HUD_APP, { right = '20px', top = '110px', width = '380px', height = '480px' })
  if ok then
    try(function() guihooks.trigger('UiAppLayoutsChanged') end)
    try(L.setCurrentLayout, cur.filename)
  end
  return ok == true
end

function M.navigate(route)
  local r = rawget(_G, 'ui_router')
  if r and r.navigate then return try(r.navigate, route) ~= nil end
  try(function() guihooks.trigger('ChangeState', { state = route }) end)
  return true
end

return M
