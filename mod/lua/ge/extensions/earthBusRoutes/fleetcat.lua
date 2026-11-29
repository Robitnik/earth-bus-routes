-- The catalogue of the buses the player has (plan 010, stage A): every bus configuration the game knows, sorted into classes by
-- length and kind (a minibus, a midi, a 12 m city bus, an articulated one, a 12 m suburban / intercity, a coach), with its gearbox.
-- A duty (duty.lua) asks it for the smallest class that carries the people of its trips, and for a bus of that class.
-- Pure: world.lua hands in plain tables of the game's configurations (world.busConfigs), the tests hand in their own.
local M = {}

-- class -> { capacity (seats + standing), seats, rank (size order within a kind), label }
M.CLASSES = {
  mini     = { capacity = 20,  seats = 14, rank = 1 },
  midi     = { capacity = 50,  seats = 28, rank = 2 },
  city     = { capacity = 95,  seats = 30, rank = 3 },
  artic    = { capacity = 150, seats = 45, rank = 4 },
  regional = { capacity = 70,  seats = 50, rank = 3 },
  coach    = { capacity = 50,  seats = 50, rank = 4 },
}
-- the classes a line of a kind (schedule.kindOf: city, main, night, regional) runs, smallest first; then the ones it takes when it
-- has to (nothing of its own in the garage)
M.FOR_KIND = {
  city     = { 'mini', 'midi', 'city', 'artic' },
  regional = { 'mini', 'midi', 'regional' },
}
M.FALLBACK = { city = { 'regional', 'coach' }, regional = { 'coach', 'city', 'artic' } }
M.MARGIN = 1.15             -- a bus carries the most people of its trips with this much room to spare
M.OWN_WEIGHT = 3            -- a bus of a mod is picked this many times more often than one of the game (the player's own)
M.REGION_WEIGHT = 2         -- ... and one of the country the duty is in this many times more often
M.OPERATOR_WEIGHT = 4       -- ... and one in the livery of the line's operator (its name in the configuration's: "SOR CN 12 CDS Náchod"
                            -- on a line of "CDS Náchod", "diesel_ptransport_6m" on one of "P-Transport") this many times

-- Buses the game knows only from their mods: model key (lower case) -> { length m, class }; a configuration's name can still
-- change the class (an Urbino 18 is articulated, a Karosa B is a city bus)
M.KNOWN = {
  citybus = { 12.6, 'city' },
  urbinoiv = { 12.0, 'city' },
  laz695n = { 9.2, 'midi' },
  karosa = { 11.3, 'regional' },
  ikarus55lux = { 11.6, 'regional' },
  sor_cn12 = { 12.0, 'regional' },
  sprinter_city77 = { 8.3, 'mini' },
  cds_sprinter_yura = { 7.4, 'mini' },
  evadys_yura = { 12.9, 'regional' },
  neoplan_tourliner_yura = { 13.0, 'coach' },
  g81800dd = { 14.0, 'coach' },
}

M.COUNTRY_CC = {
  ['czech republic'] = 'CZ', czechia = 'CZ', czechoslovakia = 'CZ', slovakia = 'SK', ukraine = 'UA', ['soviet union'] = 'UA', ussr = 'UA',
  hungary = 'HU', poland = 'PL', germany = 'DE', austria = 'AT', italy = 'IT', france = 'FR', spain = 'ES', sweden = 'SE',
  ['united kingdom'] = 'GB', ['united states'] = 'US', usa = 'US', brazil = 'BR', netherlands = 'NL', belgium = 'BE', japan = 'JP',
}

local function lower(s) return tostring(s or ''):lower() end

-- the words of a name, lower case, without the accents of the Czech, Slovak and Polish letters and without hyphens ("P-Transport" ->
-- "ptransport", "ČSAD" -> "csad"); words shorter than 3 letters and the ones every bus has are left out
local FOLD = { ['á'] = 'a', ['č'] = 'c', ['ď'] = 'd', ['é'] = 'e', ['ě'] = 'e', ['í'] = 'i', ['ň'] = 'n', ['ó'] = 'o', ['ř'] = 'r', ['š'] = 's',
  ['ť'] = 't', ['ú'] = 'u', ['ů'] = 'u', ['ý'] = 'y', ['ž'] = 'z', ['ą'] = 'a', ['ć'] = 'c', ['ę'] = 'e', ['ł'] = 'l', ['ń'] = 'n',
  ['ś'] = 's', ['ź'] = 'z', ['ż'] = 'z', ['Á'] = 'a', ['Č'] = 'c', ['Ď'] = 'd', ['É'] = 'e', ['Ě'] = 'e', ['Í'] = 'i', ['Ň'] = 'n',
  ['Ó'] = 'o', ['Ř'] = 'r', ['Š'] = 's', ['Ť'] = 't', ['Ú'] = 'u', ['Ů'] = 'u', ['Ý'] = 'y', ['Ž'] = 'z', ['Ł'] = 'l', ['Ś'] = 's', ['Ż'] = 'z' }
local COMMON = { bus = true, buses = true, autobus = true, autobusy = true, diesel = true, cng = true, base = true, city = true, line = true,
  the = true, und = true, ['and'] = true, spol = true, sro = true, gmbh = true, transport = true, doprava = true }
function M.words(s)
  s = tostring(s or ''):gsub('[\195-\197][\128-\191]', function(c) return FOLD[c] or c end):lower():gsub('%-', '')
  local out = {}
  for w in s:gmatch('[%w\128-\255]+') do
    if #w >= 3 and not COMMON[w] then out[w] = true end
  end
  return out
end

-- does a bus (its name and configuration) wear the livery of `operator` (a line's operator or network)?
function M.ofOperator(e, operator)
  if not operator or operator == '' then return false end
  local mine = M.words(tostring(e.name or '') .. ' ' .. tostring(e.config or ''))
  for w in pairs(M.words(operator)) do if mine[w] then return true end end
  return false
end

-- 'manual' | 'auto' | nil (not said) from a configuration's Transmission and name ("6-speed manual", "Automatic", "(6M)", "(6A)")
function M.gearbox(transmission, name)
  local t = lower(transmission)
  if t:find('manual', 1, true) or t:find('manuál', 1, true) then return 'manual' end
  if t:find('auto', 1, true) or t:find('dct', 1, true) or t:find('dual', 1, true) or t:find('cvt', 1, true) then return 'auto' end
  local n = lower(name)
  if n:find('%(%d+m%)') or n:find('manual', 1, true) or n:find('manuál', 1, true) then return 'manual' end
  if n:find('%(%d+a%)') or n:find('automat', 1, true) or n:find('automatic', 1, true) then return 'auto' end
  return nil
end

-- the length (m) of a BoundingBox {{x, y, z}, {x, y, z}} of the info files: its longer side on the ground
function M.lengthOf(bb)
  if type(bb) ~= 'table' or type(bb[1]) ~= 'table' or type(bb[2]) ~= 'table' then return nil end
  local dx = math.abs((tonumber(bb[2][1]) or 0) - (tonumber(bb[1][1]) or 0))
  local dy = math.abs((tonumber(bb[2][2]) or 0) - (tonumber(bb[1][2]) or 0))
  local l = math.max(dx, dy)
  if l < 3 or l > 30 then return nil end
  return l
end

local COACH_HINT = { 'coach', 'tour', 'reise', 'zájezd', 'lux', 'travego', 'tourismo', 'paradiso' }
local REGIONAL_HINT = { 'intercity', 'interurban', 'suburban', 'regional', 'linkov', 'příměst', 'meziměst', 'crossway', 'evadys',
  'line ', 'überland', 'ueberland', ' cn ', 'cn(g)', 'c 7', 'c7', 'c9', 'c 9' }
local CITY_HINT = { 'city', 'urban', 'citaro', 'urbino', 'městsk', 'b 7', 'b7', 'b9', 'b 9' }

local function hasAny(s, list)
  for _, w in ipairs(list) do if s:find(w, 1, true) then return true end end
  return false
end

-- The class of a bus: its length first (a known model, else the BoundingBox), then what its names say
function M.classOf(model, length, text)
  local known = M.KNOWN[lower(model)]
  local s = ' ' .. lower(text) .. ' '
  local l = length or (known and known[1])
  if known and not length then
    local c = known[2]
    if c == 'city' and (s:find('18', 1, true) or s:find('articul', 1, true) or s:find('kloub', 1, true)) then return 'artic', 18 end
    if c == 'regional' and hasAny(s, CITY_HINT) and not hasAny(s, REGIONAL_HINT) then return 'city', l end
    if c == 'city' and hasAny(s, REGIONAL_HINT) then return 'regional', l end
    return c, l
  end
  l = l or 12
  if l < 8.5 then return 'mini', l end
  if l < 10.5 then return 'midi', l end
  if l >= 15 then return 'artic', l end
  if hasAny(s, COACH_HINT) then return 'coach', l end
  if hasAny(s, REGIONAL_HINT) then return 'regional', l end
  return 'city', l
end

local function isBus(c)
  return c.bodyStyle == 'Bus' or c.commercialClass == 'Transit Bus' or c.type == 'Bus'
end

-- The catalogue from the game's configurations. raw = { { model, config, name, transmission, bodyStyle, commercialClass, type,
-- source, country, bb, auxiliary } }. Returns { { model, config, name, class, length, gearbox, capacity, seats, own, cc } }.
function M.build(raw)
  local out = {}
  for _, c in ipairs(raw or {}) do
    if type(c) == 'table' and c.model and c.config and isBus(c) and not c.auxiliary then
      local text = tostring(c.name or '') .. ' ' .. tostring(c.config or '')
      local cls, len = M.classOf(c.model, M.lengthOf(c.bb), text)
      local def = M.CLASSES[cls]
      out[#out + 1] = {
        model = c.model, config = c.config, name = c.name or (c.model .. ' ' .. c.config), class = cls, length = len,
        gearbox = M.gearbox(c.transmission, text), capacity = def.capacity, seats = def.seats,
        own = c.source ~= nil and c.source ~= 'BeamNG - Official',
        cc = M.COUNTRY_CC[lower(c.country)] or nil,
      }
    end
  end
  table.sort(out, function(a, b) if a.model ~= b.model then return a.model < b.model end return a.config < b.config end)
  return out
end

-- how many of the catalogue fit a gearbox choice ('manual' | 'auto' | 'any')
local function fits(e, gearbox) return gearbox == nil or gearbox == 'any' or e.gearbox == gearbox end

-- { class -> n } of the catalogue for a gearbox choice (the form shows it)
function M.counts(cat, gearbox)
  local n, total = {}, 0
  for _, e in ipairs(cat or {}) do
    if fits(e, gearbox) then n[e.class] = (n[e.class] or 0) + 1 total = total + 1 end
  end
  return n, total
end

local function kindKey(kind) return kind == 'regional' and 'regional' or 'city' end

-- The class a trip of a duty needs. `want` = the class the depot would send (duty.lua: the line's usual bus, a step up for a busy
-- trip, a step down for an empty one); it is taken bigger while it does not carry `load` people, and the catalogue decides in the end:
-- the nearest class it has (with the gearbox when it can: bigger first, then smaller, then the kind's fallbacks).
-- Returns class, gearboxMissed.
function M.needClass(cat, kind, load, gearbox, want)
  local k = kindKey(kind)
  local need = (tonumber(load) or 0) * M.MARGIN
  local order = M.FOR_KIND[k]
  local start = 1
  for i, c in ipairs(order) do if c == want then start = i end end
  local function have(cls, gb)
    for _, e in ipairs(cat or {}) do if e.class == cls and fits(e, gb) then return true end end
    return false
  end
  -- a class not of the kind's own list (a coach for a long regional line) is taken when the garage has it
  if want and start == 1 and order[1] ~= want then
    for _, gb in ipairs({ gearbox, 'any' }) do
      if have(want, gb) and M.CLASSES[want].capacity >= need then return want, gb ~= gearbox end
    end
  end
  for _, gb in ipairs({ gearbox, 'any' }) do
    -- from the wanted class up: the first that carries the people
    for i = start, #order do
      local c = order[i]
      if M.CLASSES[c].capacity >= need and have(c, gb) then return c, gb ~= gearbox end
    end
    -- the biggest of the kind there is (from the wanted one up), then down from it, then the fallbacks
    for i = #order, start, -1 do if have(order[i], gb) then return order[i], gb ~= gearbox end end
    for i = start - 1, 1, -1 do if have(order[i], gb) then return order[i], gb ~= gearbox end end
    for _, c in ipairs(M.FALLBACK[k]) do if have(c, gb) then return c, gb ~= gearbox end end
  end
  return nil, false
end

-- A bus of `class` for a duty: random but weighted (the player's mods, the country, the operator's livery), never `avoid` (the bus of
-- the part before) when there is another. rand() in [0, 1). Returns the catalogue entry, gearboxMissed.
function M.pick(cat, class, gearbox, rand, cc, avoid, operator)
  for _, gb in ipairs({ gearbox, 'any' }) do
    local cands, total = {}, 0
    for _, e in ipairs(cat or {}) do
      if e.class == class and fits(e, gb) then cands[#cands + 1] = e end
    end
    if #cands > 1 and avoid then
      for i = #cands, 1, -1 do
        if cands[i].model == avoid.model and cands[i].config == avoid.config then table.remove(cands, i) end
      end
    end
    if #cands > 0 then
      local w = {}
      for i, e in ipairs(cands) do
        w[i] = (e.own and M.OWN_WEIGHT or 1) * ((cc and e.cc == cc) and M.REGION_WEIGHT or 1)
          * (M.ofOperator(e, operator) and M.OPERATOR_WEIGHT or 1)
        total = total + w[i]
      end
      local r = rand() * total
      for i, e in ipairs(cands) do
        r = r - w[i]
        if r < 0 then return e, gb ~= gearbox end
      end
      return cands[#cands], gb ~= gearbox
    end
  end
  return nil, false
end

return M
