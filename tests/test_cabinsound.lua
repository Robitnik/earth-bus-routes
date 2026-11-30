-- Plan 011, idea 3: the sounds of the cabin (cabinsound.lua) and the passengers' three switches (paxopts.lua).
local H = dofile('tests/harness.lua')
local cabinsound = require('earthBusRoutes/cabinsound')
local paxopts = require('earthBusRoutes/paxopts')
local T = {}

local function fakeTrip(pax, capacity)
  local t = { route = { id = 42, ref = '305' }, entry = { trip = { id = 3 } }, day = 2, boarded = 0, onboard = {}, capacity = capacity or 80 }
  for i = 1, pax do t.onboard[i] = 5 end
  return t
end

-- runs `secs` of trip with the sound on (or off), returns what was played
local function run(t, secs, on)
  local heard = {}
  local play, wants = cabinsound.deps.play, cabinsound.deps.on
  cabinsound.deps.play = function(path, vol) heard[#heard + 1] = { path = path, vol = vol } end
  cabinsound.deps.on = function() return on ~= false end
  local ok, err = pcall(function() for _ = 1, math.floor(secs * 10 + 0.5) do cabinsound.frame(t, 0.1) end end)
  cabinsound.deps.play, cabinsound.deps.on = play, wants
  assert(ok, err)
  return heard
end

local function count(heard, pat)
  local n = 0
  for _, h in ipairs(heard) do if h.path:find(pat) then n = n + 1 end end
  return n
end

function T.the_murmur_follows_the_people_on_board()
  assert(cabinsound.murmurVolume(1, 80) == 0, 'one person talks to nobody')
  local few, half, full = cabinsound.murmurVolume(5, 80), cabinsound.murmurVolume(40, 80), cabinsound.murmurVolume(80, 80)
  assert(few > 0 and half > few and full > half and full <= cabinsound.MURMUR_VOL[2] + 1e-9)
  cabinsound.stop()
  local t = fakeTrip(30)
  local heard = run(t, 30)
  local m = count(heard, 'murmur_')
  assert(m >= 4 and m <= 6, 'clip after clip, with a small overlap: ' .. m)
  for _, h in ipairs(heard) do
    assert(h.path:find('^/art/sound/earthBusRoutes/'), h.path)
    if h.path:find('murmur') then assert(math.abs(h.vol - cabinsound.murmurVolume(30, 80)) < 1e-9) end
  end
  -- the bus empties: quiet
  t.onboard = {}
  local later = run(t, 20)
  assert(count(later, 'murmur_') == 0)
  cabinsound.stop()
end

function T.one_beep_per_passenger_who_boards_spaced_out()
  cabinsound.stop()
  local t = fakeTrip(0)
  run(t, 0.1)
  t.boarded = 3
  local heard = run(t, 1)
  assert(count(heard, 'beep') == 2, 'one at once, the next after a moment: ' .. count(heard, 'beep'))
  heard = run(t, 3)
  assert(count(heard, 'beep') == 1, 'the third')
  -- a crowd of 40: at most BEEP_QUEUE beeps
  t.boarded = 43
  heard = run(t, 20)
  assert(count(heard, 'beep') == cabinsound.BEEP_QUEUE)
  cabinsound.stop()
end

function T.coughs_and_phones_now_and_then_the_same_each_time()
  local function once()
    cabinsound.stop()
    local t = fakeTrip(40)
    local heard = run(t, 1200)
    local seq = {}
    for _, h in ipairs(heard) do if h.path:find('cough') or h.path:find('phone') then seq[#seq + 1] = h.path:match('([%w_]+)%.wav') end end
    return seq
  end
  local a, b = once(), once()
  assert(#a >= 5, 'coughs and phones in 20 minutes with 40 people: ' .. #a)
  assert(table.concat(a, ',') == table.concat(b, ','), 'the same trip, the same moments')
  local phones = 0
  for _, x in ipairs(a) do if x:find('phone') then phones = phones + 1 end end
  assert(phones >= 1 and phones < #a, 'phones rarer than coughs')
  -- an empty bus: nobody coughs
  cabinsound.stop()
  local heard = run(fakeTrip(2), 1200)
  assert(count(heard, 'cough') == 0 and count(heard, 'phone') == 0)
  cabinsound.stop()
end

function T.switched_off_the_cabin_is_silent()
  cabinsound.stop()
  local t = fakeTrip(50)
  t.boarded = 5
  local heard = run(t, 60, false)
  assert(#heard == 0)
  -- and turned on again, the boarding that happened meanwhile does not beep late
  heard = run(t, 2, true)
  assert(count(heard, 'beep') == 0 and count(heard, 'murmur') == 1)
  cabinsound.stop()
end

-- ---- the switches ----------------------------------------------------------------------------------------------------------

function T.the_three_switches_are_on_by_default_kept_in_their_file_one_by_one()
  H.reset()
  local store = {}
  local read, write = paxopts.deps.read, paxopts.deps.write
  paxopts.deps.read = function(p) return store[p] end
  paxopts.deps.write = function(p, t) store[p] = t end
  paxopts.on = { crowd = true, special = true, sounds = true }
  local ok, err = pcall(function()
    paxopts.load()
    local m = paxopts.model()
    assert(m.crowd and m.special and m.sounds and m.count == 3)
    assert(paxopts.set('sounds') == true and not paxopts.wants('sounds'))
    assert(store[paxopts.PREFS_PATH].sounds == false and store[paxopts.PREFS_PATH].crowd == true)
    assert(paxopts.set('sounds', false) == false, 'no change')
    assert(paxopts.set('nonsense') == false)
    assert(paxopts.model().count == 2)
    -- a new session reads the file
    paxopts.on = { crowd = true, special = true, sounds = true }
    paxopts.load()
    assert(not paxopts.wants('sounds') and paxopts.wants('crowd'))
    -- a broken file: the defaults
    store[paxopts.PREFS_PATH] = { crowd = 'yes' }
    paxopts.on = { crowd = true, special = true, sounds = true }
    paxopts.load()
    assert(paxopts.wants('crowd'))
  end)
  paxopts.deps.read, paxopts.deps.write = read, write
  paxopts.on = { crowd = true, special = true, sounds = true }
  assert(ok, err)
end

return T
