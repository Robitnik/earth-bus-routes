-- The sounds of the passengers in the cabin (plan 011, idea 3): the murmur of people talking, louder the fuller the bus; the
-- validator's beep for each passenger who boards, one after the other; now and then a cough or a phone. Only during a trip
-- (main.lua calls frame from the trip's frame): when the trip ends nothing new is played and what plays fades out within a clip
-- (MURMUR_S). Cheap: a few numbers a frame, a clip every few seconds.
-- The game ships none of these as sounds or FMOD events (docs/new/011_*): they are our own, made by tools/make_sounds.py and
-- played as files through the game's GUI channel (world.playSound). Pure logic; the tests replace deps.
local demand = require('earthBusRoutes/demand')
local M = {}

M.DIR = '/art/sound/earthBusRoutes/'
M.MURMUR = { 'murmur_1.wav', 'murmur_2.wav', 'murmur_3.wav' }
M.MURMUR_S = 6.0            -- each murmur clip is this long ...
M.OVERLAP_S = 0.35          -- ... and faded at both ends: the next starts this much before it ends
M.MURMUR_MIN_PAX = 2        -- fewer on board: nobody to talk to
M.MURMUR_VOL = { 0.08, 0.45 }   -- the volume at two people and at a full bus (by the square root of the load: a crowd is not
                                -- twice as loud as half of it)
M.BEEP = 'beep.wav'
M.BEEP_GAP_S = 0.75         -- between two beeps (people tap one after the other)
M.BEEP_QUEUE = 6            -- at most this many beeps wait (a big crowd boards faster than they can be heard)
M.BEEP_VOL = 0.35
M.COUGH = { 'cough_1.wav', 'cough_2.wav' }
M.PHONE = { 'phone_1.wav', 'phone_2.wav' }
M.COUGH_EVERY_S = { 70, 200 }   -- a cough this often (with 20 people; fewer people, rarer)
M.PHONE_EVERY_S = { 240, 600 }
M.COUGH_MIN_PAX, M.PHONE_MIN_PAX = 3, 4
M.COUGH_VOL, M.PHONE_VOL = 0.3, 0.25

M.deps = {
  play = function(path, volume) return require('earthBusRoutes/world').playSound(path, volume) end,
  on = function() return require('earthBusRoutes/paxopts').wants('sounds') end,
}

local S = nil

-- A trip begins: a fresh state, its random numbers from the trip (the same trip coughs at the same moments)
function M.begin(t)
  local seed = demand.hashSeed(t and t.route and (t.route.id or t.route.ref) or 0, t and t.entry and t.entry.trip.id or 0, 'cabin', t and t.day or 0)
  S = { trip = t, clock = 0, murmurAt = 1.5, murmurK = 0, boarded = t and t.boarded or 0, beeps = 0, beepAt = 0,
    rand = demand.rng(seed), coughAt = nil, phoneAt = nil, played = {} }
end

function M.stop() S = nil end

local function play(file, vol)
  S.played[#S.played + 1] = { file = file, volume = vol, at = S.clock }
  if #S.played > 20 then table.remove(S.played, 1) end
  pcall(M.deps.play, M.DIR .. file, vol)
end

local function between(range) return range[1] + (range[2] - range[1]) * S.rand() end

function M.murmurVolume(onboard, capacity)
  if onboard < M.MURMUR_MIN_PAX then return 0 end
  local load = math.min(1, onboard / math.max(1, capacity or 80))
  return M.MURMUR_VOL[1] + (M.MURMUR_VOL[2] - M.MURMUR_VOL[1]) * math.sqrt(load)
end

-- Every frame of the trip (dt s)
function M.frame(t, dt)
  if not S or S.trip ~= t then M.begin(t) end
  S.clock = S.clock + dt
  local on = M.deps.on()
  local pax = t.onboard and #t.onboard or 0
  -- the beeps: one per passenger who boarded since the last frame
  local b = t.boarded or 0
  if b > S.boarded then S.beeps = math.min(M.BEEP_QUEUE, S.beeps + (b - S.boarded)) end
  S.boarded = b
  if not on then S.beeps = 0 return end
  if S.beeps > 0 and S.clock >= S.beepAt then
    S.beeps = S.beeps - 1
    S.beepAt = S.clock + M.BEEP_GAP_S * (0.85 + 0.3 * S.rand())
    play(M.BEEP, M.BEEP_VOL)
  end
  -- the murmur, clip after clip
  if S.clock >= S.murmurAt then
    local vol = M.murmurVolume(pax, t.capacity)
    if vol > 0 then
      S.murmurK = (S.murmurK + (S.rand() < 0.4 and 1 or 0)) % #M.MURMUR + 1     -- the next clip, now and then the one after
      play(M.MURMUR[S.murmurK], vol)
      S.murmurAt = S.clock + M.MURMUR_S - M.OVERLAP_S
    else
      S.murmurAt = S.clock + 1
    end
  end
  -- a cough, a phone: rarer with fewer people
  local k = math.max(0.25, math.min(2, pax / 20))
  S.coughAt = S.coughAt or (S.clock + between(M.COUGH_EVERY_S) / k)
  S.phoneAt = S.phoneAt or (S.clock + between(M.PHONE_EVERY_S) / k)
  if S.clock >= S.coughAt then
    if pax >= M.COUGH_MIN_PAX then play(M.COUGH[1 + math.floor(S.rand() * #M.COUGH)], M.COUGH_VOL) end
    S.coughAt = S.clock + between(M.COUGH_EVERY_S) / k
  end
  if S.clock >= S.phoneAt then
    if pax >= M.PHONE_MIN_PAX then play(M.PHONE[1 + math.floor(S.rand() * #M.PHONE)], M.PHONE_VOL) end
    S.phoneAt = S.clock + between(M.PHONE_EVERY_S) / k
  end
end

-- What was played lately (the tests look): { { file, volume, at } }
function M.played() return S and S.played or {} end

return M
