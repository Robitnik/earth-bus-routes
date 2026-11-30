-- The game side of the stop boards (plan 015): everything that touches the running game, behind pcall, so a failure turns the boards off
-- and never the trip (boardrun.lua decides what to make, boards.lua / boardimg.lua are pure).
--
-- How a picture gets onto an object (what was found in the game's own Lua, not run in the game yet):
--  * the picture is a PNG the mod writes into the game's own /temp folder (the game reads no file outside it; the same way as the
--    announcer's clips and BeamNG.Earth's runtime files), drawn in boardimg.lua;
--  * a Material made at run time (createObject('Material'), setField colorMap, registerObject: as BeamNG.Earth's satmat.lua / dirsigns.lua
--    and the game's own ge/client/core.lua do), pointed at the picture; a new picture is a new path, then m:flush() and m:reload()
--    (satmat.lua's retexture). A fixed pool of material names is reused, never one per board: the engine's frame cost grows with every
--    Material ever made;
--  * the board itself is a ProceduralMesh (createObject('ProceduralMesh'), :createMesh({ { part, part } }), :setPosition: the game's own
--    editor tools use it, ge/extensions/editor/roadArchitect/roadMesh.lua and toolUtilities/meshPart.lua) whose parts name the materials,
--    so no shape file is needed;
--  * a web view as the texture (htmlTexture, how the bus screens work) exists only in the vehicle's Lua (lua/vehicle/controller/...): the game's
--    GE Lua has no call that puts a web view on a world object, so the electronic board is a picture that is drawn again, not a page.
local world = require('earthBusRoutes/world')
local M = {}
local TAG = 'earthBusRoutes'

M.DIR = '/temp/earthBusRoutes/boards/'
M.METAL = 'earthBusRoutes_board_metal'
M.POOL = 8                            -- picture materials: the board caps (2 + 6)
M.GROUND_RANGE_M = 100             -- the ground is looked for this far above the player's height (a stop up a hill)

local off = false                     -- a failure turned the boards off for this session
local made = 0

local function log2(level, msg) local f = rawget(_G, 'log') if f then pcall(f, level, TAG, 'boards: ' .. msg) end end

function M.available()
  return not off and rawget(_G, 'createObject') ~= nil and rawget(_G, 'scenetree') ~= nil and rawget(_G, 'FS') ~= nil
    and rawget(_G, 'vec3') ~= nil and world.toGame(0, 0) ~= nil
end

function M.disable(why)
  off = true
  log2('W', 'off: ' .. tostring(why))
end
function M.isOff() return off end
function M.reenable() off = false end

local function xyz(a, b, c)
  if type(a) == 'number' then return a, b, c end
  if a ~= nil then return a.x, a.y, a.z end
end

-- lat, lon -> the game's x, y and the ground under it, looked for from above refZ; nil when the game cannot tell (the tiles round the
-- player are not loaded yet: the board waits)
function M.ground(lat, lon, refZ)
  local x, y, z = world.toGame(lat, lon)
  if not x then return nil end
  local be = rawget(_G, 'be')
  if be and be.getSurfaceHeightBelow then
    local ok, h = pcall(function() return be:getSurfaceHeightBelow(vec3(x, y, (refZ or z or 0) + M.GROUND_RANGE_M)) end)
    if ok and type(h) == 'number' and h > -1e5 then return x, y, h end
    return nil
  end
  return nil
end

-- ---- files -----------------------------------------------------------------------------------------------------------------------

function M.writeFile(path, bytes)
  local ok = world.saveBytes(path, bytes)
  return ok == true
end

function M.fileExists(path) return world.fileExists(path) end

function M.removeFile(path)
  pcall(function() FS:removeFile(path) end)
end

-- the pictures in the folder: { { path, size, time } }
function M.listFiles()
  local out = {}
  local ok, list = pcall(function() return FS:findFiles(M.DIR, '*.png', 0, true, false) end)
  if not (ok and type(list) == 'table') then return out end
  for _, p in ipairs(list) do
    local okS, st = pcall(function() return FS:stat(p) end)
    local size = okS and type(st) == 'table' and tonumber(st.filesize) or 0
    local time = okS and type(st) == 'table' and (tonumber(st.modtime) or tonumber(st.mtime) or tonumber(st.createtime)) or 0
    out[#out + 1] = { path = p, size = size or 0, time = time or 0 }
  end
  return out
end

-- ---- materials -------------------------------------------------------------------------------------------------------------------

local function findObject(name)
  local st = rawget(_G, 'scenetree')
  return st and st.findObject and st.findObject(name) or nil
end

-- the bare metal of the posts and cases: one Material, made once
function M.ensureMetal()
  if findObject(M.METAL) then return true end
  local ok, err = pcall(function()
    local m = createObject('Material')
    m:setField('mapTo', 0, M.METAL)
    m:setField('diffuseColor', 0, '0.32 0.34 0.36 1')
    m:setField('specular', 0, '0.4 0.4 0.4 1')
    m:setField('specularPower', 0, '16')
    m:setField('pixelSpecular', 0, '1')
    m.doubleSided = true
    m.canSave = false
    m:registerObject(M.METAL)
  end)
  if not ok then log2('W', 'metal material: ' .. tostring(err)) end
  return ok
end

function M.slotName(i) return 'earthBusRoutes_board_pic_' .. i end

-- Points the pool's material i at a picture (made on first use; later a new path, flushed and reloaded). `glow` = a lit board (emissive).
function M.setPicture(i, path, glow)
  local name = M.slotName(i)
  local ok, err = pcall(function()
    local m = findObject(name)
    if not m then
      m = createObject('Material')
      m:setField('mapTo', 0, name)
      m:setField('diffuseColor', 0, '1 1 1 1')
      m:setField('specular', 0, '0.15 0.15 0.15 1')
      m:setField('specularPower', 0, '8')
      m:setField('pixelSpecular', 0, '1')
      m.doubleSided = true
      m.canSave = false
      m:setField('colorMap', 0, path)
      m:setField('emissive', 0, glow and '1' or '0')
      m:registerObject(name)
      made = made + 1
    else
      m:setField('colorMap', 0, path)
      m:setField('emissive', 0, glow and '1' or '0')
      pcall(function() m:flush() end)
      pcall(function() m:reload() end)
    end
  end)
  if not ok then log2('W', 'material ' .. name .. ': ' .. tostring(err)) end
  return ok
end

-- ---- the object ------------------------------------------------------------------------------------------------------------------

local serial = 0

-- Builds the board's mesh at the ground point (x, y, z): `parts` from boards.mesh (vertices relative to it). Returns a handle or nil.
function M.spawn(parts, x, y, z)
  serial = serial + 1
  local name = ('earthBusRoutes_board_%d_%d'):format(os.time(), serial)
  local handle
  local ok, err = pcall(function()
    local m = createObject('ProceduralMesh')
    if not m then error('createObject gave nothing') end
    m:registerObject(name)
    m.canSave = false
    m:setField('collisionType', 0, 'None')                -- (no hull to cook for a board: a bus drives through its post)
    local st = rawget(_G, 'scenetree')
    local group = st and st.MissionGroup
    if group then
      if not pcall(function() group:addObject(m.obj) end) then group:addObject(m) end
    end
    m:createMesh({ parts })
    m:setPosition(vec3(x, y, z))
    handle = { obj = m, name = name }
  end)
  if not ok then
    log2('W', 'mesh: ' .. tostring(err))
    return nil, err
  end
  return handle
end

function M.remove(handle)
  if not handle then return end
  pcall(function() handle.obj:delete() end)
end

function M.stats() return { materials = made, objects = serial } end

return M
