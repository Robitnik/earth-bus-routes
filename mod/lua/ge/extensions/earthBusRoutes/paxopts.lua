-- The three switches of the passengers one sees and hears (plan 011): people standing at the stops (crowd.lua), passengers with a
-- wheelchair, a pram or a bicycle (special.lua) and the sounds of the cabin (cabinsound.lua). All on by default; each one can be
-- turned off from the menu's header (BeamNG.Earth gives an add-on 16 options and all 16 are taken, so these live in their own
-- file, as the announcer's switch does: /settings/earthBusRoutes/passengers.json).
local M = {}

M.PREFS_PATH = '/settings/earthBusRoutes/passengers.json'
M.KEYS = { 'crowd', 'special', 'sounds' }
M.on = { crowd = true, special = true, sounds = true }

-- the pieces the tests replace
M.deps = {
  read = function(path) local r = rawget(_G, 'jsonReadFile') return r and r(path) or nil end,
  write = function(path, t) local w = rawget(_G, 'jsonWriteFile') if w then w(path, t, true) end end,
}

local function known(key)
  for _, k in ipairs(M.KEYS) do if k == key then return true end end
  return false
end

function M.load()
  local ok, d = pcall(M.deps.read, M.PREFS_PATH)
  if not (ok and type(d) == 'table') then return end
  for _, k in ipairs(M.KEYS) do
    if type(d[k]) == 'boolean' then M.on[k] = d[k] end
  end
end

local function save()
  local t = { format = 1 }
  for _, k in ipairs(M.KEYS) do t[k] = M.on[k] end
  pcall(M.deps.write, M.PREFS_PATH, t)
end

-- One switch on or off (`on` nil: the other way round). Returns true when it changed.
function M.set(key, on)
  if not known(key) then return false end
  if on == nil then on = not M.on[key] end
  on = on == true
  if M.on[key] == on then return false end
  M.on[key] = on
  save()
  return true
end

function M.wants(key) return M.on[key] ~= false end

-- For the menu: { crowd, special, sounds } booleans and how many are on
function M.model()
  local out, n = {}, 0
  for _, k in ipairs(M.KEYS) do
    out[k] = M.on[k] ~= false
    if out[k] then n = n + 1 end
  end
  out.count = n
  return out
end

return M
