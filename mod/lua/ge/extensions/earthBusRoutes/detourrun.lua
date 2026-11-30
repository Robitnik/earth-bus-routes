-- Asks the data service for the road round a closure (plan 012): when dispatch.lua says the bus is near enough ('detourAsk'),
-- the routing server is asked for the road from the stop before the closure to the stop after it through a point beside it, on
-- the right and on the left at once, then twice as far out if neither is a detour. The shortest real detour goes into the trip
-- (dispatch.applyDetour); when none comes in time, or none is one (the closed road again, a dead end, too long, the routing
-- servers down and only straight lines), the closure is dropped and nobody is told. Each answer is waited for ASK_S at most, the
-- service gives up on the public servers by itself, and the bus must still be before the closure when the road comes.
local detour = require('earthBusRoutes/detour')
local dispatch = require('earthBusRoutes/dispatch')
local M = {}

M.ASK_S = 25             -- one answer is waited for this long at most (the service's own limit for the public servers is longer)

-- the pieces the tests replace
M.deps = {
  get = function(path, cb, opts) return require('earthBusRoutes/datasvc').get(path, cb, opts) end,
  has = function(f) return require('earthBusRoutes/datasvc').has(f) end,
}
M.last = nil             -- what became of the last ask: 'applied' | 'late' | a reason of detour.check | 'no service' (for the log, the tests)

local function note(why, t, e)
  M.last = why
  local f = rawget(_G, 'log')
  if f then pcall(f, 'I', 'earthBusRoutes', ('detour at stop %d (+%d): %s'):format(e.stop, e.count, tostring(why))) end
end

local decide

local function askRing(job, ring)
  local pair = { job.reqs[2 * ring - 1], job.reqs[2 * ring] }
  local answers, left = {}, #pair
  for k, pts in ipairs(pair) do
    answers[k] = false
    M.deps.get('/v1/path?pts=' .. detour.pts(pts), function(ans)
      -- only a road of the routing server: the service's straight-line stand-in is no road round anything
      if type(ans) == 'table' and ans.source == 'osrm' and type(ans.points) == 'table' then answers[k] = ans.points end
      left = left - 1
      if left == 0 then decide(job, ring, answers) end
    end, { urgent = true, total = M.ASK_S, keep = true })
  end
end

decide = function(job, ring, answers)
  local t, e = job.t, job.e
  if (job.alive and not job.alive()) or t.finished or e.applied or e.dropped then return end
  local ok, pts, info = pcall(detour.best, t.route, e, answers)
  if not ok then dispatch.dropDetour(t, e) note('error ' .. tostring(pts), t, e) return end
  if pts then
    local okA, applied = pcall(dispatch.applyDetour, t, e, pts, info)
    if okA and applied then note('applied', t, e)
    else
      if not okA then dispatch.dropDetour(t, e) end
      note(okA and 'late' or ('error ' .. tostring(applied)), t, e)
    end
    return
  end
  if ring == 1 and job.reqs[3] and detour.stillAhead(t, e) then askRing(job, 2) return end
  dispatch.dropDetour(t, e)
  note(info, t, e)
end

-- The trip's dispatcher event e ({ kind = 'detour', stop, count, reason }) is due: ask for the road round it. `alive()` says the
-- trip is still the running one when an answer comes.
function M.ask(t, e, alive)
  if M.deps.has('path') == false then dispatch.dropDetour(t, e) note('no service', t, e) return end
  local ok, reqs = pcall(detour.requests, t.route, e)
  if not ok or type(reqs) ~= 'table' or #reqs < 2 then dispatch.dropDetour(t, e) note('no request', t, e) return end
  askRing({ t = t, e = e, alive = alive, reqs = reqs }, 1)
end

return M
