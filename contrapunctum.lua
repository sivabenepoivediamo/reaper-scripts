--[[
@description Contrapunctum - counterpoint generator (ReaImGui)
@version 1.3.2
@about
  Port of the "contrapunctum" web app to REAPER.
  Write melodies in a step sequencer (or import them from MIDI items / time
  selection / regions), derive counterpoint voices from any other voice
  (inversion, retrograde, degree/octave shift, rhythm + duration scaling,
  delay) and render them as MIDI items on tracks, with optional project regions.
  Imported MIDI can be quantized to the project scale or transposed from another key/scale
  (logic ported from musicpp quantize_transpose.h).
  Each voice becomes an item exactly one cycle long with loop-source on: extend it in REAPER to loop it.
  Your moves/extensions of generated items are kept when you re-generate.
  Requires: ReaImGui (ReaTeam Extensions repository on ReaPack).
--]]

-- >>> CORE BEGIN  (pure Lua, no REAPER calls: counterpoint engine)
local floor = math.floor

local function indexOf(arr, v)
  for i = 1, #arr do if arr[i] == v then return i - 1 end end
  return -1
end

local function copy(t)
  local o = {}
  for i = 1, #t do o[i] = t[i] end
  return o
end

local function reverseInPlace(t)
  local i, j = 1, #t
  while i < j do t[i], t[j] = t[j], t[i]; i = i + 1; j = j - 1 end
  return t
end

-- Splits a melody into (scale degree, octave) pairs relative to the root.
local function analyzeMelody(scale, root, melody, mod)
  local degrees, octaves = {}, {}
  for i = 1, #melody do
    local note = melody[i]
    local degree = indexOf(scale, (note - root) % mod)
    if degree == -1 then degree = 0 end
    degrees[i] = degree
    octaves[i] = floor((note - root) / 12)
  end
  return { degrees = degrees, octaves = octaves }
end

local function reconstructNotes(d, scale, root, mod, shift)
  local notes, n = {}, #scale
  for i = 1, #d.degrees do
    local sd, oct = d.degrees[i] + shift, d.octaves[i]
    while sd < 0 do sd = sd + n; oct = oct - 1 end
    while sd >= n do sd = sd - n; oct = oct + 1 end
    notes[i] = root + oct * mod + scale[sd + 1]
  end
  return notes
end

-- Diatonic transpose along the current scale.
local function degreeShift(melody, scale, root, mod, shift)
  if not shift or shift == 0 then return copy(melody) end
  return reconstructNotes(analyzeMelody(scale, root, melody, mod), scale, root, mod, shift)
end

-- Scalar inversion around the note at index axisIdx (0-based).
local function invertMelody(melody, scale, root, axisIdx, mod, shift)
  shift = shift or 0
  local a = analyzeMelody(scale, root, melody, mod)
  local n = #a.degrees
  if n == 0 then return {} end
  local ci = math.max(0, math.min(n - 1, axisIdx))
  local axisDeg, axisOct = a.degrees[ci + 1], a.octaves[ci + 1]
  local len = #scale
  local nd, no = {}, {}
  for i = 1, n do
    local invDeg = 2 * axisDeg - a.degrees[i]
    local invOct = 2 * axisOct - a.octaves[i]
    while invDeg < 0 do invDeg = invDeg + len; invOct = invOct - 1 end
    while invDeg >= len do invDeg = invDeg - len; invOct = invOct + 1 end
    nd[i], no[i] = invDeg, invOct
  end
  return reconstructNotes({ degrees = nd, octaves = no }, scale, root, mod, shift)
end

-- Chromatic ("free") inversion: mirror every pitch around the pivot note.
local function freeInvert(notes, axisIdx)
  local n = #notes
  if n == 0 then return notes end
  local ci = math.max(0, math.min(n - 1, axisIdx))
  local axisValue = notes[ci + 1]
  local out = {}
  for i = 1, n do out[i] = 2 * axisValue - notes[i] end
  return out
end

local function durationScaler(durations, scalingFactor)
  local f, d = scalingFactor / 100.0, {}
  for i = 1, #durations do d[i] = durations[i] * f end
  return d
end

-- Cyclic element access: wraps past the end by `span` (used for interval vectors).
local function cyclicElement(data, span, i0)
  local n = #data
  if n == 0 then return 0 end
  if i0 < n then return data[i0 + 1] end
  return data[(i0 % n) + 1] + span * floor(i0 / n)
end

-- Scales the gaps between successive note starts; the first note stays put.
local function rhythmScaler(starts, subdivisions, mult)
  local n = #starts
  if n == 0 then return {} end
  local factor = mult / 100.0
  local out, sum = {}, starts[1]
  for i = 0, n - 1 do
    out[i + 1] = sum
    sum = sum + (cyclicElement(starts, subdivisions, i + 1) - cyclicElement(starts, subdivisions, i)) * factor
  end
  return out
end

-- p: { scale, mod, root, octaveShift, degreeShift, notes, durations, rhythm,
--      mode, axis, free, durScale, rhyScale, subdivisions, delay }
-- mode: "none" | "inversion" | "retrograde" | "retrogradeOfInversion" | "inversionOfRetrograde"
local function generateCounterpoint(p)
  local scale, mod, root = p.scale, p.mod, p.root
  local outNotes, outDur, outRhy = copy(p.notes), copy(p.durations), copy(p.rhythm)

  local function reverseTiming()
    for i = 1, #outRhy do outRhy[i] = p.subdivisions - outRhy[i] - outDur[i] end
    reverseInPlace(outDur)
    reverseInPlace(outRhy)
  end
  local function invertNotes(notes)
    if p.free then return freeInvert(notes, p.axis) end
    return invertMelody(notes, scale, root, p.axis, mod)
  end

  if p.mode == "retrograde" then
    reverseInPlace(outNotes)
    reverseTiming()
  elseif p.mode == "inversion" then
    outNotes = invertNotes(outNotes)
  elseif p.mode == "retrogradeOfInversion" then
    local inv = invertNotes(p.notes)
    reverseTiming()
    reverseInPlace(inv)
    outNotes = inv
  elseif p.mode == "inversionOfRetrograde" then
    reverseTiming()
    reverseInPlace(outNotes)
    outNotes = invertNotes(outNotes)
  end

  if p.octaveShift and p.octaveShift ~= 0 then
    for i = 1, #outNotes do outNotes[i] = outNotes[i] + p.octaveShift * mod end
  end
  if p.degreeShift and p.degreeShift ~= 0 then
    outNotes = degreeShift(outNotes, scale, root, mod, p.degreeShift)
  end

  outDur = durationScaler(outDur, p.durScale)
  outRhy = rhythmScaler(outRhy, p.subdivisions, p.rhyScale)
  for i = 1, #outRhy do outRhy[i] = outRhy[i] + p.delay end
  return { notes = outNotes, durations = outDur, rhythm = outRhy }
end

-- ---------- step sequencer helpers ----------

local STEP_MOVE_WEIGHTS = { -3, -2, -2, -1, -1, -1, 0, 1, 1, 1, 2, 2, 3 }

local function randomSteps(length, dMin, dMax)
  local steps = {}
  local degree = floor((dMin + dMax) / 2)
  for i = 1, length do
    local roll = math.random()
    if roll < 0.2 then
      steps[i] = { rest = true, tie = false, degree = degree }
    elseif roll < 0.3 and i > 1 and not steps[i - 1].rest then
      degree = steps[i - 1].degree
      steps[i] = { rest = false, tie = true, degree = degree }
    else
      local move = STEP_MOVE_WEIGHTS[math.random(#STEP_MOVE_WEIGHTS)]
      degree = math.max(dMin, math.min(dMax, degree + move))
      steps[i] = { rest = false, tie = false, degree = degree }
    end
  end
  return steps
end

-- Step pattern -> {notes (scale degrees), rhythm, durations, length}. A tied
-- step extends the previous sounding note.
local function compileSteps(steps)
  local notes, rhythm, durations = {}, {}, {}
  for i = 1, #steps do
    local s = steps[i]
    if not s.rest then
      if s.tie and #durations > 0 then
        durations[#durations] = durations[#durations] + 1
      else
        notes[#notes + 1] = s.degree
        rhythm[#rhythm + 1] = i - 1
        durations[#durations + 1] = 1
      end
    end
  end
  if #notes == 0 then
    notes[1], rhythm[1], durations[1] = 0, 0, #steps
  end
  return { notes = notes, rhythm = rhythm, durations = durations, length = #steps }
end

local function degreesToMidi(degs, scaleArr, root, mod)
  local out, n = {}, #scaleArr
  for i = 1, #degs do
    local deg = degs[i]
    out[i] = root + floor(deg / n) * mod + scaleArr[(deg % n) + 1]
  end
  return out
end

-- ---------- scale quantize / transpose (port of musicpp quantize_transpose.h) ----------

-- Lower (left) or upper neighbour of `note` in the sorted scale; boundary value outside its range.
local function quantize(note, scale, left)
  local lower, upper = -1, -1
  for i = 1, #scale do
    if scale[i] <= note then lower = scale[i] end
    if scale[i] >= note then upper = scale[i]; break end
  end
  if lower == -1 then return upper end
  if upper == -1 then return lower end
  if left then return lower end
  return upper
end

-- Maps notes degree by degree from inScale (rooted at inRoot) to outScale (rooted at outRoot).
-- Out-of-scale notes snap to the lower neighbour; if that makes two different consecutive notes
-- collide, the upper neighbour is used instead. Output is 1:1 with the input.
local function transposeNotes(inScale, outScale, mod, inRoot, outRoot, notes)
  local out, len = {}, #outScale
  if len == 0 or #inScale == 0 then return copy(notes) end
  for i = 1, #notes do
    local note = notes[i]
    local rel = note - inRoot
    local pc, octave = rel % mod, floor(rel / mod)
    local index = indexOf(inScale, pc)
    if index == -1 then index = indexOf(inScale, quantize(pc, inScale, true)) end
    if index == -1 then
      out[i] = note
    else
      local outNote = outScale[index % len + 1] + outRoot + octave * mod
      if i > 1 and out[i - 1] == outNote and note ~= notes[i - 1] then
        local alt = indexOf(inScale, quantize(pc, inScale, false))
        if alt ~= -1 then outNote = outScale[alt % len + 1] + outRoot + octave * mod end
      end
      out[i] = outNote
    end
  end
  return out
end

-- Best (root pitch class, scale) for a set of pitches: duration-weighted coverage,
-- mild preference for 7-note scales, ties broken by the last / first note as tonic.
local function detectScale(pitches, weights, lib)
  local hist, total = {}, 0
  for pc = 0, 11 do hist[pc] = 0 end
  for i, p in ipairs(pitches) do
    local w = weights[i] or 1
    hist[p % 12] = hist[p % 12] + w
    total = total + w
  end
  if total <= 0 then return nil end
  local first, last = pitches[1] % 12, pitches[#pitches] % 12
  local best, bestScore
  for ci, g in ipairs(lib) do
    for si, sc in ipairs(g.scales) do
      local ints = sc[2]
      local common = (ci == 1 and (si == 1 or si == 6)) and 0.004 or 0
      for root = 0, 11 do
        local hit = 0
        for _, iv in ipairs(ints) do hit = hit + hist[(root + iv) % 12] end
        local score = hit / total - 0.015 * math.abs(#ints - 7) + common
        if root == last then score = score + 0.0015 elseif root == first then score = score + 0.0007 end
        if not bestScore or score > bestScore + 1e-9 then
          best, bestScore = { root = root, cat = ci, idx = si }, score
        end
      end
    end
  end
  return best
end

-- Imported voice -> resolved voice. Raw notes are stored in quarter notes and converted to steps
-- here, so grid snapping, fit and the project scale stay live.
local function resolveImported(v, scaleArr, root, spb)
  local raw, rhythm, durations = v.raw, {}, {}
  for i = 1, #raw.p do
    local s, d = raw.s[i] * spb, raw.d[i] * spb
    if v.snap then s = floor(s + 0.5); d = math.max(1, floor(d + 0.5)) end
    rhythm[i], durations[i] = s, math.max(d, 0.25)
  end
  local notes = copy(raw.p)
  if v.fit == 1 then
    notes = transposeNotes(scaleArr, scaleArr, 12, root, root, notes)
  elseif v.fit == 2 and v.srcScale then
    local d = (v.srcRoot - root) % 12
    if d > 6 then d = d - 12 end
    notes = transposeNotes(v.srcScale, scaleArr, 12, root + d, root, notes)
  end
  local len = math.max(1, math.ceil(v.srcLenQN - 1e-6)) * spb
  return { notes = notes, rhythm = rhythm, durations = durations, declaredEndSub = len, subdivisions = len, cycleStart = 0 }
end

-- ---------- voice graph ----------

local function voiceById(voices, id)
  for _, v in ipairs(voices) do if v.id == id then return v end end
end

-- Would pointing `voice` at `candidateId` create a source cycle?
local function wouldCreateCycle(voices, voice, candidateId)
  if candidateId == voice.id then return true end
  local cur, seen = voiceById(voices, candidateId), {}
  while cur and cur.kind == "counterpoint" do
    if cur.id == voice.id or seen[cur.id] then return true end
    seen[cur.id] = true
    cur = voiceById(voices, cur.sourceId)
  end
  return false
end

local function topoOrder(voices)
  local result, visited = {}, {}
  local function visit(v)
    if visited[v.id] then return end
    visited[v.id] = true
    if v.kind == "counterpoint" then
      local src = voiceById(voices, v.sourceId)
      if src then visit(src) end
    end
    result[#result + 1] = v
  end
  for _, v in ipairs(voices) do visit(v) end
  return result
end

-- Resolves every voice to { notes (MIDI), rhythm, durations (in steps),
-- declaredEndSub, subdivisions }. Sources are always resolved before voices
-- derived from them, so counterpoint-of-counterpoint chains work.
local function resolveVoices(voices, scaleArr, root, spb)
  local resolved = {}
  for _, v in ipairs(topoOrder(voices)) do
    if v.kind == "generated" then
      local c = compileSteps(v.steps)
      local midi = degreesToMidi(c.notes, scaleArr, root, 12)
      if v.octaveShift ~= 0 then
        for i = 1, #midi do midi[i] = midi[i] + v.octaveShift * 12 end
      end
      if v.degreeShift ~= 0 then midi = degreeShift(midi, scaleArr, root, 12, v.degreeShift) end
      resolved[v.id] = { notes = midi, rhythm = c.rhythm, durations = c.durations,
                         declaredEndSub = c.length, subdivisions = c.length, cycleStart = 0 }
    elseif v.kind == "imported" then
      resolved[v.id] = resolveImported(v, scaleArr, root, spb)
    else
      local src = resolved[v.sourceId]
      if not src then
        resolved[v.id] = { notes = { root }, rhythm = { 0 }, durations = { 1 }, declaredEndSub = 1, subdivisions = 1 }
      else
        local res = generateCounterpoint({
          scale = scaleArr, mod = 12, root = root,
          octaveShift = v.octaveShift, degreeShift = v.degreeShift,
          notes = src.notes, durations = src.durations, rhythm = src.rhythm,
          mode = v.mode, axis = v.axis, free = v.free,
          durScale = v.durScale, rhyScale = v.rhyScale,
          subdivisions = src.subdivisions, delay = v.delaySteps,
        })
        resolved[v.id] = { notes = res.notes, rhythm = res.rhythm, durations = res.durations,
                           declaredEndSub = src.declaredEndSub * (v.rhyScale / 100) + v.delaySteps,
                           subdivisions = src.subdivisions, cycleStart = v.delaySteps }
      end
    end
  end
  return resolved
end

-- A voice loops on its own cycle: it enters at its first note and repeats every
-- (declaredEnd - firstNote) steps, exactly like the web version.
local function voiceSpan(voice)
  local lo, hi = math.huge, 0
  for _, s in ipairs(voice.rhythm) do
    if s < lo then lo = s end
    if s > hi then hi = s end
  end
  if lo == math.huge then lo = 0 end
  return voice.cycleStart or lo, voice.declaredEndSub or hi
end

-- Same-pitch overlaps would leave notes hanging on a synth: trim earlier notes
-- at the start of the next one (and drop exact duplicates).
local function fixOverlaps(events)
  table.sort(events, function(a, b)
    if a.pos ~= b.pos then return a.pos < b.pos end
    return a.pitch < b.pitch
  end)
  local lastByPitch, out = {}, {}
  for _, ev in ipairs(events) do
    local prev = lastByPitch[ev.pitch]
    if prev and not prev.dead and prev.pos + prev.len > ev.pos + 1e-9 then
      if ev.pos - prev.pos < 1e-6 then prev.dead = true else prev.len = ev.pos - prev.pos end
    end
    lastByPitch[ev.pitch] = ev
  end
  for _, ev in ipairs(events) do if not ev.dead then out[#out + 1] = ev end end
  return out
end

-- Unrolls a resolved voice into note events {pos, len, pitch} (in steps, relative
-- to the start of the render) up to totalSteps. loop=false renders a single pass.
local function expandVoice(voice, totalSteps, gatePct, loop)
  local startSub, endSub = voiceSpan(voice)
  local span = endSub - startSub
  local looping = loop and span > 0
  local events = {}
  local maxCycles = looping and 4000 or 1
  for rep = 0, maxCycles - 1 do
    if rep > 0 and startSub + rep * span >= totalSteps then break end
    for i, st in ipairs(voice.rhythm) do
      local note = voice.notes[i]
      if note then
        local pos = st + rep * span
        local len = math.max(voice.durations[i] or 1, 0.3) * gatePct / 100
        if pos < 0 then len = len + pos; pos = 0 end
        if pos < totalSteps then
          len = math.min(len, totalSteps - pos)
          if len > 0.01 then
            local p = floor(note + 0.5)
            while p < 0 do p = p + 12 end
            while p > 127 do p = p - 12 end
            events[#events + 1] = { pos = pos, len = len, pitch = p }
          end
        end
      end
    end
  end
  return fixOverlaps(events)
end
-- <<< CORE END

-- ---------------------------------------------------------------------------
-- Scale library ("Name=semitone,semitone,..." per line), same content as the
-- web app. Parsed into LIB = { {cat=, scales={ {name, {intervals}}, ... }}, ... }
-- ---------------------------------------------------------------------------
local SCALE_DATA = {
{"Major and minor", [[
Ionian (Major)=0,2,4,5,7,9,11
Dorian=0,2,3,5,7,9,10
Phrygian=0,1,3,5,7,8,10
Lydian=0,2,4,6,7,9,11
Mixolydian=0,2,4,5,7,9,10
Aeolian (Natural Minor)=0,2,3,5,7,8,10
Locrian=0,1,3,5,6,8,10
Melodic Minor=0,2,3,5,7,9,11
Dorian b2=0,1,3,5,7,9,10
Lydian Augmented=0,2,4,6,8,9,11
Lydian Dominant=0,2,4,6,7,9,10
Melodic Major=0,2,4,5,7,8,10
Half Diminished=0,2,3,5,6,8,10
Altered Dominant=0,1,3,4,6,8,10
Harmonic Minor=0,2,3,5,7,8,11
Locrian #6=0,1,3,5,6,9,10
Ionian Augmented=0,2,4,5,8,9,11
Romanian Minor=0,2,3,6,7,9,10
Phrygian Dominant=0,1,4,5,7,8,10
Lydian #2=0,3,4,6,7,9,11
Ultralocrian=0,1,3,4,6,8,9
]]},
{"European", [[
Adonai Malakh=0,1,2,3,5,7,9,10
Enigmatic (asc)=0,1,4,6,8,10,11
Enigmatic (desc)=0,1,4,5,8,10,11
Enigmatic Minor=0,1,3,6,8,10,11
Enigmatic Mixed=0,1,4,5,6,8,10,11
Flamenco=0,1,3,4,5,7,8,10
Gypsy=0,2,3,6,7,8,10
Gypsy Hexatonic=0,1,4,5,7,8,9
Gypsy Inverse=0,1,4,5,7,9,11
Gypsy Minor=0,2,3,6,7,8,11
Hijaz Major=0,1,5,6,8,9,10
Houseini=0,2,3,4,5,7,8,9,10
Houzam=0,3,4,5,7,9,11
Hungarian Major=0,3,4,6,7,9,10
Hungarian Major Inverse=0,2,3,5,6,8,9
Hungarian Minor b2=0,1,2,3,6,7,8,11
Istrian=0,1,3,4,6,7
Jeths=0,2,3,5,6,9,11
Kiourdi=0,2,3,5,6,7,8,9,10
Magen Abot=0,1,3,4,6,8,9,11
Moorish Phrygian=0,1,3,4,5,7,8,10,11
Neapolitan Major=0,1,3,5,7,9,11
Neapolitan Major b4=0,1,3,4,7,9,11
Neapolitan Major b5=0,1,3,5,6,9,11
Neapolitan Minor=0,1,3,5,7,8,11
Harmonic Neapolitan Minor=0,1,2,3,5,7,8,11
Neseveri=0,1,3,6,7,8,10,11
Prokofiev=0,1,3,5,6,8,10,11
Prometheus=0,2,4,6,9,10
Prometheus Neapolitan=0,1,4,6,9,10
Romanian Major=0,1,4,6,7,9,10
Sabach=0,2,3,4,7,8,10
Sabach Maj7=0,2,3,4,7,8,11
Scottish Hexatonic=0,2,4,5,7,9
Sengiach=0,3,4,5,7,8,11
Shostakovich=0,1,3,4,6,7,9,11
Spanish Heptatonic=0,3,4,5,6,8,10
Spanish Octatonic=0,1,3,4,5,6,8,10
]]},
{"Asian", [[
Honkoshi=0,1,3,5,6,10
Ichilkotsucho=0,2,4,5,6,7,9,11
Insen=0,1,5,7,8,10
Maqam Shadd'araban=0,1,3,4,5,6,9,10
Maqam Hijaz=0,1,4,5,7,8,10,11
Maqam Shawq Afza=0,2,3,4,5,6,7,8,9,11
Maqam Tarzanuyn=0,1,3,4,5,6,7,8,9,10
Nando-Kyemyonjo=0,2,3,5,7
Noh=0,2,5,7,8,9,11
Nohkan=0,2,5,6,8,9,11
Oriental=0,1,4,5,6,9,10
Oriental 2=0,1,4,5,6,9,10,11
Pelog=0,2,4,6,7,8,11
Persian=0,1,4,5,6,8,11
Ritzu=0,1,3,5,8,10
Sho=0,2,3,5,7,9
Sho #2=0,1,3,4,6,10
Takemitzu Tree 1=0,2,3,6,8,11
Takemitzu Tree 2=0,2,3,6,8,10
Youlan=0,1,2,4,5,6,7,9,10
]]},
{"Indian", [[
Mela Bhavapriya=0,1,3,6,7,8,10
Mela Calanata=0,3,4,5,7,10
Mela Dhavalambari=0,1,4,6,7,8,9
Mela Dhatuvardhani=0,3,4,6,7,8,11
Mela Divyamani=0,1,3,6,7,10,11
Mela Ganamurti=0,1,2,5,7,8,11
Mela Gavambodhi=0,1,3,6,7,8,9
Mela Gayakapriya=0,1,4,5,7,9,10,11
Mela Hatakambari=0,1,4,5,7,10,11
Mela Jalarnava=0,1,2,5,6,7,9,11
Mela Jhalavarli=0,1,2,5,6,7,10,11
Mela Jhankaradhvani=0,2,3,5,7,8,9
Mela Jyotisvarupini=0,3,4,6,7,8,10
Mela Kantamani=0,2,4,6,7,8,9
Mela Manavati=0,1,2,5,7,9,11
Mela Naganandini=0,2,4,5,7,10,11
Mela Namanarayani=0,1,4,6,7,8,10
Mela Navanitam=0,1,2,6,7,9,10
Mela Nitimati=0,2,3,6,7,10,11
Mela Pavani=0,1,2,6,7,9,11
Mela Ragavardhani=0,3,4,5,7,8,10
Mela Raghupriya=0,1,2,6,7,10,11
Mela Ratnangi=0,1,2,5,7,8,10
Mela Rupavati=0,1,3,5,7,10,11
Mela Salaga=0,1,2,6,7,8,9
Mela Syamalangi=0,2,3,6,7,8,9
Mela Suvarnangi=0,1,3,6,7,9,11
Mela Tenarupi=0,1,2,5,7,10,11
Mela Venaspati=0,1,2,5,7,9,10
Mela Varunapriya=0,2,3,5,7,10,11
Mela Visvambhari=0,1,4,6,7,10,11
Mela Yagapriya=0,3,4,5,7,8,9
Raga Abhogi=0,2,3,5,9
Raga Aivarati=0,2,4,6,7,9
Raga Amarasenapriya=0,2,3,6,7,11
Raga Audav Tukhari=0,2,3,5,8
Raga Bhatiyar=0,1,4,5,6,7,9,11
Raga Bhinna Pancama=0,2,5,7,8,11
Raga Brindabani=0,2,5,7,10,11
Raga Bowli (asc)=0,1,4,7,8
Raga Bowli (desc)=0,1,4,7,8,11
Raga Budhamanohari=0,2,4,5,7
Raga Chandrajyoti=0,1,2,6,7,9
Raga Chandrakauns Kafi=0,3,5,9,10
Raga Chandrakauns Kiravani=0,3,5,8,11
Raga Chandrakauns Modern=0,3,5,9,11
Raga Chaya Todi=0,1,3,6,8
Raga Chinthamani=0,2,3,6,7,8,9,10
Raga Deshgaur=0,1,7,8,11
Raga Devaranjani=0,5,7,8,11
Raga Dhavalangam=0,1,4,6,7,8
Raga Dhavalashri=0,4,6,7,9
Raga Dipak=0,2,4,5,6,7
Raga Gamakakriya=0,1,4,6,7,11
Raga Gandharavam=0,1,3,5,7,10
Raga Gangatarangini=0,4,5,6,8,11
Raga Gaula=0,1,4,5,7,10
Raga Gaurikriya=0,3,6,7,10,11
Raga Ghantana=0,2,3,5,8,11
Raga Gopikatilaka=0,2,3,6,7,10
Raga Gowla (asc)=0,1,5,7,11
Raga Gowla (desc)=0,1,4,5,7,11
Raga Gurjari Todi=0,1,3,6,8,10
Raga Hamsadhvani=0,2,3,7,11
Raga Hansanandi=0,1,4,6,9,11
Raga Hamsa Vinodini=0,2,4,5,9,11
Raga Hari Nata=0,4,5,7,9,11
Raga Hejjajji=0,1,4,6,8,9
Raga Jaganmohanam=0,2,6,7,8,10
Raga Jivantika=0,1,5,7,9,11
Raga Jyoty=0,4,6,7,8,10
Raga Kalagada=0,1,4,7,8,9
Raga Kalakanthi=0,2,3,7,8,9
Raga Kalavati=0,1,4,5,7,9
Raga Kamalamanohari=0,2,6,7,9,10
Raga Kashyapi=0,1,3,7,8,10
Raga Kedaram (asc)=0,4,5,7,11
Raga Kedaram (desc)=0,2,4,5,7,11
Raga Khamach (asc)=0,4,5,7,9,10,11
Raga Khamach (desc)=0,2,4,5,7,9,10
Raga Kshanika=0,1,5,8,11
Raga Kumarapriya=0,1,2,8,11
Raga Kumurdaki=0,2,4,6,11
Raga Kuntvarali=0,5,7,9,10
Raga Lalita=0,1,4,5,8,11
Raga Lalita Bhairav=0,1,4,5,8,10
Raga Latika=0,2,4,7,8,11
Raga Madhukauns=0,3,6,7,9,10
Raga Malarani=0,2,6,7,10,11
Raga Malayamarutam=0,1,4,7,9,10
Raga Malahari (asc)=0,1,5,7,8
Raga Malahari (desc)=0,1,4,5,7,8
Raga Malkauns=0,3,5,8,10,11
Raga Malini=0,1,3,5,7,8,9
Raga Manaranjani=0,1,4,7,10
Raga Manavi=0,2,3,7,9,10
Raga Manohari=0,3,5,7,9,10
Raga Marwa Thaat=0,1,4,6,7,9,11
Raga Matha Kokila=0,2,7,9,10
Raga Megharamji=0,1,4,5,11
Raga Miam Ki Malhar=0,2,3,5,7,9,10,11
Raga Mohanangi=0,3,4,7,9
Raga Mruganandana=0,2,4,6,9,11
Raga Multani=0,2,5,8,9,11
Raga Nabhomani=0,1,2,6,7
Raga Nagagandhari=0,2,5,7,9,11
Raga Nattai (asc)=0,3,4,5,7,10,11
Raga Nattai (desc)=0,3,5,7,11
Raga Nattaikurinji=0,2,4,5,9,10
Raga Navamanohari=0,2,5,7,8,10
Raga Neroshta=0,2,4,9,11
Raga Nishadi=0,2,6,7,9,11
Raga Padi=0,1,5,7,8,11
Raga Pahadi=0,2,4,5,7,8,9,10,11
Raga Paras (asc)=0,4,5,7,8,11
Raga Paras (desc)=0,1,4,5,7,8,11
Raga Priyadharshini=0,2,5,8,11
Raga Puruhutika=0,5,7,9,11
Raga Putrika=0,1,2,8,9
Raga Rageshri=0,2,4,5,9,10,11
Raga Ramkali=0,1,4,5,6,7,8,11
Raga Rangini=0,2,3,6,9,11
Raga Rasamanjari=0,2,5,6,8,9,11
Raga Rasavali=0,1,5,7,9,10
Raga Rasranjani=0,2,5,9,11
Raga Ratnakanthi=0,2,4,6,7,11
Raga Rudra Pancama=0,1,4,5,9,10
Raga Rukmangi=0,1,3,7,10
Raga Salagavarali=0,1,3,7,9,10
Raga Samudhra Priya=0,3,6,7,10
Raga Santanamanjari=0,3,4,6,7,8,9
Raga Sarasanana=0,2,4,5,8,11
Raga Sarasvati=0,2,6,7,9,10
Raga Saravati=0,4,5,7,8,9
Raga Saugandhini=0,1,6,7,8
Raga Saurashtra=0,1,4,5,7,8,9,11
Raga Shreeranjani=0,2,3,5,9,10
Raga Shri Kalyan=0,2,6,7,9
Raga Shubravarni=0,2,6,9,10
Raga Sindhura Kafi=0,2,3,5,7,11
Raga Sindhi-Bhairavi=0,1,2,3,4,5,7,8,10,11
Raga Siva Kambhoji=0,2,4,5,7,10
Raga Sorati=0,2,5,7,9,10,11
Raga Suddha Mukhari=0,1,2,5,8,9
Raga Suddha Simantini=0,1,3,5,7,8
Raga Syamalam=0,2,3,6,7,8
Raga Takka=0,3,5,7,8,11
Raga Tilang=0,4,5,7,10,11
Raga Trimurti=0,2,3,7,8,10
Raga Valaji=0,4,7,9,10
Raga Vasanta (asc)=0,4,5,9,11
Raga Vasanta (desc)=0,1,4,5,9,11
Raga Vegavahini (asc)=0,4,5,7,9,10
Raga Vegavahini (desc)=0,1,4,5,7,9,10
Raga Vijayanagari=0,2,3,6,7,9
Raga Vijayasri=0,1,2,6,7,11
Raga Vijayavasanta=0,4,6,7,10,11
Raga Viyogavarali=0,1,3,5,8,11
Raga Vutari=0,4,6,7,9,10
Raga Zilaf=0,4,6,7,9,10
]]},
{"Pentatonic", [[
Major Pentatonic=0,2,4,7,9
Suspended Pentatonic=0,2,5,7,10
Man Gong=0,3,5,8,10
Ritusen=0,2,5,7,9
Minor Pentatonic=0,3,5,7,10
Dorian Pentatonic=0,2,3,7,9
Kokin-Choshi=0,1,5,7,10
Raga Hindol=0,4,6,9,11
Han-Kumoi=0,2,5,7,8
Minor Pentatonic 7 b5=0,3,5,6,10
Ionian Pentatonic=0,4,5,7,11
Pelog Pentatonic=0,1,3,7,8
Raga Hamsanada=0,2,6,7,11
Raga Khamaji Durga=0,4,5,9,10
Dominant Pentatonic=0,2,4,7,10
Chaio=0,2,5,8,10
Chin=0,3,6,8,10
Kyemyonjo=0,3,5,7,9
Kung=0,2,4,6,9
In=0,1,5,7,8
Hirajoshi=0,4,6,7,11
Ake-Bono=0,2,3,7,8
Iwato=0,1,5,6,10
Major Pentatonic b2=0,1,4,7,9
Major Pentatonic b2 b5=0,1,4,6,9
Major Pentatonic b3=0,1,3,6,9
Major Pentatonic b6=0,2,4,7,8
Major Pentatonic b7 #9=0,3,4,7,10
Mixolydian Pentatonic=0,4,5,7,10
Tcherepnin Major Pentatonic=0,2,5,7,11
Altered Pentatonic=0,1,5,7,9
Locrian Pentatonic=0,3,4,6,10
Pentatonic Whole-Tone=0,4,6,8,10
Center-Cluster PentaMirror=0,3,4,5,8
Raga Nagaswaravali=0,4,5,7,9
Raga Chitthakarshini=0,1,3,5,8
Raga Hamsadhvani 2=0,2,4,7,11
Pyeong Jo=0,2,5,9,10
Raga Shailaja=0,3,7,8,10
Pygmy=0,2,3,7,10
Raga Mamata=0,4,7,9,11
Raga Kokil Pancham=0,3,5,7,8
Romanian Bacovia=0,4,5,8,11
Syrian Pentatonic=0,1,4,5,8
]]},
{"Modal", [[
Ionian b5=0,2,4,5,6,9,11
Ionian #5=0,2,4,5,8,9,11
Ionian Augmented #2=0,3,4,5,8,9,11
Ionian Augmented b9=0,1,4,5,8,9,11
Minor Hexatonic=0,2,3,5,7,10
Major Locrian=0,2,4,5,6,8,10
Jazz Minor #5=0,2,3,5,8,9,11
Full Minor All Flats=0,2,3,5,7,8,9,10,11
Dorian Aeolian=0,2,3,5,7,8,9,10
Dorian b2 b4=0,1,3,4,7,9,10
Dorian b2 Maj7=0,1,3,4,6,9,11
Dorian b9 #11=0,1,3,6,7,9,10
Phrygian Hexatonic=0,3,5,7,8,10
Phrygian Aeolian b4=0,1,2,3,5,7,8,10
Phrygian b4=0,1,3,4,7,8,10
Phrygian b4 Maj7=0,1,3,4,7,8,11
Double Phrygian=0,1,3,5,6,9
Ultraphrygian=0,1,3,4,7,8,9
Lydian Hexatonic=0,2,4,7,9,11
Lydian #2 Hexatonic=0,3,4,7,9,11
Lydian #2 #6=0,3,4,6,7,10,11
Lydian Dominant b6=0,2,4,6,7,8,10
Lydian Mixolydian=0,2,4,5,6,7,9,10,11
Lydian Diminished=0,2,3,6,7,9,11
Lydian #6=0,2,4,6,7,10,11
Lydian Augmented Dominant=0,2,4,6,8,9,10
Mixolydian Hexatonic=0,2,5,7,9,10
Mixolydian b5=0,2,4,5,6,9,10
Mixolydian Augmented=0,2,4,5,8,9,10
Mixolydian Augmented Maj9=0,1,4,5,8,9,10
Aeolian b1=0,3,4,6,8,9,11
Locrian Dominant=0,1,4,5,6,8,10
Locrian bb7=0,1,3,5,6,8,9
Locrian bb3 bb7=0,1,2,5,6,8,9
Locrian Maj7=0,1,3,5,6,8,11
Semilocrian b4=0,2,3,4,6,8,10
Superlocrian bb3=0,1,2,4,6,8,10
Superlocrian Maj7=0,1,3,4,6,8,11
Superlocrian bb6 bb7=0,1,3,4,6,7,9
Superlocrian #6=0,1,3,4,6,9,10
Ultralocrian bb3=0,1,2,4,6,8,9
Harmonic Major=0,2,4,5,7,8,11
Harmonic Major 2=0,2,4,5,8,9,11
Harmonic Minor b5=0,2,3,5,6,8,11
Harmonic Minor Inverse=0,1,4,5,7,9,10
Double Harmonic=0,1,4,5,7,8,11
Chromatic Dorian=0,1,2,5,7,8,9
Chromatic Dorian Inverse=0,3,4,5,7,10,11
Chromatic Diatonic Dorian=0,1,2,3,5,7,8,9,10
Chromatic Phrygian=0,3,4,5,8,10,11
Chromatic Phrygian Inverse=0,1,2,4,7,8,9
Chromatic Lydian=0,1,4,5,6,9,11
Chromatic Lydian Inverse=0,1,3,6,7,8,11
Chromatic Mixolydian=0,1,2,5,6,7,10
Chromatic Mixolydian 2=0,1,2,4,6,7,10
Chromatic Mixolydian Inverse=0,2,5,6,7,10,11
Chromatic Hypodorian=0,2,3,4,7,8,9
Chromatic Hypodorian Inverse=0,3,4,5,8,9,10
Chromatic Hypolydian=0,1,4,6,7,8,11
Chromatic Hypophrygian Inverse=0,1,2,5,6,7,9
Chromatic Permutated Diatonic Dorian=0,1,2,4,5,7,8,9,11
Major Minor Mixed=0,2,3,4,5,7,8,9,10,11
Minor Pentatonic with Leading Tones=0,2,3,4,5,6,7,9,10,11
Leading Whole-Tone=0,2,4,6,8,10,11
]]},
{"Jazz", [[
Blues=0,3,5,6,7,10
Blues Heptatonic=0,2,3,5,6,9,10
Blues Heptatonic 2=0,3,5,6,7,9,10
Blues Octatonic=0,2,3,5,6,7,9,10
Blues Enneatonic=0,2,3,4,5,7,9,10,11
Blues Enneatonic 2=0,2,3,4,5,6,7,9,10
Blues Dorian Hexatonic=0,1,3,4,7,9
Blues Phrygian=0,1,3,5,6,7,10
Blues Minor Maj7=0,3,5,6,7,11
Blues Modified=0,2,3,5,6,7,10
Blues Leading Tone=0,3,5,6,7,10,11
Rock 'n Roll=0,3,4,5,7,9,10
Bebop=0,2,4,5,7,9,10,11
Bebop Major=0,2,4,5,7,8,9,11
Bebop Major Hexatonic=0,2,4,7,8,9
Bebop Major Heptatonic=0,2,4,5,7,8,9
Bebop Minor=0,2,3,4,7,9,10
Bebop Dorian=0,2,3,4,5,7,9,10
Bebop Melodic Minor=0,2,3,5,7,8,9,11
Bebop Harmonic Minor=0,2,3,5,7,8,10,11
Bebop Half-diminished=0,1,3,5,6,7,8,11
Bebop Locrian=0,1,3,5,6,7,8,10
Bebop Chromatic=0,1,2,4,5,7,9,10,11
]]},
{"Symmetric", [[
Whole-Tone=0,2,4,6,8,10
Augmented=0,3,4,7,8,11
Inverted Augmented=0,1,4,5,8,9
Diminished=0,2,3,5,6,8,9,11
Diminished Half-tone=0,1,3,4,6,7,9,10
Chromatic=0,1,2,3,4,5,6,7,8,9,10,11
Tritone=0,1,4,6,7,10
Raga Neelangi=0,2,3,6,8,9
Messiaen 2nd Mode Truncated=0,1,3,6,7,9
Messiaen 3rd Mode=0,2,3,4,6,7,8,10,11
Messiaen 4th Mode=0,1,2,5,6,7,8,11
Messiaen 4th Mode Inverse=0,3,4,5,6,9,10,11
Messiaen 5th Mode=0,1,5,6,7,11
Messiaen 5th Mode Inverse=0,4,5,6,10,11
Messiaen 6th Mode=0,2,4,5,6,8,10,11
Messiaen 6th Mode Inverse=0,1,2,4,6,7,8,10
Messiaen 7th Mode=0,1,2,3,5,6,7,8,9,11
Messiaen 7th Mode Inverse=0,2,3,4,5,6,8,9,10,11
Genus Chromaticum=0,1,3,4,5,7,8,9,11
Two-semitone Tritone=0,1,2,6,7,8
Symmetrical Decatonic=0,1,2,4,5,6,7,8,10,11
Van Der Host=0,1,3,5,6,7,9,11
]]},
{"Misc", [[
Algerian Octatonic=0,2,3,5,6,7,8,11
Algerian=0,2,3,6,7,8,11
Eskimo Hexatonic=0,2,4,6,8,9
Eskimo Hexatonic 2=0,2,4,6,8,11
Hamel=0,1,3,5,7,8,10,11
Hawaiian=0,2,3,7,9,11
LG Octatonic=0,1,3,4,5,7,9,10
Pyramid Hexatonic=0,2,3,5,6,9
Nonatonic 2=0,1,3,4,5,6,7,9,10
Symmetrical Nonatonic=0,1,2,4,6,7,8,10,11
]]},
}

local LIB = {}
for _, group in ipairs(SCALE_DATA) do
  local entry = { cat = group[1], scales = {} }
  for line in group[2]:gmatch("[^\n]+") do
    local name, ints = line:match("^(.-)=([%d,]+)$")
    if name then
      local arr = {}
      for n in ints:gmatch("%d+") do arr[#arr + 1] = tonumber(n) end
      entry.scales[#entry.scales + 1] = { name, arr }
    end
  end
  LIB[#LIB + 1] = entry
end

-- ===========================================================================
-- REAPER / ReaImGui environment
-- ===========================================================================
local r = reaper
if not r.ImGui_GetBuiltinPath then
  r.MB("Contrapunctum needs the ReaImGui extension.\nInstall it with ReaPack (ReaTeam Extensions repository).", "Contrapunctum", 0)
  return
end
package.path = r.ImGui_GetBuiltinPath() .. "/?.lua"
local ImGui = require "imgui" "0.9.3"
local ctx = ImGui.CreateContext("Contrapunctum")

math.randomseed(os.time())

local EXT = "Contrapunctum"
local PALETTE = { 0x6fa8dc, 0xd98a4a, 0x8fbc8f, 0xc98bc9, 0xe0c25e, 0x5fb8b0, 0xd9788a, 0x9a9ede }
local DEFAULT_PANS = { -35, 35, -18, 18, -50, 50, -8, 8 }
local NOTE_NAMES = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
local SPB_VALUES = { 2, 3, 4, 6, 8 }
local SPB_LABELS = { "2  (8th notes)", "3  (8th-note triplets)", "4  (16th notes)", "6  (16th triplets)", "8  (32nd notes)" }
local MODES = {
  { "none", "None" },
  { "inversion", "Inversion" },
  { "retrograde", "Retrograde" },
  { "retrogradeOfInversion", "Retrograde of inversion" },
  { "inversionOfRetrograde", "Inversion of retrograde" },
}
local MODE_LABEL = {}
for _, m in ipairs(MODES) do MODE_LABEL[m[1]] = m[2] end
local FIT_LABELS = { "Keep as is", "Quantize to scale", "Transpose to scale" }
local FIT_SHORT = { "as is", "quantized", "transposed" }
local MAX_VOICES = 16
local MAX_STEPS = 512

local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end
local function rgba(c24, a) return (c24 << 8) | (a or 255) end
local function withA(c, a) return (c & 0xFFFFFF00) | a end
local function nativeColor(c24)
  return r.ColorToNative((c24 >> 16) & 255, (c24 >> 8) & 255, c24 & 255) | 0x1000000
end
local function comboStr(list) return table.concat(list, "\0") .. "\0\0" end

-- ===========================================================================
-- Theme: dark = white/grey on black with orange, bright = black/grey on white with blue
-- ===========================================================================
local THEMES = {
  dark = {
    text = 0xE8E8E8FF, dim = 0x8C8C8CFF, bg = 0x0A0A0AFF, panel = 0x121212FF,
    frame = 0x1E1E1EFF, frameHi = 0x2C2C2CFF, border = 0x2E2E2EFF,
    accent = 0xE8872BFF, accentHi = 0xF29A45FF, accentLo = 0xB96A1DFF, onAccent = 0x0A0A0AFF,
    roll = 0x0E0E0EFF, grid = 0x222222FF, bar = 0x3A3A3AFF,
    cell = 0x151515FF, cellBeat = 0x1D1D1DFF, zero = 0x2B2B2BFF, ink = 0x0A0A0AFF,
    ok = 0x9FD79FFF, bad = 0xFF7070FF,
  },
  light = {
    text = 0x1B1B1BFF, dim = 0x6B6B6BFF, bg = 0xFFFFFFFF, panel = 0xF6F7F9FF,
    frame = 0xEDEFF3FF, frameHi = 0xDDE2EAFF, border = 0xD0D5DDFF,
    accent = 0x2F6FD0FF, accentHi = 0x4C86E0FF, accentLo = 0x2559A8FF, onAccent = 0xFFFFFFFF,
    roll = 0xF7F8FAFF, grid = 0xE4E7ECFF, bar = 0xC4CAD4FF,
    cell = 0xF1F3F6FF, cellBeat = 0xE5E8EEFF, zero = 0xD9DEE7FF, ink = 0x14141FFF,
    ok = 0x2E7D32FF, bad = 0xC62828FF,
  },
}
local T = THEMES.dark

local function styleColors(t)
  return {
    Text = t.text, TextDisabled = t.dim, WindowBg = t.bg, ChildBg = t.panel, PopupBg = t.panel, Border = t.border,
    FrameBg = t.frame, FrameBgHovered = t.frameHi, FrameBgActive = t.frameHi,
    Button = t.frame, ButtonHovered = t.frameHi, ButtonActive = t.accent,
    Header = withA(t.accent, 0x66), HeaderHovered = withA(t.accent, 0x88), HeaderActive = withA(t.accent, 0xAA),
    CheckMark = t.accent, SliderGrab = t.accent, SliderGrabActive = t.accentHi, Separator = t.border,
    TitleBg = t.bg, TitleBgActive = t.panel, TitleBgCollapsed = t.bg,
    ScrollbarBg = t.panel, ScrollbarGrab = t.frameHi,
  }
end
local STYLE_COLORS = { dark = styleColors(THEMES.dark), light = styleColors(THEMES.light) }
local COL_ID = {}
for k in pairs(STYLE_COLORS.dark) do
  local ok, id = pcall(function() return ImGui["Col_" .. k] end)
  if ok and id then COL_ID[k] = id end
end
local STYLE_VARS = {
  { name = "FrameRounding", a = 3 }, { name = "GrabRounding", a = 3 }, { name = "ChildRounding", a = 3 },
  { name = "PopupRounding", a = 3 }, { name = "WindowRounding", a = 4 }, { name = "ItemSpacing", a = 8, b = 6 },
}
for _, sv in ipairs(STYLE_VARS) do
  local ok, id = pcall(function() return ImGui["StyleVar_" .. sv.name] end)
  if ok and id then sv.id = id end
end

local function pushTheme()
  local nc, nv = 0, 0
  for k, c in pairs(STYLE_COLORS[T == THEMES.dark and "dark" or "light"]) do
    if COL_ID[k] then ImGui.PushStyleColor(ctx, COL_ID[k], c); nc = nc + 1 end
  end
  for _, sv in ipairs(STYLE_VARS) do
    if sv.id then ImGui.PushStyleVar(ctx, sv.id, sv.a, sv.b); nv = nv + 1 end
  end
  return nc, nv
end

-- ===========================================================================
-- State (persisted in the project) and transient UI state
-- ===========================================================================
local function newState()
  return {
    rootPc = 0, rootOct = 4, scaleCat = 1, scaleIdx = 1,
    spb = 4,                 -- steps per beat (4 = every step is a 16th note)
    gate = 92,               -- note length as % of its step duration
    placeMode = 0,           -- 0 edit cursor, 1 time selection start, 2 region start
    regionNum = -1,
    lenKind = 0,             -- item length: 0 one cycle (extend it in REAPER to loop), 1 fixed bars, 2 fill selection / region
    bars = 8,
    addSynth = true, colorize = true, writeMixer = true, setLoop = false, autoUpdate = true, liveSet = true,
    importFit = 0, importSnap = true,
    dark = true, tab = 1,
    voices = {}, selected = nil,
    nextId = 1, melodyN = 0, cpN = 0, impN = 0,
  }
end

local S = newState()
local ui = {
  status = "", statusBad = false,
  scaleFilter = "", rev = 0,
  dirty = false, dirtyAt = 0, saveDue = false, saveAt = 0,
  regions = {}, regionsAt = -10,
  importHint = "", importOk = false, tracks = {}, tracksAt = -10, tracksWanted = false,
  cacheKey = nil, cache = nil, target = nil,
  tail = nil,   -- steps cut off while a step-count widget is being dragged/edited (restored if you drag back up)
}

local touch  -- forward declaration (defined below)

local function setStatus(msg, bad) ui.status = msg or ""; ui.statusBad = bad and true or false end
local function markSave() ui.saveDue = true; ui.saveAt = r.time_precise() end
function touch()
  ui.rev = ui.rev + 1
  ui.dirty = true; ui.dirtyAt = r.time_precise()
  markSave()
end

local function currentScale()
  local g = LIB[S.scaleCat] or LIB[1]
  local sc = g.scales[S.scaleIdx] or g.scales[1]
  return sc[2], sc[1], g.cat
end
local function currentDegreeSpan() return #(currentScale()) end
local function rootNote() return 12 * (S.rootOct + 1) + S.rootPc end   -- C4 = 60
local function selectedVoice() return voiceById(S.voices, S.selected) end

-- ---------- persistence ----------
local function serialize(v)
  local t = type(v)
  if t == "number" then
    if math.type(v) == "integer" then return tostring(v) end
    return string.format("%.10g", v)
  elseif t == "boolean" then return tostring(v)
  elseif t == "string" then return string.format("%q", v)
  elseif t == "table" then
    local parts, n = {}, #v
    for i = 1, n do parts[#parts + 1] = serialize(v[i]) end
    for k, val in pairs(v) do
      if not (math.type(k) == "integer" and k >= 1 and k <= n) then
        parts[#parts + 1] = "[" .. serialize(k) .. "]=" .. serialize(val)
      end
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return "nil"
end

local function saveState()
  r.SetProjExtState(0, EXT, "state", serialize(S))
end

local function loadState()
  local ok, str = r.GetProjExtState(0, EXT, "state")
  if ok == 0 or not str or str == "" then return end
  local fn = load("return " .. str, "state", "t", {})
  if not fn then return end
  local okRun, data = pcall(fn)
  if not okRun or type(data) ~= "table" then return end
  for k, v in pairs(data) do S[k] = v end
  S.voices = S.voices or {}
  if not LIB[S.scaleCat] or not LIB[S.scaleCat].scales[S.scaleIdx] then S.scaleCat, S.scaleIdx = 1, 1 end
  if not voiceById(S.voices, S.selected) then S.selected = S.voices[1] and S.voices[1].id or nil end
end

-- ===========================================================================
-- Voice model
-- ===========================================================================
local function newMixer(idx)
  return { db = 0, pan = DEFAULT_PANS[(idx % #DEFAULT_PANS) + 1], mute = false, solo = false, vel = 96, chan = 1 }
end

local function newVoice(kind, name)
  local idx = #S.voices
  local id = "v" .. S.nextId
  S.nextId = S.nextId + 1
  return { id = id, name = name, color = PALETTE[(idx % #PALETTE) + 1], kind = kind,
           mixer = newMixer(idx), frozen = false, manage = true }
end

-- Imported voices are source material unless "render" is on; everything else always has a track.
local function hasTrack(v) return v.kind ~= "imported" or v.render == true end
local function renders(v) return hasTrack(v) and not v.frozen end

local function addMelody()
  if #S.voices >= MAX_VOICES then return end
  S.melodyN = S.melodyN + 1
  local v = newVoice("generated", "Melody " .. S.melodyN)
  v.octaveShift, v.degreeShift = 0, 0
  local span = currentDegreeSpan()
  v.steps = randomSteps(32, -span, span)
  S.voices[#S.voices + 1] = v
  S.selected = v.id
  touch()
end

local function addCounterpoint(sourceId, delay)
  if #S.voices >= MAX_VOICES then return end
  local src = voiceById(S.voices, sourceId or S.selected) or S.voices[1]
  if not src then return end
  S.cpN = S.cpN + 1
  local v = newVoice("counterpoint", "Counterpoint " .. S.cpN)
  v.sourceId, v.mode, v.axis, v.free = src.id, "none", 0, false
  v.octaveShift, v.degreeShift = 0, 0
  v.durScale, v.rhyScale, v.linked, v.delaySteps = 100, 100, true, delay or 16
  S.voices[#S.voices + 1] = v
  S.selected = v.id
  touch()
  return v
end

-- ===========================================================================
-- REAPER IO: tracks, items, mixer, regions
-- ===========================================================================
local function findTrackByGuid(g)
  if not g then return nil end
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    if r.GetTrackGUID(tr) == g then return tr end
  end
end

local function itemGuid(it)
  local _, g = r.GetSetMediaItemInfo_String(it, "GUID", "", false)
  return g
end
local function findItemByGuid(g)
  for i = 0, r.CountMediaItems(0) - 1 do
    local it = r.GetMediaItem(0, i)
    if itemGuid(it) == g then return it end
  end
end

-- New voice tracks go right after the last existing voice track (or at the end).
local function ensureTrack(v)
  local tr = findTrackByGuid(v.trackGuid)
  if tr then return tr end
  local insertAt, lastNum = r.CountTracks(0), 0
  for _, o in ipairs(S.voices) do
    local t = findTrackByGuid(o.trackGuid)
    if t then lastNum = math.max(lastNum, r.GetMediaTrackInfo_Value(t, "IP_TRACKNUMBER")) end
  end
  if lastNum > 0 then insertAt = math.floor(lastNum) end   -- 1-based track number == index of the next slot
  r.InsertTrackAtIndex(insertAt, true)
  tr = r.GetTrack(0, insertAt)
  v.trackGuid, v.created = r.GetTrackGUID(tr), true
  r.GetSetMediaTrackInfo_String(tr, "P_EXT:" .. EXT, v.id, true)
  if S.addSynth then r.TrackFX_AddByName(tr, "ReaSynth", false, -1) end
  return tr
end

-- Items written by this script carry the voice id in their P_EXT.
local function generatedBy(it)
  local ok, val = r.GetSetMediaItemInfo_String(it, "P_EXT:" .. EXT, "", false)
  return ok and val or ""
end

local function clearItems(tr, voiceId)
  local removed = 0
  for i = r.CountTrackMediaItems(tr) - 1, 0, -1 do
    local it = r.GetTrackMediaItem(tr, i)
    if generatedBy(it) == voiceId then r.DeleteTrackMediaItem(tr, it); removed = removed + 1 end
  end
  return removed
end

local function applyMixer(v, tr)
  tr = tr or findTrackByGuid(v.trackGuid)
  if not tr then return end
  local m = v.mixer
  r.SetMediaTrackInfo_Value(tr, "D_VOL", m.db <= -60 and 0 or 10 ^ (m.db / 20))
  r.SetMediaTrackInfo_Value(tr, "D_PAN", m.pan / 100)
  r.SetMediaTrackInfo_Value(tr, "B_MUTE", m.mute and 1 or 0)
  r.SetMediaTrackInfo_Value(tr, "I_SOLO", m.solo and 2 or 0)
end

local function pullMixer(v)
  local tr = findTrackByGuid(v.trackGuid)
  if not tr then return false end
  local vol = r.GetMediaTrackInfo_Value(tr, "D_VOL")
  v.mixer.db = vol <= 0.001 and -60 or clamp(20 * math.log(vol, 10), -60, 12)
  v.mixer.pan = math.floor(r.GetMediaTrackInfo_Value(tr, "D_PAN") * 100 + 0.5)
  v.mixer.mute = r.GetMediaTrackInfo_Value(tr, "B_MUTE") > 0
  v.mixer.solo = r.GetMediaTrackInfo_Value(tr, "I_SOLO") > 0
  return true
end

-- ---------- track assignment, item bookkeeping ----------
local function tagTrack(tr, id) r.GetSetMediaTrackInfo_String(tr, "P_EXT:" .. EXT, id, true) end

local function listTracks()
  local out = {}
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    local _, name = r.GetTrackName(tr)
    out[#out + 1] = { guid = r.GetTrackGUID(tr), label = string.format("%d: %s", i + 1, name) }
  end
  return out
end

local function trackTaken(v, guid)
  for _, o in ipairs(S.voices) do if o ~= v and o.trackGuid == guid then return true end end
  return false
end

-- guid = nil: back to "create a new track on Generate". The old track loses its generated items.
local function assignTrack(v, guid)
  r.Undo_BeginBlock2(0)
  local old = findTrackByGuid(v.trackGuid)
  if old then clearItems(old, v.id); tagTrack(old, "") end
  v.placed, v.trackGuid, v.manage, v.created = nil, nil, true, nil
  if guid then
    local tr = findTrackByGuid(guid)
    if tr then tagTrack(tr, v.id); v.trackGuid, v.manage, v.created = guid, false, false end
  end
  r.Undo_EndBlock2(0, "Contrapunctum: assign track", -1)
  r.UpdateArrange()
  ui.tracks = listTracks()
  touch()
end

-- Re-find voice tracks by their tag when the stored GUID no longer matches (e.g. tracks re-imported).
local function relinkTracks()
  local byTag = {}
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    local ok, val = r.GetSetMediaTrackInfo_String(tr, "P_EXT:" .. EXT, "", false)
    if ok and val ~= "" and not byTag[val] then byTag[val] = tr end
  end
  for _, v in ipairs(S.voices) do
    if not findTrackByGuid(v.trackGuid) and byTag[v.id] then v.trackGuid = r.GetTrackGUID(byTag[v.id]) end
  end
end

-- Bounding box (in QN) of the items this script wrote for a voice, or nil.
local function itemSpan(tr, voiceId)
  local s, e
  for i = 0, r.CountTrackMediaItems(tr) - 1 do
    local it = r.GetTrackMediaItem(tr, i)
    if generatedBy(it) == voiceId then
      local p = r.GetMediaItemInfo_Value(it, "D_POSITION")
      local qs = r.TimeMap2_timeToQN(0, p)
      local qe = r.TimeMap2_timeToQN(0, p + r.GetMediaItemInfo_Value(it, "D_LENGTH"))
      s = s and math.min(s, qs) or qs
      e = e and math.max(e, qe) or qe
    end
  end
  return s, e
end

-- End of a voice's item: your own extension, else the project length setting, else exactly one cycle.
local function voiceEndQN(v, target, baseQN, srcEndQN)
  if v.lenQN then return baseQN + v.lenQN end
  if target.lenQN then return baseQN + target.lenQN end
  return srcEndQN
end

-- ---------- regions ----------
local function listRegions()
  local out, i = {}, 0
  while true do
    local ret, isrgn, pos, rend, name, num, color = r.EnumProjectMarkers3(0, i)
    if not ret or ret == 0 then break end
    if isrgn then out[#out + 1] = { num = num, pos = pos, rend = rend, name = name, color = color } end
    i = i + 1
  end
  return out
end

local function findRegion(num)
  if not num then return nil end
  for _, rg in ipairs(listRegions()) do if rg.num == num then return rg end end
end

local function upsertRegion(num, pos, rend, name, color)
  if num and findRegion(num) then
    r.SetProjectMarker3(0, num, true, pos, rend, name, color)
    return num
  end
  return r.AddProjectMarker2(0, true, pos, rend, name, -1, color)
end

local function deleteRegion(num)
  if num and findRegion(num) then r.DeleteProjectMarker(0, num, true) end
end

-- ---------- placement target ----------
-- Always returns a table (so the preview works); target.err is set when the
-- current placement can't be used for generating.
local function resolveTarget(cached)   -- cached: use the periodically refreshed region list
  local base, rangeEnd, err
  if S.placeMode == 1 then
    local ts, te = r.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
    if te - ts > 1e-6 then base, rangeEnd = ts, te else err = "No time selection set" end
  elseif S.placeMode == 2 then
    local rg
    if cached then
      for _, x in ipairs(ui.regions) do if x.num == S.regionNum then rg = x end end
    else
      rg = findRegion(S.regionNum)
    end
    if rg then base, rangeEnd = rg.pos, rg.rend else err = "Pick a region in the Output tab" end
  end
  if S.placeMode == 0 and S.anchorQN then base = r.TimeMap2_QNToTime(0, S.anchorQN) end   -- fixed start, ignores the cursor
  base = base or r.GetCursorPosition()
  local num, den = r.TimeMap_GetTimeSigAtTime(0, base)
  num, den = num or 4, den or 4
  local barQN = num * 4 / den
  local baseQN = r.TimeMap2_timeToQN(0, base)
  local lenQN   -- nil = every item is exactly one cycle long
  if S.lenKind == 1 then
    lenQN = S.bars * barQN
  elseif S.lenKind == 2 and rangeEnd then
    lenQN = math.max(r.TimeMap2_timeToQN(0, rangeEnd) - baseQN, 0.25)
  end
  return { base = base, baseQN = baseQN, lenQN = lenQN, barQN = barQN, err = err }
end

-- ===========================================================================
-- Import: read MIDI notes, store them raw (QN), detect key. Fit + snap are
-- applied live when voices are resolved, so they can be changed any time.
-- ===========================================================================
local function trackGuids(onlySelected)
  local out = {}
  if onlySelected then
    for i = 0, r.CountSelectedTracks(0) - 1 do out[#out + 1] = r.GetTrackGUID(r.GetSelectedTrack(0, i)) end
  else
    for i = 0, r.CountTracks(0) - 1 do out[#out + 1] = r.GetTrackGUID(r.GetTrack(0, i)) end
  end
  return out
end

-- desc = { mode = "items"|"time"|"region", guids = {...}, trackGuids = {...}, t0, t1, regionNum }
local function gatherItems(desc)
  local items, t0, t1 = {}, desc.t0, desc.t1
  if desc.mode == "items" then
    for _, g in ipairs(desc.guids or {}) do
      local it = findItemByGuid(g)
      if it then items[#items + 1] = it end
    end
    if #items == 0 then return nil, "Source items not found (deleted?)" end
    t0, t1 = math.huge, -math.huge
    for _, it in ipairs(items) do
      local p = r.GetMediaItemInfo_Value(it, "D_POSITION")
      t0 = math.min(t0, p)
      t1 = math.max(t1, p + r.GetMediaItemInfo_Value(it, "D_LENGTH"))
    end
  else
    if desc.mode == "region" then
      local rg = findRegion(desc.regionNum)
      if rg then t0, t1 = rg.pos, rg.rend end
    end
    if not t0 or not t1 or t1 - t0 < 1e-6 then return nil, "Empty source range" end
    for _, tg in ipairs(desc.trackGuids or {}) do
      local tr = findTrackByGuid(tg)
      if tr then
        for k = 0, r.CountTrackMediaItems(tr) - 1 do
          local it = r.GetTrackMediaItem(tr, k)
          local p = r.GetMediaItemInfo_Value(it, "D_POSITION")
          if p < t1 and p + r.GetMediaItemInfo_Value(it, "D_LENGTH") > t0 and generatedBy(it) == "" then
            items[#items + 1] = it
          end
        end
      end
    end
    if #items == 0 then return nil, "No MIDI items found in that range" end
  end
  return items, t0, t1
end

-- Returns a table of {qs, qe, pitch} plus originQN / endQN, or nil, errorMessage.
local function readNotes(desc)
  local items, t0, t1 = gatherItems(desc)
  if not items then return nil, t0 end
  local originQN, endQN = r.TimeMap2_timeToQN(0, t0), r.TimeMap2_timeToQN(0, t1)
  local notes = {}
  for _, it in ipairs(items) do
    local take = r.GetActiveTake(it)
    if take and r.TakeIsMIDI(take) then
      local ip = r.GetMediaItemInfo_Value(it, "D_POSITION")
      local itS = r.TimeMap2_timeToQN(0, ip)
      local itE = r.TimeMap2_timeToQN(0, ip + r.GetMediaItemInfo_Value(it, "D_LENGTH"))
      local lo, hi = math.max(itS, originQN) - 1e-6, math.min(itE, endQN) - 1e-6
      local _, noteCount = r.MIDI_CountEvts(take)
      for i = 0, noteCount - 1 do
        local ok, _, muted, sp, ep, _, pitch = r.MIDI_GetNote(take, i)
        if ok and not muted then
          local qs = r.MIDI_GetProjQNFromPPQPos(take, sp)
          local qe = r.MIDI_GetProjQNFromPPQPos(take, ep)
          if qs >= lo and qs < hi then notes[#notes + 1] = { qs = qs, qe = math.min(qe, endQN), pitch = pitch } end
        end
      end
    end
  end
  if #notes == 0 then return nil, "No (unmuted) MIDI notes found in the source" end
  return notes, originQN, endQN
end

local function applyImported(v, notes, originQN, endQN)
  table.sort(notes, function(a, b)
    if a.qs ~= b.qs then return a.qs < b.qs end
    return a.pitch < b.pitch
  end)
  local raw = { p = {}, s = {}, d = {} }
  for i, nt in ipairs(notes) do
    raw.p[i], raw.s[i], raw.d[i] = nt.pitch, nt.qs - originQN, math.max(nt.qe - nt.qs, 0.01)
  end
  v.raw, v.srcLenQN = raw, math.max(1, endQN - originQN)
end

local function setSrcScale(v, cat, idx)
  v.srcCat, v.srcIdx = cat, idx
  v.srcScale = copy(LIB[cat].scales[idx][2])
end

local function detectInto(v)
  local best = detectScale(v.raw.p, v.raw.d, LIB)
  if best then v.srcRoot = best.root; setSrcScale(v, best.cat, best.idx) end
end

local function countOutside(pitches, scale, root)
  local inSet, n = {}, 0
  for _, iv in ipairs(scale) do inSet[iv] = true end
  for _, p in ipairs(pitches) do if not inSet[(p - root) % 12] then n = n + 1 end end
  return n
end

-- Picks the source automatically: selected items > time selection > region under the edit cursor.
-- Returns desc, label  or  nil, message.
local function describeImportSource(build)   -- build = false: only the label (cheap, used for the hint)
  local nItems = r.CountSelectedMediaItems(0)
  if nItems > 0 then
    local guids = {}
    if build then
      for i = 0, nItems - 1 do guids[#guids + 1] = itemGuid(r.GetSelectedMediaItem(0, i)) end
    end
    return { mode = "items", guids = guids }, nItems == 1 and "1 selected item" or (nItems .. " selected items")
  end
  local selTracks = r.CountSelectedTracks(0) > 0
  local ts, te = r.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
  local where = selTracks and "selected tracks" or "all tracks"
  if te - ts > 1e-6 then
    return { mode = "time", trackGuids = build and trackGuids(selTracks) or {}, t0 = ts, t1 = te }, "time selection, " .. where
  end
  local cur = r.GetCursorPosition()
  for _, rg in ipairs(ui.regions) do
    if cur >= rg.pos and cur < rg.rend then
      return { mode = "region", trackGuids = build and trackGuids(selTracks) or {}, regionNum = rg.num, t0 = rg.pos, t1 = rg.rend },
        "region " .. (rg.name ~= "" and rg.name or rg.num) .. ", " .. where
    end
  end
  return nil, "Select MIDI items, a time range, or put the cursor in a region."
end

local function importVoice()
  if #S.voices >= MAX_VOICES then setStatus("Voice limit reached", true); return end
  local desc, label = describeImportSource(true)
  if not desc then setStatus(label, true); return end
  local notes, originQN, endQN = readNotes(desc)
  if not notes then setStatus(originQN, true); return end
  S.impN = S.impN + 1
  local v = newVoice("imported", "Source " .. S.impN)
  v.src, v.fit, v.snap, v.render = desc, S.importFit, S.importSnap, false
  applyImported(v, notes, originQN, endQN)
  detectInto(v)
  S.voices[#S.voices + 1] = v
  S.selected = v.id
  local out = countOutside(v.raw.p, (currentScale()), rootNote())
  local msg = string.format("Imported %d notes from %s", #v.raw.p, label)
  if v.fit == 0 and out > 0 then msg = msg .. string.format(" (%d outside the scale)", out) end
  setStatus(msg, false)
  touch()
end

local function reimportVoice(v)
  if not v.src then setStatus("This voice has no stored source", true); return end
  local notes, originQN, endQN = readNotes(v.src)
  if not notes then setStatus(originQN, true); return end
  applyImported(v, notes, originQN, endQN)
  setStatus(string.format("Re-read %d notes", #v.raw.p), false)
  touch()
end

-- Projects saved by older versions: convert imported voices to the raw QN form, drop retired fields.
local function migrate()
  if not S.liveSet then S.autoUpdate, S.liveSet = true, true end   -- Live became the default
  for _, v in ipairs(S.voices) do
    if v.manage == nil then v.manage = true end
    v.out, v.lenBars = nil, nil
    if v.kind == "imported" then
      if not v.raw then
        local k = v.spb or 4
        local raw = { p = {}, s = {}, d = {} }
        for i, p in ipairs(v.notes or {}) do
          raw.p[i], raw.s[i], raw.d[i] = p, (v.rhythm[i] or 0) / k, (v.durations[i] or 1) / k
        end
        v.raw, v.srcLenQN = raw, (v.length or k) / k
        v.notes, v.rhythm, v.durations, v.length, v.spb = nil, nil, nil, nil, nil
      end
      if not v.srcLenQN then v.srcLenQN, v.lenQN = v.lenQN or 4, nil end   -- 1.1/1.2 stored it as lenQN
      v.fit = v.fit or 0
      if v.snap == nil then v.snap = true end
      v.render = v.render or false
      if not v.srcScale and #v.raw.p > 0 then detectInto(v) end
    end
  end
end

-- Earlier versions wrote regions that stack in the ruler; remove the ones this script made.
local function cleanupRegions()
  if S.wholeRegionNum then
    local rg = findRegion(S.wholeRegionNum)
    if rg and rg.name == "Contrapunctum" then deleteRegion(S.wholeRegionNum) end
    S.wholeRegionNum = nil
  end
  for _, v in ipairs(S.voices) do
    if v.regionNum then
      local rg = findRegion(v.regionNum)
      if rg and rg.name == v.name then deleteRegion(v.regionNum) end
      v.regionNum = nil
    end
  end
end

-- ===========================================================================
-- Generate: render every melody / counterpoint voice as MIDI on its own track
-- ===========================================================================
local function doGenerate(silent)
  local target = resolveTarget()
  if target.err then setStatus(target.err, true); return end
  if S.placeMode == 0 and not S.anchorQN then S.anchorQN = target.baseQN; markSave() end   -- pin the start at the edit cursor
  local resolved = resolveVoices(S.voices, (currentScale()), rootNote(), S.spb)
  local spb = S.spb
  local nVoices, nNotes, nKept, pieceEndQN = 0, 0, 0, target.baseQN

  for _, v in ipairs(S.voices) do
    if renders(v) then
      local tr = ensureTrack(v)

      -- What you did to the item in REAPER is remembered: moving it shifts the voice, resizing it sets its length.
      if v.placed then
        local s, e = itemSpan(tr, v.id)
        if s then
          if math.abs(s - v.placed.s) > 1e-3 then v.shift = (v.shift or 0) + (s - v.placed.s) end
          if math.abs((e - s) - (v.placed.e - v.placed.s)) > 1e-3 then
            v.lenQN = math.max(e - (target.baseQN + (v.shift or 0)), 0.25)
          end
        end
      end
      if v.shift or v.lenQN then nKept = nKept + 1 end
      local baseQN = target.baseQN + (v.shift or 0)

      -- One cycle of the voice becomes the item's source; REAPER loops it when the item is extended.
      local voice = resolved[v.id]
      local cs, ce = voiceSpan(voice)
      local events = {}
      if ce > cs then
        local gate = v.kind == "imported" and 100 or S.gate
        for _, ev in ipairs(expandVoice(voice, math.huge, gate, false)) do
          local pos = ev.pos
          if pos < cs and cs - pos < 1e-6 then pos = cs end
          pos = cs + (pos - cs) % (ce - cs)
          local len = math.min(ev.len, ce - pos)
          if len > 0.01 then events[#events + 1] = { pos = pos, len = len, pitch = ev.pitch } end
        end
      end

      clearItems(tr, v.id)
      v.placed = nil
      if v.manage ~= false then
        r.GetSetMediaTrackInfo_String(tr, "P_NAME", v.name, true)
        if S.colorize then r.SetMediaTrackInfo_Value(tr, "I_CUSTOMCOLOR", nativeColor(v.color)) end
        if S.writeMixer then applyMixer(v, tr) end
      end

      if #events > 0 then
        local sQN = baseQN + cs / spb
        local srcEndQN = baseQN + ce / spb
        local itemEndQN = voiceEndQN(v, target, baseQN, srcEndQN)
        local item = itemEndQN > sQN + 1e-6 and r.CreateNewMIDIItemInProj(tr, sQN, srcEndQN, true)
        if item then
          local take = r.GetActiveTake(item)
          local chan = clamp(math.floor(v.mixer.chan), 1, 16) - 1
          local vel = clamp(math.floor(v.mixer.vel), 1, 127)
          for _, ev in ipairs(events) do
            local sp = r.MIDI_GetPPQPosFromProjQN(take, baseQN + ev.pos / spb)
            local ep = r.MIDI_GetPPQPosFromProjQN(take, baseQN + (ev.pos + ev.len) / spb)
            r.MIDI_InsertNote(take, false, false, sp, ep, chan, ev.pitch, vel, true)
          end
          r.MIDI_Sort(take)
          r.SetMediaItemInfo_Value(item, "B_LOOPSRC", 1)
          if math.abs(itemEndQN - srcEndQN) > 1e-9 then
            local pos = r.GetMediaItemInfo_Value(item, "D_POSITION")
            r.SetMediaItemInfo_Value(item, "D_LENGTH", r.TimeMap2_QNToTime(0, itemEndQN) - pos)
          end
          r.GetSetMediaItemTakeInfo_String(take, "P_NAME", v.name, true)
          r.GetSetMediaItemInfo_String(item, "P_EXT:" .. EXT, v.id, true)
          if S.colorize then r.SetMediaItemInfo_Value(item, "I_CUSTOMCOLOR", nativeColor(v.color)) end
          local ip = r.GetMediaItemInfo_Value(item, "D_POSITION")
          local il = r.GetMediaItemInfo_Value(item, "D_LENGTH")
          v.placed = { s = r.TimeMap2_timeToQN(0, ip), e = r.TimeMap2_timeToQN(0, ip + il) }
          if v.placed.e > pieceEndQN then pieceEndQN = v.placed.e end
          nNotes = nNotes + #events
        end
      end
      nVoices = nVoices + 1
    end
  end

  if S.setLoop and pieceEndQN > target.baseQN then
    r.GetSet_LoopTimeRange2(0, true, true, target.base, r.TimeMap2_QNToTime(0, pieceEndQN), false)
    r.GetSetRepeat(1)
  end
  local msg = string.format("Generated %d voice(s), %d notes", nVoices, nNotes)
  if nKept > 0 then msg = msg .. string.format(", %d with your item edits", nKept) end
  if not silent then setStatus(msg, false) end
end

local function generate(silent)
  r.PreventUIRefresh(1)
  if not silent then r.Undo_BeginBlock2(0) end
  local ok, err = xpcall(doGenerate, debug.traceback, silent)
  if not silent then r.Undo_EndBlock2(0, "Contrapunctum: generate", -1) end
  r.PreventUIRefresh(-1)
  r.UpdateArrange()
  if not ok then
    setStatus("Error while generating (see console)", true)
    r.ShowConsoleMsg(tostring(err) .. "\n")
  elseif not silent then
    r.MarkProjectDirty(0)
  end
end

local function clearAllGenerated()
  r.Undo_BeginBlock2(0)
  local n = 0
  for _, v in ipairs(S.voices) do
    local tr = findTrackByGuid(v.trackGuid)
    if tr and not v.frozen then n = n + clearItems(tr, v.id); v.placed = nil end
  end
  r.Undo_EndBlock2(0, "Contrapunctum: clear generated items", -1)
  r.UpdateArrange()
  S.anchorQN = nil
  setStatus(string.format("Removed %d generated item(s)", n), false)
end

-- Takes a voice out of the project: its generated items go; its track goes too if asked and nothing else is on it.
local function dropVoiceTrack(v, deleteTrack)
  local tr = findTrackByGuid(v.trackGuid)
  local note
  if tr then
    clearItems(tr, v.id)
    if deleteTrack and r.CountTrackMediaItems(tr) == 0 then
      r.DeleteTrack(tr)
    else
      tagTrack(tr, "")
      if deleteTrack then note = "track kept, it holds other items" end
    end
  end
  deleteRegion(v.regionNum)
  return note
end

-- Tracks this script created go with their voice; tracks you assigned yourself are only emptied.
local function deletesTrack(v) return v.created == true or (v.created == nil and v.manage ~= false) end

local function removeVoice(id, deleteTrack)
  local idx
  for i, v in ipairs(S.voices) do if v.id == id then idx = i end end
  if not idx then return end
  local v = S.voices[idx]
  r.Undo_BeginBlock2(0)
  local note = dropVoiceTrack(v, deleteTrack)
  r.Undo_EndBlock2(0, "Contrapunctum: remove voice", -1)
  setStatus(string.format("Removed %s%s", v.name, note and (" (" .. note .. ")") or ""), false)
  table.remove(S.voices, idx)
  -- Anything derived from the removed voice gets re-pointed (or becomes a melody).
  for _, o in ipairs(S.voices) do
    if o.kind == "counterpoint" and o.sourceId == id then
      local fallback
      for _, c in ipairs(S.voices) do
        if c.id ~= o.id and not wouldCreateCycle(S.voices, o, c.id) then fallback = c; break end
      end
      if fallback then
        o.sourceId = fallback.id
      else
        local span = currentDegreeSpan()
        o.kind, o.steps, o.sourceId = "generated", randomSteps(32, -span, span), nil
        o.octaveShift, o.degreeShift = o.octaveShift or 0, o.degreeShift or 0
      end
    end
  end
  if S.selected == id then
    local nv = S.voices[math.min(idx, #S.voices)]
    S.selected = nv and nv.id or nil
  end
  r.UpdateArrange()
  touch()
end

local function removeVoiceAuto(v) removeVoice(v.id, deletesTrack(v)) end

-- Everything this script made: all voices, their generated items and the tracks it created.
local function clearAll()
  r.Undo_BeginBlock2(0)
  local kept = 0
  for _, v in ipairs(S.voices) do
    if dropVoiceTrack(v, deletesTrack(v)) then kept = kept + 1 end
  end
  r.Undo_EndBlock2(0, "Contrapunctum: clear all", -1)
  S.voices, S.selected, S.nextId = {}, nil, 1
  S.melodyN, S.cpN, S.impN = 0, 0, 0
  S.anchorQN = nil
  r.UpdateArrange()
  setStatus(kept > 0 and string.format("Cleared all (%d track(s) kept: they hold other items)", kept) or "Cleared all", false)
  touch()
  ui.dirty = false
end

loadState()
migrate()
cleanupRegions()
relinkTracks()
do
  local anyTrack = false
  for _, v in ipairs(S.voices) do if findTrackByGuid(v.trackGuid) then anyTrack = true; break end end
  if not anyTrack then S.anchorQN = nil end
end
ui.tracks = listTracks()

-- ===========================================================================
-- UI helpers
-- ===========================================================================
local CF_BORDER = ImGui.ChildFlags_Border

-- Cached resolve + expansion, rebuilt only when the model or placement changes. The preview shows one extra
-- loop after the items end (dimmed) so the interplay of the voices is visible.
local function getCache()
  local t = ui.target
  local key = table.concat({ ui.rev, S.spb, S.gate, t.lenQN or "c", t.barQN }, ":")
  if ui.cacheKey ~= key then
    local spb = S.spb
    local resolved = resolveVoices(S.voices, (currentScale()), rootNote(), spb)
    local info, maxEnd, maxStart, maxPeriod, anyEnd = {}, 0, 0, 1, 16
    for _, v in ipairs(S.voices) do
      local cs, ce = voiceSpan(resolved[v.id])
      local endStep = v.lenQN and v.lenQN * spb or (t.lenQN and t.lenQN * spb or ce)
      info[v.id] = { endStep = endStep }
      anyEnd = math.max(anyEnd, ce)
      if hasTrack(v) then
        maxEnd = math.max(maxEnd, endStep)
        maxStart = math.max(maxStart, cs)
        maxPeriod = math.max(maxPeriod, ce - cs)
      end
    end
    local total = math.max(maxEnd, maxStart + 2 * maxPeriod, anyEnd)
    local events = {}
    for _, v in ipairs(S.voices) do
      events[v.id] = expandVoice(resolved[v.id], total, v.kind == "imported" and 100 or S.gate, hasTrack(v))
    end
    ui.cache = { resolved = resolved, events = events, info = info, totalSteps = total }
    ui.cacheKey = key
  end
  return ui.cache
end

-- Double-click a slider to put it back to its default; the value stays pinned until the mouse is released.
local function resetGesture(key)
  if ImGui.IsItemHovered(ctx) and ImGui.IsMouseDoubleClicked(ctx, 0) then ui.holdKey = key end
  if ui.holdKey == key then
    if ImGui.IsMouseDown(ctx, 0) then return true end
    ui.holdKey = nil
  end
  return false
end

local function sInt(label, tbl, key, lo, hi, fmt, default)
  local ch, nv = ImGui.SliderInt(ctx, label, tbl[key], lo, hi, fmt)
  if default and resetGesture(label .. (tbl.id or "")) then nv, ch = default, tbl[key] ~= default end
  if ch then tbl[key] = nv; touch() end
  return ch
end

local function check(label, key, onChange)
  local ch, nv = ImGui.Checkbox(ctx, label, S[key])
  if ch then S[key] = nv; markSave(); if onChange then onChange() end end
  return ch
end

local function tip(text)
  if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, text) end
end

local function toggle(label, on, colOn, small)
  if on then
    ImGui.PushStyleColor(ctx, ImGui.Col_Button, colOn)
    ImGui.PushStyleColor(ctx, ImGui.Col_Text, T.onAccent)
  end
  local clicked
  if small then clicked = ImGui.SmallButton(ctx, label) else clicked = ImGui.Button(ctx, label) end
  if on then ImGui.PopStyleColor(ctx, 2) end
  return clicked
end

local function accentButton(label)
  ImGui.PushStyleColor(ctx, ImGui.Col_Button, T.accent)
  ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, T.accentHi)
  ImGui.PushStyleColor(ctx, ImGui.Col_ButtonActive, T.accentLo)
  ImGui.PushStyleColor(ctx, ImGui.Col_Text, T.onAccent)
  local clicked = ImGui.Button(ctx, label)
  ImGui.PopStyleColor(ctx, 4)
  return clicked
end

local function regionCombo(label, key)
  local items, cur, found = {}, 0, false
  for i, rg in ipairs(ui.regions) do
    items[i] = string.format("%d: %s  (%s)", rg.num, rg.name ~= "" and rg.name or "unnamed", r.format_timestr_pos(rg.pos, "", 0))
    if rg.num == S[key] then cur = i - 1; found = true end
  end
  if #items == 0 then ImGui.TextDisabled(ctx, "No regions in this project"); return end
  if not found then S[key] = ui.regions[1].num end
  local ch, ni = ImGui.Combo(ctx, label, cur, comboStr(items))
  if ch then S[key] = ui.regions[ni + 1].num; touch() end
end

local function scaleName(cat, idx)
  local g = LIB[cat] or LIB[1]
  return (g.scales[idx] or g.scales[1])[1]
end

-- Button showing the scale; click opens a searchable list. onPick(cat, idx).
local function scalePicker(id, cat, idx, onPick, width)
  if ImGui.Button(ctx, scaleName(cat, idx) .. "##btn" .. id, width or -1, 0) then
    ui.scaleFilter = ""
    ImGui.OpenPopup(ctx, "pop" .. id)
  end
  if ImGui.BeginPopup(ctx, "pop" .. id) then
    if ImGui.IsWindowAppearing(ctx) then ImGui.SetKeyboardFocusHere(ctx) end
    ImGui.SetNextItemWidth(ctx, 280)
    local ch, txt = ImGui.InputTextWithHint(ctx, "##flt", "search", ui.scaleFilter)
    if ch then ui.scaleFilter = txt end
    local filter = ui.scaleFilter:lower()
    if ImGui.BeginChild(ctx, "##lst", 280, 340) then
      for ci, g in ipairs(LIB) do
        local open = filter ~= "" or ImGui.CollapsingHeader(ctx, g.cat .. " (" .. #g.scales .. ")##c" .. ci,
          nil, (ci == cat) and ImGui.TreeNodeFlags_DefaultOpen or 0)
        if open then
          for si, sc in ipairs(g.scales) do
            if filter == "" or sc[1]:lower():find(filter, 1, true) then
              if ImGui.Selectable(ctx, sc[1] .. "##s" .. ci .. "_" .. si, ci == cat and si == idx) then
                onPick(ci, si)
                ImGui.CloseCurrentPopup(ctx)
              end
              if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, table.concat(sc[2], " ")) end
            end
          end
        end
      end
      ImGui.EndChild(ctx)
    end
    ImGui.EndPopup(ctx)
  end
end

local function setProjectScale(ci, si)
  S.scaleCat, S.scaleIdx = ci, si
  local span = currentDegreeSpan()
  for _, v in ipairs(S.voices) do
    if v.kind == "generated" then
      for _, s in ipairs(v.steps) do s.degree = clamp(s.degree, -span, span) end
      v.degreeShift = clamp(v.degreeShift, -span, span)
    end
  end
  touch()
end

-- ---------- score preview ----------
local function uiRoll()
  local cache, target = getCache(), ui.target
  local w = ImGui.GetContentRegionAvail(ctx)
  local h = 170
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  ImGui.Dummy(ctx, w, h)
  local dl = ImGui.GetWindowDrawList(ctx)
  ImGui.DrawList_AddRectFilled(dl, x0, y0, x0 + w, y0 + h, T.roll, 3)

  local padL, padR, padT, padB = 36, 8, 6, 18
  local iw, ih = w - padL - padR, h - padT - padB
  local lo, hi = 127, 0
  for _, v in ipairs(S.voices) do
    for _, ev in ipairs(cache.events[v.id] or {}) do
      if ev.pitch < lo then lo = ev.pitch end
      if ev.pitch > hi then hi = ev.pitch end
    end
  end
  if lo > hi then lo, hi = 48, 72 end
  lo, hi = lo - 2, hi + 2
  local total = math.max(cache.totalSteps, 1)
  local pxStep = iw / total
  local noteH = ih / (hi - lo)
  local function X(step) return x0 + padL + step * pxStep end
  local function Y(pitch) return y0 + padT + (hi - pitch) * noteH end

  local barSteps = math.max(1, target.barQN * S.spb)
  local beatSteps = S.spb
  local bars = math.ceil(total / barSteps)
  local labelEvery = math.max(1, math.ceil(46 / math.max(barSteps * pxStep, 1)))
  for b = 0, math.ceil(total / beatSteps) do
    local s = b * beatSteps
    if s <= total then
      local isBar = (s % barSteps) < 1e-6
      ImGui.DrawList_AddLine(dl, X(s), y0 + padT, X(s), y0 + h - padB, isBar and T.bar or T.grid, 1)
    end
  end
  for b = 0, bars - 1, labelEvery do
    ImGui.DrawList_AddText(dl, X(b * barSteps) + 3, y0 + h - padB + 3, T.dim, tostring(b + 1))
  end
  for m = math.ceil(lo / 12) * 12, hi, 12 do
    ImGui.DrawList_AddLine(dl, x0 + padL, Y(m), x0 + w - padR, Y(m), T.bar, 1)
    ImGui.DrawList_AddText(dl, x0 + 4, Y(m) - 6, T.dim, "C" .. (math.floor(m / 12) - 1))
  end

  -- imported sources dimmed underneath, then counterpoint, then melodies
  local function drawKind(kind, alpha)
    for _, v in ipairs(S.voices) do
      if v.kind == kind then
        local a = (v.mixer.mute and hasTrack(v)) and 60 or alpha
        local endStep = hasTrack(v) and cache.info[v.id].endStep or math.huge
        for _, ev in ipairs(cache.events[v.id] or {}) do
          local rx = X(ev.pos)
          local col = rgba(v.color, ev.pos >= endStep - 1e-6 and math.floor(a * 0.35) or a)
          ImGui.DrawList_AddRectFilled(dl, rx, Y(ev.pitch) - noteH * 0.4, math.max(rx + 2, rx + ev.len * pxStep - 1),
            Y(ev.pitch) + noteH * 0.4, col, 1)
        end
      end
    end
  end
  drawKind("imported", 90)
  drawKind("counterpoint", 235)
  drawKind("generated", 235)

  if (r.GetPlayState() & 1) == 1 then
    local step = (r.TimeMap2_timeToQN(0, r.GetPlayPosition()) - target.baseQN) * S.spb
    if step >= 0 and step <= total then
      ImGui.DrawList_AddLine(dl, X(step), y0 + padT, X(step), y0 + h - padB, withA(T.text, 0xC0), 1.5)
    end
  end
end

-- ---------- step sequencer ----------
-- Steps cut off while a step-count widget is being dragged/edited are parked in ui.tail,
-- so shrinking and then growing again (same drag, or typing a number) doesn't lose your notes.
local function setStepCount(v, n)
  n = clamp(n, 1, MAX_STEPS)
  local cur, tail = v.steps, ui.tail
  if n > #cur then
    for i = #cur + 1, n do
      cur[i] = (tail and tail[i]) or { rest = true, tie = false, degree = 0 }
      if tail then tail[i] = nil end
    end
  else
    for i = #cur, n + 1, -1 do
      if tail then tail[i] = cur[i] end
      cur[i] = nil
    end
  end
end

local function uiSequencer(v)
  local span = currentDegreeSpan()
  local dMin, dMax = -span, span
  local lanes = dMax - dMin + 1
  local colW, colH = 28, 180
  local rowH = colH / lanes
  local n = #v.steps

  -- step count: slider (1..MAX_STEPS) + number box, always in sync
  ImGui.SetNextItemWidth(ctx, 220)
  local cs, ns = ImGui.SliderInt(ctx, "##stepsl", n, 1, MAX_STEPS, "%d steps")
  if ImGui.IsItemActivated(ctx) then ui.tail = {} end
  if cs then setStepCount(v, ns); touch() end
  if ImGui.IsItemDeactivated(ctx) then ui.tail = nil end
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 70)
  local cn, nn = ImGui.InputInt(ctx, "##stepnum", #v.steps, 0, 0)
  if ImGui.IsItemActivated(ctx) then ui.tail = {} end
  if cn then setStepCount(v, nn); touch() end
  if ImGui.IsItemDeactivated(ctx) then ui.tail = nil end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Random") then v.steps = randomSteps(#v.steps, dMin, dMax); touch() end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Clear") then
    for i = 1, #v.steps do v.steps[i] = { rest = true, tie = false, degree = 0 } end
    touch()
  end
  ImGui.SameLine(ctx)
  ImGui.TextDisabled(ctx, "(?)")
  tip("Drag: paint pitch\nRight-click: rest\nShift+click: tie\nCtrl+click the slider to type a step count")

  n = #v.steps
  if ImGui.BeginChild(ctx, "seqscroll", 0, colH + 34, CF_BORDER, ImGui.WindowFlags_HorizontalScrollbar) then
    local x0, y0 = ImGui.GetCursorScreenPos(ctx)
    ImGui.InvisibleButton(ctx, "seqgrid", n * colW, colH + 18)
    local dl = ImGui.GetWindowDrawList(ctx)

    local mx, my = ImGui.GetMousePos(ctx)
    local col = clamp(math.floor((mx - x0) / colW) + 1, 1, n)
    local lane = clamp(math.floor((my - y0) / rowH), 0, lanes - 1)
    local deg = dMax - lane
    local shift = (ImGui.GetKeyMods(ctx) & ImGui.Mod_Shift) ~= 0
    if ImGui.IsItemHovered(ctx) and ImGui.IsMouseClicked(ctx, 1) then
      local s = v.steps[col]
      s.rest = not s.rest
      s.tie = false
      touch()
    elseif ImGui.IsItemClicked(ctx, 0) and shift then
      local s = v.steps[col]
      if col > 1 then s.tie = not s.tie; if s.tie then s.rest = false end; touch() end
    elseif ImGui.IsItemActive(ctx) and not shift and my >= y0 - 4 and my <= y0 + colH + 4 then
      local s = v.steps[col]
      if s.rest or s.degree ~= deg then s.rest = false; s.degree = deg; touch() end
    end

    for i = 1, n do
      local s = v.steps[i]
      local cx = x0 + (i - 1) * colW
      local beatStart = ((i - 1) % S.spb) == 0
      ImGui.DrawList_AddRectFilled(dl, cx + 1, y0, cx + colW - 1, y0 + colH, beatStart and T.cellBeat or T.cell)
      local zy = y0 + dMax * rowH
      ImGui.DrawList_AddRectFilled(dl, cx + 1, zy, cx + colW - 1, zy + rowH, T.zero)
      local by = y0 + (dMax - clamp(s.degree, dMin, dMax)) * rowH
      local alpha = s.rest and 40 or (s.tie and 150 or 255)
      local left = (s.tie and not s.rest) and cx - 1 or cx + 3
      ImGui.DrawList_AddRectFilled(dl, left, by + 1, cx + colW - 3, by + rowH - 1, rgba(v.color, alpha), 2)
      if not s.rest and rowH >= 11 then
        ImGui.DrawList_AddText(dl, cx + 7, by, T.ink, (s.degree > 0 and "+" or "") .. s.degree)
      end
      ImGui.DrawList_AddText(dl, cx + 4, y0 + colH + 3, beatStart and T.text or T.dim, tostring(i))
    end
    ImGui.EndChild(ctx)
  end
end

-- ---------- shared voice controls ----------
local function uiTransposition(v)
  ImGui.SeparatorText(ctx, "Transposition")
  sInt("Octave", v, "octaveShift", -3, 3, nil, 0)
  local span = currentDegreeSpan()
  v.degreeShift = clamp(v.degreeShift, -span, span)
  sInt("Degree (diatonic)", v, "degreeShift", -span, span, nil, 0)
end

-- ---------- mixer tab ----------
local function uiMixerTab()
  if ImGui.Button(ctx, "Read from REAPER tracks") then
    for _, v in ipairs(S.voices) do if hasTrack(v) then pullMixer(v) end end
    markSave()
  end
  tip("Reads volume / pan / mute / solo of each voice's track back into this window.")
  ImGui.TextDisabled(ctx, "Double-click a slider to reset it.")
  ImGui.Spacing(ctx)
  local any = false
  for _, v in ipairs(S.voices) do
    if hasTrack(v) then
      any = true
      local m = v.mixer
      ImGui.PushID(ctx, v.id)
      local x, y = ImGui.GetCursorScreenPos(ctx)
      ImGui.DrawList_AddRectFilled(ImGui.GetWindowDrawList(ctx), x, y + 1, x + 5, y + 17, rgba(v.color, 255), 2)
      ImGui.SetCursorPosX(ctx, ImGui.GetCursorPosX(ctx) + 12)
      ImGui.Text(ctx, v.name)
      ImGui.SameLine(ctx, 170)
      ImGui.SetNextItemWidth(ctx, 150)
      local c1, db = ImGui.SliderDouble(ctx, "##vol", m.db, -60, 12, m.db <= -60 and "-inf dB" or "%.1f dB")
      if resetGesture("vol" .. v.id) then db, c1 = 0, m.db ~= 0 end
      if c1 then m.db = db; applyMixer(v); markSave() end
      ImGui.SameLine(ctx)
      ImGui.SetNextItemWidth(ctx, 110)
      local c2, pan = ImGui.SliderInt(ctx, "##pan", m.pan, -100, 100, "pan %d")
      if resetGesture("pan" .. v.id) then pan, c2 = 0, m.pan ~= 0 end
      if c2 then m.pan = pan; applyMixer(v); markSave() end
      ImGui.SameLine(ctx)
      if toggle("M##m", m.mute, 0xD9704AFF) then m.mute = not m.mute; applyMixer(v); markSave() end
      ImGui.SameLine(ctx)
      if toggle("S##s", m.solo, 0x4C9A4CFF) then m.solo = not m.solo; applyMixer(v); markSave() end
      ImGui.SameLine(ctx)
      ImGui.SetNextItemWidth(ctx, 90)
      local c3, vel = ImGui.SliderInt(ctx, "##vel", m.vel, 1, 127, "vel %d")
      if resetGesture("vel" .. v.id) then vel, c3 = 96, m.vel ~= 96 end
      if c3 then m.vel = vel; touch() end
      ImGui.SameLine(ctx)
      ImGui.SetNextItemWidth(ctx, 80)
      local c4, chn = ImGui.SliderInt(ctx, "##chan", m.chan, 1, 16, "ch %d")
      if resetGesture("chan" .. v.id) then chn, c4 = 1, m.chan ~= 1 end
      if c4 then m.chan = chn; touch() end
      ImGui.PopID(ctx)
    end
  end
  if not any then ImGui.TextDisabled(ctx, "No voices with a track yet.") end
end

local function uiTrackRow(v)
  ui.tracksWanted = true
  local items, guids, cur = { "New track on Generate" }, { false }, 0
  for _, t in ipairs(ui.tracks) do
    if t.guid == v.trackGuid or not trackTaken(v, t.guid) then
      items[#items + 1] = t.label
      guids[#guids + 1] = t.guid
      if t.guid == v.trackGuid then cur = #items - 1 end
    end
  end
  ImGui.SetNextItemWidth(ctx, 240)
  local ch, ni = ImGui.Combo(ctx, "Track", cur, comboStr(items))
  if ch then assignTrack(v, guids[ni + 1] or nil) end
  tip("Where this voice is written. Picking an existing track leaves its name and color alone.")
  local tr = findTrackByGuid(v.trackGuid)
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, "Use selected") then
    local sel = r.GetSelectedTrack(0, 0)
    if sel then assignTrack(v, r.GetTrackGUID(sel)) else setStatus("Select a track first", true) end
  end
  if tr then
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, "Show") then
      r.SetOnlyTrackSelected(tr)
      r.Main_OnCommand(40913, 0)   -- scroll selected track into view
    end
    ImGui.SameLine(ctx)
    if v.shift or v.lenQN then
      if ImGui.SmallButton(ctx, "Reset edits") then v.shift, v.lenQN = nil, nil; touch() end
      tip("Forget the moves / extensions you made to this voice's item in REAPER.")
      ImGui.SameLine(ctx)
    end
    if ImGui.SmallButton(ctx, "Clear items") then
      r.Undo_BeginBlock2(0)
      clearItems(tr, v.id)
      v.placed = nil
      r.Undo_EndBlock2(0, "Contrapunctum: clear voice items", -1)
      r.UpdateArrange()
    end
  end
  local cm, nm = ImGui.Checkbox(ctx, "Rename and color this track", v.manage ~= false)
  if cm then v.manage = nm; markSave() end
  local cf, nf = ImGui.Checkbox(ctx, "Freeze (never overwrite this voice's items)", v.frozen)
  if cf then v.frozen = nf; markSave() end
end

local function uiVoiceHeader(v)
  local cc, col = ImGui.ColorEdit3(ctx, "##color", v.color, ImGui.ColorEditFlags_NoInputs)
  if cc then v.color = col & 0xFFFFFF; markSave() end
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, -1)
  local ch, name = ImGui.InputText(ctx, "##name", v.name)
  if ch then v.name = name; markSave(); ui.dirty = true; ui.dirtyAt = r.time_precise() end
end

-- ---------- voice editors ----------
local function uiCounterpointEditor(v)
  local cache = getCache()
  local sources, names, cur = {}, {}, 0
  for _, o in ipairs(S.voices) do
    if o.id ~= v.id and not wouldCreateCycle(S.voices, v, o.id) then
      sources[#sources + 1] = o
      names[#names + 1] = o.name
      if o.id == v.sourceId then cur = #sources - 1 end
    end
  end
  if #sources == 0 then
    ImGui.TextColored(ctx, T.bad, "No valid source for this voice.")
  else
    local ch, ni = ImGui.Combo(ctx, "Source", cur, comboStr(names))
    if ch then v.sourceId = sources[ni + 1].id; touch() end
  end
  local src = cache.resolved[v.sourceId]

  local modeNames, modeIdx = {}, 0
  for i, m in ipairs(MODES) do modeNames[i] = m[2]; if m[1] == v.mode then modeIdx = i - 1 end end
  local ch, ni = ImGui.Combo(ctx, "Mode", modeIdx, comboStr(modeNames))
  if ch then v.mode = MODES[ni + 1][1]; touch() end

  local usesAxis = v.mode == "inversion" or v.mode == "retrogradeOfInversion" or v.mode == "inversionOfRetrograde"
  if usesAxis then
    local maxAxis = math.max(0, (src and #src.notes or 1) - 1)
    v.axis = clamp(v.axis, 0, maxAxis)
    local ca, na = ImGui.SliderInt(ctx, "Pivot note", v.axis + 1, 1, maxAxis + 1)
    if ca then v.axis = na - 1; touch() end
    local cf, nf = ImGui.Checkbox(ctx, "Free (chromatic) inversion", v.free)
    if cf then v.free = nf; touch() end
  end

  uiTransposition(v)

  ImGui.SeparatorText(ctx, "Timing")
  local function pct(label, key)
    local c2, nv = ImGui.SliderInt(ctx, label, v[key], 25, 800, "%d%%")
    if resetGesture(label .. v.id) then nv, c2 = 100, v[key] ~= 100 end
    if c2 then
      nv = math.floor(nv / 5 + 0.5) * 5
      if v.linked then v.durScale, v.rhyScale = nv, nv else v[key] = nv end
      touch()
    end
  end
  if v.linked then
    pct("Time scale", "rhyScale")
  else
    pct("Duration", "durScale")
    pct("Rhythm", "rhyScale")
  end
  local cl, nl = ImGui.Checkbox(ctx, "Link duration and rhythm", v.linked)
  if cl then
    v.linked = nl
    if nl then v.durScale = v.rhyScale; touch() else markSave() end
  end
  local srcSteps = src and src.subdivisions or 16
  sInt("Delay (steps)", v, "delaySteps", 0, math.max(1, math.floor(srcSteps * 2)))
end

local function uiImportedEditor(v)
  local scale, scaleLabel = currentScale()
  local ch, ni = ImGui.Combo(ctx, "Fit", v.fit, comboStr(FIT_LABELS))
  if ch then v.fit = ni; touch() end
  tip("Keep: notes untouched.\nQuantize: snap out-of-scale notes to the project scale.\nTranspose: map degree by degree from the source key/scale to the project scale.")

  if v.fit == 2 then
    ImGui.AlignTextToFramePadding(ctx)
    ImGui.Text(ctx, "From")
    ImGui.SameLine(ctx)
    ImGui.SetNextItemWidth(ctx, 70)
    local cr, rp = ImGui.Combo(ctx, "##srcroot", v.srcRoot or 0, comboStr(NOTE_NAMES))
    if cr then v.srcRoot = rp; touch() end
    ImGui.SameLine(ctx)
    scalePicker("src" .. v.id, v.srcCat or 1, v.srcIdx or 1, function(ci, si) setSrcScale(v, ci, si); touch() end, 220)
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, "Detect") then detectInto(v); touch() end
    tip("Pick the key and scale that best fit the imported notes.")
  end

  local cs, sv = ImGui.Checkbox(ctx, "Snap timing to grid", v.snap)
  if cs then v.snap = sv; touch() end
  local cr2, rv = ImGui.Checkbox(ctx, "Render to its own track", v.render)
  if cr2 then v.render = rv; touch() end
  tip("Off: this voice is only source material for counterpoint voices.")

  local info = string.format("%d notes, %d beats", #v.raw.p, math.ceil(v.srcLenQN - 1e-6))
  local out = v.fit == 0 and countOutside(v.raw.p, scale, rootNote()) or 0
  if out > 0 then info = info .. string.format("  -  %d outside %s", out, scaleLabel) end
  ImGui.PushStyleColor(ctx, ImGui.Col_Text, out > 0 and T.bad or T.dim)
  ImGui.TextWrapped(ctx, info)
  ImGui.PopStyleColor(ctx)

  if out > 0 and v.srcScale then
    local label = string.format("Set project key to %s %s", NOTE_NAMES[(v.srcRoot or 0) + 1], scaleName(v.srcCat or 1, v.srcIdx or 1))
    if ImGui.Button(ctx, label) then S.rootPc = v.srcRoot or 0; setProjectScale(v.srcCat or 1, v.srcIdx or 1) end
    tip("Detected from the imported notes. Counterpoint transformations work in the project scale.")
  end
  if ImGui.Button(ctx, "Re-read source") then reimportVoice(v) end
  tip("Re-reads the notes from the original items / time range / region.")
end

local function uiVoiceTab()
  local v = selectedVoice()
  if not v then
    ImGui.TextDisabled(ctx, "Add or select a voice.")
    return
  end
  uiVoiceHeader(v)
  ImGui.Spacing(ctx)
  if v.kind == "generated" then
    uiSequencer(v)
    uiTransposition(v)
  elseif v.kind == "counterpoint" then
    uiCounterpointEditor(v)
  else
    uiImportedEditor(v)
  end
  if hasTrack(v) then
    ImGui.Spacing(ctx)
    if ImGui.CollapsingHeader(ctx, "Track") then uiTrackRow(v) end
  end
end

-- ---------- output tab ----------
local LEN_LABELS = { "One cycle (extend in REAPER to loop)", "Fixed number of bars", "Fill time selection / region" }

local function uiOutputTab()
  local t = ui.target
  ImGui.PushItemWidth(ctx, -200)

  ImGui.SeparatorText(ctx, "Start")
  local cp, np = ImGui.Combo(ctx, "Start at", S.placeMode, comboStr({ "Edit cursor", "Time selection start", "Region start" }))
  if cp then S.placeMode = np; S.anchorQN = nil; touch() end
  if S.placeMode == 2 then regionCombo("Region", "regionNum") end
  if t.err then ImGui.TextColored(ctx, T.bad, t.err) end
  if S.placeMode == 0 then
    if S.anchorQN then
      ImGui.TextDisabled(ctx, "Start is fixed at " .. r.format_timestr_pos(t.base, "", 2))
    else
      ImGui.TextDisabled(ctx, "Start will be set at the edit cursor on the next Generate")
    end
    if ImGui.Button(ctx, "Move start to edit cursor") then
      S.anchorQN = r.TimeMap2_timeToQN(0, r.GetCursorPosition())
      touch()
    end
    tip("Everything is written at a fixed start. Moving the edit cursor does not move it; use this to re-place the piece.")
  end

  ImGui.SeparatorText(ctx, "Item length")
  if S.placeMode == 0 and S.lenKind == 2 then S.lenKind = 0 end
  local labels = { LEN_LABELS[1], LEN_LABELS[2] }
  if S.placeMode ~= 0 then labels[3] = LEN_LABELS[3] end
  local cl, nl = ImGui.Combo(ctx, "Length", S.lenKind, comboStr(labels))
  if cl then
    S.lenKind = nl
    for _, o in ipairs(S.voices) do o.lenQN = nil end
    touch()
  end
  tip("One cycle: each item is exactly as long as its pattern; drag its right edge in REAPER to loop it.")
  if S.lenKind == 1 then
    local cb, nb = ImGui.SliderInt(ctx, "Bars", S.bars, 1, 256)
    if cb then S.bars = nb; for _, o in ipairs(S.voices) do o.lenQN = nil end; touch() end
  end

  ImGui.SeparatorText(ctx, "Grid")
  local cur = 2
  for i, val in ipairs(SPB_VALUES) do if val == S.spb then cur = i - 1 end end
  local ch, ni = ImGui.Combo(ctx, "Steps per beat", cur, comboStr(SPB_LABELS))
  if ch then S.spb = SPB_VALUES[ni + 1]; touch() end
  local cg, ng = ImGui.SliderInt(ctx, "Gate", S.gate, 10, 100, "%d%%")
  if resetGesture("gate") then ng, cg = 92, S.gate ~= 92 end
  if cg then S.gate = ng; touch() end
  tip("Note length as a percentage of its written duration.")

  ImGui.SeparatorText(ctx, "Options")
  check("Add ReaSynth to new tracks", "addSynth")
  check("Color tracks and items", "colorize")
  check("Write mixer to tracks on Generate", "writeMixer")
  check("Set loop points to the piece", "setLoop")
  ImGui.PopItemWidth(ctx)

  ImGui.Spacing(ctx)
  if ImGui.Button(ctx, "Clear generated items") then clearAllGenerated() end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Reset item edits") then
    for _, o in ipairs(S.voices) do o.shift, o.lenQN = nil, nil end
    touch()
  end
  tip("Forget the moves / extensions you made to generated items in REAPER.")
end

local function uiRight()
  uiRoll()
  ImGui.Spacing(ctx)
  local tab = S.tab or 1
  if toggle("Voice", tab == 1, T.accent) then S.tab = 1; markSave() end
  ImGui.SameLine(ctx)
  if toggle("Mixer", tab == 2, T.accent) then S.tab = 2; markSave() end
  ImGui.SameLine(ctx)
  if toggle("Output", tab == 3, T.accent) then S.tab = 3; markSave() end
  ImGui.Spacing(ctx)
  if tab == 2 then uiMixerTab() elseif tab == 3 then uiOutputTab() else uiVoiceTab() end
end

-- ---------- left panel ----------
local function voiceDescription(v)
  if v.kind == "generated" then return string.format("melody - %d steps", #v.steps) end
  if v.kind == "imported" then return string.format("source - %d notes, %s", #v.raw.p, FIT_SHORT[(v.fit or 0) + 1]) end
  local src = voiceById(S.voices, v.sourceId)
  return (src and src.name or "?") .. " > " .. (MODE_LABEL[v.mode] or v.mode)
end

local function uiVoiceRow(v, dl)
  ImGui.PushID(ctx, v.id)
  local x, y = ImGui.GetCursorScreenPos(ctx)
  local avail = ImGui.GetContentRegionAvail(ctx)
  ImGui.DrawList_AddRectFilled(dl, x, y + 1, x + 4, y + 31, rgba(v.color, 255), 2)
  ImGui.SetCursorPosX(ctx, ImGui.GetCursorPosX(ctx) + 10)
  local label = v.name .. (v.frozen and "  [frozen]" or "") .. "##sel"
  if ImGui.Selectable(ctx, label, v.id == S.selected, 0, avail - 10 - 26, 32) then S.selected = v.id end
  ImGui.DrawList_AddText(dl, x + 10, y + 16, T.dim, voiceDescription(v))
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, "x##del") then removeVoiceAuto(v) end
  tip("Remove this voice and the track it created.")
  ImGui.PopID(ctx)
end

local function uiLeft()
  ImGui.SeparatorText(ctx, "Key & scale")
  ImGui.SetNextItemWidth(ctx, 70)
  local c1, rp = ImGui.Combo(ctx, "##root", S.rootPc, comboStr(NOTE_NAMES))
  if c1 then S.rootPc = rp; touch() end
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 110)
  local c2, ro = ImGui.SliderInt(ctx, "##oct", S.rootOct, -1, 8, "octave %d")
  if c2 then S.rootOct = ro; touch() end
  scalePicker("proj", S.scaleCat, S.scaleIdx, setProjectScale)

  ImGui.SeparatorText(ctx, "Voices")
  ImGui.BeginDisabled(ctx, #S.voices >= MAX_VOICES)
  if ImGui.Button(ctx, "+ Melody") then addMelody() end
  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, #S.voices == 0)
  if ImGui.Button(ctx, "+ Counterpoint") then addCounterpoint() end
  ImGui.EndDisabled(ctx)
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Import MIDI") then importVoice() end
  tip("Reads the selected MIDI items, else the time selection, else the region under the edit cursor.")
  ImGui.EndDisabled(ctx)
  ImGui.PushStyleColor(ctx, ImGui.Col_Text, ui.importOk and T.dim or T.bad)
  ImGui.TextWrapped(ctx, ui.importOk and ("Import from " .. ui.importHint) or ui.importHint)
  ImGui.PopStyleColor(ctx)
  ImGui.Spacing(ctx)

  local dl = ImGui.GetWindowDrawList(ctx)
  if #S.voices == 0 then ImGui.TextDisabled(ctx, "No voices yet.") end
  for _, v in ipairs(S.voices) do uiVoiceRow(v, dl) end
end

-- ---------- top bar + remove dialog ----------
local function uiTopBar()
  if accentButton("Generate") then generate(false) end
  tip("Writes every voice as a looping MIDI item on its own track. Re-running replaces what this script wrote before and leaves your own items alone.")
  ImGui.SameLine(ctx)
  check("Live", "autoUpdate", function() ui.dirty = S.autoUpdate; ui.dirtyAt = r.time_precise() end)
  tip("Writes every change to the project right away (no undo points).")
  local w = ImGui.GetWindowWidth(ctx)
  ImGui.SameLine(ctx, w - 200)
  local pending = ui.clearAt and r.time_precise() - ui.clearAt < 3
  if not pending then ui.clearAt = nil end
  if ImGui.Button(ctx, pending and "Confirm clear##ca" or "Clear all##ca") then
    if pending then ui.clearAt = nil; clearAll() else ui.clearAt = r.time_precise() end
  end
  tip("Removes every voice, its generated items and the tracks this script created. Click twice.")
  ImGui.SameLine(ctx, w - 70)
  if ImGui.Button(ctx, S.dark and "Bright" or "Dark") then S.dark = not S.dark; markSave() end
  if ui.status ~= "" then
    ImGui.TextColored(ctx, ui.statusBad and T.bad or T.ok, ui.status)
  else
    ImGui.TextDisabled(ctx, "Ready.")
  end
end

-- ===========================================================================
-- Main loop
-- ===========================================================================
-- ---------- keyboard: hand shortcuts back to REAPER ----------
local function imguiConst(name)
  local ok, v = pcall(function() return ImGui[name] end)
  if ok then return v end
end
local okWant, WANT_KB = pcall(function() return ImGui.SetNextFrameWantCaptureKeyboard end)
local MOD_CTRL = imguiConst("Mod_Shortcut") or imguiConst("Mod_Ctrl") or 0
local MOD_SHIFT = imguiConst("Mod_Shift") or 0
local KEY_FWD = {   -- fallback for shortcuts REAPER did not act on: key, modifiers, action, state that must change
  { id = imguiConst("Key_Space"), cmd = 40044, state = function() return r.GetPlayState() end },
  { id = imguiConst("Key_Z"), ctrl = true, cmd = 40029, state = function() return r.Undo_CanUndo2(0) end },
  { id = imguiConst("Key_Z"), ctrl = true, shift = true, cmd = 40030, state = function() return r.Undo_CanRedo2(0) end },
  { id = imguiConst("Key_Y"), ctrl = true, cmd = 40030, state = function() return r.Undo_CanRedo2(0) end },
  { id = imguiConst("Key_S"), ctrl = true, cmd = 40026, state = function() return r.IsProjectDirty(0) end },
}

-- Unless a text field / slider is being edited, the window lets REAPER have the keyboard. If a key still
-- changed nothing (REAPER never saw it), the action is run directly.
local function passKeys(now)
  local editing = ImGui.IsAnyItemActive(ctx)
  if okWant and WANT_KB then WANT_KB(ctx, editing) end
  if editing then ui.keyPending = nil; return end
  local p = ui.keyPending
  if p then
    if now - p.t > 0.2 then
      if p.k.state() == p.before then r.Main_OnCommand(p.k.cmd, 0) end
      ui.keyPending = nil
    end
    return
  end
  local mods = ImGui.GetKeyMods(ctx)
  local ctrl, shift = (mods & MOD_CTRL) ~= 0, (mods & MOD_SHIFT) ~= 0
  for _, k in ipairs(KEY_FWD) do
    if k.id and ctrl == (k.ctrl or false) and shift == (k.shift or false) and ImGui.IsKeyPressed(ctx, k.id, false) then
      ui.keyPending = { t = now, k = k, before = k.state() }
      return
    end
  end
end

local function frame()
  local now = r.time_precise()
  -- REAPER was blocked (audio device change, big load): restart the timers instead of piling up work.
  if ui.lastFrame and now - ui.lastFrame > 1 then
    ui.dirtyAt, ui.saveAt, ui.regionsAt, ui.tracksAt = now, now, now, now
  end
  ui.lastFrame = now
  if S.autoUpdate and ui.dirty and now - ui.dirtyAt > 0.15 then
    ui.dirty = false
    generate(true)
  end
  if ui.saveDue and now - ui.saveAt > 0.6 then ui.saveDue = false; saveState() end
  if now - ui.regionsAt > 1 then
    ui.regions = listRegions(); ui.regionsAt = now
    local desc, label = describeImportSource(false)
    ui.importOk, ui.importHint = desc ~= nil, label
  end
  if ui.tracksWanted and now - ui.tracksAt > 0.5 then ui.tracks = listTracks(); ui.tracksAt = now end
  ui.tracksWanted = false
  ui.target = resolveTarget(true)
  T = S.dark and THEMES.dark or THEMES.light

  local nc, nv = pushTheme()
  ImGui.SetNextWindowSize(ctx, 1180, 820, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, "Contrapunctum", true)
  if visible then
    uiTopBar()
    ImGui.Separator(ctx)
    if ImGui.BeginChild(ctx, "left", 320, 0, CF_BORDER) then uiLeft(); ImGui.EndChild(ctx) end
    ImGui.SameLine(ctx)
    if ImGui.BeginChild(ctx, "right", 0, 0, 0) then uiRight(); ImGui.EndChild(ctx) end
    passKeys(now)
    ImGui.End(ctx)
  end
  ImGui.PopStyleVar(ctx, nv)
  ImGui.PopStyleColor(ctx, nc)
  return open
end

local function loop()
  local ok, open = xpcall(frame, debug.traceback)
  if not ok then
    r.ShowConsoleMsg("Contrapunctum error:\n" .. tostring(open) .. "\n")
    saveState()
    return
  end
  if open then r.defer(loop) else saveState() end
end

r.atexit(saveState)

-- First run: start with the same shape as the web app (a melody + an inversion).
if #S.voices == 0 then
  addMelody()
  addCounterpoint(S.voices[1].id, 16)
  S.voices[2].mode = "inversion"
  S.selected = S.voices[1].id
  ui.dirty = false
end

r.defer(loop)
