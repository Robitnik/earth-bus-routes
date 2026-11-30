-- Departure boards in the world (plan 015): the pure logic. Which stops get an electronic board (a bus station) and which a paper
-- timetable (every other stop), what each shows, where it stands, what it is made of (a mesh for the game to build) and when it is
-- made and removed. No game calls: the tests run it under lupa. boardimg.lua draws the pictures, boardworld.lua builds the objects,
-- boardrun.lua ties them to a trip. Data = the routes the mod already has in memory (the trip's line, the lines the menu loaded, the
-- virtual network's) and their timetables (schedule.lua); the delay of a bus is the virtual network's, when it knows the trip.
local geo = require('earthBusRoutes/geomath')
local sched = require('earthBusRoutes/schedule')
local img = require('earthBusRoutes/boardimg')
local M = {}

-- ---- limits and sizes ------------------------------------------------------------------------------------------------------------

M.NEAR_M = 250             -- a board is made for a stop this near the player ...
M.FAR_M = 320              -- ... and removed once it is this far (the gap keeps one at the edge from flickering)
M.MAX_PAPER, M.MAX_BOARD = 6, 2
M.BIG_LINES = 8            -- a stop of the street (not a mapped bus station) where this many lines call gets a small electronic board
M.STATION_JOIN_M = 150     -- a stop this near a mapped bus station (osm.groupStops) is part of it
M.CLUSTER_M = 30           -- stops of one name this near each other are one stop (the two sides of a road are two: more than this apart)
M.LED_APART_M = 80         -- one electronic board per place: another stop with one this near gets a paper sheet instead
-- a stop without a name of its own (osm.lua names it "Stop 7"): it joins the named stop it stands at
local function generic(name)
  local s = tostring(name or '')
  return s == '' or s:match('^Stop %d+$') ~= nil
end
M.generic = generic
M.BOARD_ROWS = 8
M.WITHIN_S = 2 * 3600      -- the board lists what leaves within this
M.BACK_S = 15              -- a bus that has just left stays listed this long
M.REFRESH_S = 15           -- the electronic board is drawn again at most this often
M.MAX_BLOCKS = 6           -- lines on a paper sheet
M.MAX_MINUTES = 12         -- departures in one hour of one line on a sheet
M.CACHE_BYTES = 24 * 1024 * 1024    -- the picture folder in /temp is kept under this

-- the paper sheet: a post at the kerb, a sheet case on it (metres)
M.PAPER_ALONG_M = 2.6      -- past the stop's point the way the bus goes: Earth's shelter reaches 2.2 m from its point (shelters.py SHELTERS eu half 2.21)
M.PAPER_LATERAL_MIN_M = 3.0   -- the post stands at least this far from the road's centre line (a lane is 3.4 m wide: off the carriageway)
M.PAPER_W_M, M.PAPER_H_M, M.PAPER_BOTTOM_M = 0.42, 0.63, 1.25
M.POST_M, M.POST_H_M = 0.07, 2.0
-- the electronic board: a panel on a post, in the station's yard
M.BOARD_W_M, M.BOARD_H_M, M.BOARD_BOTTOM_M = 2.4, 1.44, 2.3
M.BOARD_POST_M, M.BOARD_DEPTH_M = 0.18, 0.12
M.BOARD_CLEAR_M = 6        -- the board stands at least this far from the nearest road's centre line
-- the small electronic board of a street stop: a panel on the stop's own post, where the paper sheet would be
M.SMALL_W_M, M.SMALL_H_M, M.SMALL_BOTTOM_M = 0.9, 0.54, 2.0
M.SMALL_POST_M, M.SMALL_DEPTH_M = 0.08, 0.08
M.FLIP_V = false           -- the picture's top row is v = 0 (the engine's own mesh convention; unverified in the game: set true if it shows upside down)

-- ---- the language ----------------------------------------------------------------------------------------------------------------

-- Captions per language (the board's language follows the country, as the announcer's: companion/bus_routes_data.py COUNTRY_LANG).
-- The font has Latin, Cyrillic and Greek; a language it cannot draw (Japanese, Korean, Chinese) gets English.
M.CAPTIONS = {
  en = { dep = 'Time', line = 'Line', to = 'Destination', plat = 'Pl.', min = 'min', now = 'now', none = 'No departures', tt = 'Timetable', wd = 'Workdays', sat = 'Saturday', sun = 'Sunday' },
  uk = { dep = 'Час', line = 'Маршрут', to = 'Напрямок', plat = 'Пл.', min = 'хв', now = 'зараз', none = 'Відправлень немає', tt = 'Розклад руху', wd = 'Робочі дні', sat = 'Субота', sun = 'Неділя' },
  ru = { dep = 'Время', line = 'Маршрут', to = 'Направление', plat = 'Пл.', min = 'мин', now = 'сейчас', none = 'Отправлений нет', tt = 'Расписание', wd = 'Будни', sat = 'Суббота', sun = 'Воскресенье' },
  de = { dep = 'Zeit', line = 'Linie', to = 'Ziel', plat = 'Gl.', min = 'min', now = 'jetzt', none = 'Keine Abfahrten', tt = 'Fahrplan', wd = 'Werktags', sat = 'Samstag', sun = 'Sonntag' },
  es = { dep = 'Hora', line = 'Línea', to = 'Destino', plat = 'And.', min = 'min', now = 'ya', none = 'Sin salidas', tt = 'Horario', wd = 'Laborables', sat = 'Sábado', sun = 'Domingo' },
  fr = { dep = 'Heure', line = 'Ligne', to = 'Destination', plat = 'Quai', min = 'min', now = 'maint.', none = 'Aucun départ', tt = 'Horaires', wd = 'Lun-Ven', sat = 'Samedi', sun = 'Dimanche' },
  pl = { dep = 'Czas', line = 'Linia', to = 'Kierunek', plat = 'St.', min = 'min', now = 'teraz', none = 'Brak odjazdów', tt = 'Rozkład jazdy', wd = 'Dni robocze', sat = 'Sobota', sun = 'Niedziela' },
  pt = { dep = 'Hora', line = 'Linha', to = 'Destino', plat = 'Cais', min = 'min', now = 'agora', none = 'Sem partidas', tt = 'Horário', wd = 'Dias úteis', sat = 'Sábado', sun = 'Domingo' },
  cs = { dep = 'Čas', line = 'Linka', to = 'Směr', plat = 'Nást.', min = 'min', now = 'nyní', none = 'Žádné odjezdy', tt = 'Jízdní řád', wd = 'Pracovní dny', sat = 'Sobota', sun = 'Neděle' },
  sk = { dep = 'Čas', line = 'Linka', to = 'Smer', plat = 'Nást.', min = 'min', now = 'teraz', none = 'Žiadne odchody', tt = 'Cestovný poriadok', wd = 'Pracovné dni', sat = 'Sobota', sun = 'Nedeľa' },
  hu = { dep = 'Idő', line = 'Vonal', to = 'Cél', plat = 'Áll.', min = 'perc', now = 'most', none = 'Nincs indulás', tt = 'Menetrend', wd = 'Munkanapokon', sat = 'Szombat', sun = 'Vasárnap' },
  ro = { dep = 'Ora', line = 'Linia', to = 'Destinația', plat = 'Per.', min = 'min', now = 'acum', none = 'Nicio plecare', tt = 'Orar', wd = 'Zile lucrătoare', sat = 'Sâmbătă', sun = 'Duminică' },
  nl = { dep = 'Tijd', line = 'Lijn', to = 'Bestemming', plat = 'Perr.', min = 'min', now = 'nu', none = 'Geen vertrek', tt = 'Dienstregeling', wd = 'Werkdagen', sat = 'Zaterdag', sun = 'Zondag' },
  it = { dep = 'Ora', line = 'Linea', to = 'Destinazione', plat = 'St.', min = 'min', now = 'ora', none = 'Nessuna partenza', tt = 'Orario', wd = 'Feriali', sat = 'Sabato', sun = 'Domenica' },
  sv = { dep = 'Tid', line = 'Linje', to = 'Mål', plat = 'Läge', min = 'min', now = 'nu', none = 'Inga avgångar', tt = 'Tidtabell', wd = 'Vardagar', sat = 'Lördag', sun = 'Söndag' },
  da = { dep = 'Tid', line = 'Linje', to = 'Mod', plat = 'Stand', min = 'min', now = 'nu', none = 'Ingen afgange', tt = 'Køreplan', wd = 'Hverdage', sat = 'Lørdag', sun = 'Søndag' },
  no = { dep = 'Tid', line = 'Linje', to = 'Til', plat = 'Plass', min = 'min', now = 'nå', none = 'Ingen avganger', tt = 'Rutetabell', wd = 'Ukedager', sat = 'Lørdag', sun = 'Søndag' },
  fi = { dep = 'Aika', line = 'Linja', to = 'Määränpää', plat = 'Lt', min = 'min', now = 'nyt', none = 'Ei lähtöjä', tt = 'Aikataulu', wd = 'Arkisin', sat = 'Lauantai', sun = 'Sunnuntai' },
  et = { dep = 'Aeg', line = 'Liin', to = 'Sihtkoht', plat = 'Pl.', min = 'min', now = 'nüüd', none = 'Väljumisi pole', tt = 'Sõiduplaan', wd = 'Tööpäevad', sat = 'Laupäev', sun = 'Pühapäev' },
  lv = { dep = 'Laiks', line = 'Maršruts', to = 'Galamērķis', plat = 'Per.', min = 'min', now = 'tagad', none = 'Nav reisu', tt = 'Saraksts', wd = 'Darbdienās', sat = 'Sestdiena', sun = 'Svētdiena' },
  lt = { dep = 'Laikas', line = 'Linija', to = 'Kryptis', plat = 'Per.', min = 'min', now = 'dabar', none = 'Išvykimų nėra', tt = 'Tvarkaraštis', wd = 'Darbo dienomis', sat = 'Šeštadienis', sun = 'Sekmadienis' },
  sl = { dep = 'Čas', line = 'Linija', to = 'Smer', plat = 'Per.', min = 'min', now = 'zdaj', none = 'Ni odhodov', tt = 'Vozni red', wd = 'Delavniki', sat = 'Sobota', sun = 'Nedelja' },
  hr = { dep = 'Vrijeme', line = 'Linija', to = 'Smjer', plat = 'Per.', min = 'min', now = 'sada', none = 'Nema polazaka', tt = 'Vozni red', wd = 'Radnim danom', sat = 'Subota', sun = 'Nedjelja' },
  bg = { dep = 'Час', line = 'Линия', to = 'Посока', plat = 'Пер.', min = 'мин', now = 'сега', none = 'Няма тръгвания', tt = 'Разписание', wd = 'Делнични дни', sat = 'Събота', sun = 'Неделя' },
  el = { dep = 'Ώρα', line = 'Γραμμή', to = 'Προορισμός', plat = 'Θέση', min = 'λεπ.', now = 'τώρα', none = 'Χωρίς αναχωρήσεις', tt = 'Δρομολόγια', wd = 'Καθημερινές', sat = 'Σάββατο', sun = 'Κυριακή' },
}

-- country -> the language of its boards (the announcer's table, companion/bus_routes_data.py COUNTRY_LANG)
M.COUNTRY_LANG = {
  UA = 'uk', CZ = 'cs', SK = 'sk', PL = 'pl', DE = 'de', AT = 'de', CH = 'de', LI = 'de', HU = 'hu', RO = 'ro', MD = 'ro', FR = 'fr',
  MC = 'fr', LU = 'fr', NL = 'nl', IT = 'it', SM = 'it', VA = 'it', ES = 'es', AD = 'es', PT = 'pt', SE = 'sv', DK = 'da', NO = 'no',
  FI = 'fi', EE = 'et', LV = 'lv', LT = 'lt', SI = 'sl', HR = 'hr', BG = 'bg', GR = 'el', CY = 'el', IE = 'en', MT = 'en', GB = 'en',
  US = 'en', RU = 'ru', BY = 'ru',
}

-- the menu's language codes -> a caption language
local UI_LANG = { en = 'en', uk = 'uk', de = 'de', es = 'es', fr = 'fr', pl = 'pl', pt_BR = 'pt', pt_PT = 'pt', pt = 'pt', ru = 'ru' }

-- Belgium speaks Dutch in Flanders, French in Wallonia and Brussels (as the announcer)
local function belgium(lat, lon)
  if not (lat and lon) then return 'fr' end
  local brussels = lat >= 50.77 and lat <= 50.92 and lon >= 4.24 and lon <= 4.49
  return (lat >= 50.76 and not brussels) and 'nl' or 'fr'
end

-- The caption language: the country's, else the player's (the menu's code), else English.
function M.langFor(cc, lat, lon, uiLang)
  cc = tostring(cc or ''):upper()
  if cc == 'BE' then return belgium(lat, lon) end
  if M.COUNTRY_LANG[cc] then return M.COUNTRY_LANG[cc] end
  local ui = tostring(uiLang or ''):gsub('-', '_')
  return UI_LANG[ui] or UI_LANG[ui:sub(1, 2)] or 'en'
end

-- The captions of a language (English for one that is not known or that the font cannot draw)
function M.captions(lang)
  local c = M.CAPTIONS[lang] or M.CAPTIONS.en
  for _, v in pairs(c) do if not img.canDraw(v) then return M.CAPTIONS.en end end
  return c
end

-- the day type of a weekday (1 Monday .. 7 Sunday): 'wd' | 'sat' | 'sun'
function M.dayType(day) return day >= 7 and 'sun' or (day == 6 and 'sat' or 'wd') end
-- a weekday to generate the sheet for: the player's own day when it is of that type, else a representative one
function M.dayFor(dayType, today)
  if M.dayType(today) == dayType then return today end
  return dayType == 'sun' and 7 or (dayType == 'sat' and 6 or 3)
end

-- ---- small helpers ---------------------------------------------------------------------------------------------------------------

local function fold(s) return (tostring(s or ''):lower():gsub('[^%w\128-\255]', '')) end

function M.clockLabel(sec)
  sec = math.floor(sec % 86400)
  return ('%02d:%02d'):format(math.floor(sec / 3600), math.floor(sec % 3600 / 60))
end

-- a 32-bit hash as 8 hex digits (file names and content signatures): h * 33 + byte, as schedule.lua's (no bit operators: LuaJIT has none)
function M.fnv(s)
  local h = 5381
  for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
  return ('%04x%04x'):format(math.floor(h / 65536), h % 65536)
end

-- offset (metres east, north) -> lat, lon
local function offsetLatLon(lat, lon, east, north)
  return lat + north / 111195, lon + east / (111195 * math.cos(math.rad(lat)))
end
M.offsetLatLon = offsetLatLon

local function bearingVec(bearing)
  local b = math.rad(bearing or 0)
  return math.sin(b), math.cos(b)                  -- forward (east, north)
end

-- ---- which stops ------------------------------------------------------------------------------------------------------------------

-- Every stop of the given routes near `centre` ({lat, lon}) within `radius` metres, grouped into spots (one name, one place):
-- { key, name, lat, lon, kind = 'station' | 'stop', members = { { route, index, stop } }, lines = n (distinct refs), dist, pts = { {lat, lon, id} } }
-- sorted by distance. `stations` (osm.groupStops, optional) tells which stops belong to a mapped bus station.
function M.spots(routes, centre, radius, stations)
  local list = {}
  for _, r in ipairs(routes or {}) do
    if r.stops and r.path and r.cum and #r.path >= 2 then
      for i, s in ipairs(r.stops) do
        if s.lat and s.lon then
          local d = geo.dist(centre.lat, centre.lon, s.lat, s.lon)
          if d <= radius then list[#list + 1] = { route = r, index = i, stop = s, d = d } end
        end
      end
    end
  end
  -- a stable order (the table of loaded routes has none): nearest first, then by the route and the stop
  table.sort(list, function(a, b)
    if a.d ~= b.d then return a.d < b.d end
    if tostring(a.route.id) ~= tostring(b.route.id) then return tostring(a.route.id) < tostring(b.route.id) end
    return a.index < b.index
  end)
  local spots = {}
  -- the named stops first, so that one without a name joins the named stop it stands at (one stop, one board)
  local named, unnamed = {}, {}
  for _, m in ipairs(list) do
    if generic(m.stop.name) then unnamed[#unnamed + 1] = m else named[#named + 1] = m end
  end
  for _, m in ipairs(unnamed) do named[#named + 1] = m end
  for _, m in ipairs(named) do
    local isGeneric = generic(m.stop.name)
    local key = isGeneric and '' or fold(m.stop.name)
    local home, homeD
    for _, sp in ipairs(spots) do
      local d = geo.dist(sp.lat, sp.lon, m.stop.lat, m.stop.lon)
      if d <= M.CLUSTER_M and (sp.fold == key or isGeneric) and (not homeD or d < homeD) then
        home, homeD = sp, d
        if not isGeneric then break end
      end
    end
    if not home then
      home = { fold = key, name = m.stop.name or '', lat = m.stop.lat, lon = m.stop.lon, members = {}, pts = {}, seedLat = m.stop.lat, seedLon = m.stop.lon }
      spots[#spots + 1] = home
    end
    home.members[#home.members + 1] = { route = m.route, index = m.index, stop = m.stop }
    home.pts[#home.pts + 1] = { lat = m.stop.lat, lon = m.stop.lon, id = m.stop.id }
  end
  for _, sp in ipairs(spots) do
    -- the centre of its stops
    local la, lo = 0, 0
    for _, p in ipairs(sp.pts) do la, lo = la + p.lat, lo + p.lon end
    sp.lat, sp.lon = la / #sp.pts, lo / #sp.pts
    local refs, n = {}, 0
    local mapped = false
    for _, m in ipairs(sp.members) do
      local ref = tostring(m.route.ref or '?')
      if not refs[ref] then refs[ref] = true n = n + 1 end
      if m.stop.station == true or m.stop.kind == 'station' then mapped = true end
    end
    for _, st in ipairs(stations or {}) do
      if st.station and st.lat and geo.dist(st.lat, st.lon, sp.lat, sp.lon) <= M.STATION_JOIN_M then mapped = true sp.stationRef = st end
    end
    sp.lines = n
    -- a big board only at a mapped bus station; a busy street stop gets a small one; every other stop a paper sheet
    sp.mapped = mapped
    sp.kind = (mapped or n >= M.BIG_LINES) and 'station' or 'stop'
    sp.small = sp.kind == 'station' and not mapped or nil
    sp.dist = geo.dist(centre.lat, centre.lon, sp.lat, sp.lon)
    -- the key: the name and the cell of 1/3000 degree (about 35 m) the first stop lay in: stable while the same stops are known
    sp.key = ('%s:%s:%d:%d'):format(sp.kind == 'station' and 'b' or 'p', M.fnv(sp.fold), math.floor(sp.seedLat * 3000), math.floor(sp.seedLon * 3000))
  end
  -- one electronic board per place (a station's platforms, the two sides of a street): the mapped station's, else the one with most
  -- lines; the others near it get a paper sheet. Decided before the order by distance, so it does not change as the player moves.
  local leds = {}
  for _, sp in ipairs(spots) do if sp.kind == 'station' then leds[#leds + 1] = sp end end
  table.sort(leds, function(a, b)
    if (a.mapped and 1 or 0) ~= (b.mapped and 1 or 0) then return a.mapped == true end
    if a.lines ~= b.lines then return a.lines > b.lines end
    return a.key < b.key
  end)
  local kept = {}
  for _, sp in ipairs(leds) do
    local near = false
    for _, k in ipairs(kept) do
      if geo.dist(k.lat, k.lon, sp.lat, sp.lon) <= (k.mapped and M.STATION_JOIN_M or M.LED_APART_M) then near = true break end
    end
    if near then
      sp.kind, sp.small = 'stop', nil
      sp.key = 'p' .. sp.key:sub(2)
    else
      kept[#kept + 1] = sp
    end
  end
  table.sort(spots, function(a, b) if a.dist ~= b.dist then return a.dist < b.dist end return a.key < b.key end)
  return spots
end

-- the country of the loaded routes (the data service tells it with the speed limits): the first that says
function M.countryOf(routes)
  for _, r in ipairs(routes or {}) do
    local cc = r.limitInfo and r.limitInfo.cc
    if cc and cc ~= '' then return cc end
  end
end

-- ---- what they show ---------------------------------------------------------------------------------------------------------------

-- the member (a route calling here) whose index is the stop, ending routes dropped (a bus that ends here does not leave from it)
local function leaving(sp)
  local out, byRoute = {}, {}
  for _, m in ipairs(sp.members) do
    if m.index < #m.route.stops then
      local old = byRoute[m.route.id or m.route]
      if not old or (m.stop.off or 0) < (old.stop.off or 0) then
        if old then for k, v in ipairs(out) do if v == old then table.remove(out, k) break end end end
        byRoute[m.route.id or m.route] = m
        out[#out + 1] = m
      end
    end
  end
  return out
end
M.leaving = leaving

-- the platform of a stop, when the map names it (the platform's ref in the station's data): ref by stop id
local function platformOf(sp, m)
  local st = sp.stationRef
  if not st then return nil end
  for _, p in ipairs(st.platforms or {}) do
    if p.id == m.stop.id and p.tags then
      local ref = p.tags.local_ref or p.tags.ref
      if ref and #tostring(ref) <= 3 then return tostring(ref) end
    end
  end
end

-- The next departures of a spot at `clock` of day `day`: rows { at, eta, ref, colour, dest, plat, delay, key, lineId }, the soonest first.
-- trips(route, day, busy) -> the trips of a route that day (schedule.generate, cached by the caller); delay(route, trip) -> seconds late
-- (the virtual network's, 0 when it does not know the trip).
function M.departures(sp, clock, day, n, trips, delay)
  n = n or M.BOARD_ROWS
  local busy = sp.lines >= 4
  local rows = {}
  for _, m in ipairs(leaving(sp)) do
    for _, off in ipairs({ 0, 1 }) do                                 -- today's trips and tomorrow's early ones (after midnight)
      local d = (day - 1 + off) % 7 + 1
      local list = trips(m.route, d, busy) or {}
      local shift = off * 86400
      for _, tr in ipairs(list) do
        local at = tr.start + (tr.dep[m.index] or 0) + shift
        local late = delay and delay(m.route, tr, shift) or 0
        local eta = at + late
        if eta >= clock - M.BACK_S and eta <= clock + M.WITHIN_S then
          rows[#rows + 1] = { at = at, eta = eta, ref = tostring(m.route.ref or '?'), colour = m.route.colour, dest = m.route.to or
            (m.route.stops[#m.route.stops] and m.route.stops[#m.route.stops].name) or '', plat = platformOf(sp, m), delay = late,
            key = ('%s@%d'):format(tostring(m.route.id), math.floor(tr.start + shift + 0.5)), lineId = m.route.id }
        end
      end
    end
  end
  table.sort(rows, function(a, b)
    if a.eta ~= b.eta then return a.eta < b.eta end
    if a.ref ~= b.ref then return a.ref < b.ref end
    return a.key < b.key
  end)
  local out = {}
  for i = 1, math.min(n, #rows) do out[i] = rows[i] end
  return out
end

-- The electronic board's model for boardimg.renderBoard.
function M.boardModel(sp, rows, clock, caps)
  local out, hasPlat = {}, false
  for i, r in ipairs(rows) do
    local inMin = math.max(0, math.floor((r.eta - clock) / 60))
    local late = r.delay and r.delay >= 60 and ('+' .. math.floor(r.delay / 60 + 0.5)) or nil
    if r.plat then hasPlat = true end
    out[i] = { time = M.clockLabel(r.at), ref = r.ref, colour = r.colour, dest = r.dest, plat = r.plat, late = late,
      rel = inMin <= 0 and caps.now or (tostring(inMin) .. ' ' .. caps['min']), now = inMin <= 0 }
  end
  return { name = sp.name, clock = M.clockLabel(clock), hasPlat = hasPlat, rows = out,
    caps = { dep = caps.dep, line = caps.line, to = caps.to, plat = caps.plat, ['min'] = '', none = caps.none } }
end

-- a signature of what the board shows: the same signature, the same picture (no file written again)
function M.boardSignature(model)
  local t = { model.name, model.clock }
  for _, r in ipairs(model.rows) do t[#t + 1] = table.concat({ r.time, r.ref, r.dest, r.plat or '', r.late or '', r.rel }, '|') end
  return M.fnv(table.concat(t, '\n'))
end

-- Natural order of line refs: numbers by value first, then the rest as text
local function refLess(a, b)
  local na, nb = tonumber(a:match('^%d+')), tonumber(b:match('^%d+'))
  if na and nb and na ~= nb then return na < nb end
  if na and not nb then return true end
  if nb and not na then return false end
  return a < b
end

-- The paper timetable's model for boardimg.renderPaper: per line and direction a table hour -> minutes, for the day type.
-- trips(route, day, busy) as above. Deterministic: the same stop and day always give the same sheet.
function M.paperModel(sp, dayType, today, trips, caps)
  local day = M.dayFor(dayType, today)
  local busy = sp.lines >= 4
  local blocks, byKey = {}, {}
  for _, m in ipairs(leaving(sp)) do
    local dest = m.route.to or (m.route.stops[#m.route.stops] and m.route.stops[#m.route.stops].name) or ''
    local ref = tostring(m.route.ref or '?')
    local k = ref .. '>' .. fold(dest)
    local b = byKey[k]
    if not b then
      b = { ref = ref, colour = m.route.colour, dest = dest, set = {} }
      byKey[k] = b
      blocks[#blocks + 1] = b
    end
    for _, tr in ipairs(trips(m.route, day, busy) or {}) do
      local t = tr.start + (tr.dep[m.index] or 0)
      if t >= 0 and t < 86400 + 4 * 3600 then
        local minute = math.floor(t / 60 + 0.5)
        b.set[minute] = true
      end
    end
  end
  table.sort(blocks, function(a, b) if a.ref ~= b.ref then return refLess(a.ref, b.ref) end return a.dest < b.dest end)
  local out, more = {}, 0
  for _, b in ipairs(blocks) do
    local hours, order = {}, {}
    local list = {}
    for minute in pairs(b.set) do list[#list + 1] = minute end
    table.sort(list)
    for _, minute in ipairs(list) do
      local h = math.floor(minute / 60) % 24
      local key = (h < 4) and h + 24 or h                 -- the night's hours come after the evening's
      if not hours[key] then hours[key] = { h = h, m = {} } order[#order + 1] = key end
      local hr = hours[key]
      if #hr.m < M.MAX_MINUTES then hr.m[#hr.m + 1] = minute % 60 end
    end
    table.sort(order)
    local hl = {}
    for _, key in ipairs(order) do hl[#hl + 1] = hours[key] end
    if #hl > 0 then
      if #out < M.MAX_BLOCKS then out[#out + 1] = { ref = b.ref, colour = b.colour, dest = b.dest, hours = hl } else more = more + 1 end
    end
  end
  return { name = sp.name, caps = { tt = caps.tt, dayLabel = caps[dayType] }, blocks = out, more = more }
end

-- a signature of the paper sheet's content (and the language), for the file name
function M.paperSignature(model, lang)
  local t = { model.name, lang or '', model.caps.dayLabel or '' }
  for _, b in ipairs(model.blocks) do
    t[#t + 1] = b.ref .. '>' .. b.dest .. '|' .. (b.colour or '')
    for _, hr in ipairs(b.hours) do t[#t + 1] = hr.h .. ':' .. table.concat(hr.m, ',') end
  end
  return M.fnv(table.concat(t, '\n'))
end

-- ---- where they stand ------------------------------------------------------------------------------------------------------------

-- The post of a paper sheet beside a stop, and the way the sheet faces: { lat, lon, fe, fn (unit vector east, north: the sheet's front), side }
-- or nil when the route has no road to stand beside. The stop's point is where Earth's own pole or shelter stands: the post goes
-- PAPER_ALONG_M past it the way the bus goes, as far from the road's centre as the stop's point is (at least PAPER_LATERAL_MIN_M),
-- the sheet turned to the road.
function M.paperSpot(route, stop)
  if not (route and route.path and route.cum and stop and stop.lat and stop.along) then return nil end
  local rlat, rlon, bearing = geo.pointAt(route.path, route.cum, stop.along)
  if not rlat then return nil end
  local fx, fy = bearingVec(bearing)
  local rx, ry = fy, -fx                                -- right of the way of travel
  local x, y = geo.toXY(rlat, rlon, stop.lat, stop.lon)
  local side = x * rx + y * ry                          -- metres to the right of the road's centre (negative: left)
  local sgn = side >= 0 and 1 or -1
  if math.abs(side) < 1.2 then sgn = 1 end              -- a point on the carriageway (a stop position): the right-hand kerb
  local want = math.max(M.PAPER_LATERAL_MIN_M, math.abs(side))
  local shift = sgn * want - side
  local e = x + fx * M.PAPER_ALONG_M + rx * shift
  local n = y + fy * M.PAPER_ALONG_M + ry * shift
  local lat, lon = offsetLatLon(rlat, rlon, e, n)
  -- the face looks at the road
  return { lat = lat, lon = lon, fe = -sgn * rx, fn = -sgn * ry, side = sgn }
end

-- The spot's paper post: from the member whose stop point is nearest its road
function M.paperSpotOf(sp)
  local best, bestOff
  for _, m in ipairs(sp.members) do
    local off = m.stop.off or 0
    if m.stop.along and (not best or off < bestOff) then best, bestOff = m, off end
  end
  return best and M.paperSpot(best.route, best.stop) or nil
end

-- The electronic board of a station: in the yard, BOARD_CLEAR_M off the nearest road's centre line, facing it.
function M.boardSpot(sp)
  local bestOff, bestRoute, bestAlong
  for _, m in ipairs(sp.members) do
    local r = m.route
    if r.path and r.cum then
      local along, off = geo.along(r.path, r.cum, sp.lat, sp.lon)
      if along and (not bestOff or off < bestOff) then bestOff, bestRoute, bestAlong = off, r, along end
    end
  end
  if not bestRoute then return nil end
  local rlat, rlon = geo.pointAt(bestRoute.path, bestRoute.cum, bestAlong)
  local x, y = geo.toXY(rlat, rlon, sp.lat, sp.lon)
  local len = math.sqrt(x * x + y * y)
  local ux, uy
  if len < 0.5 then
    local _, _, b = geo.pointAt(bestRoute.path, bestRoute.cum, bestAlong)
    local fx, fy = bearingVec(b)
    ux, uy = fy, -fx                                    -- (on the road: the right-hand side)
  else
    ux, uy = x / len, y / len
  end
  local dist = math.max(len, M.BOARD_CLEAR_M)
  local lat, lon = offsetLatLon(rlat, rlon, ux * dist, uy * dist)
  return { lat = lat, lon = lon, fe = -ux, fn = -uy, offRoad = dist }
end

-- ---- what they are made of --------------------------------------------------------------------------------------------------------

-- A mesh part in the form the game's ProceduralMesh takes ({ verts, normals, uvs, faces (0-based { v, n, u }), material }), built from
-- quads. Both sides of every quad are made (the winding of the engine's front face is not verified in the game): the second side faces
-- the other way with its own normal.
local function newPart(material) return { verts = {}, normals = {}, uvs = {}, faces = {}, material = material } end

local function addQuad(part, p1, p2, p3, p4, nx, ny, nz, uv)
  local function vert(p, u)
    part.verts[#part.verts + 1] = { x = p[1], y = p[2], z = p[3] }
    part.uvs[#part.uvs + 1] = { u = u[1], v = u[2] }
  end
  local base = #part.verts
  vert(p1, uv[1]) vert(p2, uv[2]) vert(p3, uv[3]) vert(p4, uv[4])
  part.normals[#part.normals + 1] = { x = nx, y = ny, z = nz }
  part.normals[#part.normals + 1] = { x = -nx, y = -ny, z = -nz }
  local nf, nb = #part.normals - 2, #part.normals - 1       -- 0-based indexes of the two normals
  local function face(a, b, c, n) part.faces[#part.faces + 1] = { v = base + a, n = n, u = base + a }
    part.faces[#part.faces + 1] = { v = base + b, n = n, u = base + b } part.faces[#part.faces + 1] = { v = base + c, n = n, u = base + c } end
  face(0, 1, 2, nf) face(0, 2, 3, nf)                      -- this way round ...
  face(0, 2, 1, nb) face(0, 3, 2, nb)                      -- ... and the other
end

-- a box (centre x, y, base z, half width along the face's right, half depth along the front, height) as quads
local function addBox(part, cx, cy, z0, hw, hd, h, rx, ry, fx, fy)
  local function pt(a, b, z) return { cx + rx * a + fx * b, cy + ry * a + fy * b, z0 + z } end
  local c = {
    { pt(-hw, -hd, 0), pt(hw, -hd, 0), pt(hw, -hd, h), pt(-hw, -hd, h), -fx, -fy, 0 },       -- back
    { pt(hw, hd, 0), pt(-hw, hd, 0), pt(-hw, hd, h), pt(hw, hd, h), fx, fy, 0 },              -- front
    { pt(-hw, hd, 0), pt(-hw, -hd, 0), pt(-hw, -hd, h), pt(-hw, hd, h), -rx, -ry, 0 },        -- left
    { pt(hw, -hd, 0), pt(hw, hd, 0), pt(hw, hd, h), pt(hw, -hd, h), rx, ry, 0 },              -- right
    { pt(-hw, -hd, h), pt(hw, -hd, h), pt(hw, hd, h), pt(-hw, hd, h), 0, 0, 1 },              -- top
  }
  local uv = { { 0, 1 }, { 1, 1 }, { 1, 0 }, { 0, 0 } }
  for _, q in ipairs(c) do addQuad(part, q[1], q[2], q[3], q[4], q[5], q[6], q[7], uv) end
end

-- The mesh of a board: `x, y` the post's place in metres relative to the object's origin (0, 0), `fe, fn` the way the face looks,
-- `kind` 'paper' | 'board'. z is relative to the ground under the origin. Returns { parts = { picture part, metal part }, w, h }.
function M.mesh(kind, fe, fn, pictureMaterial, metalMaterial, small)
  local fx, fy = fe, fn
  local rx, ry = -fy, fx                                -- the viewer's right (looking at the face, against its front)
  local pic, metal = newPart(pictureMaterial), newPart(metalMaterial)
  local w, h, bottom, pw, depth, ph, postH
  if kind == 'board' and small then
    w, h, bottom, pw, depth = M.SMALL_W_M, M.SMALL_H_M, M.SMALL_BOTTOM_M, M.SMALL_POST_M, M.SMALL_DEPTH_M
    postH = bottom
  elseif kind == 'board' then
    w, h, bottom, pw, depth = M.BOARD_W_M, M.BOARD_H_M, M.BOARD_BOTTOM_M, M.BOARD_POST_M, M.BOARD_DEPTH_M
    postH = bottom
  else
    w, h, bottom, pw, depth = M.PAPER_W_M, M.PAPER_H_M, M.PAPER_BOTTOM_M, M.POST_M, 0.03
    postH = M.POST_H_M
  end
  local top = M.FLIP_V and 1 or 0
  local bot = 1 - top
  -- the post stands a little behind the face
  addBox(metal, -fx * (depth + pw / 2), -fy * (depth + pw / 2), 0, pw / 2, pw / 2, kind == 'board' and bottom or postH, rx, ry, fx, fy)
  -- the case behind the picture (a board's housing; a sheet's backing)
  addBox(metal, -fx * depth / 2, -fy * depth / 2, bottom - 0.03, w / 2 + 0.03, depth / 2, h + 0.06, rx, ry, fx, fy)
  -- the picture, a hair in front of the case
  local e = 0.004
  local function pt(a, z) return { fx * e + rx * a, fy * e + ry * a, bottom + z } end
  addQuad(pic, pt(-w / 2, 0), pt(w / 2, 0), pt(w / 2, h), pt(-w / 2, h), fx, fy, 0, { { 0, bot }, { 1, bot }, { 1, top }, { 0, top } })
  return { parts = { pic, metal }, w = w, h = h }
end

-- ---- when they are made and removed -----------------------------------------------------------------------------------------------

-- What to make and what to remove. spots = M.spots(...) with .dist from the player; live = { key -> { kind = 'paper' | 'board' } }.
-- Returns { make = { spot ... } (the nearest first, within the caps), remove = { key ... } }. A live one goes when its spot is gone
-- or beyond FAR_M; one new board is only made within NEAR_M.
function M.plan(spots, live, opts)
  opts = opts or {}
  local nearM, farM = opts.nearM or M.NEAR_M, opts.farM or M.FAR_M
  local maxPaper, maxBoard = opts.maxPaper or M.MAX_PAPER, opts.maxBoard or M.MAX_BOARD
  local byKey = {}
  for _, sp in ipairs(spots) do byKey[sp.key] = sp end
  local remove, count = {}, { paper = 0, board = 0 }
  local keys = {}
  for k in pairs(live) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local sp = byKey[k]
    if not sp or sp.dist > farM then remove[#remove + 1] = k
    else count[live[k].kind] = count[live[k].kind] + 1 end
  end
  local make = {}
  for _, sp in ipairs(spots) do
    if sp.dist <= nearM and not live[sp.key] then
      local kind = sp.kind == 'station' and 'board' or 'paper'
      local cap = kind == 'board' and maxBoard or maxPaper
      if count[kind] < cap then
        count[kind] = count[kind] + 1
        make[#make + 1] = sp
      end
    end
  end
  return { make = make, remove = remove }
end

-- ---- the picture folder -----------------------------------------------------------------------------------------------------------

-- Which files to delete to bring a folder under `cap` bytes: oldest first. files = { { path, size, time } }.
function M.cleanupPlan(files, cap)
  local total = 0
  for _, f in ipairs(files) do total = total + (f.size or 0) end
  if total <= cap then return {} end
  local sorted = {}
  for i, f in ipairs(files) do sorted[i] = f end
  table.sort(sorted, function(a, b) if (a.time or 0) ~= (b.time or 0) then return (a.time or 0) < (b.time or 0) end return a.path < b.path end)
  local out = {}
  for _, f in ipairs(sorted) do
    if total <= cap then break end
    out[#out + 1] = f.path
    total = total - (f.size or 0)
  end
  return out
end

return M
