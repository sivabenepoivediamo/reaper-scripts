--[[
@description rhythmlab - modular rhythm pattern generator for MIDI items
@version 1.4.0
@about
  Port of the rhythmlab web app to REAPER (ReaScript / Lua + ReaImGui).

  Generators : Euclidean, Clough-Douthett, Deep Rhythm, Tihai, Grid (nested stages)
  Transforms : mode, rotation, complement, reverse
  Extras     : global swing, nested tuplets edited on the circle (click two
               points, click arcs/labels to edit), circular preview
  Dynamics   : its own independent Grid (all grid controls) + curve + step length
               -> note velocity, works with any note generator
  Automation : its own independent Grid + curve + step length, so it works with
               any note generator. Destinations: MIDI CC / pitch bend / channel
               pressure, or any track envelope / FX parameter (follows the
               selected envelope by default)
  MIDI       : write into selected MIDI item(s) or create a new item.
               Repetitions are a parameter. "Live" mode (on by default) rewrites
               the selected item(s) while you move any parameter.

  Layout     : circle + tuplets on the left, generator / dynamics / output tabs on the
               right, write buttons always on top. Ctrl+Enter writes, Esc cancels a
               half-made tuplet, the mouse wheel changes any number field, and all
               settings are remembered between runs.

  Requires ReaImGui (ReaPack > Browse packages > "ReaImGui").
--]]

local r = reaper
local floor, ceil, max, min, abs, sqrt = math.floor, math.ceil, math.max, math.min, math.abs, math.sqrt
local pi, cos, sin = math.pi, math.cos, math.sin
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end

if not r.ImGui_CreateContext then
  r.MB("rhythmlab needs the ReaImGui extension.\n\nInstall it from ReaPack:\nExtensions > ReaPack > Browse packages > ReaImGui",
       "rhythmlab", 0)
  return
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end

local function intOr(v, d)
  v = tonumber(v)
  if not v then return d end
  if v >= 0 then return floor(v) end
  return -floor(-v)
end

local function copy(t) local o = {} for i = 1, #t do o[i] = t[i] end return o end
local function ones(n) local o = {} for i = 1, n do o[i] = 1 end return o end

---------------------------------------------------------------------------
-- Pattern maths (positions = 0-based steps, binary = 1-based 0/1 lists)
---------------------------------------------------------------------------
local function euclideanDivision(a, b)
  local ab = abs(b)
  local rem = a % ab
  return (a - rem) // b, rem
end

local function euclidIntervals(n, k)
  if k > n then error("k must be <= n", 0) end
  if k <= 0 then error("k must be > 0", 0) end
  local q, rem = n // k, n % k
  local out = {}
  if rem == 0 then for i = 1, k do out[i] = q end return out end
  local sub = euclidIntervals(k, rem)
  for i = 1, #sub do
    for _ = 1, sub[i] - 1 do out[#out + 1] = q end
    out[#out + 1] = q + 1
  end
  return out
end

local function intervalsToPositions(I, s)
  local P = { s }
  for k = 1, #I - 1 do P[k + 1] = P[k] + I[k] end
  return P
end

local function positionsToBinary(P, m)
  local b = {}
  for i = 1, m do b[i] = 0 end
  for _, p in ipairs(P) do b[(p % m) + 1] = 1 end
  return b
end

local function binaryToPositions(b)
  local P = {}
  for i = 1, #b do if b[i] == 1 then P[#P + 1] = i - 1 end end
  return P
end

local function tildeP(j, P, m)
  local L = #P
  local qj, rj = euclideanDivision(j, L)
  local mx = P[1]
  for i = 1, L do if P[i] > mx then mx = P[i] end end
  local g = mx - P[1]
  local qG = euclideanDivision(g, m)
  local c = m * (qG + 1)
  return P[rj + 1] + c * qj
end

local function tildeI(j, I)
  local _, rem = euclideanDivision(j, #I)
  return I[rem + 1]
end

local function positionsToIntervals(P, m)
  local I = {}
  for k = 0, #P - 1 do I[k + 1] = tildeP(k + 1, P, m) - tildeP(k, P, m) end
  return I
end

local function modeInt(I, k)
  local rot = {}
  for j = 0, #I - 1 do rot[j + 1] = tildeI(k + j, I) end
  return intervalsToPositions(rot, 0)
end

local function modePos(P, k, m) return modeInt(positionsToIntervals(P, m), k) end

local function rotatePositions(P, steps, n)
  local o = {}
  for i, p in ipairs(P) do o[i] = (p + steps) % n end
  table.sort(o)
  return o
end

local function rotateBinary(p, steps)
  local n, o = #p, {}
  for i = 1, n do o[((i - 1 + steps) % n) + 1] = p[i] end
  return o
end
local function invertBinary(p) local o = {} for i = 1, #p do o[i] = (p[i] == 1) and 0 or 1 end return o end
local function reverseBinary(p) local o, n = {}, #p for i = 1, n do o[i] = p[n - i + 1] end return o end

---------------------------------------------------------------------------
-- Generators
---------------------------------------------------------------------------
local function cloughDouthett(n, k)
  local P = {}
  for i = 0, k - 1 do P[#P + 1] = (i * n) // k end
  return P
end

local function deepRhythm(n, k, m)
  local P = {}
  for i = 0, k - 1 do P[#P + 1] = (i * m) % n end
  table.sort(P)
  return P
end

local function tihaiGenerator(n, m)
  local l = n
  while l % m ~= 0 do l = l + 1 end
  local d = l - n
  return (l // m) - d, d
end

local function tihaiReader(b, d, m)
  local out = {}
  local function push(v, c) for _ = 1, c do out[#out + 1] = v end end
  push(1, b); push(0, d)
  for _ = 1, m - 2 do push(1, b); push(0, d) end
  push(1, b)
  return out
end

local function allEq(p, v) for i = 1, #p do if p[i] ~= v then return false end end return true end
local function cut(p, len) local o = {} for i = 1, min(len, #p) do o[i] = p[i] end return o end

local function tihai(n, m, pseudo)
  if n <= 2 then return ones(n) end
  if m == 1 then return ones(n) end
  if m <= 0 then return nil end
  local function shorterPadded()
    local s = tihai(n - 1, m, pseudo)
    if s == nil then return nil end
    while #s < n do s[#s + 1] = 1 end
    return s
  end
  local b, d = tihaiGenerator(n, m)
  if b <= 0 then
    if not pseudo then return nil end
    return shorterPadded()
  end
  local pattern = tihaiReader(b, d, m)
  if allEq(pattern, 0) then
    if not pseudo then return nil end
    return shorterPadded()
  end
  if allEq(pattern, 1) then
    if not pseudo then return (n % m == 0) and cut(pattern, n) or nil end
    return shorterPadded()
  end
  return cut(pattern, n)
end

local function parseGroup(s)
  local out = {}
  for tok in tostring(s):gmatch("[^,]+") do
    local v = tonumber(tok:match("^%s*(.-)%s*$"))
    if v then out[#out + 1] = floor(v) end
  end
  return out
end

local function groupSum(group)
  local g = 0
  for i = 1, #group do
    if group[i] <= 0 then error("Grouping values must be > 0", 0) end
    g = g + group[i]
  end
  return g
end

local function subdiv(n, group, p)
  local g = groupSum(group)
  local length = n
  if n % g ~= 0 then length = length - n % g end
  local out = {}
  for _ = 0, length - 1, g do
    out[#out + 1] = 1
    for _ = 1, g - 1 do out[#out + 1] = 0 end
  end
  local irregular = {}
  if #out < n then
    irregular[1] = 1
    while #irregular < n - length do irregular[#irregular + 1] = 0 end
  end
  local index = floor(#out - p * g)
  index = clamp(index, 0, #out)
  for j, v in ipairs(irregular) do table.insert(out, index + j, v) end
  return out
end

local function recursiveInsert(inArr, group, num)
  local out = copy(inArr)
  local mod = groupSum(group)
  local tot, i = 0, 0
  while tot < #inArr do
    if tot % mod ~= 0 then out[tot + 1] = num end
    tot = tot + group[(i % #group) + 1]
    i = i + 1
  end
  return out
end

local function insertAtMidpoint(inArr, n, left)
  local out = copy(inArr)
  local l = #inArr
  if l < 2 then return out end
  local zeroGroup, start = false, 0
  for i = 0, l - 1 do
    if inArr[i + 1] == 0 then
      if not zeroGroup then zeroGroup = true; start = i end
    elseif zeroGroup then
      local size = i - start
      local mid = left and (start + floor((size - 1) / 2)) or (start + floor(size / 2))
      out[mid + 1] = n
      zeroGroup = false
    end
  end
  if zeroGroup then
    local last = l - 1
    local size = last - start + 1
    local mid = left and (start + floor((size - 1) / 2)) or (last - floor((size - 1) / 2))
    out[mid + 1] = n
  end
  return out
end

local function gridStages(n, k, m, group, left, p, gtype, pseudo, mode, rotation, complement, reverse)
  local base
  if gtype == "subdiv" then base = subdiv(n, group, p)
  elseif gtype == "euclid" then base = positionsToBinary(intervalsToPositions(euclidIntervals(n, k), 0), n)
  elseif gtype == "clough" then base = positionsToBinary(cloughDouthett(n, k), n)
  elseif gtype == "deep" then base = positionsToBinary(deepRhythm(n, k, m), n)
  elseif gtype == "tihai" then
    base = tihai(n, m, pseudo)
    if not base then error("No tihai exists for these parameters", 0) end
  end
  groupSum(group)

  if mode ~= 0 then base = positionsToBinary(modePos(binaryToPositions(base), mode, n), n) end
  if rotation ~= 0 then base = rotateBinary(base, rotation) end
  if complement then
    local o = {} for i = 1, #base do o[i] = (base[i] > 0) and 0 or 1 end base = o
  end
  if reverse then base = reverseBinary(base) end

  local out = { base }
  local num = 2
  if #group > 1 then
    out[#out + 1] = recursiveInsert(base, group, num)
    num = num + 1
  end
  local guard = 0
  while guard < 500 do
    guard = guard + 1
    local stage = insertAtMidpoint(out[#out], num, left)
    out[#out + 1] = stage
    local hasZero = false
    for i = 1, #stage do if stage[i] == 0 then hasZero = true; break end end
    if not hasZero then break end
    num = num + 1
  end
  return out
end

-- Returns pattern, errorMessage, stageCount, stages
local function generatePattern(algo, n, params)
  params = params or {}
  local mode = intOr(params.mode, 0)
  local rotation = intOr(params.rotation, 0)
  local complement = params.complement and true or false
  local reverse = params.reverse and true or false

  local function gen()
    local pattern
    if algo == "euclid" or algo == "clough" or algo == "deep" then
      local k = max(1, intOr(params.k, 1))
      if k > n then return nil, "k must be <= n" end
      local pos
      if algo == "euclid" then pos = intervalsToPositions(euclidIntervals(n, k), 0)
      elseif algo == "clough" then pos = cloughDouthett(n, k)
      else pos = deepRhythm(n, k, max(1, intOr(params.m, 1))) end
      if mode ~= 0 then pos = modePos(pos, mode, n) end
      if rotation ~= 0 then pos = rotatePositions(pos, rotation, n) end
      pattern = positionsToBinary(pos, n)
    elseif algo == "tihai" then
      pattern = tihai(n, max(1, intOr(params.m, 1)), params.pseudo and true or false)
      if not pattern then return nil, "No tihai exists for these parameters" end
      if rotation ~= 0 then pattern = rotateBinary(pattern, rotation) end
    elseif algo == "grid" then
      local k = max(1, intOr(params.k, 1))
      local m = max(1, intOr(params.m, 1))
      local group = parseGroup(params.group or "2,3")
      if #group == 0 then return nil, "Grouping vector cannot be empty" end
      local gt = params.gridAlgo or "euclid"
      if (gt == "euclid" or gt == "clough" or gt == "deep") and k > n then return nil, "k must be <= n" end
      local stages = gridStages(n, k, m, group, params.left and true or false,
        tonumber(params.irregularity) or 0, gt, params.pseudo and true or false,
        mode, rotation, complement, reverse)
      local sel = clamp(intOr(params.stage, 0), 0, #stages - 1)
      local out = {}
      for i, v in ipairs(stages[sel + 1]) do out[i] = (v > 0) and 1 or 0 end
      return out, nil, #stages, stages
    else
      pattern = ones(n)
    end
    if complement then pattern = invertBinary(pattern) end
    if reverse then pattern = reverseBinary(pattern) end
    return pattern
  end

  local ok, pattern, err, stageCount, stages = pcall(gen)
  if not ok then return nil, tostring(pattern) end
  return pattern, err, stageCount, stages
end

---------------------------------------------------------------------------
-- Swing + tuplets
---------------------------------------------------------------------------
local function applySwing(positions, cycleLen, swing)
  if not swing or swing == 0 or #positions < 2 then return copy(positions) end
  local amount = clamp(swing, 0, 100) / 100 * 0.5
  local out = {}
  for i, pos in ipairs(positions) do
    if (i - 1) % 2 == 0 then out[i] = pos
    else
      local nxt = positions[i + 1] or (positions[1] + cycleLen)
      out[i] = pos + (nxt - pos) * amount
    end
  end
  return out
end

local ALGOS = { "fill", "euclid", "clough", "deep", "tihai", "grid" }
local ALGO_LABELS = { "All onsets", "Euclidean", "Clough-Douthett", "Deep Rhythm", "Tihai", "Grid" }

local function newNode(division)
  local nd = {
    division = clamp(division, 2, 64),
    children = {}, childSpan = {},
    algo = "fill",
    params = { k = 3, m = 2, mode = 0, rotation = 0, complement = false, reverse = false,
               pseudo = false, group = "2,3", gridAlgo = "euclid", stage = 0,
               irregularity = 0, left = false },
    ui = { slot = 1, span = 1, div = 3, msg = "" },
    pattern = {},
  }
  for i = 1, nd.division do nd.childSpan[i] = 1 end
  return nd
end

local function cloneNode(nd)
  local c = newNode(nd.division)
  c.algo = nd.algo
  for k, v in pairs(nd.params) do c.params[k] = v end
  c.pattern = copy(nd.pattern)
  for i = 1, nd.division do
    c.childSpan[i] = nd.childSpan[i] or 1
    if nd.children[i] then c.children[i] = cloneNode(nd.children[i]) end
  end
  return c
end

local function nodeSetDivision(nd, d)
  d = clamp(d, 2, 64)
  if d == nd.division then return end
  for i = 1, nd.division do
    if nd.children[i] and (i > d or i + nd.childSpan[i] - 1 > d) then
      nd.children[i] = nil
    end
    if i > d or not nd.children[i] then nd.childSpan[i] = 1 end
  end
  for i = nd.division + 1, d do nd.childSpan[i] = 1 end
  nd.division = d
end

local function nodeRefresh(nd)
  nd.err, nd.stageCount, nd.stages = nil, nil, nil
  if nd.algo == "fill" then
    nd.pattern = ones(nd.division)
  else
    local pat, err, sc, st = generatePattern(nd.algo, nd.division, nd.params)
    nd.err, nd.stageCount, nd.stages = err, sc, st
    nd.pattern = pat or ones(nd.division)
  end
  for i = 1, nd.division do if nd.children[i] then nodeRefresh(nd.children[i]) end end
end

local function isShadow(nd, i)
  for j = 1, i - 1 do
    if nd.children[j] and nd.childSpan[j] > 1 and i < j + nd.childSpan[j] then return true end
  end
  return false
end

local function onsetsWithDepth(nd, depth, out)
  for i = 1, nd.division do
    if not isShadow(nd, i) then
      local s = (i - 1) / nd.division
      local w = (nd.childSpan[i] or 1) / nd.division
      local ch = nd.children[i]
      if ch then
        local sub = onsetsWithDepth(ch, depth + 1, {})
        for _, e in ipairs(sub) do out[#out + 1] = { frac = s + e.frac * w, depth = e.depth } end
      elseif (nd.pattern[i] or 0) > 0 then
        out[#out + 1] = { frac = s, depth = depth }
      end
    end
  end
  return out
end

local uidCounter = 0
local function newSpan(startStep, endStep, division)
  uidCounter = uidCounter + 1
  return { uid = uidCounter, startStep = startStep, endStep = endStep,
           root = newNode(division), override = true, swing = 0 }
end

local function cloneSpan(sp)
  return { uid = sp.uid, startStep = sp.startStep, endStep = sp.endStep,
           root = cloneNode(sp.root), override = sp.override, swing = sp.swing }
end

local function spanLenSteps(s, e, n)
  local raw = (e - s) % n
  return raw == 0 and n or raw
end
local function spanContains(sp, step, n)
  return ((step - sp.startStep) % n) < spanLenSteps(sp.startStep, sp.endStep, n)
end
local function stepOverridden(tuplets, step, n)
  for _, sp in ipairs(tuplets) do
    if sp.override and spanContains(sp, step, n) then return true end
  end
  return false
end

local function spanOnsets(sp, n)
  local len = spanLenSteps(sp.startStep, sp.endStep, n)
  local tagged = onsetsWithDepth(sp.root, 0, {})
  local raw = {}
  for i, e in ipairs(tagged) do raw[i] = e.frac end
  local sw = applySwing(raw, 1, sp.swing)
  local out = {}
  for i, e in ipairs(tagged) do out[i] = { pos = (sp.startStep + sw[i] * len) % n, depth = e.depth } end
  return out
end

local function buildTimeline(M, tuplets, swing)
  local n = M.n
  local events, seen, seq = {}, {}, 0
  local function add(frac, baseStep, depth, weight)
    if frac >= n - 1e-7 then frac = 0 end
    local key = floor(frac * 1e6 + 0.5)
    if seen[key] then return end
    seen[key] = true
    seq = seq + 1
    events[#events + 1] = { frac = frac, baseStep = baseStep, ringDepth = depth, weight = weight, seq = seq }
  end
  for _, sp in ipairs(tuplets) do
    for _, e in ipairs(spanOnsets(sp, n)) do add(e.pos, nil, e.depth, nil) end
  end
  local baseSteps = {}
  for i = 0, n - 1 do
    if (M.pattern[i + 1] or 0) > 0 and not stepOverridden(tuplets, i, n) then baseSteps[#baseSteps + 1] = i end
  end
  local swung = applySwing(baseSteps, n, swing)
  for idx, pos in ipairs(swung) do
    local st = baseSteps[idx]
    add(pos, st, nil, M.weights and M.weights[st + 1] or nil)
  end
  table.sort(events, function(a, b)
    if a.frac ~= b.frac then return a.frac < b.frac end
    return a.seq < b.seq
  end)
  return events
end

---------------------------------------------------------------------------
-- Weight curve presets (x = stage depth 0..1, y = level 0..1)
---------------------------------------------------------------------------
local CURVE_PRESETS = {
  { "Classic",   function(t) return 1 / (1 + t * 4) end },          -- ~ the old "velocity / stage"
  { "Linear",    function(t) return 1 - 0.8 * t end },
  { "Fast drop", function(t) return 0.15 + 0.85 * (1 - t) ^ 2 end },
  { "Slow drop", function(t) return 1 - 0.85 * t ^ 2 end },
  { "Flat",      function(t) return 1 end },
}

local function presetPoints(i)
  local f = CURVE_PRESETS[i][2]
  local steps = (i == 2 or i == 5) and 1 or 5
  local pts = {}
  for k = 0, steps do
    local t = k / steps
    pts[#pts + 1] = { t, clamp(f(t), 0, 1) }
  end
  return pts
end
local DEFAULT_CURVE = 4   -- Slow drop

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
local function gridDefaults()
  return { algo = 2, n = 16, k = 5, m = 3, group = "3, 2", irr = 0, left = false, pseudo = false,
           mode = 0, rot = 0, comp = false, rev = false, selected = 0 }
end

local S = {
  algo = 1,
  euclid = { n = 16, k = 5, m = 3, mode = 0, rot = 0, comp = false, rev = false },
  clough = { n = 16, k = 7, m = 3, mode = 0, rot = 0, comp = false, rev = false },
  deep   = { n = 16, k = 5, m = 3, mode = 0, rot = 0, comp = false, rev = false },
  tihai  = { n = 16, k = 1, m = 3, mode = 0, rot = 0, comp = false, rev = false, pseudo = false },
  grid   = gridDefaults(),
  swing = 0,
  tuplets = {},
  newSpan = { s = 0, e = 4, msg = "" },
  hint = "",
  out = { pitch = 36, chan = 1, vel = 100, gate = 0.5, legato = false, weights = true,
          step = 2, reps = 4, lenMode = 2, useTimeSel = false, clear = 1, live = true,
          curve = { points = presetPoints(DEFAULT_CURVE), smooth = false, invert = false },
          dyn = { step = 0,   -- 0 = same as the notes, 1..5 = own step length
                  grid = gridDefaults() },
          auto = { on = true, dest = 4, cc = 11, vmin = 0, vmax = 1, offset = 0,   -- vmin/vmax: 0..1 of the destination's native range
                   shape = 1, clear = true, env = nil, envName = "", follow = true,
                   step = 0,   -- 0 = same as the notes, 1..5 = own step length
                   grid = gridDefaults(),
                   curve = { points = presetPoints(DEFAULT_CURVE), smooth = false, invert = false } } },
  status = "", statusErr = false,
  edPos = { x = 100, y = 100 },
}

local TAB_NAMES = { "euclid", "clough", "deep", "tihai", "grid" }
local TAB_LABELS = { "Euclidean", "Clough-Douthett", "Deep Rhythm", "Tihai", "Grid" }
local GRID_ALGOS = { "subdiv", "euclid", "clough", "deep", "tihai" }
local GRID_LABELS = { "Subdiv", "Euclidean", "Clough-Douthett", "Deep Rhythm", "Tihai" }
local STEP_LABELS = { "1/32", "1/16", "1/8", "1/4", "1/2" }
local STEP_QN = { 0.125, 0.25, 0.5, 1.0, 2.0 }
local CLEAR_LABELS = { "Keep existing notes", "Remove notes of this pitch", "Remove all notes" }
local LEN_LABELS = { "Repeat N times (keep item length)", "Repeat N times + resize item to fit",
                     "Fill the whole item (ignore N)" }

local M = nil
local AM, AMerr = nil, nil   -- independent automation grid and its error
local DM, DMerr = nil, nil   -- independent dynamics grid and its error
local ED = nil     -- tuplet editor target
local arm = nil    -- first point of a tuplet selection

---------------------------------------------------------------------------
-- Weight curve evaluation (shared by velocity and automation)
---------------------------------------------------------------------------
local function curveRaw(cv, t)
  local P = cv.points
  local n = #P
  t = clamp(t, 0, 1)
  if n == 0 then return 1 end
  if t <= P[1][1] then return P[1][2] end
  for i = 2, n do
    local a, b = P[i - 1], P[i]
    if t <= b[1] then
      local span = b[1] - a[1]
      local u = span > 1e-9 and (t - a[1]) / span or 1
      if cv.smooth then u = u * u * (3 - 2 * u) end
      return a[2] + (b[2] - a[2]) * u
    end
  end
  return P[n][2]
end

-- the curve as used everywhere; Invert flips the selected shape upside down
local function curveEval(cv, t)
  local y = curveRaw(cv, t)
  return cv.invert and 1 - y or y
end

-- dynamics grid weight (1 = base onsets, bigger = inserted in later stages) -> 0..1 depth.
-- Rests (0) count as the deepest level.
local function weightNorm(w)
  if not w or w <= 0 then return 1 end
  if not DM or not DM.weightMax or DM.weightMax <= 1 then return 0 end
  return clamp((w - 1) / (DM.weightMax - 1), 0, 1)
end

local function weightGain(w) return curveEval(S.out.curve, weightNorm(w)) end

-- velocity factor for a note starting at qs; startQN is where the written range begins
local function dynGain(qs, startQN)
  if not DM or DM.n < 1 then return 1 end
  local d = S.out.dyn
  local sq = STEP_QN[(d.step == 0) and S.out.step or d.step]
  local idx = floor((qs - startQN) / sq + 1e-6) % DM.n
  return weightGain(DM.weights[idx + 1])
end

-- value 0..1 for the automation lane: the automation grid's weight goes through
-- the automation curve, then into the user's min/max range (0..1 of the native range)
local function autoNormWeight(w)
  local a = S.out.auto
  local t = 0
  if w and AM and AM.weightMax and AM.weightMax > 1 then t = clamp((w - 1) / (AM.weightMax - 1), 0, 1) end
  local y = curveEval(a.curve, t)
  return clamp(a.vmin + y * (a.vmax - a.vmin), 0, 1)
end

---------------------------------------------------------------------------
-- Settings persistence (remembered between runs through REAPER's ExtState)
---------------------------------------------------------------------------
local PERSIST_SKIP = { status = true, statusErr = true, err = true, ui = true, pattern = true, stages = true,
                       stageCount = true, newSpan = true, hint = true, edPos = true, msg = true,
                       env = true, envName = true, live = true }

local function toLua(v, buf)
  local t = type(v)
  if t == "table" then
    buf[#buf + 1] = "{"
    for k, val in pairs(v) do
      local tv = type(val)
      if not PERSIST_SKIP[k] and (tv == "table" or tv == "number" or tv == "string" or tv == "boolean") then
        if type(k) == "number" then buf[#buf + 1] = "[" .. string.format("%d", k) .. "]="
        else buf[#buf + 1] = "[" .. string.format("%q", tostring(k)) .. "]=" end
        toLua(val, buf)
        buf[#buf + 1] = ","
      end
    end
    buf[#buf + 1] = "}"
  elseif t == "string" then
    buf[#buf + 1] = string.format("%q", v)
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then buf[#buf + 1] = "0"
    elseif math.type(v) == "integer" then buf[#buf + 1] = string.format("%d", v)
    else buf[#buf + 1] = string.format("%.17g", v) end
  else
    buf[#buf + 1] = tostring(v)
  end
end

local function serializeState()
  local buf = {}
  toLua(S, buf)
  return table.concat(buf)
end

-- copies saved values over the defaults, key by key, only where the types match
local function mergeState(dst, src)
  for k, v in pairs(src) do
    local dv = dst[k]
    if type(v) == "table" then
      if type(dv) == "table" then mergeState(dv, v) end
    elseif type(v) == type(dv) then
      dst[k] = v
    end
  end
end

local function validPoints(pts)
  if type(pts) ~= "table" or #pts < 2 then return false end
  local prev = -1
  for i = 1, #pts do
    local q = pts[i]
    if type(q) ~= "table" or type(q[1]) ~= "number" or type(q[2]) ~= "number" then return false end
    if q[1] < prev or q[2] < 0 or q[2] > 1 then return false end
    prev = q[1]
  end
  return pts[1][1] == 0 and pts[#pts][1] == 1
end

-- rebuilds a saved tuplet node through newNode() so every field is valid
local function fixNode(nd, depth)
  if type(nd) ~= "table" or type(nd.division) ~= "number" or depth > 8 then return nil end
  local d = newNode(floor(nd.division))
  if type(nd.algo) == "string" then d.algo = nd.algo end
  if type(nd.params) == "table" then mergeState(d.params, nd.params) end
  if type(nd.children) == "table" then
    for i = 1, d.division do
      local ch = nd.children[i]
      if ch then
        local c = fixNode(ch, depth + 1)
        if c then
          d.children[i] = c
          local sp = (type(nd.childSpan) == "table" and tonumber(nd.childSpan[i])) or 1
          d.childSpan[i] = clamp(floor(sp), 1, d.division - i + 1)
        end
      end
    end
  end
  return d
end

local function fixSpans(list)
  local out = {}
  for _, sp in ipairs(list) do
    if type(sp) == "table" and type(sp.startStep) == "number" and type(sp.endStep) == "number" then
      local root = fixNode(sp.root, 0)
      if root then
        uidCounter = uidCounter + 1
        out[#out + 1] = { uid = uidCounter, startStep = floor(sp.startStep), endStep = floor(sp.endStep),
                          root = root, override = sp.override ~= false, swing = tonumber(sp.swing) or 0 }
      end
    end
  end
  return out
end

local function sanitizeState()
  local o = S.out
  S.algo = clamp(floor(S.algo), 1, 5)
  S.grid.algo = clamp(floor(S.grid.algo), 1, 5)
  o.step = clamp(floor(o.step), 1, 5)
  o.lenMode = clamp(floor(o.lenMode), 1, 3)
  o.clear = clamp(floor(o.clear), 0, 2)
  o.dyn.step = clamp(floor(o.dyn.step), 0, 5)
  o.dyn.grid.algo = clamp(floor(o.dyn.grid.algo), 1, 5)
  o.auto.dest = clamp(floor(o.auto.dest), 1, 4)
  o.auto.shape = clamp(floor(o.auto.shape), 1, 3)
  o.auto.step = clamp(floor(o.auto.step), 0, 5)
  o.auto.vmin, o.auto.vmax = clamp(o.auto.vmin, 0, 1), clamp(o.auto.vmax, 0, 1)
  o.auto.grid.algo = clamp(floor(o.auto.grid.algo), 1, 5)
end

local function applyState(str)
  if type(str) ~= "string" or str == "" then return false end
  local f = load("return " .. str, "rhythmlab_state", "t", {})
  if not f then return false end
  local ok, t = pcall(f)
  if not ok or type(t) ~= "table" then return false end
  local tup = t.tuplets
  t.tuplets = nil
  local pts, apts
  if type(t.out) == "table" then
    if type(t.out.curve) == "table" then
      pts = t.out.curve.points
      t.out.curve.points = nil
    end
    if type(t.out.auto) == "table" and type(t.out.auto.curve) == "table" then
      apts = t.out.auto.curve.points
      t.out.auto.curve.points = nil
    end
  end
  mergeState(S, t)
  S.tuplets = fixSpans(type(tup) == "table" and tup or {})
  if validPoints(pts) then S.out.curve.points = pts end
  if validPoints(apts) then S.out.auto.curve.points = apts end
  sanitizeState()
  return true
end

local DEFAULTS = serializeState()
local DEF = load("return " .. DEFAULTS, "rhythmlab_defaults", "t", {})()   -- default values, for slider resets

local function saveState()
  local ok, str = pcall(serializeState)
  if ok then r.SetExtState("rhythmlab", "state", str, true) end
end

local function loadState() pcall(applyState, r.GetExtState("rhythmlab", "state")) end

-- Grid pattern (+ stages and weights) from a grid settings table; used for the
-- note pattern (S.grid), the dynamics grid (S.out.dyn.grid) and the automation
-- grid (S.out.auto.grid)
local function computeGrid(g)
  local n = clamp(g.n, 1, 128)
  local gt = GRID_ALGOS[g.algo]
  local k, m = max(1, g.k), max(1, g.m)
  local group = parseGroup(g.group)
  if #group == 0 then return nil, "Grouping vector cannot be empty" end
  if (gt == "euclid" or gt == "clough" or gt == "deep") and k > n then return nil, "k must be <= n" end
  local ok, stages = pcall(gridStages, n, k, m, group, g.left, g.irr, gt, g.pseudo, g.mode, g.rot, g.comp, g.rev)
  if not ok then return nil, tostring(stages) end
  local sel = clamp(g.selected, 0, #stages - 1)
  g.selected = sel
  local chosen = stages[sel + 1]
  local last = stages[#stages]
  local wmax = 1
  for i = 1, #last do if last[i] > wmax then wmax = last[i] end end
  local pat = {}
  for i = 1, #chosen do pat[i] = (chosen[i] > 0) and 1 or 0 end
  return { n = #chosen, pattern = pat, weights = chosen, weightMax = wmax, stages = stages }
end

local function computeBase()
  local a = S.algo
  if a == 5 then return computeGrid(S.grid) end
  local name = TAB_NAMES[a]
  local p = S[name]
  local n = clamp(p.n, 1, 128)
  local pat, err = generatePattern(name, n, { k = p.k, m = p.m, mode = p.mode, rotation = p.rot,
    complement = p.comp, reverse = p.rev, pseudo = p.pseudo })
  if not pat then return nil, err end
  return { n = #pat, pattern = pat }
end

local function refresh()
  local m, err = computeBase()
  S.err = err
  DM, DMerr = computeGrid(S.out.dyn.grid)
  local am, aerr = computeGrid(S.out.auto.grid)
  AMerr = aerr
  AM = am
  if am then
    local ev = {}
    for i = 0, am.n - 1 do
      if (am.pattern[i + 1] or 0) > 0 then ev[#ev + 1] = { frac = i, weight = am.weights[i + 1] } end
    end
    am.events = ev
  end
  if m then
    if (not M) or m.n ~= M.n then
      local keep = {}
      for _, sp in ipairs(S.tuplets) do
        if sp.startStep < m.n and sp.endStep < m.n then keep[#keep + 1] = sp end
      end
      S.tuplets = keep
      arm = nil
    end
    M = m
  end
  for _, sp in ipairs(S.tuplets) do nodeRefresh(sp.root) end
end

local function spanByUid(uid)
  for _, sp in ipairs(S.tuplets) do if sp.uid == uid then return sp end end
end

local function resolveNode(sp, path)
  local nd = sp.root
  for _, s in ipairs(path) do
    nd = nd.children[s]
    if not nd then return nil end
  end
  return nd
end

local function pathEq(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do if a[i] ~= b[i] then return false end end
  return true
end

local function findTupletAtStep(step, n)
  for _, sp in ipairs(S.tuplets) do if spanContains(sp, step, n) then return sp end end
end

---------------------------------------------------------------------------
-- MIDI writing
---------------------------------------------------------------------------
local live = { sig = nil, owned = {}, pendingUndo = false, lastWrite = 0 }

local function setStatus(msg, isErr) S.status, S.statusErr = msg, isErr and true or false end

local function itemGuid(item)
  local _, g = r.GetSetMediaItemInfo_String(item, "GUID", "", false)
  return g
end

local function clearNotes(take, mode, pitch)
  if mode == 0 then return end
  local _, noteCount = r.MIDI_CountEvts(take)
  for i = noteCount - 1, 0, -1 do
    if mode == 2 then
      r.MIDI_DeleteNote(take, i)
    else
      local _, _, _, _, _, _, p = r.MIDI_GetNote(take, i)
      if p == pitch then r.MIDI_DeleteNote(take, i) end
    end
  end
end

-- removes the notes a previous live write inserted (matched by pitch/channel/start)
local function removeOwned(take, rec)
  local _, noteCount = r.MIDI_CountEvts(take)
  for i = noteCount - 1, 0, -1 do
    local _, _, _, sppq, _, chan, pitch = r.MIDI_GetNote(take, i)
    local s = floor(sppq + 0.5)
    local base = pitch .. ":" .. chan .. ":"
    if rec[base .. s] or rec[base .. (s - 1)] or rec[base .. (s + 1)] then r.MIDI_DeleteNote(take, i) end
  end
end

---------------------------------------------------------------------------
-- Automation output (grid weights -> MIDI CC / pitch bend / pressure / envelope)
---------------------------------------------------------------------------
local SHAPE_IDS = { 1, 0, 2 }   -- REAPER envelope shapes: square, linear, slow start/end
local VOL_DB_LO, VOL_DB_HI = -60, 6   -- volume envelopes are scaled in dB over this range
local autoCount = 0         -- automation events/points written by the current write

-- returns a problem description, or nil when automation can be written
local function autoProblem()
  local a = S.out.auto
  if not a.on then return nil end
  if not AM then return "the automation grid is invalid (" .. tostring(AMerr) .. ")" end
  if #AM.events == 0 then return "the automation grid has no onsets" end
  if a.dest == 4 and not (a.env and r.ValidatePtr2(0, a.env, "TrackEnvelope*")) then
    return a.follow and "no envelope selected - click an envelope lane in the arrange view"
                    or "no track envelope assigned"
  end
  return nil
end

-- removes the existing events of the target lane inside the written range
local function clearAutoLane(take, startQN, endQN)
  local a, o = S.out.auto, S.out
  local p0 = r.MIDI_GetPPQPosFromProjQN(take, startQN) - 0.5
  local p1 = r.MIDI_GetPPQPosFromProjQN(take, endQN) - 0.5
  local _, _, ccCount = r.MIDI_CountEvts(take)
  for i = ccCount - 1, 0, -1 do
    local _, _, _, ppq, chanmsg, ch, msg2 = r.MIDI_GetCC(take, i)
    if ppq >= p0 and ppq < p1 and ch == o.chan - 1 then
      local hit
      if a.dest == 1 then hit = (chanmsg == 0xB0 and msg2 == a.cc)
      elseif a.dest == 2 then hit = (chanmsg == 0xE0)
      else hit = (chanmsg == 0xD0) end
      if hit then r.MIDI_DeleteCC(take, i) end
    end
  end
end

-- native range of an envelope: lo, hi, isVolume
local function envInfo(env)
  local lo, hi, vol = 0, 1, false
  local ok, chunk = r.GetEnvelopeStateChunk(env, "", false)
  local mn, mx
  if ok and chunk then mn, mx = chunk:match("^<PARMENV%s+%S+%s+(%S+)%s+(%S+)") end
  if mn and tonumber(mn) and tonumber(mx) then
    lo, hi = tonumber(mn), tonumber(mx)
  else
    local _, name = r.GetEnvelopeName(env)
    name = tostring(name or ""):lower()
    if name:find("volume") then vol = true
    elseif name:find("pan") or name:find("width") then lo, hi = -1, 1 end
  end
  return lo, hi, vol
end

-- native range of the current destination: lo, hi, decimals, unit
local envCache = {}
local function autoRange()
  local a = S.out.auto
  if a.dest == 1 or a.dest == 3 then return 0, 127, 0, "" end
  if a.dest == 2 then return -8192, 8191, 0, "" end
  if a.env and r.ValidatePtr2(0, a.env, "TrackEnvelope*") then
    if envCache.env ~= a.env then
      local lo, hi, vol = envInfo(a.env)
      envCache = { env = a.env, lo = lo, hi = hi, vol = vol }
    end
    if envCache.vol then return VOL_DB_LO, VOL_DB_HI, 1, " dB" end
    local span = envCache.hi - envCache.lo
    return envCache.lo, envCache.hi, (span >= 50) and 0 or ((span >= 5) and 1 or 2), ""
  end
  return 0, 1, 2, ""
end

local function showEnvelope(env)
  if r.GetSetEnvelopeInfo_String then
    pcall(r.GetSetEnvelopeInfo_String, env, "ACTIVE", "1", true)
    pcall(r.GetSetEnvelopeInfo_String, env, "VISIBLE", "1", true)
    pcall(r.GetSetEnvelopeInfo_String, env, "SHOWLANE", "1", true)
  end
  if r.TrackList_AdjustWindows then r.TrackList_AdjustWindows(false) end
end

local function envLabel(env)
  local _, nm = r.GetEnvelopeName(env)
  local label = tostring(nm or "envelope")
  if r.Envelope_GetParentTrack then
    local tr = r.Envelope_GetParentTrack(env)
    if tr then
      local _, tn = r.GetSetMediaTrackInfo_String(tr, "P_NAME", "", false)
      if tn and tn ~= "" then label = tn .. " : " .. label end
    end
  end
  return label
end

-- default target: the envelope selected in the arrange view (the last one stays if none is selected)
local function followSelectedEnvelope()
  local a = S.out.auto
  if not (a.on and a.dest == 4 and a.follow) then return end
  local env = r.GetSelectedEnvelope(0)
  if not env or env == a.env then return end
  if r.Envelope_GetParentTrack and not r.Envelope_GetParentTrack(env) then return end
  a.env, a.envName = env, envLabel(env)
end

local function flushEnvelope(pts, startQN, endQN, isLive)
  local a = S.out.auto
  local env = a.env
  if #pts == 0 then return end
  local lo, hi, vol = envInfo(env)
  local mode = r.GetEnvelopeScalingMode and r.GetEnvelopeScalingMode(env) or 0
  local t0, t1 = r.TimeMap2_QNToTime(0, startQN), r.TimeMap2_QNToTime(0, endQN)
  if a.clear or isLive then r.DeleteEnvelopePointRange(env, t0 - 1e-6, t1 - 1e-6) end
  local shape = SHAPE_IDS[a.shape] or 1
  for _, p in ipairs(pts) do
    local val
    if vol then
      local db = VOL_DB_LO + p.v * (VOL_DB_HI - VOL_DB_LO)
      local amp = 10 ^ (db / 20)
      val = r.ScaleToEnvelopeMode and r.ScaleToEnvelopeMode(mode, amp) or amp
    else
      val = lo + p.v * (hi - lo)
    end
    r.InsertEnvelopePoint(env, r.TimeMap2_QNToTime(0, p.qs), val, shape, 0, false, true)
  end
  r.Envelope_SortPoints(env)
  if not isLive then showEnvelope(env) end
end

-- one value per onset of the automation grid, looped over [startQN, endQN)
local function collectAutoPoints(startQN, endQN)
  local a = S.out.auto
  local pts = {}
  if not AM then return pts end
  local nlo, nhi = autoRange()
  local off = (nhi > nlo) and a.offset / (nhi - nlo) or 0   -- offset in native units -> 0..1
  local stepQN = STEP_QN[(a.step == 0) and S.out.step or a.step]
  local cycleQN = AM.n * stepQN
  local cycle = 0
  while cycle < 20000 and #pts < 60000 do
    local base = startQN + cycle * cycleQN
    if base >= endQN - 1e-9 then break end
    for _, e in ipairs(AM.events) do
      local qs = base + e.frac * stepQN
      if qs < endQN - 1e-9 then pts[#pts + 1] = { qs = qs, v = clamp(autoNormWeight(e.weight) + off, 0, 1) } end
    end
    cycle = cycle + 1
  end
  return pts
end

-- writes the automation lane over the range the notes cover; take is the MIDI take
local function writeAutomation(take, startQN, endQN, isLive)
  local a, o = S.out.auto, S.out
  local pts = collectAutoPoints(startQN, endQN)
  autoCount = autoCount + #pts
  if a.dest == 4 then
    flushEnvelope(pts, startQN, endQN, isLive)
    return
  end
  if a.clear or isLive then clearAutoLane(take, startQN, endQN) end
  for _, q in ipairs(pts) do
    local ps = r.MIDI_GetPPQPosFromProjQN(take, q.qs)
    if a.dest == 1 then
      r.MIDI_InsertCC(take, false, false, ps, 0xB0, o.chan - 1, a.cc, floor(q.v * 127 + 0.5))
    elseif a.dest == 2 then
      local pb = floor(q.v * 16383 + 0.5)
      r.MIDI_InsertCC(take, false, false, ps, 0xE0, o.chan - 1, pb & 127, pb >> 7)
    else
      r.MIDI_InsertCC(take, false, false, ps, 0xD0, o.chan - 1, floor(q.v * 127 + 0.5), 0)
    end
  end
  r.MIDI_Sort(take)
end

local function writeCycle(take, events, n, startQN, endQN, maxCycles, rec)
  local o = S.out
  local stepQN = STEP_QN[o.step]
  local cycleQN = n * stepQN
  local count = 0
  if #events == 0 then return 0 end
  local limit = maxCycles or 20000
  local cycle = 0
  while cycle < limit do
    local base = startQN + cycle * cycleQN
    if base >= endQN - 1e-9 then break end
    for i, e in ipairs(events) do
      local qs = base + e.frac * stepQN
      if qs < endQN - 1e-9 then
        local qe
        if o.legato then
          local nxt = events[i + 1]
          local nf = nxt and nxt.frac or (events[1].frac + n)
          qe = base + nf * stepQN - 0.002
        else
          qe = qs + o.gate * stepQN
        end
        qe = min(qe, endQN)
        if qe - qs < 0.004 then qe = qs + 0.004 end
        local vel = o.vel
        if o.weights then vel = vel * dynGain(base + (e.baseStep or e.frac) * stepQN, startQN) end
        vel = clamp(floor(vel + 0.5), 1, 127)
        local ps = r.MIDI_GetPPQPosFromProjQN(take, qs)
        r.MIDI_InsertNote(take, false, false, ps, r.MIDI_GetPPQPosFromProjQN(take, qe),
          o.chan - 1, o.pitch, vel, true)
        if rec then rec[(o.pitch) .. ":" .. (o.chan - 1) .. ":" .. floor(ps + 0.5)] = true end
        count = count + 1

      end
    end
    cycle = cycle + 1
  end
  r.MIDI_Sort(take)
  return count
end

-- returns the number of notes written, or nil when the item is not MIDI
local function writeItem(item, events, n, isLive)
  local take = r.GetActiveTake(item)
  if not take or not r.TakeIsMIDI(take) then return nil end
  local o = S.out
  local cycleQN = n * STEP_QN[o.step]
  local pos = r.GetMediaItemInfo_Value(item, "D_POSITION")
  local len = r.GetMediaItemInfo_Value(item, "D_LENGTH")
  local startQN = r.TimeMap2_timeToQN(0, pos)
  local endQN = r.TimeMap2_timeToQN(0, pos + len)
  local maxCycles = (o.lenMode ~= 3) and o.reps or nil

  local srcLen, isQN = r.GetMediaSourceLength(r.GetMediaItemTake_Source(take))
  if o.lenMode == 2 then
    endQN = startQN + o.reps * cycleQN
    local curEnd = r.TimeMap2_timeToQN(0, pos + len)
    if abs(curEnd - endQN) > 1e-6 or (isQN and abs(srcLen - (endQN - startQN)) > 1e-6) then
      r.MIDI_SetItemExtents(item, startQN, endQN)
    end
  elseif isQN and srcLen < (endQN - startQN) - 1e-6 then
    r.MIDI_SetItemExtents(item, startQN, endQN)
  end

  local guid = itemGuid(item)
  local owned = isLive and live.owned[guid]
  if owned then removeOwned(take, owned) else clearNotes(take, o.clear, o.pitch) end

  local rec = {}
  local count = writeCycle(take, events, n, startQN, endQN, maxCycles, rec)
  if isLive then live.owned[guid] = rec end

  -- automation lane (independent grid): only the range the notes cover is touched
  if o.auto.on and not autoProblem() then
    local writtenEnd = endQN
    if maxCycles then writtenEnd = min(endQN, startQN + maxCycles * cycleQN) end
    writeAutomation(take, startQN, writtenEnd, isLive)
  end
  return count
end

local function autoStatusSuffix()
  local a = S.out.auto
  local prob = autoProblem()
  if prob then return " Automation skipped: " .. prob .. ".", true end
  if not a.on then return "", false end
  if a.dest == 1 then
    return (" Automation: %d x CC %d - open the CC %d lane in the MIDI editor to see it."):format(autoCount, a.cc, a.cc), false
  elseif a.dest == 2 then
    return (" Automation: %d pitch bend events."):format(autoCount), false
  elseif a.dest == 3 then
    return (" Automation: %d channel pressure events."):format(autoCount), false
  end
  return (" Automation: %d points on %s."):format(autoCount, a.envName), false
end

local function writeToSelectedItems(isLive)
  if not M then return setStatus("No valid pattern.", true) end
  local events = buildTimeline(M, S.tuplets, S.swing)
  if #events == 0 then return setStatus("The pattern has no onsets.", true) end
  autoCount = 0
  local itemCount = r.CountSelectedMediaItems(0)
  if itemCount == 0 then return setStatus("Select one or more MIDI items first.", true) end

  if not isLive then r.Undo_BeginBlock() end
  r.PreventUIRefresh(1)
  local written, items = 0, 0
  for i = 0, itemCount - 1 do
    local c = writeItem(r.GetSelectedMediaItem(0, i), events, M.n, isLive)
    if c then written = written + c; items = items + 1 end
  end
  r.PreventUIRefresh(-1)
  if isLive then
    live.pendingUndo, live.lastWrite = true, r.time_precise()
  else
    r.Undo_EndBlock("rhythmlab: write pattern to MIDI item(s)", -1)
  end
  r.UpdateArrange()
  if items == 0 then return setStatus("None of the selected items is a MIDI item.", true) end
  local suffix, bad = autoStatusSuffix()
  setStatus(("%s %d notes in %d item(s)."):format(isLive and "Live:" or "Wrote", written, items) .. suffix, bad)
end

local function createNewItem()
  if not M then return setStatus("No valid pattern.", true) end
  local events = buildTimeline(M, S.tuplets, S.swing)
  if #events == 0 then return setStatus("The pattern has no onsets.", true) end
  autoCount = 0
  local track = r.GetSelectedTrack(0, 0)
  if not track then return setStatus("Select a track first.", true) end

  local startQN, endQN, maxCycles
  local ts, te = r.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if S.out.useTimeSel and te > ts then
    startQN, endQN = r.TimeMap2_timeToQN(0, ts), r.TimeMap2_timeToQN(0, te)
  else
    startQN = r.TimeMap2_timeToQN(0, r.GetCursorPosition())
    endQN = startQN + S.out.reps * M.n * STEP_QN[S.out.step]
    maxCycles = S.out.reps
  end

  r.Undo_BeginBlock()
  r.PreventUIRefresh(1)
  local item = r.CreateNewMIDIItemInProj(track, startQN, endQN, true)
  local take = item and r.GetActiveTake(item)
  local written = 0
  if take then
    written = writeCycle(take, events, M.n, startQN, endQN, maxCycles)
    if S.out.auto.on and not autoProblem() then
      local wEnd = endQN
      if maxCycles then wEnd = min(endQN, startQN + maxCycles * M.n * STEP_QN[S.out.step]) end
      writeAutomation(take, startQN, wEnd, false)
    end
    r.SetMediaItemSelected(item, true)
  end
  r.PreventUIRefresh(-1)
  r.Undo_EndBlock("rhythmlab: create MIDI item", -1)
  r.UpdateArrange()
  if not take then return setStatus("Could not create a MIDI item.", true) end
  local suffix, bad = autoStatusSuffix()
  setStatus(("Created a MIDI item with %d notes."):format(written) .. suffix, bad)
end

-- live mode: rewrite selected item(s) whenever any parameter changes
local SKIP = { status = true, statusErr = true, err = true, ui = true, pattern = true, stages = true,
               stageCount = true, newSpan = true, hint = true, edPos = true, msg = true }

local function serialize(v, buf)
  if type(v) == "table" then
    local keys = {}
    for k in pairs(v) do if not SKIP[k] then keys[#keys + 1] = k end end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    buf[#buf + 1] = "{"
    for _, k in ipairs(keys) do
      buf[#buf + 1] = tostring(k) .. "="
      serialize(v[k], buf)
      buf[#buf + 1] = ","
    end
    buf[#buf + 1] = "}"
  else
    buf[#buf + 1] = tostring(v)
  end
end

local function liveTick()
  if S.out.live then
    local buf = {}
    serialize(S, buf)
    local sig = table.concat(buf)
    if sig ~= live.sig then
      live.sig = sig
      writeToSelectedItems(true)
    end
  else
    live.sig, live.owned = nil, {}
  end
  if live.pendingUndo and r.time_precise() - live.lastWrite > 0.5 then
    r.Undo_OnStateChange("rhythmlab: live pattern update")
    live.pendingUndo = false
  end
end

---------------------------------------------------------------------------
-- UI basics
---------------------------------------------------------------------------
local ImGui = setmetatable({}, { __index = function(_, k) return r["ImGui_" .. k] end })
local ctx = r.ImGui_CreateContext("rhythmlab")

local function items(list) return table.concat(list, "\0") .. "\0\0" end
local ALGO_ITEMS = items(ALGO_LABELS)
local GRID_ITEMS = items(GRID_LABELS)
local STEP_ITEMS = items(STEP_LABELS)
local CLEAR_ITEMS = items(CLEAR_LABELS)
local LEN_ITEMS = items(LEN_LABELS)
local AUTO_LABELS = { "MIDI CC", "MIDI pitch bend", "MIDI channel pressure", "Track envelope / FX parameter" }
local AUTO_ITEMS = items(AUTO_LABELS)
local SHAPE_LABELS = { "Square (hold value)", "Linear", "Smooth" }
local SHAPE_ITEMS = items(SHAPE_LABELS)
local AUTOSTEP_ITEMS = items({ "Same as notes", "1/32", "1/16", "1/8", "1/4", "1/2" })

local COL = {
  blue = 0x4589FFFF, blueDim = 0x1F3A63FF, blueLight = 0x7BA7E8FF, orange = 0xFF832BFF,
  orangeLight = 0xFFB877FF, border = 0x393939FF, borderStrong = 0x525252FF, text = 0xF4F4F4FF,
  dim = 0x6F6F6FFF, poly = 0x4589FF8C, red = 0xFA4D56FF, green = 0x42BE65FF, ink = 0x1C1006FF,
  bg = 0x161616FF, grid = 0x2C2C2CFF,
}

-- number field: type, use +/-, or just roll the mouse wheel over it
local function intInput(label, v, lo, hi, width)
  ImGui.SetNextItemWidth(ctx, width or 110)
  local ch, nv = ImGui.InputInt(ctx, label, v)
  if ch then return clamp(nv, lo, hi), true end
  if ImGui.IsItemHovered(ctx) and not ImGui.IsItemActive(ctx) then
    local wheel = ImGui.GetMouseWheel(ctx)
    if wheel and wheel ~= 0 then return clamp(v + (wheel > 0 and 1 or -1), lo, hi), true end
  end
  return v, false
end

-- mouse wheel over the previous item nudges its value by one step
local function wheelStep(v, lo, hi, step)
  if ImGui.IsItemHovered(ctx) and not ImGui.IsItemActive(ctx) then
    local wheel = ImGui.GetMouseWheel(ctx)
    if wheel and wheel ~= 0 then return clamp(v + (wheel > 0 and step or -step), lo, hi), true end
  end
  return v, false
end

-- double-click on the previous slider returns it to its default; the value stays
-- pinned until the mouse is released so the slider's own drag cannot override it
local resetLock = {}
local function sliderReset(id, v, default)
  if resetLock[id] then
    if ImGui.IsMouseDown(ctx, 0) then return default end
    resetLock[id] = nil
  end
  if ImGui.IsItemHovered(ctx) and ImGui.IsMouseDoubleClicked(ctx, 0) then
    resetLock[id] = true
    return default
  end
  return v
end

local function sliderInt(label, v, lo, hi, width, default)
  ImGui.SetNextItemWidth(ctx, width)
  local ch, nv = ImGui.SliderInt(ctx, label, v, lo, hi)
  if ch then v = nv else v = wheelStep(v, lo, hi, 1) end
  return sliderReset(label, v, default)
end

-- tooltip for the previous item (with a short delay so it does not flash)
local function tip(text)
  local fl = r.ImGui_HoveredFlags_DelayNormal and r.ImGui_HoveredFlags_DelayNormal() or 0
  if ImGui.IsItemHovered(ctx, fl) then ImGui.SetTooltip(ctx, text) end
end

local function checkbox(label, v)
  local _, nv = ImGui.Checkbox(ctx, label, v)
  return nv
end

local function dimText(s)
  ImGui.PushStyleColor(ctx, ImGui.Col_Text(), COL.dim)
  ImGui.TextWrapped(ctx, s)
  ImGui.PopStyleColor(ctx)
end

local function noteName(p)
  local names = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
  return names[(p % 12) + 1] .. tostring(p // 12 - 1)
end

local function stageString(stage)
  local s = {}
  for j = 1, #stage do
    local v = stage[j]
    s[j] = (v == 0) and "." or (v <= 9 and tostring(v) or "#")
  end
  return table.concat(s)
end

-- All stages at once, as a compact matrix: one thin row per stage, one cell per
-- step. With a curve, cell brightness follows it (brighter = louder); without
-- one, later stages are simply dimmer. Row height shrinks with the stage count,
-- so the window never grows. Click a row to use that stage.
local function stageMatrix(id, stages, sel, width, maxH, curve)
  local count = #stages
  sel = clamp(sel or 0, 0, count - 1)
  local n = #stages[1]
  local last = stages[count]
  local wmax = 1
  for i = 1, #last do if last[i] > wmax then wmax = last[i] end end
  local labelW = 22
  local rowH = clamp(floor(maxH / count), 5, 18)
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  ImGui.InvisibleButton(ctx, "##stm" .. id, width, count * rowH)
  local hovered = ImGui.IsItemHovered(ctx)
  local _, my = ImGui.GetMousePos(ctx)
  local dl = ImGui.GetWindowDrawList(ctx)
  local gx, cellW = x0 + labelW, (width - labelW) / n
  local hoverRow = hovered and clamp(floor((my - y0) / rowH), 0, count - 1) or nil
  local labelEvery = max(1, ceil(12 / rowH))
  local newSel = sel
  for idx = 1, count do
    local y = y0 + (idx - 1) * rowH
    local stage = stages[idx]
    if idx - 1 == sel then
      ImGui.DrawList_AddRectFilled(dl, x0, y, x0 + width, y + rowH, COL.blueDim)
    elseif hoverRow == idx - 1 then
      ImGui.DrawList_AddRectFilled(dl, x0, y, x0 + width, y + rowH, COL.grid)
    end
    if (idx - 1) % labelEvery == 0 then
      ImGui.DrawList_AddText(dl, x0 + 3, y + (rowH - 13) / 2, (idx - 1 == sel) and COL.text or COL.dim, tostring(idx - 1))
    end
    for j = 1, n do
      local v = stage[j]
      local x = gx + (j - 1) * cellW
      local col = COL.grid
      if v > 0 then
        local t = (wmax > 1) and (v - 1) / (wmax - 1) or 0
        local lvl = curve and curveEval(curve, t) or (1 - 0.5 * t)
        local a = clamp(floor(70 + 185 * lvl), 0, 255)
        col = (COL.blue & 0xFFFFFF00) | a
      end
      ImGui.DrawList_AddRectFilled(dl, x + 0.5, y + 1, x + max(cellW - 0.5, 1.5), y + rowH - 1, col)
    end
    if idx - 1 == sel then ImGui.DrawList_AddRect(dl, x0, y, x0 + width, y + rowH, COL.orange) end
  end
  if hoverRow then
    ImGui.SetTooltip(ctx, ("Stage %d - click to use it"):format(hoverRow))
    if ImGui.IsMouseClicked(ctx, 0) then newSel = hoverRow end
  end
  ImGui.TextColored(ctx, COL.dim, ("Stage %d in use   (%s)"):format(newSel,
    curve and "brighter = louder" or "dimmer = inserted later"))
  return newSel
end

local function gridIdx(name)
  for i, a in ipairs(GRID_ALGOS) do if a == name then return i - 1 end end
  return 1
end

local function polar(cx, cy, sc, frac, rad)
  local a = frac * 2 * pi - pi / 2
  return cx + rad * sc * cos(a), cy + rad * sc * sin(a)
end

local function drawArc(dl, cx, cy, sc, fs, fe, rad, col, th)
  local sweep = fe - fs
  if sweep <= 0 then sweep = sweep + 1 end
  if sweep < 1e-9 then sweep = 1 end
  local segs = max(2, ceil(sweep * 96))
  local px, py = polar(cx, cy, sc, fs, rad)
  for i = 1, segs do
    local qx, qy = polar(cx, cy, sc, fs + sweep * i / segs, rad)
    ImGui.DrawList_AddLine(dl, px, py, qx, qy, col, th)
    px, py = qx, qy
  end
end

---------------------------------------------------------------------------
-- Tuplet editor: open / close / click handling
---------------------------------------------------------------------------
local TUPLET_HINT = "Click two points on the circle to add a tuplet. Click an arc or its number to edit it."
local function setHint(msg) S.hint = msg or "" end

local function openEditEditor(uid, path)
  local sp = spanByUid(uid)
  if not sp or not resolveNode(sp, path) then return end
  arm = nil
  ED = { uid = uid, path = path, snapshot = cloneSpan(sp), isNew = false }
end

local function openNewRootEditor(startStep, endStep)
  local sp = newSpan(startStep, endStep, 3)
  S.tuplets[#S.tuplets + 1] = sp
  arm = nil
  ED = { uid = sp.uid, path = {}, removeOnCancel = true }
end

local function openNewNestedEditor(uid, parentPath, slot, slotSpan)
  local sp = spanByUid(uid)
  local parent = sp and resolveNode(sp, parentPath)
  if not parent then return end
  local snap = cloneSpan(sp)
  parent.children[slot] = newNode(3)
  parent.childSpan[slot] = slotSpan
  local path = copy(parentPath)
  path[#path + 1] = slot
  arm = nil
  ED = { uid = uid, path = path, snapshot = snap, isNew = true }
end

local function cancelEditor()
  if not ED then return end
  if ED.removeOnCancel then
    for i, sp in ipairs(S.tuplets) do
      if sp.uid == ED.uid then table.remove(S.tuplets, i); break end
    end
  elseif ED.snapshot then
    for i, sp in ipairs(S.tuplets) do
      if sp.uid == ED.uid then S.tuplets[i] = ED.snapshot; break end
    end
  end
  ED = nil
end

local function removeEditorTarget()
  if not ED then return end
  if #ED.path == 0 then
    for i, sp in ipairs(S.tuplets) do
      if sp.uid == ED.uid then table.remove(S.tuplets, i); break end
    end
  else
    local sp = spanByUid(ED.uid)
    local parentPath = copy(ED.path)
    local slot = table.remove(parentPath)
    local parent = sp and resolveNode(sp, parentPath)
    if parent then parent.children[slot] = nil; parent.childSpan[slot] = 1 end
  end
  ED = nil
end

local function onBaseStepClick(step)
  local n = M.n
  if not arm then
    if findTupletAtStep(step, n) then
      return setHint("That step is already inside a tuplet - click its arc to edit it.")
    end
    arm = { kind = "base", step = step }
    return setHint("Now click a second step to complete the span (Esc cancels).")
  end
  if arm.kind ~= "base" then
    arm = { kind = "base", step = step }
    return setHint("Selection must stay on one ring - restarted here. Click a second step.")
  end
  if arm.step == step then
    arm = nil
    return setHint("")
  end
  local a, b = arm.step, step
  arm = nil
  for k = 0, spanLenSteps(a, b, n) - 1 do
    if findTupletAtStep((a + k) % n, n) then
      return setHint("That range overlaps an existing tuplet.")
    end
  end
  setHint("")
  openNewRootEditor(a, b)
end

-- bnd = 0-based boundary index on the node's arc (0..division)
local function onNodeSlotClick(uid, path, bnd)
  local sp = spanByUid(uid)
  local nd = sp and resolveNode(sp, path)
  if not nd then return end
  if bnd < nd.division and isShadow(nd, bnd + 1) then return end

  if arm and arm.kind == "node" and arm.uid == uid and pathEq(arm.path, path) then
    if arm.slot == bnd then
      arm = nil
      return setHint("")
    end
    local a, b = min(arm.slot, bnd), max(arm.slot, bnd)
    arm = nil
    for s = a, b - 1 do
      if isShadow(nd, s + 1) then return setHint("That range overlaps an existing nested tuplet.") end
    end
    if nd.children[a + 1] and (nd.childSpan[a + 1] or 1) == (b - a) then
      local p = copy(path); p[#p + 1] = a + 1
      return openEditEditor(uid, p)
    end
    for s = a, b - 1 do
      if nd.children[s + 1] then return setHint("That range overlaps an existing nested tuplet.") end
    end
    setHint("")
    return openNewNestedEditor(uid, path, a + 1, b - a)
  end

  local switched = arm ~= nil
  arm = { kind = "node", uid = uid, path = copy(path), slot = bnd }
  setHint(switched and "Selection must stay on one arc - restarted here. Click another boundary point on this arc."
                    or "Now click another boundary point on the same arc to nest that range (Esc cancels).")
end

---------------------------------------------------------------------------
-- Circle preview with tuplet interaction (always active)
---------------------------------------------------------------------------
local VIEW, R_DOTS, R_TUP_BASE, R_TUP_STEP = 600, 168, 212, 18

local function drawCircle(size)
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  ImGui.InvisibleButton(ctx, "##circle", size, size)
  if not M then return end
  local hovered = ImGui.IsItemHovered(ctx)
  local mx, my = ImGui.GetMousePos(ctx)
  local clicked = hovered and ImGui.IsMouseClicked(ctx, 0)
  local dl = ImGui.GetWindowDrawList(ctx)
  local sc = size / VIEW
  local cx, cy = x0 + size / 2, y0 + size / 2
  local n = M.n
  local targets = {}

  local function pxy(frac, rad) return polar(cx, cy, sc, frac, rad) end
  local function line(f1, r1, f2, r2, col, th)
    local ax, ay = pxy(f1, r1)
    local bx, by = pxy(f2, r2)
    ImGui.DrawList_AddLine(dl, ax, ay, bx, by, col, th)
  end
  local function arc(fs, fe, rad, col, th) drawArc(dl, cx, cy, sc, fs, fe, rad, col, th) end

  local function hitPoint(kind, pri, x, y, rad, data)
    if not hovered then return end
    local d = sqrt((mx - x) ^ 2 + (my - y) ^ 2)
    if d <= rad then
      data.kind, data.pri, data.d, data.x, data.y, data.rad = kind, pri, d, x, y, rad
      targets[#targets + 1] = data
    end
  end
  local function hitArc(fs, fe, rad, data)
    if not hovered then return end
    local dx, dy = mx - cx, my - cy
    local dist = sqrt(dx * dx + dy * dy)
    local off = abs(dist - rad * sc)
    if off > max(6, 7 * sc) then return end
    local f = (atan2(dy, dx) + pi / 2) / (2 * pi) % 1
    local width = fe - fs
    if width < 1 - 1e-9 and (f - fs) % 1 > width then return end
    data.kind, data.pri, data.d = "arc", 3, off
    targets[#targets + 1] = data
  end

  local restR, onR = max(2.5, 5 * sc), max(4, 8 * sc)

  ImGui.DrawList_AddCircle(dl, cx, cy, R_DOTS * sc, COL.border, 96, 1.0)

  local onset = {}
  for i = 0, n - 1 do if (M.pattern[i + 1] or 0) > 0 then onset[#onset + 1] = i end end
  for idx = 1, #onset do
    local nxt = onset[(idx % #onset) + 1]
    if #onset > 1 then line(onset[idx] / n, R_DOTS, nxt / n, R_DOTS, COL.poly, 1.25) end
    line(0, 0, onset[idx] / n, R_DOTS, COL.blueDim, 1.0)
  end

  for i = 0, n - 1 do
    local isOn = (M.pattern[i + 1] or 0) > 0
    local silenced = isOn and stepOverridden(S.tuplets, i, n)
    local px, py = pxy(i / n, R_DOTS)
    local rad = (isOn and not silenced) and onR or restR
    if isOn and not silenced and M.weights and M.weightMax and M.weightMax > 1 then
      local w = M.weights[i + 1]
      if w and w > 0 then rad = onR + ((M.weightMax - w) / (M.weightMax - 1)) * 4 * sc end
    end
    local armed = arm and arm.kind == "base" and arm.step == i
    ImGui.DrawList_AddCircleFilled(dl, px, py, rad, armed and COL.orange or
      ((isOn and not silenced) and COL.blue or COL.borderStrong))
    if silenced then ImGui.DrawList_AddCircle(dl, px, py, rad + 1, COL.blueDim, 12, 1.5) end
    if n <= 32 then
      local lx, ly = pxy(i / n, R_DOTS + 24)
      ImGui.DrawList_AddText(dl, lx - 4, ly - 6, COL.dim, tostring(i))
    end
    hitPoint("step", 1, px, py, rad + 6, { step = i })
  end

  local function drawNode(nd, fs, fe, depth, uid, path)
    local rad = R_TUP_BASE + depth * R_TUP_STEP
    local width = fe - fs
    arc(fs, fe, rad, COL.orange, 2.0)
    local lx, ly = pxy(fs + width / 2, rad + 14)
    ImGui.DrawList_AddText(dl, lx - 4, ly - 6, depth > 0 and COL.orangeLight or COL.orange, tostring(nd.division))
    local geo = { uid = uid, path = path, fs = fs, fe = fe, arad = rad }
    hitPoint("label", 2, lx, ly, max(9, 10 * sc), { uid = uid, path = path, fs = fs, fe = fe, arad = rad })
    hitArc(fs, fe, rad, geo)

    for i = 0, nd.division do
      local shadow = i < nd.division and isShadow(nd, i + 1)
      local child = i < nd.division and nd.children[i + 1]
      if not shadow and not child then
        local on = i < nd.division and (nd.pattern[i + 1] or 0) > 0
        local px, py = pxy(fs + (i / nd.division) * width, rad)
        local rr = on and ((depth > 0) and 5 or 6) or ((depth > 0) and 3.5 or 4)
        rr = max(2.5, rr * max(sc * 1.4, 0.7))
        local armed = arm and arm.kind == "node" and arm.uid == uid and pathEq(arm.path, path) and arm.slot == i
        ImGui.DrawList_AddCircleFilled(dl, px, py, rr,
          armed and COL.orange or (on and (depth > 0 and COL.blueLight or COL.blue) or COL.borderStrong))
        hitPoint("slot", 1, px, py, rr + 5, { uid = uid, path = path, bnd = i })
      end
      if child then
        local span = nd.childSpan[i + 1] or 1
        local cp = copy(path); cp[#cp + 1] = i + 1
        drawNode(child, fs + (i / nd.division) * width, fs + ((i + span) / nd.division) * width, depth + 1, uid, cp)
      end
    end
  end
  for _, sp in ipairs(S.tuplets) do
    local fs = sp.startStep / n
    drawNode(sp.root, fs, fs + spanLenSteps(sp.startStep, sp.endStep, n) / n, 0, sp.uid, {})
  end

  local tx, ty = pxy(0, 0)
  ImGui.DrawList_AddText(dl, tx - 22, ty - 6, COL.dim, tostring(M.n) .. " steps")

  local best
  for _, t in ipairs(targets) do
    if not best or t.pri < best.pri or (t.pri == best.pri and t.d < best.d) then best = t end
  end
  if best then
    if best.kind == "step" or best.kind == "slot" then
      ImGui.DrawList_AddCircle(dl, best.x, best.y, best.rad - 1, COL.text, 24, 1.5)
      ImGui.SetTooltip(ctx, best.kind == "step" and "Click to start / finish a tuplet span" or "Click to pick a boundary point")
    else
      arc(best.fs, best.fe, best.arad, COL.orangeLight, 3.5)
      ImGui.SetTooltip(ctx, "Click to edit this tuplet")
    end
    if clicked then
      if best.kind == "step" then onBaseStepClick(best.step)
      elseif best.kind == "slot" then onNodeSlotClick(best.uid, best.path, best.bnd)
      else openEditEditor(best.uid, best.path) end
    end
  end
end

---------------------------------------------------------------------------
-- Pattern tabs
---------------------------------------------------------------------------
local function transformControls(p, id, withMode)
  if withMode then
    p.mode = intInput("Mode##mode" .. id, p.mode, -128, 128, 90)
    tip("Musical mode: rotates the pattern's interval structure.")
    ImGui.SameLine(ctx)
  end
  p.rot = intInput("Rotation##rot" .. id, p.rot, -128, 128, 90)
  tip("Shifts the whole pattern by this many steps.")
  p.comp = checkbox("Complement##comp" .. id, p.comp)
  tip("Swaps onsets and rests.")
  ImGui.SameLine(ctx)
  p.rev = checkbox("Reverse##rev" .. id, p.rev)
  tip("Plays the pattern backwards.")
end

-- Grid settings: used by the Grid tab (note pattern), the Dynamics tab and the
-- Automation tab (independent grids). id keeps the widget ids apart; compact = narrower.
local function drawGridParams(g, id, stages, curve, fw, compact, mw, mh)
  ImGui.SetNextItemWidth(ctx, 150)
  local ch, idx = ImGui.Combo(ctx, "Base algorithm##gb" .. id, g.algo - 1, GRID_ITEMS)
  if ch then g.algo = idx + 1 end
  local gt = GRID_ALGOS[g.algo]
  local useK = gt == "euclid" or gt == "clough" or gt == "deep"
  g.n = intInput("Steps (n)##gn" .. id, g.n, 1, 128, fw)
  tip("Number of steps in the cycle.")
  if useK then
    g.k = min(g.k, g.n)
    ImGui.SameLine(ctx)
    g.k = intInput("Onsets (k)##gk" .. id, g.k, 1, min(128, g.n), fw)
    tip("Number of onsets (never more than the steps).")
  end
  if gt == "deep" or gt == "tihai" then
    if not compact then ImGui.SameLine(ctx) end
    g.m = intInput("m##gm" .. id, g.m, 1, 128, fw)
    tip("Multiplicity (Deep Rhythm) / modularity (Tihai).")
  end
  ImGui.SetNextItemWidth(ctx, compact and 110 or 150)
  local c2, txt = ImGui.InputText(ctx, "Grouping##gg" .. id, g.group)
  if c2 then g.group = txt end
  tip("Grouping vector, e.g. 3, 2 - comma separated, values above 0.")
  if gt == "subdiv" then
    if not compact then ImGui.SameLine(ctx) end
    g.irr = intInput("Irregularity##gi" .. id, g.irr, 0, 64, fw)
    tip("Position of the irregular group.")
  end
  g.left = checkbox("Left##gl" .. id, g.left)
  tip("Insert new stage onsets at the left of each gap instead of the right.")
  if gt == "tihai" then ImGui.SameLine(ctx); g.pseudo = checkbox("Pseudo-tihai##gp" .. id, g.pseudo) end
  ImGui.Separator(ctx)
  g.mode = intInput("Mode##gmode" .. id, g.mode, -128, 128, fw); tip("Musical mode of the base pattern.")
  ImGui.SameLine(ctx)
  g.rot = intInput("Rotation##grot" .. id, g.rot, -128, 128, fw); tip("Shifts the base pattern by this many steps.")
  g.comp = checkbox("Complement##gcomp" .. id, g.comp); ImGui.SameLine(ctx)
  g.rev = checkbox("Reverse##grev" .. id, g.rev)
  if stages then
    ImGui.Separator(ctx)
    ImGui.Text(ctx, "Stages - click a row to use it")
    g.selected = stageMatrix(id .. "st", stages, g.selected, mw, mh, curve)
  end
end

local function drawAlgoTab(i)
  local name = TAB_NAMES[i]
  local p = S[name]
  if i == 5 then
    local aw = ImGui.GetContentRegionAvail(ctx)
    drawGridParams(S.grid, "g", (M and M.stages and S.algo == 5) and M.stages or nil, nil,
                   90, false, clamp((aw or 400) - 6, 200, 560), 200)
  else
    p.n = intInput("Steps (n)##n" .. name, p.n, 1, 128, 90)
    tip("Number of steps in the cycle.")
    if name ~= "tihai" then
      p.k = min(p.k, p.n)
      ImGui.SameLine(ctx)
      p.k = intInput("Onsets (k)##k" .. name, p.k, 1, min(128, p.n), 90)
      tip("Number of onsets (never more than the steps).")
    end
    if name == "deep" or name == "tihai" then
      ImGui.SameLine(ctx)
      p.m = intInput((name == "deep" and "Multiplicity (m)" or "Modularity (m)") .. "##m" .. name, p.m, 1, 128, 90)
    end
    if name == "tihai" then p.pseudo = checkbox("Pseudo-tihai##ps", p.pseudo) end
    ImGui.Separator(ctx)
    transformControls(p, name, name ~= "tihai")
  end
end

---------------------------------------------------------------------------
-- Tuplet editor window
---------------------------------------------------------------------------
local function drawPreviewRing(dl, cx, cy, sc, nd, depth)
  local rad = 24 + depth * 16
  ImGui.DrawList_AddCircle(dl, cx, cy, rad * sc, COL.border, 64, 1.0)
  for i = 1, nd.division do
    if not isShadow(nd, i) then
      local span = nd.childSpan[i] or 1
      local ss, se = (i - 1) / nd.division, (i - 1 + span) / nd.division
      local ax, ay = polar(cx, cy, sc, ss, rad - 4)
      local bx, by = polar(cx, cy, sc, ss, rad + 4)
      ImGui.DrawList_AddLine(dl, ax, ay, bx, by, COL.borderStrong, 1.0)
      local child = nd.children[i]
      if child then
        drawArc(dl, cx, cy, sc, ss, se, rad, COL.orange, 2.0)
        drawPreviewRing(dl, cx, cy, sc, child, depth + 1)
      else
        local on = (nd.pattern[i] or 0) > 0
        local px, py = polar(cx, cy, sc, (ss + se) / 2, rad)
        ImGui.DrawList_AddCircleFilled(dl, px, py, max(2.5, (on and 4 or 3) * sc), on and COL.blue or COL.borderStrong)
      end
    end
  end
  if depth == 0 then ImGui.DrawList_AddText(dl, cx - 6, cy - 6, COL.dim, tostring(nd.division)) end
end

local function drawPreview(nd, size)
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  ImGui.Dummy(ctx, size, size)
  local dl = ImGui.GetWindowDrawList(ctx)
  drawPreviewRing(dl, x0 + size / 2, y0 + size / 2, size / 160, nd, 0)
end

local function drawNodeParams(nd, id)
  local cur = 0
  for i, a in ipairs(ALGOS) do if a == nd.algo then cur = i - 1 end end
  ImGui.SetNextItemWidth(ctx, 160)
  local c2, idx = ImGui.Combo(ctx, "Pattern##alg" .. id, cur, ALGO_ITEMS)
  if c2 then nd.algo = ALGOS[idx + 1] end

  local p, a = nd.params, nd.algo
  if a == "fill" then return end
  local ga = a
  if a == "grid" then
    ImGui.SetNextItemWidth(ctx, 160)
    local cg, gi = ImGui.Combo(ctx, "Base algorithm##gb" .. id, gridIdx(p.gridAlgo), GRID_ITEMS)
    if cg then p.gridAlgo = GRID_ALGOS[gi + 1] end
    ga = p.gridAlgo
  end
  local useK = ga == "euclid" or ga == "clough" or ga == "deep"
  local useM = ga == "deep" or ga == "tihai"
  if useK then p.k = intInput("Onsets (k)##k" .. id, p.k, 1, 64) end
  if useM then
    if useK then ImGui.SameLine(ctx) end
    p.m = intInput("m##m" .. id, p.m, 1, 64)
  end
  if a == "grid" then
    ImGui.SetNextItemWidth(ctx, 160)
    local c3, txt = ImGui.InputText(ctx, "Grouping vector##g" .. id, p.group)
    if c3 then p.group = txt end
    if ga == "subdiv" then p.irregularity = intInput("Irregularity##irr" .. id, floor(tonumber(p.irregularity) or 0), 0, 64) end
    p.left = checkbox("Left##l" .. id, p.left)
    if nd.stages then
      p.stage = stageMatrix("tst" .. id, nd.stages, p.stage, 280, 150)
    end
  end
  if a ~= "tihai" then p.mode = intInput("Mode##mo" .. id, p.mode, -64, 64); ImGui.SameLine(ctx) end
  p.rotation = intInput("Rotation##ro" .. id, p.rotation, -64, 64)
  p.complement = checkbox("Complement##co" .. id, p.complement); ImGui.SameLine(ctx)
  p.reverse = checkbox("Reverse##re" .. id, p.reverse)
  if ga == "tihai" then ImGui.SameLine(ctx); p.pseudo = checkbox("Pseudo##ps" .. id, p.pseudo) end
  if nd.err then ImGui.TextColored(ctx, COL.red, nd.err) end
end

local function drawEditor()
  if not ED then return end
  local sp = spanByUid(ED.uid)
  local nd = sp and resolveNode(sp, ED.path)
  if not nd then ED = nil; return end

  local isRoot = #ED.path == 0
  local title = (ED.isNew or ED.removeOnCancel) and (isRoot and "New tuplet" or "New nested tuplet")
                or (isRoot and "Edit tuplet" or "Edit nested tuplet")
  ImGui.SetNextWindowPos(ctx, S.edPos.x, S.edPos.y, ImGui.Cond_Appearing())
  local visible, open = ImGui.Begin(ctx, title .. "###tupleteditor", true, ImGui.WindowFlags_AlwaysAutoResize())
  local act
  if visible then
    local id = "ed"
    if not isRoot and ImGui.SmallButton(ctx, "< Parent tuplet##par") then act = { "parent" } end
    drawPreview(nd, 150)
    local v, ch = intInput("Divide into##div" .. id, nd.division, 2, 64)
    if ch then nodeSetDivision(nd, v) end
    if isRoot then
      ImGui.TextColored(ctx, COL.dim, ("Steps %d > %d (%d base steps)"):format(
        sp.startStep, sp.endStep, spanLenSteps(sp.startStep, sp.endStep, M and M.n or 16)))
      sp.swing = sliderInt("Swing##sw" .. id, sp.swing, 0, 100, 200, 0)
      sp.override = checkbox("Override base onsets##ov" .. id, sp.override)
    else
      local pp = copy(ED.path)
      local slot = table.remove(pp)
      local parent = resolveNode(sp, pp)
      ImGui.TextColored(ctx, COL.dim, ("Nested: covers %d slot(s) of the parent"):format(
        parent and parent.childSpan[slot] or 1))
    end
    ImGui.Separator(ctx)
    drawNodeParams(nd, id)

    local hasChild = false
    for i = 1, nd.division do if nd.children[i] then hasChild = true end end
    if hasChild then
      ImGui.Separator(ctx)
      for i = 1, nd.division do
        local c = nd.children[i]
        if c then
          ImGui.Text(ctx, ("Nested: slot %d (+%d), %d parts"):format(i, nd.childSpan[i] or 1, c.division))
          ImGui.SameLine(ctx)
          if ImGui.SmallButton(ctx, "Edit##ne" .. i) then act = { "open", i } end
          ImGui.SameLine(ctx)
          if ImGui.SmallButton(ctx, "Remove##nr" .. i) then nd.children[i] = nil; nd.childSpan[i] = 1 end
        end
      end
    end

    local u = nd.ui
    if ImGui.TreeNode(ctx, "Nest by numbers##nest" .. id) then
      u.slot = intInput("First slot##us" .. id, u.slot, 1, nd.division, 90)
      u.span = intInput("Slots covered##usp" .. id, u.span, 1, nd.division, 90)
      if ImGui.Button(ctx, "Add nested tuplet##an" .. id) then
        local a1, b1 = u.slot, u.slot + u.span - 1
        local okRange = b1 <= nd.division
        if okRange then
          for s = a1, b1 do if nd.children[s] or isShadow(nd, s) then okRange = false end end
        end
        if okRange then act = { "nest", a1, u.span } else u.msg = "Out of bounds or overlaps another nested tuplet." end
      end
      if u.msg ~= "" then ImGui.TextColored(ctx, COL.red, u.msg) end
      ImGui.TreePop(ctx)
    end

    ImGui.Separator(ctx)
    if ImGui.Button(ctx, "Cancel##tcancel") then act = { "cancel" } end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, "Done##tdone") then act = { "done" } end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, "Remove##tremove") then act = { "remove" } end
    ImGui.End(ctx)
  end

  if act then
    local kind = act[1]
    if kind == "cancel" then cancelEditor()
    elseif kind == "done" then ED = nil
    elseif kind == "remove" then removeEditorTarget()
    elseif kind == "open" then
      local p = copy(ED.path); p[#p + 1] = act[2]
      openEditEditor(ED.uid, p)
    elseif kind == "nest" then
      nd.ui.msg = ""
      openNewNestedEditor(ED.uid, ED.path, act[2], act[3])
    elseif kind == "parent" then
      local p = copy(ED.path); p[#p] = nil
      openEditEditor(ED.uid, p)
    end
  elseif not open then
    ED = nil
  end
end

---------------------------------------------------------------------------
-- Left column: circle, hint, swing, tuplet list
---------------------------------------------------------------------------
local forceTab = nil   -- tab to select on the next frame (used to restore the last generator)

-- separator limited to the left column width (ImGui.Separator runs to the window edge)
local function sepW(w)
  local x, y = ImGui.GetCursorScreenPos(ctx)
  ImGui.DrawList_AddLine(ImGui.GetWindowDrawList(ctx), x, y + 3, x + w, y + 3, COL.borderStrong, 1)
  ImGui.Dummy(ctx, w, 7)
end

local function drawTupletList(w)
  local n = M and M.n or 16
  S.swing = sliderInt("Swing##swing", S.swing, 0, 100, max(80, w - 70), DEF.swing)
  tip("Global swing: delays every second onset of the base pattern. Tuplets have their own swing in their editor.")
  sepW(w)
  ImGui.Text(ctx, "Tuplets")
  if #S.tuplets > 0 then
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, "Clear all##clrtup") then S.tuplets, arm, ED = {}, nil, nil; setHint("") end
  end

  local editUid, removeIdx
  for si, sp in ipairs(S.tuplets) do
    ImGui.Text(ctx, ("Steps %d > %d,  %d slots"):format(sp.startStep, sp.endStep, sp.root.division))
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, "Edit##e" .. sp.uid) then editUid = sp.uid end
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, "Remove##r" .. sp.uid) then removeIdx = si end
  end
  if #S.tuplets == 0 then ImGui.TextColored(ctx, COL.dim, "None yet.") end
  if editUid then openEditEditor(editUid, {}) end
  if removeIdx then
    if ED and ED.uid == S.tuplets[removeIdx].uid then ED = nil end
    table.remove(S.tuplets, removeIdx)
  end

  if ImGui.TreeNode(ctx, "Add by step numbers") then
    local ns = S.newSpan
    ns.s = intInput("Start step##nss", ns.s, 0, n - 1, 90)
    ImGui.SameLine(ctx)
    ns.e = intInput("End step##nse", ns.e, 0, n - 1, 90)
    if ImGui.Button(ctx, "Add tuplet##numadd") then
      local clash = false
      for k = 0, spanLenSteps(ns.s, ns.e, n) - 1 do
        if findTupletAtStep((ns.s + k) % n, n) then clash = true end
      end
      if clash then ns.msg = "That range overlaps an existing tuplet."
      else ns.msg = ""; openNewRootEditor(ns.s, ns.e) end
    end
    if ns.msg ~= "" then ImGui.TextColored(ctx, COL.red, ns.msg) end
    ImGui.TreePop(ctx)
  end
end

local function drawLeftColumn(w, availH)
  drawCircle(clamp(min(w, availH - 260), 220, 460))
  ImGui.PushTextWrapPos(ctx, ImGui.GetCursorPosX(ctx) + w)
  if M then
    local events = buildTimeline(M, S.tuplets, S.swing)
    ImGui.TextColored(ctx, COL.dim, ("%s  |  %d steps  |  %d notes per cycle"):format(
      S.algo == 5 and "Grid" or TAB_LABELS[S.algo], M.n, #events))
  end
  if S.err then ImGui.TextColored(ctx, COL.red, S.err) end
  ImGui.PushStyleColor(ctx, ImGui.Col_Text(), arm and COL.orangeLight or COL.dim)
  ImGui.Text(ctx, S.hint ~= "" and S.hint or TUPLET_HINT)
  ImGui.PopStyleColor(ctx)
  ImGui.PopTextWrapPos(ctx)
  sepW(w)
  drawTupletList(w)
end

---------------------------------------------------------------------------
-- Dynamics tab, automation tab: curve editor + independent grids
---------------------------------------------------------------------------
local curveDrag = nil   -- index of the curve point being dragged

-- model = the grid result (DM / AM) whose stage weights are marked on the curve
local function drawCurveEditor(cv, w, h, id, model)
  local P = cv.points
  local function flip(y) return cv.invert and 1 - y or y end   -- stored <-> displayed height
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  ImGui.InvisibleButton(ctx, "##curveed" .. id, w, h)
  local hovered = ImGui.IsItemHovered(ctx)
  local dl = ImGui.GetWindowDrawList(ctx)
  local mx, my = ImGui.GetMousePos(ctx)
  local pad = 10
  local gx, gy, gw, gh = x0 + pad, y0 + pad, w - 2 * pad, h - 2 * pad
  local function sx(x) return gx + x * gw end
  local function sy(y) return gy + (1 - y) * gh end
  local function near(pt) return (mx - sx(pt[1])) ^ 2 + (my - sy(flip(pt[2]))) ^ 2 <= 100 end

  if hovered and ImGui.IsMouseClicked(ctx, 0) then
    local hit
    for i, pt in ipairs(P) do if near(pt) then hit = i; break end end
    if not hit then
      local nx = clamp((mx - gx) / gw, 0.01, 0.99)
      local ny = clamp(1 - (my - gy) / gh, 0, 1)
      local at = #P + 1
      for i, pt in ipairs(P) do if pt[1] > nx then at = i; break end end
      at = max(2, min(at, #P))
      table.insert(P, at, { nx, flip(ny) })
      hit = at
    end
    curveDrag = hit
  end
  if hovered and ImGui.IsMouseClicked(ctx, 1) then
    for i = 2, #P - 1 do
      if near(P[i]) then table.remove(P, i); curveDrag = nil; break end
    end
  end
  if curveDrag then
    local pt = P[curveDrag]
    if pt and ImGui.IsMouseDown(ctx, 0) then
      pt[2] = flip(clamp(1 - (my - gy) / gh, 0, 1))
      if curveDrag > 1 and curveDrag < #P then
        pt[1] = clamp((mx - gx) / gw, P[curveDrag - 1][1] + 0.005, P[curveDrag + 1][1] - 0.005)
      end
    else
      curveDrag = nil
    end
  end

  ImGui.DrawList_AddRectFilled(dl, x0, y0, x0 + w, y0 + h, COL.bg, 4)
  ImGui.DrawList_AddRect(dl, x0, y0, x0 + w, y0 + h, COL.border, 4)
  for i = 0, 4 do
    local f = i / 4
    ImGui.DrawList_AddLine(dl, sx(f), gy, sx(f), gy + gh, COL.grid, 1)
    ImGui.DrawList_AddLine(dl, gx, sy(f), gx + gw, sy(f), COL.grid, 1)
  end
  if model and model.weightMax and model.weightMax > 1 and model.weightMax <= 24 then
    local wm = model.weightMax
    for wgt = 1, wm do
      local t = (wgt - 1) / (wm - 1)
      ImGui.DrawList_AddLine(dl, sx(t), gy, sx(t), gy + gh, COL.blueDim, 1)
      ImGui.DrawList_AddCircleFilled(dl, sx(t), sy(curveEval(cv, t)), 3, COL.orange)
    end
  end
  local segs = 96
  local lx, ly = sx(0), sy(curveEval(cv, 0))
  for i = 1, segs do
    local t = i / segs
    local qx, qy = sx(t), sy(curveEval(cv, t))
    ImGui.DrawList_AddLine(dl, lx, ly, qx, qy, COL.blue, 2)
    lx, ly = qx, qy
  end
  for i, pt in ipairs(P) do
    ImGui.DrawList_AddCircleFilled(dl, sx(pt[1]), sy(flip(pt[2])), 5, (i == curveDrag) and COL.orange or COL.blueLight)
    ImGui.DrawList_AddCircle(dl, sx(pt[1]), sy(flip(pt[2])), 5, COL.text, 12, 1)
  end
  if hovered then
    ImGui.SetTooltip(ctx, "Click: add a point.  Drag: move it.  Right-click a point: remove it.\n"
      .. "Left = base onsets, right = last stage.  Up = full level.")
  end
end

local CC_NAMES = { [1] = "Modulation", [2] = "Breath", [7] = "Volume", [10] = "Pan", [11] = "Expression",
                   [64] = "Sustain", [71] = "Resonance", [74] = "Cutoff" }

local function assignLastTouched()
  local ok, tn, fx, par = r.GetLastTouchedFX()
  if not ok then return setStatus("Touch a plugin parameter first, then press this button.", true) end
  tn = floor(tn)
  if (tn >> 16) & 0xFFFF ~= 0 then return setStatus("Take FX are not supported - use a track FX parameter.", true) end
  if fx >= 0x1000000 then return setStatus("Input/monitoring FX parameters are not supported.", true) end
  local idx = tn & 0xFFFF
  local track = (idx == 0) and r.GetMasterTrack(0) or r.GetTrack(0, idx - 1)
  if not track then return setStatus("Could not find the track of that parameter.", true) end
  local env = r.GetFXEnvelope(track, fx, par, true)
  if not env then return setStatus("Could not create an envelope for that parameter.", true) end
  local _, fxName = r.TrackFX_GetFXName(track, fx, "")
  local _, pName = r.TrackFX_GetParamName(track, fx, par, "")
  local label = tostring(fxName or "FX") .. " : " .. tostring(pName or "param")
  local a = S.out.auto
  a.env, a.envName, a.follow = env, label, false
  showEnvelope(env)
  setStatus("Automation target: " .. label, false)
end

-- curve editor + presets + smoothing, one block used by both curves
local function drawCurveBlock(cv, id, w, h, model)
  drawCurveEditor(cv, w, h, id, model)
  for i, pr in ipairs(CURVE_PRESETS) do
    if (i - 1) % 3 ~= 0 then ImGui.SameLine(ctx) end
    if ImGui.SmallButton(ctx, pr[1] .. "##cp" .. id .. i) then cv.points = presetPoints(i); curveDrag = nil end
  end
  cv.smooth = checkbox("Smooth between points##csm" .. id, cv.smooth)
  ImGui.SameLine(ctx)
  cv.invert = checkbox("Invert##cin" .. id, cv.invert)
  tip("Flips the current curve shape upside down.")
end

local function drawDynamicsTab()
  local o = S.out
  local d = o.dyn

  o.weights = checkbox("Dynamics scale note velocity##wt", o.weights)
  tip("Each note's velocity is the Velocity value times the curve at the dynamics grid stage under that note. "
    .. "Notes that land on a grid rest use the end of the curve.")
  ImGui.SameLine(ctx, 0, 16)
  ImGui.SetNextItemWidth(ctx, 140)
  local c3, st = ImGui.Combo(ctx, "Step##dstep", d.step, AUTOSTEP_ITEMS)
  if c3 then d.step = st end
  tip("Duration of one dynamics grid step. 'Same as notes' follows the Step in the top bar.")
  ImGui.Separator(ctx)

  -- independent grid (left)
  ImGui.BeginGroup(ctx)
  ImGui.Text(ctx, "Dynamics grid  (independent of the note pattern)")
  if DMerr then ImGui.TextColored(ctx, COL.red, tostring(DMerr)) end
  drawGridParams(d.grid, "dg", DM and DM.stages or nil, o.curve, 70, true, 300, 130)
  ImGui.EndGroup(ctx)

  -- curve (right)
  ImGui.SameLine(ctx, 0, 18)
  ImGui.BeginGroup(ctx)
  drawCurveBlock(o.curve, "vel", 290, 150, DM)
  if DM and DM.weightMax and DM.weightMax > 1 and DM.weightMax <= 16 then
    local parts = {}
    for w = 1, DM.weightMax do
      local y = curveEval(o.curve, (w - 1) / (DM.weightMax - 1))
      parts[#parts + 1] = ("w%d=%d"):format(w, clamp(floor(o.vel * y + 0.5), 1, 127))
    end
    dimText("Velocity per weight:  " .. table.concat(parts, "  "))
  end
  ImGui.EndGroup(ctx)
end

local function drawAutomationTab()
  local o = S.out
  local a = o.auto

  a.on = checkbox("Print automation##aon", a.on)
  tip("Writes an automation lane from the independent grid below - it works with any note generator.")
  ImGui.SameLine(ctx, 0, 16)
  ImGui.SetNextItemWidth(ctx, 230)
  local ch, di = ImGui.Combo(ctx, "Destination##adest", a.dest - 1, AUTO_ITEMS)
  if ch then a.dest = di + 1 end
  if a.dest == 1 then
    ImGui.SameLine(ctx, 0, 16)
    a.cc = intInput("CC number##acc", a.cc, 0, 127, 90)
    local nm = CC_NAMES[a.cc]
    if nm then ImGui.SameLine(ctx); ImGui.TextColored(ctx, COL.dim, nm) end
  elseif a.dest == 4 then
    a.follow = checkbox("Follow selected envelope##afol", a.follow)
    tip("Targets the envelope selected in the arrange view (the last one stays when you deselect). Untick to pin the current target.")
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, "Use last touched FX parameter##alt") then assignLastTouched() end
    tip("First touch any plugin parameter, then press this. The envelope is created for you and pinned.")
    ImGui.SameLine(ctx)
    local valid = a.env and r.ValidatePtr2(0, a.env, "TrackEnvelope*")
    if valid then ImGui.TextColored(ctx, COL.green, a.envName)
    else ImGui.TextColored(ctx, COL.red, a.follow and "No envelope selected - click an envelope lane." or "No envelope assigned yet.") end
    ImGui.SetNextItemWidth(ctx, 150)
    local c2, si = ImGui.Combo(ctx, "Point shape##ashape", a.shape - 1, SHAPE_ITEMS)
    if c2 then a.shape = si + 1 end
  end
  ImGui.Separator(ctx)

  -- independent grid (left)
  ImGui.BeginGroup(ctx)
  ImGui.Text(ctx, "Automation grid  (independent of the note pattern)")
  if AMerr then ImGui.TextColored(ctx, COL.red, tostring(AMerr)) end
  drawGridParams(a.grid, "ag", AM and AM.stages or nil, a.curve, 70, true, 300, 130)
  ImGui.EndGroup(ctx)

  -- timing, curve and range (right)
  ImGui.SameLine(ctx, 0, 18)
  ImGui.BeginGroup(ctx)
  ImGui.SetNextItemWidth(ctx, 140)
  local c3, st = ImGui.Combo(ctx, "Step##astep", a.step, AUTOSTEP_ITEMS)
  if c3 then a.step = st end
  tip("Duration of one automation grid step. 'Same as notes' follows the Step in the top bar.")
  drawCurveBlock(a.curve, "aut", 290, 130, AM)
  local nlo, nhi, dec, unit = autoRange()
  local fmt = "%." .. dec .. "f" .. unit
  local span = nhi - nlo
  local step = (dec == 0) and max(1, floor(span / 127 + 0.5)) or span / 100   -- mouse wheel step
  local function field(label, key, tipText)
    ImGui.SetNextItemWidth(ctx, 140)
    local cur = nlo + a[key] * span
    local ch, v = ImGui.SliderDouble(ctx, label, cur, nlo, nhi, fmt)
    if not ch then v = wheelStep(cur, nlo, nhi, step) end
    v = sliderReset(label, v, nlo + DEF.out.auto[key] * span)
    if v ~= cur then a[key] = (nhi > nlo) and clamp((v - nlo) / span, 0, 1) or 0 end
    tip(tipText .. "   Double-click: default.")
  end
  field("Min##amin", "vmin", "Lane value when the curve is 0, in the destination's own units. Set Min above Max to invert.")
  field("Max##amax", "vmax", "Lane value when the curve is 1, in the destination's own units.")
  ImGui.SetNextItemWidth(ctx, 140)
  local oc, ov
  if dec == 0 then
    local ispan = floor(span + 0.5)
    oc, ov = ImGui.SliderInt(ctx, "Offset##aoff", clamp(floor(a.offset), -ispan, ispan), -ispan, ispan, "%d")
    if not oc then ov, oc = wheelStep(floor(a.offset), -ispan, ispan, step) end
  else
    oc, ov = ImGui.SliderDouble(ctx, "Offset##aoff", clamp(a.offset, -span, span), -span, span, fmt)
    if not oc then ov, oc = wheelStep(a.offset, -span, span, step) end
  end
  a.offset = sliderReset("offset", ov, DEF.out.auto.offset)
  tip("Added to every value of the lane, in the destination's own units (negative lowers it). "
    .. "Results are clamped to the destination's range.   Double-click: back to 0.")
  a.clear = checkbox("Replace data in range##aclr", a.clear)
  tip("Remove existing events of that lane inside the written range first (always on in Live mode).")
  ImGui.EndGroup(ctx)
end

---------------------------------------------------------------------------
-- Output tab
---------------------------------------------------------------------------
local function drawResetButton()
  if ImGui.Button(ctx, "Reset defaults##reset") then
    applyState(DEFAULTS)
    arm, ED, curveDrag, forceTab = nil, nil, nil, S.algo
    setHint("")
    setStatus("Settings reset to defaults.", false)
  end
  tip("Restores every setting (pattern, tuplets, dynamics, automation, output) to its default.")
end

local function drawOutputTab()
  local o = S.out
  o.pitch = intInput("Pitch##pit", o.pitch, 0, 127, 90)
  ImGui.SameLine(ctx); ImGui.Text(ctx, noteName(o.pitch))
  ImGui.SameLine(ctx, 0, 20)
  o.chan = intInput("Channel##chn", o.chan, 1, 16, 90)
  ImGui.SameLine(ctx, 0, 20)
  o.vel = intInput("Velocity##vel", o.vel, 1, 127, 90)
  tip("Base velocity. The Dynamics tab scales it.")
  ImGui.SetNextItemWidth(ctx, 220)
  local gc, g = ImGui.SliderDouble(ctx, "Note length (x step)##gate", o.gate, 0.05, 1.0)
  if not gc then g = wheelStep(g, 0.05, 1.0, 0.05) end
  o.gate = sliderReset("gate", g, DEF.out.gate)
  ImGui.SameLine(ctx, 0, 20)
  o.legato = checkbox("Legato##leg", o.legato)
  tip("Hold each note until the next onset.")
  ImGui.Separator(ctx)
  ImGui.SetNextItemWidth(ctx, 220)
  local c2, ci = ImGui.Combo(ctx, "Existing notes##clr", o.clear, CLEAR_ITEMS)
  if c2 then o.clear = ci end
  tip("What to do with notes already in the item on the first write. Live mode only removes the notes it wrote itself.")
  o.useTimeSel = checkbox("New item: use the time selection instead of the repetitions (when set)##ts", o.useTimeSel)
  ImGui.Separator(ctx)
  dimText("Settings are saved automatically when you close the window and restored the next time.")
end

---------------------------------------------------------------------------
-- Top bar, right panel, main loop
---------------------------------------------------------------------------
local function autoDestText()
  local a = S.out.auto
  if a.dest == 1 then return ("-> CC %d, channel %d"):format(a.cc, S.out.chan)
  elseif a.dest == 2 then return "-> pitch bend"
  elseif a.dest == 3 then return "-> channel pressure" end
  return "-> " .. ((a.envName ~= "") and a.envName or "no envelope (Automation tab)")
end

local function drawTopBar()
  local o = S.out
  if ImGui.Button(ctx, "Write to selected MIDI item(s)##write") then writeToSelectedItems(o.live) end
  tip("Writes the pattern into the selected MIDI item(s).   Shortcut: Ctrl+Enter")
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Create new MIDI item##create") then createNewItem() end
  tip("Creates a MIDI item on the selected track at the edit cursor (or over the time selection - see the Output tab).")
  ImGui.SameLine(ctx, 0, 16)
  o.live = checkbox("Live##live", o.live)
  tip("Rewrites the selected item(s) every time you change any parameter.")
  ImGui.SameLine(ctx, 0, 16)
  o.auto.on = checkbox("Automation##aonmain", o.auto.on)
  tip("Also print the independent automation grid. Set it up in the Automation tab.")
  ImGui.SameLine(ctx)
  if o.auto.on then
    ImGui.TextColored(ctx, AMerr and COL.red or COL.dim, autoDestText())
  end

  o.reps = intInput("Repetitions##reps", o.reps, 1, 4096, 100)
  tip("How many times the pattern cycle is repeated.")
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 260)
  local cl, li = ImGui.Combo(ctx, "##lenmode", o.lenMode - 1, LEN_ITEMS)
  if cl then o.lenMode = li + 1 end
  tip("How the repetitions relate to the length of the item.")
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 80)
  local cs, si = ImGui.Combo(ctx, "Step##stp", o.step - 1, STEP_ITEMS)
  if cs then o.step = si + 1 end
  tip("Duration of one pattern step.")
  ImGui.SameLine(ctx, 0, 16)
  drawResetButton()

  if S.status ~= "" then
    ImGui.PushStyleColor(ctx, ImGui.Col_Text(), S.statusErr and COL.red or COL.green)
    ImGui.TextWrapped(ctx, S.status)
    ImGui.PopStyleColor(ctx)
  else
    dimText("Select a MIDI item and press Write, or select a track and press Create new MIDI item.")
  end
end

local function drawRightPanel()
  if ImGui.BeginTabBar(ctx, "main") then
    local none = ImGui.TabItemFlags_None()
    local sel = ImGui.TabItemFlags_SetSelected()
    for i, label in ipairs(TAB_LABELS) do
      if ImGui.BeginTabItem(ctx, label, nil, (forceTab == i) and sel or none) then
        S.algo = i
        drawAlgoTab(i)
        ImGui.EndTabItem(ctx)
      end
    end
    if ImGui.BeginTabItem(ctx, "Dynamics", nil, none) then drawDynamicsTab(); ImGui.EndTabItem(ctx) end
    if ImGui.BeginTabItem(ctx, "Automation", nil, none) then drawAutomationTab(); ImGui.EndTabItem(ctx) end
    if ImGui.BeginTabItem(ctx, "Output", nil, none) then drawOutputTab(); ImGui.EndTabItem(ctx) end
    ImGui.EndTabBar(ctx)
  end
  forceTab = nil
end

local function frame()
  refresh()
  followSelectedEnvelope()
  liveTick()
  ImGui.SetNextWindowSize(ctx, 1180, 780, ImGui.Cond_FirstUseEver())
  ImGui.SetNextWindowSizeConstraints(ctx, 760, 480, 4096, 4096)
  local visible, open = ImGui.Begin(ctx, "rhythmlab", true)
  if visible then
    local wx, wy = ImGui.GetWindowPos(ctx)
    local ww = ImGui.GetWindowSize(ctx)
    S.edPos.x, S.edPos.y = wx + ww + 8, wy

    if arm and ImGui.IsKeyPressed(ctx, ImGui.Key_Escape()) then arm = nil; setHint("") end
    local okKey, go = pcall(function()
      return ImGui.IsKeyPressed(ctx, ImGui.Key_Enter(), false) and (ImGui.GetKeyMods(ctx) & ImGui.Mod_Ctrl()) ~= 0
    end)
    if okKey and go then writeToSelectedItems(S.out.live) end

    drawTopBar()
    ImGui.Separator(ctx)

    local aw, ah = ImGui.GetContentRegionAvail(ctx)
    local leftW = clamp(floor((aw or 900) * 0.38), 260, 440)
    ImGui.BeginGroup(ctx)
    drawLeftColumn(leftW, ah or 600)
    ImGui.EndGroup(ctx)
    ImGui.SameLine(ctx, 0, 18)
    ImGui.BeginGroup(ctx)
    drawRightPanel()
    ImGui.EndGroup(ctx)
    ImGui.End(ctx)
  end
  drawEditor()
  if open then r.defer(frame) end
end

if rawget(_G, "RHYTHMLAB_TEST") then
  RHYTHMLAB_TEST.exports = {
    generatePattern = generatePattern, gridStages = gridStages, buildTimeline = buildTimeline,
    newSpan = newSpan, nodeRefresh = nodeRefresh, newNode = newNode, S = S, refresh = refresh,
    writeToSelectedItems = writeToSelectedItems, createNewItem = createNewItem,
    frame = frame, getM = function() return M end, applySwing = applySwing,
    curveEval = curveEval, autoNormWeight = autoNormWeight, weightGain = weightGain,
    dynGain = dynGain, getAM = function() return AM end, getDM = function() return DM end,
    serializeState = serializeState, applyState = applyState, defaults = DEFAULTS,
  }
  return
end

loadState()
forceTab = S.algo
r.atexit(saveState)
r.defer(frame)
