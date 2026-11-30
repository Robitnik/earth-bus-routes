-- boardrun.lua (when the boards are made and removed, with a stubbed game side) and boardworld.lua (the game calls, with stubbed objects).
local H = dofile('tests/harness.lua')
local geo = require('earthBusRoutes/geomath')
local boardrun = require('earthBusRoutes/boardrun')
local boards = require('earthBusRoutes/boards')
local bw = require('earthBusRoutes/boardworld')
local T = {}

local function route(over)
  local path = { { lat = 50.0, lon = 16.0 }, { lat = 50.0, lon = 16.05 } }
  local cum, len = geo.cumulative(path)
  local r = { id = 100, ref = '363', colour = '#d03030', from = 'A', to = 'Hronov', length = len, path = path, cum = cum, stops = {}, kind = 'city',
    limitInfo = { cc = 'CZ' } }
  for i = 1, 8 do
    local along = (i - 1) * 400
    local lat, lon = geo.pointAt(path, cum, along)
    r.stops[i] = { id = 1000 + i, name = 'Stop ' .. i, lat = lat - 6 / 111195, lon = lon, along = along, off = 6, index = i }
  end
  for k, v in pairs(over or {}) do r[k] = v end
  return r
end

-- a stubbed game side: records what was asked
local function setup(opts)
  opts = opts or {}
  H.reset()
  local rec = { written = {}, pictures = {}, spawned = {}, removed = {}, files = {}, removedFiles = {}, prefs = nil, disabled = nil }
  local S = { routes = {}, opts = {}, trip = nil }
  local pose = { lat = 50.0, lon = 16.0 }
  local fake = {
    available = function() return true end,
    isOff = function() return false end,
    reenable = function() end,
    disable = function(why) rec.disabled = why end,
    ground = function(lat, lon) if opts.noGround then return nil end return lat * 100, lon * 100, 5 end,
    fileExists = function(p) return rec.files[p] ~= nil end,
    writeFile = function(p, bytes) rec.written[#rec.written + 1] = { path = p, size = #bytes } rec.files[p] = #bytes return true end,
    removeFile = function(p) rec.removedFiles[#rec.removedFiles + 1] = p rec.files[p] = nil end,
    listFiles = function() return {} end,
    setPicture = function(slot, path, glow) rec.pictures[#rec.pictures + 1] = { slot = slot, path = path, glow = glow } return true end,
    ensureMetal = function() return true end,
    spawn = function(parts, x, y, z) local h = { id = #rec.spawned + 1, parts = parts, x = x, y = y, z = z } rec.spawned[#rec.spawned + 1] = h return h end,
    remove = function(h) rec.removed[#rec.removed + 1] = h.id end,
  }
  boardrun.clear()                      -- (what an earlier test left, through the earlier stubs)
  boardrun.deps = {
    read = function() return rec.prefs end, write = function(_, t) rec.prefs = t end,
    pose = function() return pose end, nowSec = function() return 8 * 3600 end, weekday = function() return 3 end,
    uiLang = function() return 'en' end, watching = function() return opts.menu == true end, refZ = function() return 0 end,
    netOf = function() return opts.net end, bw = fake,
  }
  boardrun.on = true
  boardrun.attach({}, S)
  return S, pose, rec
end

-- run the frame until `seconds` of game time pass
local function run(seconds) for _ = 1, math.floor(seconds / 0.5) do boardrun.frame(0.5) end end

function T.nothing_is_made_when_no_trip_runs_and_the_menu_is_closed()
  local S, _, rec = setup()
  S.routes[100] = route()
  run(10)
  assert(#rec.spawned == 0 and #rec.written == 0 and boardrun.count() == 0)
end

function T.during_a_trip_the_stops_round_the_player_get_paper_sheets_one_at_a_time()
  local S, _, rec = setup()
  S.trip = { route = route() }
  run(boardrun.CHECK_S + 0.1)
  assert(boardrun.count() == 1, 'one a check: ' .. boardrun.count())
  run(boardrun.CHECK_S * 6)
  -- stops within 250 m of the start: stop 1 only (400 m apart): the plan reaches the next ones as the player moves
  assert(boardrun.count() == 1)
  local h = rec.spawned[1]
  assert(#h.parts == 2 and h.parts[1].material == bw.slotName(rec.pictures[1].slot))
  assert(rec.pictures[1].glow == false, 'paper does not glow')
  assert(rec.written[1].path:match('^/temp/earthBusRoutes/boards/p_%x+%.png$'), rec.written[1].path)
  assert(rec.written[1].size > 100000)
end

function T.the_sheet_is_rewritten_never_when_the_same_content_is_on_disk()
  local S, pose, rec = setup()
  S.trip = { route = route() }
  run(boardrun.CHECK_S + 0.1)
  local n = #rec.written
  boardrun.clear()
  run(boardrun.CHECK_S + 0.1)
  assert(boardrun.count() == 1 and #rec.written == n, 'the cached picture is reused')
end

function T.the_player_driving_on_gets_the_next_stops_and_loses_the_ones_far_behind()
  local S, pose, rec = setup()
  S.trip = { route = route() }
  run(boardrun.CHECK_S + 0.1)
  assert(boardrun.count() == 1)
  pose.lon = 16.0 + 200 / (111195 * math.cos(math.rad(50)))      -- between stops 1 and 2: both 200 m away
  run(boardrun.CHECK_S * 3)
  assert(boardrun.count() == 2, 'stops 1 and 2: ' .. boardrun.count())
  pose.lon = 16.0 + 800 / (111195 * math.cos(math.rad(50)))      -- at stop 3
  run(boardrun.CHECK_S * 6)
  assert(boardrun.count() == 1 and #rec.removed == 2, 'the two behind are gone, stop 3 has its own: ' .. boardrun.count())
end

function T.a_board_far_behind_is_removed_and_its_slot_reused()
  local S, pose, rec = setup()
  S.trip = { route = route() }
  run(boardrun.CHECK_S + 0.1)
  local first = rec.pictures[1].slot
  pose.lon = 16.0 + 1200 / (111195 * math.cos(math.rad(50)))      -- at stop 4
  run(boardrun.CHECK_S * 4)
  assert(#rec.removed >= 1, 'the first was removed')
  local used = {}
  for _, p in ipairs(rec.pictures) do used[p.slot] = (used[p.slot] or 0) + 1 end
  assert(used[first] and used[first] >= 1)
  for slot in pairs(used) do assert(slot >= 1 and slot <= bw.POOL, 'a slot of the pool: ' .. slot) end
end

function T.at_most_six_papers_and_two_boards()
  local S, pose, rec = setup()
  local mx = 111195 * math.cos(math.rad(50))
  local rs = {}
  -- sixteen lines: the first stop of eight of them is one hub, of the other eight another hub 100 m away (eight lines each: boards);
  -- the second stop of each is a stop of its own, within 200 m of the player
  for i = 1, 16 do
    local r = route({ id = 200 + i, ref = tostring(i) })
    r.stops = {}
    local lat = 50.0 - 6 / 111195
    r.stops[1] = { id = 5000 + i, name = i <= 8 and 'Hub' or 'Hub2', lat = lat, lon = 16.0 + (i <= 8 and 5 or 105) / mx, along = i <= 8 and 5 or 105, off = 6, index = 1 }
    r.stops[2] = { id = 6000 + i, name = 'Place ' .. i, lat = lat, lon = 16.0 + (i * 15) / mx, along = i * 15, off = 6, index = 2 }
    r.stops[3] = { id = 7000 + i, name = 'End ' .. i, lat = lat, lon = 16.0 + 3000 / mx, along = 3000, off = 6, index = 3 }
    rs[#rs + 1] = r
    S.routes[r.id] = r
  end
  S.trip = { route = rs[1] }
  run(boardrun.CHECK_S * 30)
  local c = boardrun.counts()
  assert(c.board == 2 and c.paper == 6, 'boards ' .. c.board .. ' papers ' .. c.paper)
  assert(#rec.spawned - #rec.removed == 8, #rec.spawned .. ' spawned ' .. #rec.removed .. ' removed')
  run(boardrun.CHECK_S * 30)
  assert(boardrun.count() == 8, 'no more, however long it runs')
end

function T.the_trip_ending_removes_everything()
  local S, _, rec = setup()
  S.trip = { route = route() }
  run(boardrun.CHECK_S + 0.1)
  assert(boardrun.count() == 1)
  S.trip = nil
  run(0.5)
  assert(boardrun.count() == 0 and #rec.removed == 1)
end

function T.the_open_menu_is_enough_to_have_boards_and_closing_it_removes_them()
  local opts = { menu = true }
  local S, _, rec = setup(opts)
  S.routes[100] = route()
  run(boardrun.CHECK_S + 0.1)
  assert(boardrun.count() == 1)
  boardrun.deps.watching = function() return false end
  run(0.5)
  assert(boardrun.count() == 0)
end

function T.a_teleport_or_level_end_clears()
  local S, _, rec = setup()
  S.trip = { route = route() }
  run(boardrun.CHECK_S + 0.1)
  boardrun.clear()
  assert(boardrun.count() == 0 and #rec.removed == 1)
end

function T.the_switch_is_kept_in_a_file_and_turning_it_off_removes_the_boards()
  local S, _, rec = setup()
  S.trip = { route = route() }
  run(boardrun.CHECK_S + 0.1)
  assert(boardrun.setOn(false) == true)
  assert(rec.prefs and rec.prefs.on == false and boardrun.count() == 0)
  run(boardrun.CHECK_S * 3)
  assert(boardrun.count() == 0, 'nothing while it is off')
  assert(boardrun.setOn(false) == false, 'no change')
  rec.prefs = { on = true }
  boardrun.on = false
  boardrun.load()
  assert(boardrun.on == true)
  assert(boardrun.model().on == true and boardrun.model().supported == true)
end

function T.no_ground_means_nothing_is_written_and_it_is_tried_again()
  local opts = { noGround = true }
  local S, _, rec = setup(opts)
  S.trip = { route = route() }
  run(boardrun.CHECK_S * 3)
  assert(#rec.written == 0 and #rec.spawned == 0 and boardrun.count() == 0)
  boardrun.deps.bw.ground = function(lat, lon) return 1, 2, 3 end
  run(boardrun.CHECK_S + 0.1)
  assert(boardrun.count() == 1)
end

function T.a_failure_turns_the_boards_off_and_clears_them_never_raises()
  local S, _, rec = setup()
  S.trip = { route = route() }
  run(boardrun.CHECK_S + 0.1)
  boardrun.deps.bw.spawn = function() error('boom') end
  boardrun.deps.pose = function() error('pose boom') end
  local ok = pcall(boardrun.frame, boardrun.CHECK_S + 0.1)
  assert(ok, 'the frame never raises')
  assert(boardrun.count() == 0 and rec.disabled ~= nil)
end

function T.a_stop_without_lines_that_leave_gets_no_sheet_and_is_not_asked_again()
  local S, pose, rec = setup()
  local r = route()
  S.trip = { route = r }
  pose.lon = 16.0 + 2800 / (111195 * math.cos(math.rad(50)))       -- at the last stop: the line only ends here
  run(boardrun.CHECK_S * 6)
  assert(boardrun.count() == 0 and #rec.written == 0 and #rec.spawned == 0)
end

function T.an_electronic_board_is_made_at_a_station_and_drawn_again_when_it_changes()
  local S, pose, rec = setup()
  local rs = {}
  for i = 1, 8 do rs[i] = route({ id = 300 + i, ref = tostring(300 + i) }) S.routes[300 + i] = rs[i] end
  S.trip = { route = rs[1] }
  local now = 8 * 3600
  boardrun.deps.nowSec = function() return now end
  run(boardrun.CHECK_S + 0.1)
  assert(boardrun.count() == 1)
  assert(rec.pictures[1].glow == true, 'a board glows')
  assert(rec.written[1].path:match('/b_%x+_1%.png$'), rec.written[1].path)
  local n = #rec.written
  run(boards.REFRESH_S + 1)
  assert(#rec.written == n, 'the same minute: the same picture, nothing written')
  now = now + 120
  run(boards.REFRESH_S + 1)
  assert(#rec.written == n + 1 and rec.written[n + 1].path:match('_2%.png$'), 'a new minute: a new revision')
  assert(#rec.removedFiles >= 1 and rec.removedFiles[1]:match('_1%.png$'), 'the old revision is deleted')
  -- the board is lit on the same slot
  assert(rec.pictures[#rec.pictures].slot == rec.pictures[1].slot)
end

function T.the_delay_of_the_virtual_network_reaches_the_board()
  local S, _, rec = setup()
  local rs = {}
  for i = 1, 6 do rs[i] = route({ id = 300 + i, ref = tostring(300 + i) }) S.routes[300 + i] = rs[i] end
  S.trip = { route = rs[1] }
  local net = { order = {}, lines = {}, byKey = {} }
  -- every trip of line 301 six minutes late
  local sched = require('earthBusRoutes/schedule')
  for _, tr in ipairs((sched.generate(rs[1], 3, { busy = true }))) do net.byKey[('%s@%d'):format(rs[1].id, tr.start)] = { delay = 360 } end
  boardrun.deps.netOf = function() return net end
  run(boardrun.CHECK_S + 0.1)
  assert(boardrun.count() == 1)
  assert(rec.written[1].size > 100000)
end

-- ---- boardworld with stubbed game objects ---------------------------------------------------------------------------------------

local function gameStubs()
  H.reset()
  local calls = { fields = {}, created = {}, files = {} }
  _G.vec3 = function(x, y, z) return { x = x, y = y, z = z } end
  local function obj(class)
    local o = { class = class, fields = {}, deleted = false }
    o.setField = function(self, k, i, v) self.fields[k] = v end
    o.registerObject = function(self, n) self.name = n calls.created[#calls.created + 1] = self _G.__reg[n] = self end
    o.flush = function(self) self.flushed = (self.flushed or 0) + 1 end
    o.reload = function(self) self.reloaded = (self.reloaded or 0) + 1 end
    o.createMesh = function(self, parts) self.meshParts = parts end
    o.setPosition = function(self, p) self.pos = p end
    o.delete = function(self) self.deleted = true end
    o.obj = o
    return o
  end
  _G.__reg = {}
  _G.createObject = function(class) return obj(class) end
  _G.scenetree = { findObject = function(n) return _G.__reg[n] end, MissionGroup = { addObject = function(self, o) calls.added = (calls.added or 0) + 1 end } }
  _G.FS = { fileExists = function(_, p) return calls.files[p] ~= nil end, removeFile = function(_, p) calls.files[p] = nil end,
    findFiles = function(_) local l = {} for p in pairs(calls.files) do l[#l + 1] = p end return l end,
    stat = function(_, p) return { filesize = 1000, modtime = 5 } end }
  _G.be = { getSurfaceHeightBelow = function(self, p) return p.z - 30 end }
  _G.beamngEarth_api = { toGame = function(lat, lon, h) return lat * 10, lon * 10, 0 end, has = function() return true end }
  return calls
end

function T.boardworld_makes_materials_meshes_and_removes_them()
  local calls = gameStubs()
  assert(bw.available())
  assert(bw.ensureMetal() and bw.ensureMetal())
  local metals = 0
  for _, o in ipairs(calls.created) do if o.class == 'Material' then metals = metals + 1 end end
  assert(metals == 1, 'the metal is made once')
  assert(bw.setPicture(1, '/temp/earthBusRoutes/boards/a.png', true))
  local m = _G.__reg[bw.slotName(1)]
  assert(m.fields.mapTo == bw.slotName(1) and m.fields.colorMap == '/temp/earthBusRoutes/boards/a.png' and m.fields.emissive == '1')
  assert(bw.setPicture(1, '/temp/earthBusRoutes/boards/b.png', false))
  assert(m.fields.colorMap == '/temp/earthBusRoutes/boards/b.png' and m.fields.emissive == '0' and m.flushed == 1 and m.reloaded == 1, 'a new picture: flush and reload')
  local x, y, z = bw.ground(50, 16, 100)
  assert(x == 500 and y == 160 and z == 170, 'ground ' .. tostring(z))
  local boards = require('earthBusRoutes/boards')
  local mesh = boards.mesh('paper', 0, 1, bw.slotName(1), bw.METAL)
  local h = bw.spawn(mesh.parts, 5, 6, 7)
  assert(h and h.obj.class == 'ProceduralMesh' and h.obj.pos.x == 5 and h.obj.pos.z == 7)
  assert(h.obj.fields.collisionType == 'None' and #h.obj.meshParts == 1 and #h.obj.meshParts[1] == 2)
  bw.remove(h)
  assert(h.obj.deleted)
end

function T.boardworld_survives_missing_game_functions()
  gameStubs()
  _G.createObject = function() error('no objects') end
  assert(bw.setPicture(1, 'x.png', false) == false)
  assert(bw.spawn({}, 0, 0, 0) == nil)
  _G.be = nil
  assert(bw.ground(1, 1, 0) == nil)
  _G.beamngEarth_api = nil
  assert(not bw.available())
end

function T.boardworld_lists_the_picture_folder_with_sizes()
  local calls = gameStubs()
  calls.files['/temp/earthBusRoutes/boards/p_1.png'] = 1
  local l = bw.listFiles()
  assert(#l == 1 and l[1].size == 1000 and l[1].time == 5)
  bw.removeFile(l[1].path)
  assert(calls.files['/temp/earthBusRoutes/boards/p_1.png'] == nil)
end

return T
