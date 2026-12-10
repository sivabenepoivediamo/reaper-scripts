--[[
@description melodythesaurus - melodic pattern generator (ReaImGui)
@version 1.0
@about
  Implementation of Nicolas Slonimsky's "Thesaurus of Scales and Melodic Patterns" (1947).
  Builds a melody from a base pattern (equal divisions of one or more octaves) and
  13 operations that add neighbour notes around it (interpolation, ultrapolation,
  infrapolation and their combinations). The result is mirrored into a cycle, can be
  reshaped with permutation, inversion and retrograde on any range of steps, and can
  get a harmony voice (rotational, fixed shape or autochordal chords) and an arpeggio.
  Every voice is written as a looping MIDI item on its own track: extend it in REAPER
  to loop it. Your moves/extensions of generated items are kept when you re-generate.
  Requires: ReaImGui (ReaTeam Extensions repository on ReaPack).
--]]
local r = reaper
if not r.ImGui_GetBuiltinPath then
  r.MB('ReaImGui is required (ReaPack: ReaTeam Extensions).', 'melodythesaurus', 0)
  return
end
package.path = r.ImGui_GetBuiltinPath() .. '/?.lua'
local ImGui = require 'imgui' '0.9.2'

local floor, max, min = math.floor, math.max, math.min
local function round(x) return floor(x + 0.5) end
local function clamp(v, a, b) return v < a and a or (v > b and b or v) end
local function copy(t) local o = {} for i = 1, #t do o[i] = t[i] end return o end
local function indexOf(t, v) for i = 1, #t do if t[i] == v then return i end end end
math.randomseed(os.time())

local PCN = {'C','C#','D','D#','E','F','F#','G','G#','A','A#','B'}
local INT = {'unison','m2','M2','m3','M3','P4','tritone','P5','m6','M6','m7','M7'}
local ROLES = {'root','m2','M2','m3','M3','P4','#4','P5','m6','M6','m7','M7'}
local function midiName(m) return PCN[m % 12 + 1] .. (m // 12 - 1) end

-- ── operations ──────────────────────────────────────────
local function interpolation(x, ks)
  local out = {}
  for i = 1, #x - 1 do
    out[#out+1] = x[i]
    for _, k in ipairs(ks) do out[#out+1] = x[i] + k end
  end
  out[#out+1] = x[#x]
  return out
end

local function pairInterp(x, ks, ls)
  local n, m, out = #x, #ks, {}
  for j = 0, (n - 1) // 2 - 1 do
    out[#out+1] = x[2*j+1]
    for q = 1, m do out[#out+1] = x[2*j+1] + ks[q] end
    out[#out+1] = x[2*j+2]
    for q = m, 1, -1 do out[#out+1] = x[2*j+3] - ls[q] end
  end
  if n % 2 == 1 then
    out[#out+1] = x[n-1]
    for q = 1, m do out[#out+1] = x[n-1] + ks[q] end
  end
  out[#out+1] = x[n]
  return out
end

local function symmetric(x, ks) return pairInterp(x, ks, ks) end

local function asymmetric(x, k, l)
  local kp, lp = copy(k), copy(l)
  local m = max(#kp, #lp)
  while #kp < m do kp[#kp+1] = #kp > 0 and kp[#kp] or 1 end
  while #lp < m do lp[#lp+1] = #lp > 0 and lp[#lp] or 1 end
  return pairInterp(x, kp, lp)
end

local function ultrapolation(x, ks)
  local out = {x[1]}
  for i = 2, #x do
    for q = #ks, 1, -1 do out[#out+1] = x[i] + ks[q] end
    out[#out+1] = x[i]
  end
  return out
end

local function infrapolation(x, ks)
  local out = {}
  for i = 1, #x - 1 do
    out[#out+1] = x[i]
    for _, k in ipairs(ks) do out[#out+1] = x[i] - k end
  end
  out[#out+1] = x[#x]
  return out
end

local function figure(f)
  return function(x, o)
    local out = {}
    for i = 1, #x - 1 do
      for _, v in ipairs(f(x[i], x[i+1], o)) do out[#out+1] = v end
    end
    out[#out+1] = x[#x]
    return out
  end
end

local function infraUltra(x, o)
  local k, l, n = o.k[1], o.l[1], #x
  local out = {x[1], x[1] - k}
  for i = 2, n - 1 do out[#out+1] = x[i] + l out[#out+1] = x[i] out[#out+1] = x[i] - k end
  out[#out+1] = x[n] + l
  out[#out+1] = x[n]
  return out
end

local KL = {{g = 'k', def = {1}}, {g = 'l', def = {1}}}
local KLM = {{g = 'k', def = {1}}, {g = 'l', def = {1}}, {g = 'm', def = {1}}}
local KASC = {{g = 'k', var = true, def = {1}, order = 'asc'}}

local OPS = {
  {id = 'int', label = 'Interpolation', groups = KASC, run = function(x, o) return interpolation(x, o.k) end},
  {id = 'sym', label = 'Symmetric Interpolation', groups = KASC, run = function(x, o) return symmetric(x, o.k) end},
  {id = 'asym', label = 'Asymmetric Interpolation', pair = true,
   groups = {{g = 'k', var = true, def = {1}, order = 'asc'}, {g = 'l', var = true, def = {2}, order = 'desc'}},
   run = function(x, o) return asymmetric(x, o.k, o.l) end},
  {id = 'ultra', label = 'Ultrapolation', groups = KASC, run = function(x, o) return ultrapolation(x, o.k) end},
  {id = 'infra', label = 'Infrapolation', groups = {{g = 'k', var = true, def = {1}, order = 'free'}},
   run = function(x, o) return infrapolation(x, o.k) end},
  {id = 'infint', label = 'Infra-Interpolation', groups = KL,
   run = figure(function(a, _, o) return {a, a - o.k[1], a + o.l[1]} end)},
  {id = 'intinf', label = 'Inter-Infrapolation', groups = KL,
   run = figure(function(a, _, o) return {a, a + o.k[1], a - o.l[1]} end)},
  {id = 'infultra', label = 'Infra-Ultrapolation', groups = KL, run = infraUltra},
  {id = 'intultra', label = 'Inter-Ultrapolation', groups = KL,
   run = figure(function(a, b, o) return {a, a + o.k[1], b - o.l[1]} end)},
  {id = 'ultint', label = 'Ultra-Interpolation', groups = KL,
   run = figure(function(a, b, o) return {a, b + o.k[1], a + o.l[1]} end)},
  {id = 'iiu', label = 'Infra-Inter-Ultrapolation', groups = KLM,
   run = figure(function(a, b, o) return {a, a - o.k[1], a + o.l[1], b + o.m[1]} end)},
  {id = 'iii', label = 'Inter-Infra-Interpolation', groups = KLM,
   run = figure(function(a, b, o) return {a, b - o.k[1], a - o.l[1], a + o.m[1]} end)},
  {id = 'uii', label = 'Ultra-Infra-Interpolation', groups = KLM,
   run = figure(function(a, b, o) return {a, b + o.k[1], a - o.l[1], a + o.m[1]} end)},
}
local OPSTR = ''
for _, o in ipairs(OPS) do OPSTR = OPSTR .. o.label .. '\0' end

local function baseSeq(n, d)
  local step, out = 12 * n / d, {}
  for i = 0, d do out[#out+1] = round(i * step) end
  return out
end

local function enforceOrder(a, dir)
  local n = #a
  if n == 0 then return end
  local asc = dir == 'asc'
  local s = copy(a)
  table.sort(s, function(x, y) if asc then return x < y else return x > y end end)
  local out = {clamp(s[1], -12, 12)}
  for i = 2, n do
    local c = clamp(s[i], -12, 12)
    out[i] = asc and max(c, out[i-1] + 1) or min(c, out[i-1] - 1)
  end
  local ov = asc and out[n] - 12 or -12 - out[n]
  if ov > 0 then for i = 1, n do out[i] = out[i] + (asc and -ov or ov) end end
  for i = 1, n do out[i] = clamp(out[i], -12, 12) end
  for i = 2, n do
    if asc and out[i] <= out[i-1] then out[i] = out[i-1] + 1 end
    if not asc and out[i] >= out[i-1] then out[i] = out[i-1] - 1 end
  end
  for i = 1, n do a[i] = out[i] end
end

-- ── transforms ──────────────────────────────────────────
local XL = {swap = 'permutation', inv = 'inversion', ret = 'retrograde', ri = 'retrograde inversion', ir = 'inversion retrograde'}
local XS = {swap = 'P', inv = 'I', ret = 'R', ri = 'RI', ir = 'IR'}

local function rev(a) local o = {} for i = #a, 1, -1 do o[#o+1] = a[i] end return o end
local function inv(a) local o, ax = {}, a[1] for i = 1, #a do o[i] = 2 * ax - a[i] end return o end

local function xform(tp, s)
  if tp == 'swap' then return #s == 2 and {s[2], s[1]} or copy(s) end
  if tp == 'ret' then return rev(s) end
  if tp == 'inv' then return inv(s) end
  if tp == 'ri' then return inv(rev(s)) end
  return rev(inv(s))
end

-- ── harmony ─────────────────────────────────────────────
local TPL_CORE = {
  [2] = {{name = 'P5', ivs = {0,7}}, {name = 'M3', ivs = {0,4}}, {name = 'm3', ivs = {0,3}}},
  [3] = {{name = 'major', ivs = {0,4,7}}, {name = 'minor', ivs = {0,3,7}}},
  [4] = {{name = 'major7', ivs = {0,4,7,11}}, {name = 'dominant7', ivs = {0,4,7,10}}, {name = 'minor7', ivs = {0,3,7,10}}},
}
local TPL_EXTRA = {
  [2] = {{name = 'P4', ivs = {0,5}}, {name = 'm2', ivs = {0,1}}, {name = 'M2', ivs = {0,2}}, {name = 'tritone', ivs = {0,6}},
         {name = 'm6', ivs = {0,8}}, {name = 'M6', ivs = {0,9}}, {name = 'm7', ivs = {0,10}}, {name = 'M7', ivs = {0,11}}},
  [3] = {{name = 'diminished', ivs = {0,3,6}}, {name = 'augmented', ivs = {0,4,8}}, {name = 'sus2', ivs = {0,2,7}},
         {name = 'sus4', ivs = {0,5,7}}, {name = 'quartal', ivs = {0,5,10}}},
  [4] = {{name = 'minor-major7', ivs = {0,3,7,11}}, {name = 'half-dim7', ivs = {0,3,6,10}}, {name = 'diminished7', ivs = {0,3,6,9}},
         {name = '6', ivs = {0,4,7,9}}, {name = 'm6', ivs = {0,3,7,9}}, {name = 'sus4-7', ivs = {0,5,7,10}}, {name = 'quartal', ivs = {0,3,5,10}}},
}
local TPL_ID = {}
for _, tb in ipairs({TPL_CORE, TPL_EXTRA}) do
  for sz = 2, 4 do for _, t in ipairs(tb[sz]) do TPL_ID[#TPL_ID+1] = t end end
end

local function templatesFor(size, sym)
  local core = TPL_CORE[size]
  if not core then return nil end
  if not sym then return core end
  local out = copy(core)
  for _, t in ipairs(TPL_EXTRA[size] or {}) do out[#out+1] = t end
  return out
end

local function genericName(rel)
  local o = {}
  for _, n in ipairs(rel) do if n ~= 0 then o[#o+1] = INT[n % 12 + 1] end end
  return #o == 0 and 'unison' or table.concat(o, '+')
end

local function fmtQ(q, gen) return gen and '(' .. q .. ')' or q end

local function fillUncovered(pcs, found, size)
  local covered = {}
  for _, c in ipairs(found) do for _, p in ipairs(c.notes) do covered[p] = true end end
  local fs = max(2, size)
  for _, pc in ipairs(pcs) do
    if not covered[pc] then
      local others = {}
      for _, p in ipairs(pcs) do
        if p ~= pc then others[#others+1] = {p = p, d = min((p - pc) % 12, (pc - p) % 12)} end
      end
      table.sort(others, function(a, b) if a.d ~= b.d then return a.d < b.d end return a.p < b.p end)
      local set, notes = {[pc] = true}, {pc}
      for i = 1, min(#others, max(0, fs - 1)) do
        if not set[others[i].p] then set[others[i].p] = true notes[#notes+1] = others[i].p end
      end
      table.sort(notes)
      local rel = {}
      for i, p in ipairs(notes) do rel[i] = (p - notes[1]) % 12 end
      found[#found+1] = {root = notes[1], quality = genericName(rel), notes = notes, gen = true}
    end
  end
  return found
end

local function detectAuto(res, size, sym)
  local has, pcs = {}, {}
  for _, v in ipairs(res) do local p = v % 12 if not has[p] then has[p] = true pcs[#pcs+1] = p end end
  table.sort(pcs)
  local found, keys = {}, {}
  local tpl = templatesFor(size, sym)
  if tpl then
    for _, root in ipairs(pcs) do
      for _, t in ipairs(tpl) do
        local notes, ok = {}, true
        for j, iv in ipairs(t.ivs) do
          local p = (root + iv) % 12
          notes[j] = p
          if not has[p] then ok = false break end
        end
        if ok then
          local s = copy(notes)
          table.sort(s)
          local key = table.concat(s, ',')
          if not keys[key] then keys[key] = true found[#found+1] = {root = root, quality = t.name, notes = notes} end
        end
      end
    end
  end
  return fillUncovered(pcs, found, size)
end

local function optionsForPc(chords, pc)
  local out = {}
  for _, c in ipairs(chords) do if c.root == pc then out[#out+1] = {chord = c, voice = indexOf(c.notes, pc) - 1} end end
  for _, c in ipairs(chords) do
    if c.root ~= pc and indexOf(c.notes, pc) then out[#out+1] = {chord = c, voice = indexOf(c.notes, pc) - 1} end
  end
  return out
end

local function harmonizeAuto(opts, degree, oi)
  if #opts == 0 then return {degree} end
  local c = opts[clamp(oi + 1, 1, #opts)].chord
  local off, ext = (degree // 12) * 12, {}
  for oct = -1, 2 do for _, n in ipairs(c.notes) do ext[#ext+1] = n + oct * 12 + off end end
  table.sort(ext)
  local s = indexOf(ext, degree) or 1
  local out = {}
  for j = s, min(#ext, s + #c.notes - 1) do out[#out+1] = ext[j] end
  return out
end

local function identifyChord(tones, melody)
  local mpc, uniq, seen = melody % 12, {}, {}
  for _, v in ipairs(tones) do local p = v % 12 if not seen[p] then seen[p] = true uniq[#uniq+1] = p end end
  if not seen[mpc] then return nil end
  for _, root in ipairs(uniq) do
    local rel = {}
    for i, p in ipairs(uniq) do rel[i] = (p - root) % 12 end
    table.sort(rel)
    for _, t in ipairs(TPL_ID) do
      if #t.ivs == #rel then
        local same = true
        for i = 1, #rel do if t.ivs[i] ~= rel[i] then same = false break end end
        if same then return {root = root, q = t.name, voice = indexOf(t.ivs, (mpc - root) % 12) - 1} end
      end
    end
  end
  local rel = {}
  for i, p in ipairs(uniq) do rel[i] = (p - mpc) % 12 end
  table.sort(rel)
  return {root = mpc, q = genericName(rel), voice = 0, gen = true}
end

local PRESETS = {
  {name = 'Major triad', rot = {4,3,5}, pos = {0,4,7}},
  {name = 'Minor triad', rot = {3,4,5}, pos = {0,3,7}},
  {name = 'Diminished triad', rot = {3,3,6}, pos = {0,3,6}},
  {name = 'Augmented triad', rot = {4,4,4}, pos = {0,4,8}},
  {name = 'Dominant 7th', rot = {4,3,3,2}, pos = {0,4,7,10}},
  {name = 'Major 7th', rot = {4,3,4,1}, pos = {0,4,7,11}},
  {name = 'Minor 7th', rot = {3,4,3,2}, pos = {0,3,7,10}},
  {name = 'Half-dim 7th', rot = {3,3,4,2}, pos = {0,3,6,10}},
  {name = 'Diminished 7th', rot = {3,3,3,3}, pos = {0,3,6,9}},
  {name = 'Sus2', rot = {2,5,5}, pos = {0,2,7}},
  {name = 'Sus4', rot = {5,2,5}, pos = {0,5,7}},
  {name = 'Add9', rot = {4,3,2,3}, pos = {0,4,7,14}},
  {name = 'Whole-tone', rot = {2,2,2,6}, pos = {0,2,4,6}},
  {name = 'Quartal', rot = {5,5,5}, pos = {0,5,10}},
}
local presetsFor, presetStr = {rot = {}, pos = {}}, {rot = 'preset\0', pos = 'preset\0'}
for _, p in ipairs(PRESETS) do
  for _, m in ipairs({'rot', 'pos'}) do
    presetsFor[m][#presetsFor[m]+1] = p[m]
    presetStr[m] = presetStr[m] .. p.name .. ' (' .. table.concat(p[m], ' ') .. ')\0'
  end
end

-- ── state ───────────────────────────────────────────────
local S = {
  n = 1, d = 2, root = 60, op = 1,
  off = {k = {}, l = {}, m = {}}, susp = {k = false, l = false, m = false},
  edits = {}, dark = true, addSynth = false, tab = 1,
}
local H = {
  method = 'rot', pat = 0, seed = 1, bad = false,
  rot = {data = {4,3,5}, txt = '4 3 5', voice = 0, touched = false, ov = {}},
  pos = {data = {0,4,10}, txt = '0 4 10', role = 2, ov = {}},
  auto = {size = 'auto', sym = false, ov = {}},
}
local STEPS = {{'1/4', 1}, {'1/8', 0.5}, {'1/8T', 1/3}, {'1/16', 0.25}, {'1/16T', 1/6}, {'1/32', 0.125}}
local STEPSTR = ''
for _, s in ipairs(STEPS) do STEPSTR = STEPSTR .. s[1] .. '\0' end
local W = {step = 2, acc = 16, len = 90, chan = 1, live = true}
local VOICES = {
  {key = 'melody',  name = 'Melody',   color = 0xE8872B, pan = 0,   vel = 100, dvel = 100, on = true},
  {key = 'harmony', name = 'Harmony',  color = 0x5B8DEF, pan = -30, vel = 80,  dvel = 80,  on = false},
  {key = 'arp',     name = 'Arpeggio', color = 0x7BC47F, pan = 30,  vel = 90,  dvel = 90,  on = false},
}
local METHODS = {'rot', 'pos', 'auto'}
-- the arpeggio plays the harmony's chords, so it can only be on while the Harmony voice is on
local function harmonyOn() return VOICES[2].on end
local function setHarmony(on) VOICES[2].on = on if not on then VOICES[3].on = false end end

local R = {}
local cache = {}
local sel, anchor, editId = nil, nil, 1
local dirty, pending, tWrite = true, false, 0
local saveDue, saveAt, clearAt = false, 0, nil
local msg, msgBad = '', false

local function markSave() saveDue = true saveAt = r.time_precise() end
local function setStatus(text, bad) msg, msgBad = text or '', bad and true or false end
local function changed() dirty = true pending = true markSave() end
local function ovOf() return H.method == 'rot' and H.rot.ov or (H.method == 'pos' and H.pos.ov or H.auto.ov) end

local function stepVal(i)
  local o = ovOf()[i]
  if o ~= nil then return o end
  if H.method == 'rot' then return H.rot.touched and H.rot.voice or i % 2 end
  if H.method == 'pos' then return H.pos.role end
  return 0
end

local function normalizeOffsets()
  local op = OPS[S.op]
  for _, g in ipairs(op.groups) do
    local a = S.off[g.g]
    if #a == 0 then for i, v in ipairs(g.def) do a[i] = v end end
    if g.var and g.order ~= 'free' then enforceOrder(a, g.order) end
  end
  if op.pair then
    local k, l = S.off.k, S.off.l
    while #k < #l do k[#k+1] = #k > 0 and k[#k] or 1 end
    while #l < #k do l[#l+1] = #l > 0 and l[#l] or 1 end
  end
end

local function switchOp(i)
  local cur = OPS[S.op]
  cache[cur.id] = {k = copy(S.off.k), l = copy(S.off.l), m = copy(S.off.m)}
  S.op = i
  local c = cache[OPS[i].id]
  S.off = {k = {}, l = {}, m = {}}
  for _, g in ipairs(OPS[i].groups) do
    S.off[g.g] = copy((c and #c[g.g] > 0) and c[g.g] or g.def)
  end
  S.susp = {k = false, l = false, m = false}
  normalizeOffsets()
  changed()
end

local function applyEdits(res)
  local out = copy(res)
  for _, e in ipairs(S.edits) do
    if e.on then
      local s = clamp(e.s, 0, #out - 1)
      local en = max(s, min(e.e, #out - 1))
      if not (e.tp == 'swap' and en - s ~= 1) then
        local slice = {}
        for i = s, en do slice[#slice+1] = out[i+1] end
        local t = xform(e.tp, slice)
        for j = 1, #t do out[s + j] = t[j] end
      end
    end
  end
  return out
end

local function harmonize(res)
  local chords, det, lists = {}, nil, {}
  if H.method == 'rot' then
    local cd, len = H.rot.data, #H.rot.data
    for i, v in ipairs(res) do
      local vi, t, cum = stepVal(i - 1), {}, 0
      for k = 0, len - 1 do t[k+1] = v + cum cum = cum + cd[(vi + k) % len + 1] end
      chords[i] = t
    end
  elseif H.method == 'pos' then
    local cd, wm = H.pos.data, 12 * S.n
    for i, v in ipairs(res) do
      local pc, oct = v % wm, (v // wm) * wm
      local shift = pc - (stepVal(i - 1) % 12) * S.n
      local t, has = {}, false
      for j, c in ipairs(cd) do t[j] = c + shift + oct if t[j] == v then has = true end end
      if not has then t[#t+1] = v end
      chords[i] = t
    end
  else
    local size = H.auto.size
    if size ~= 'auto' then size = clamp(size, 2, max(2, R.pcCount)) H.auto.size = size end
    det = detectAuto(res, size == 'auto' and 3 or size, H.auto.sym)
    for i, v in ipairs(res) do
      lists[i] = optionsForPc(det, v % 12)
      local nn = #lists[i]
      chords[i] = harmonizeAuto(lists[i], v, nn > 0 and stepVal(i - 1) % nn or 0)
    end
  end
  return chords, det, lists
end

local function compute()
  local base = baseSeq(S.n, S.d)
  local ok, res = pcall(OPS[S.op].run, base, {k = copy(S.off.k), l = copy(S.off.l), m = copy(S.off.m)})
  if not ok or type(res) ~= 'table' then res = copy(base) end
  local n = #res
  for i = n - 1, 1, -1 do res[#res+1] = res[i] end
  res = applyEdits(res)
  local pcs, cnt = {}, 0
  for _, v in ipairs(res) do if not pcs[v % 12] then pcs[v % 12] = true cnt = cnt + 1 end end
  local mi, lo, hi = math.huge, math.huge, -math.huge
  for i, v in ipairs(res) do
    lo, hi = min(lo, v), max(hi, v)
    if i > 1 then mi = min(mi, v - res[i-1]) end
  end
  R = {base = base, result = res, pcCount = cnt, minI = mi == math.huge and 0 or mi, span = hi - lo}
  if sel and sel.e >= #res then sel = nil end
  if harmonyOn() then
    local ok2, c, d, l = pcall(harmonize, res)
    if ok2 then R.chords, R.detected, R.lists = c, d, l
    else R.err = tostring(c) end
  end
  if not R.chords then
    R.chords = {}
    for i, v in ipairs(res) do R.chords[i] = {v} end
  end
end

-- ── reaper side ─────────────────────────────────────────
local EXT = 'melodythesaurus'

local function serialize(v)
  local t = type(v)
  if t == 'number' then return math.type(v) == 'integer' and tostring(v) or string.format('%.10g', v) end
  if t == 'boolean' then return tostring(v) end
  if t == 'string' then return string.format('%q', v) end
  if t == 'table' then
    local parts, n = {}, #v
    for i = 1, n do parts[#parts+1] = serialize(v[i]) end
    for k, val in pairs(v) do
      if not (math.type(k) == 'integer' and k >= 1 and k <= n) then
        parts[#parts+1] = '[' .. serialize(k) .. ']=' .. serialize(val)
      end
    end
    return '{' .. table.concat(parts, ',') .. '}'
  end
  return 'nil'
end

local function saveState()
  saveDue = false
  r.SetProjExtState(0, EXT, 'state', serialize({S = S, H = H, W = W, V = VOICES}))
end

local function deepMerge(dst, src)
  for k, sv in pairs(src) do
    if type(sv) == 'table' and type(dst[k]) == 'table' and #sv == 0 then deepMerge(dst[k], sv)
    else dst[k] = sv end
  end
end

local function loadState()
  local ok, str = r.GetProjExtState(0, EXT, 'state')
  if ok == 0 or str == '' then return end
  local fn = load('return ' .. str, 'state', 't', {})
  if not fn then return end
  local good, data = pcall(fn)
  if not good or type(data) ~= 'table' then return end
  if data.S then deepMerge(S, data.S) end
  if data.H then deepMerge(H, data.H) end
  if data.W then deepMerge(W, data.W) end
  for _, sv in ipairs(data.V or {}) do
    for _, v in ipairs(VOICES) do if v.key == sv.key then deepMerge(v, sv) end end
  end
  S.op, W.step, H.bad = clamp(S.op, 1, #OPS), clamp(W.step, 1, #STEPS), false
  S.tab = clamp(tonumber(S.tab) or 1, 1, 4)
  if not VOICES[2].on then VOICES[3].on = false end
  for _, e in ipairs(S.edits) do editId = max(editId, e.id + 1) end
end

local function nativeColor(c) return r.ColorToNative((c >> 16) & 255, (c >> 8) & 255, c & 255) | 0x1000000 end

local function findTrack(guid)
  if not guid then return nil end
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    if r.GetTrackGUID(tr) == guid then return tr end
  end
end

local function relink()
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    local ok, tag = r.GetSetMediaTrackInfo_String(tr, 'P_EXT:' .. EXT, '', false)
    if ok and tag ~= '' then
      for _, v in ipairs(VOICES) do
        if v.key == tag and not findTrack(v.trackGuid) then
          v.trackGuid = r.GetTrackGUID(tr)
          if v.created == nil then v.created = true end
        end
      end
    end
  end
end

local function ensureTrack(v)
  local tr = findTrack(v.trackGuid)
  if tr then return tr end
  local at, last = r.CountTracks(0), 0
  for _, o in ipairs(VOICES) do
    local t = findTrack(o.trackGuid)
    if t then last = max(last, r.GetMediaTrackInfo_Value(t, 'IP_TRACKNUMBER')) end
  end
  if last > 0 then at = floor(last) end
  r.InsertTrackAtIndex(at, true)
  tr = r.GetTrack(0, at)
  v.trackGuid, v.created = r.GetTrackGUID(tr), true
  r.GetSetMediaTrackInfo_String(tr, 'P_EXT:' .. EXT, v.key, true)
  r.SetMediaTrackInfo_Value(tr, 'D_PAN', v.pan / 100)
  if S.addSynth then r.TrackFX_AddByName(tr, 'ReaSynth', false, -1) end
  return tr
end

local function voiceItem(tr, key)
  for i = 0, r.CountTrackMediaItems(tr) - 1 do
    local it = r.GetTrackMediaItem(tr, i)
    local ok, val = r.GetSetMediaItemInfo_String(it, 'P_EXT:' .. EXT, '', false)
    if ok and val == key then return it end
  end
end

local function voiceEvents(v)
  local res, chords = R.result, R.chords
  local sq, lf = STEPS[W.step][2], W.len / 100
  local baseSet, ev = {}, {}
  for _, b in ipairs(R.base) do baseSet[b] = true end
  local function add(q, len, tone, vel)
    local p = S.root + tone
    if p >= 0 and p <= 127 then ev[#ev+1] = {q = q, len = len, p = p, vel = vel} end
  end
  for i, m in ipairs(res) do
    local qs, idx = (i - 1) * sq, i - 1
    local vel = clamp(v.vel + (baseSet[m] and W.acc or 0), 1, 127)
    if v.key == 'melody' then
      add(qs, sq * lf, m, vel)
    elseif v.key == 'harmony' then
      for _, t in ipairs(chords[i]) do if t ~= m then add(qs, sq * lf, t, vel) end end
    else
      local o, pat = copy(chords[i]), H.pat
      table.sort(o)
      if pat == 4 then
        math.randomseed(H.seed * 7919 + idx)
        for a = #o, 2, -1 do local b = math.random(a) o[a], o[b] = o[b], o[a] end
      elseif pat == 1 or (pat == 2 and idx % 2 == 1) or (pat == 3 and idx % 2 == 0) then
        o = rev(o)
      end
      local sl = sq / #o
      for j, t in ipairs(o) do add(qs + (j - 1) * sl, sl * lf, t, vel) end
    end
  end
  return ev
end

local function startPos()
  local s, e = r.GetSet_LoopTimeRange(false, false, 0, 0, false)
  return e > s and s or r.GetCursorPosition()
end

-- Rewrites the voice's item in place: moves and extensions you made in REAPER are kept.
local function writeVoice(v)
  if not v.on and not findTrack(v.trackGuid) then return 0 end
  local tr = ensureTrack(v)
  local item = voiceItem(tr, v.key)
  local ev = v.on and voiceEvents(v) or {}
  local cyc = #R.result * STEPS[W.step][2]

  r.GetSetMediaTrackInfo_String(tr, 'P_NAME', v.name, true)
  r.SetMediaTrackInfo_Value(tr, 'I_CUSTOMCOLOR', nativeColor(v.color))

  if #ev == 0 then
    if item then r.DeleteTrackMediaItem(tr, item) end
    v.lenQN, v.placedLen = nil, nil
    return 0
  end

  local pos, q0
  if item then
    pos = r.GetMediaItemInfo_Value(item, 'D_POSITION')
    q0 = r.TimeMap2_timeToQN(0, pos)
    local cur = r.TimeMap2_timeToQN(0, pos + r.GetMediaItemInfo_Value(item, 'D_LENGTH')) - q0
    if v.placedLen and math.abs(cur - v.placedLen) > 1e-3 then v.lenQN = cur end
  else
    v.lenQN = nil
    q0 = S.anchorQN or r.TimeMap2_timeToQN(0, startPos())
    S.anchorQN = q0
    pos = r.TimeMap2_QNToTime(0, q0)
    item = r.CreateNewMIDIItemInProj(tr, pos, r.TimeMap2_QNToTime(0, q0 + cyc), false)
    if not item then return 0 end
    r.GetSetMediaItemInfo_String(item, 'P_EXT:' .. EXT, v.key, true)
  end

  local take = r.GetActiveTake(item)
  r.MIDI_SetItemExtents(item, q0, q0 + cyc)
  r.MIDI_DisableSort(take)
  local _, nn = r.MIDI_CountEvts(take)
  for i = nn - 1, 0, -1 do r.MIDI_DeleteNote(take, i) end
  local ch = W.chan - 1
  for _, e in ipairs(ev) do
    r.MIDI_InsertNote(take, false, false, r.MIDI_GetPPQPosFromProjQN(take, q0 + e.q),
      r.MIDI_GetPPQPosFromProjQN(take, q0 + e.q + e.len), ch, e.p, e.vel, true)
  end
  r.MIDI_Sort(take)
  r.SetMediaItemInfo_Value(item, 'B_LOOPSRC', 1)
  if v.lenQN then
    r.SetMediaItemInfo_Value(item, 'D_LENGTH', r.TimeMap2_QNToTime(0, q0 + v.lenQN) - pos)
  end
  v.placedLen = v.lenQN or cyc
  r.GetSetMediaItemTakeInfo_String(take, 'P_NAME', v.name, true)
  r.SetMediaItemInfo_Value(item, 'I_CUSTOMCOLOR', nativeColor(v.color))
  r.UpdateItemInProject(item)
  return #ev
end

local function generate(silent)
  if dirty then compute() dirty = false end
  r.PreventUIRefresh(1)
  if not silent then r.Undo_BeginBlock2(0) end
  local total = 0
  local ok, err = xpcall(function()
    for _, v in ipairs(VOICES) do total = total + writeVoice(v) end
  end, debug.traceback)
  if not silent then r.Undo_EndBlock2(0, 'melodythesaurus: generate', -1) end
  r.PreventUIRefresh(-1)
  r.UpdateArrange()
  pending = false
  if ok then
    setStatus(silent and '' or (total .. ' notes written'))
    if not silent then r.MarkProjectDirty(0) end
  else
    setStatus('error (see console)', true)
    r.ShowConsoleMsg(tostring(err) .. '\n')
  end
end

local function clearAll()
  r.Undo_BeginBlock2(0)
  for _, v in ipairs(VOICES) do
    local tr = findTrack(v.trackGuid)
    if tr then
      local it = voiceItem(tr, v.key)
      if it then r.DeleteTrackMediaItem(tr, it) end
      if v.created and r.CountTrackMediaItems(tr) == 0 then r.DeleteTrack(tr)
      else r.GetSetMediaTrackInfo_String(tr, 'P_EXT:' .. EXT, '', true) end
    end
    v.trackGuid, v.created, v.lenQN, v.placedLen = nil, nil, nil, nil
  end
  r.Undo_EndBlock2(0, 'melodythesaurus: clear', -1)
  r.UpdateArrange()
  S.anchorQN, W.live, pending = nil, false, false
  setStatus('cleared, live off')
  markSave()
end

local function melodyQN()
  local v = VOICES[1]
  local tr = findTrack(v.trackGuid)
  local it = tr and voiceItem(tr, v.key)
  if it then return r.TimeMap2_timeToQN(0, r.GetMediaItemInfo_Value(it, 'D_POSITION')) end
  return S.anchorQN
end

local function togglePlay()
  if (r.GetPlayState() & 1) == 1 then r.OnStopButton() return end
  local q = melodyQN()
  if q then r.SetEditCurPos(r.TimeMap2_QNToTime(0, q), true, false) end
  r.OnPlayButton()
end

local function playIdx()
  if (r.GetPlayState() & 1) ~= 1 then return nil end
  local q0 = melodyQN()
  if not q0 then return nil end
  local i = floor((r.TimeMap2_timeToQN(0, r.GetPlayPosition()) - q0) / STEPS[W.step][2])
  return (i >= 0 and i < #R.result) and i or nil
end

-- ── ui: theme ───────────────────────────────────────────
-- Same palette as contrapunctum: dark = light grey on black with orange, bright = dark grey on white with blue.
local ctx = ImGui.CreateContext('melodythesaurus')
local CF_BORDER = ImGui.ChildFlags_Border

local function rgba(c24, a) return (c24 << 8) | (a or 255) end
local function withA(c, a) return (c & 0xFFFFFF00) | a end

local TH = {
  [true] = {
    bg = 0x0A0A0AFF, panel = 0x121212FF, frame = 0x1E1E1EFF, frameHi = 0x2C2C2CFF,
    text = 0xE8E8E8FF, dim = 0x8C8C8CFF, rule = 0x2E2E2EFF, outline = 0x5A5A5AFF,
    accent = 0xE8872BFF, accentHi = 0xF29A45FF, accentLo = 0xB96A1DFF, accent2 = 0xF5B27AFF, onAccent = 0x0A0A0AFF,
    roll = 0x0E0E0EFF, hot = 0xFF7070FF, ok = 0x9FD79FFF,
  },
  [false] = {
    bg = 0xFFFFFFFF, panel = 0xF6F7F9FF, frame = 0xEDEFF3FF, frameHi = 0xDDE2EAFF,
    text = 0x1B1B1BFF, dim = 0x6B6B6BFF, rule = 0xD0D5DDFF, outline = 0x9AA3B2FF,
    accent = 0x2F6FD0FF, accentHi = 0x4C86E0FF, accentLo = 0x2559A8FF, accent2 = 0x93C5FDFF, onAccent = 0xFFFFFFFF,
    roll = 0xF7F8FAFF, hot = 0xC62828FF, ok = 0x2E7D32FF,
  },
}
local function th() return TH[S.dark and true or false] end

local function pushTheme()
  local t = th()
  local list = {
    {ImGui.Col_WindowBg, t.bg}, {ImGui.Col_ChildBg, t.panel}, {ImGui.Col_PopupBg, t.panel},
    {ImGui.Col_Text, t.text}, {ImGui.Col_TextDisabled, t.dim}, {ImGui.Col_Border, t.rule},
    {ImGui.Col_FrameBg, t.frame}, {ImGui.Col_FrameBgHovered, t.frameHi}, {ImGui.Col_FrameBgActive, t.frameHi},
    {ImGui.Col_SliderGrab, t.accent}, {ImGui.Col_SliderGrabActive, t.accentHi}, {ImGui.Col_CheckMark, t.accent},
    {ImGui.Col_Button, t.frame}, {ImGui.Col_ButtonHovered, t.frameHi}, {ImGui.Col_ButtonActive, t.accent},
    {ImGui.Col_Header, withA(t.accent, 0x66)}, {ImGui.Col_HeaderHovered, withA(t.accent, 0x88)},
    {ImGui.Col_HeaderActive, withA(t.accent, 0xAA)},
    {ImGui.Col_Separator, t.rule}, {ImGui.Col_TitleBg, t.bg}, {ImGui.Col_TitleBgActive, t.panel},
    {ImGui.Col_TitleBgCollapsed, t.bg}, {ImGui.Col_ScrollbarBg, t.panel}, {ImGui.Col_ScrollbarGrab, t.frameHi},
  }
  for _, c in ipairs(list) do ImGui.PushStyleColor(ctx, c[1], c[2]) end
  local vars = {
    {ImGui.StyleVar_FrameRounding, 3}, {ImGui.StyleVar_GrabRounding, 3}, {ImGui.StyleVar_ChildRounding, 3},
    {ImGui.StyleVar_PopupRounding, 3}, {ImGui.StyleVar_WindowRounding, 4}, {ImGui.StyleVar_ItemSpacing, 8, 6},
  }
  for _, v in ipairs(vars) do ImGui.PushStyleVar(ctx, v[1], v[2], v[3]) end
  return #list, #vars
end

-- ── ui: widgets ─────────────────────────────────────────
-- One look per kind of control, so they can't be mistaken for each other:
--   section   = separator with a title
--   toggle    = outlined button, filled with the accent color while ON
--   slider    = dim label on the left, accent fill bar inside the track, double-click resets
--   dropdown  = dim label on the left, arrow on the right
--   action    = plain button, no outline (the main one, Generate, is accent colored)
--   tab       = flat text with an accent underline
local LABEL_W = 78
local ROW_W = 340
local holdKey

local function tip(text)
  if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, text) end
end

local function note(text)
  ImGui.PushStyleColor(ctx, ImGui.Col_Text, th().dim)
  ImGui.TextWrapped(ctx, text)
  ImGui.PopStyleColor(ctx)
end

local function label(text)
  local x = ImGui.GetCursorPosX(ctx)
  ImGui.AlignTextToFramePadding(ctx)
  ImGui.TextDisabled(ctx, text)
  ImGui.SameLine(ctx, x + LABEL_W)
end

-- Double-click a slider to put it back to its default; the value stays pinned until the mouse is released.
local function resetGesture(key)
  if ImGui.IsItemHovered(ctx) and ImGui.IsMouseDoubleClicked(ctx, 0) then holdKey = key end
  if holdKey == key then
    if ImGui.IsMouseDown(ctx, 0) then return true end
    holdKey = nil
  end
  return false
end

local function slider(text, id, val, lo, hi, fmt, default, width)
  if text then label(text) end
  ImGui.SetNextItemWidth(ctx, width or -1)
  local ch, nv = ImGui.SliderInt(ctx, '##' .. id, val, lo, hi, fmt)
  if default ~= nil and resetGesture(id) then nv, ch = default, val ~= default end
  local x1, y1 = ImGui.GetItemRectMin(ctx)
  local x2, y2 = ImGui.GetItemRectMax(ctx)
  local span = hi - lo
  if span > 0 then
    local t = th()
    local z = (lo < 0 and hi > 0) and (-lo / span) or 0
    local f = clamp((nv - lo) / span, 0, 1)
    local a, b = min(z, f), max(z, f)
    local w = x2 - x1
    local dl = ImGui.GetWindowDrawList(ctx)
    if b > a then
      ImGui.DrawList_AddRectFilled(dl, x1 + w * a, y1 + 1, x1 + w * b, y2 - 1, withA(t.accent, 0x44), 3)
    end
    if z > 0 then
      ImGui.DrawList_AddLine(dl, x1 + w * z, y1 + 3, x1 + w * z, y2 - 3, withA(t.text, 0x50), 1)
    end
  end
  return ch, nv
end

local function combo(text, id, cur, items, width)
  if text then label(text) end
  ImGui.SetNextItemWidth(ctx, width or -1)
  return ImGui.Combo(ctx, '##' .. id, cur, items)
end

local function toggle(text, on, colOn, small, width)
  local t = th()
  colOn = colOn or t.accent
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_FrameBorderSize, 1)
  if on then
    ImGui.PushStyleColor(ctx, ImGui.Col_Button, colOn)
    ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, colOn == t.accent and t.accentHi or colOn)
    ImGui.PushStyleColor(ctx, ImGui.Col_Text, t.onAccent)
    ImGui.PushStyleColor(ctx, ImGui.Col_Border, colOn)
  else
    ImGui.PushStyleColor(ctx, ImGui.Col_Border, t.outline)
  end
  local clicked
  if small then clicked = ImGui.SmallButton(ctx, text)
  else clicked = ImGui.Button(ctx, text, width or 0, 0) end
  ImGui.PopStyleColor(ctx, on and 4 or 1)
  ImGui.PopStyleVar(ctx, 1)
  return clicked
end

local function accentButton(text)
  local t = th()
  ImGui.PushStyleColor(ctx, ImGui.Col_Button, t.accent)
  ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, t.accentHi)
  ImGui.PushStyleColor(ctx, ImGui.Col_ButtonActive, t.accentLo)
  ImGui.PushStyleColor(ctx, ImGui.Col_Text, t.onAccent)
  local clicked = ImGui.Button(ctx, text)
  ImGui.PopStyleColor(ctx, 4)
  return clicked
end

local function tabButton(text, active)
  local t = th()
  ImGui.PushStyleColor(ctx, ImGui.Col_Button, withA(t.frame, 0))
  ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, t.frame)
  ImGui.PushStyleColor(ctx, ImGui.Col_ButtonActive, t.frameHi)
  ImGui.PushStyleColor(ctx, ImGui.Col_Text, active and t.text or t.dim)
  local clicked = ImGui.Button(ctx, text, 96, 0)
  ImGui.PopStyleColor(ctx, 4)
  if active then
    local x1 = ImGui.GetItemRectMin(ctx)
    local x2, y2 = ImGui.GetItemRectMax(ctx)
    ImGui.DrawList_AddRectFilled(ImGui.GetWindowDrawList(ctx), x1, y2 - 2, x2, y2, t.accent, 1)
  end
  return clicked
end

local function parseCrit(s)
  local t = {}
  for w in s:gmatch('%S+') do
    local n = tonumber(w)
    if not n then return nil end
    t[#t+1] = floor(n)
  end
  return #t > 0 and t or nil
end

local function dnd(tag, i, onDrop)
  if ImGui.BeginDragDropSource(ctx) then
    ImGui.SetDragDropPayload(ctx, tag, tostring(i))
    ImGui.Text(ctx, '::')
    ImGui.EndDragDropSource(ctx)
  end
  if ImGui.BeginDragDropTarget(ctx) then
    local ok, p = ImGui.AcceptDragDropPayload(ctx, tag)
    if ok then onDrop(tonumber(p), i) end
    ImGui.EndDragDropTarget(ctx)
  end
end

local function swap(a, i, j) a[i], a[j] = a[j], a[i] end

-- ── ui: left panel ──────────────────────────────────────
local function drawOffsets()
  local op = OPS[S.op]
  if op.pair then
    local k, l = S.off.k, S.off.l
    local avail = ImGui.GetContentRegionAvail(ctx)
    local hw = 28
    local lead = #k > 1 and hw + 8 or 0
    local sw = (avail - lead - 8) / 2
    local x0 = ImGui.GetCursorPosX(ctx)
    ImGui.SetCursorPosX(ctx, x0 + lead)
    ImGui.TextDisabled(ctx, 'k  ascending')
    ImGui.SameLine(ctx, x0 + lead + sw + 8)
    ImGui.TextDisabled(ctx, 'l  descending')
    for i = 1, #k do
      ImGui.PushID(ctx, 'p' .. i)
      if #k > 1 then
        ImGui.Button(ctx, '::', hw, 0)
        tip('Drag onto another pair to swap them')
        dnd('pair', i, function(a, b)
          swap(k, a, b) swap(l, a, b)
          S.susp.k, S.susp.l = true, true
          changed()
        end)
        ImGui.SameLine(ctx)
      end
      local ch, v = slider(nil, 'pk' .. i, k[i], -12, 12, nil, i, sw)
      if ch then k[i] = v S.susp.k = false enforceOrder(k, 'asc') changed() end
      ImGui.SameLine(ctx)
      ch, v = slider(nil, 'pl' .. i, l[i], -12, 12, nil, 3 - i, sw)
      if ch then l[i] = v S.susp.l = false enforceOrder(l, 'desc') changed() end
      ImGui.PopID(ctx)
    end
    if ImGui.Button(ctx, '+ pair') then
      k[#k+1] = k[#k] + 1
      l[#l+1] = l[#l] - 1
      S.susp.k, S.susp.l = false, false
      enforceOrder(k, 'asc') enforceOrder(l, 'desc')
      changed()
    end
    ImGui.SameLine(ctx)
    ImGui.BeginDisabled(ctx, #k <= 1)
    if ImGui.Button(ctx, '- pair') then table.remove(k) table.remove(l) changed() end
    ImGui.EndDisabled(ctx)
    return
  end

  for _, g in ipairs(op.groups) do
    local a = S.off[g.g]
    for i = 1, #a do
      ImGui.PushID(ctx, g.g .. i)
      label(g.var and (g.g .. i) or g.g)
      if g.var and #a > 1 then
        ImGui.Button(ctx, '::', 28, 0)
        tip('Drag onto another value to swap them')
        dnd('off' .. g.g, i, function(x, y) swap(a, x, y) S.susp[g.g] = true changed() end)
        ImGui.SameLine(ctx)
      end
      local dflt = g.def[i] or (g.order == 'desc' and g.def[1] - (i - 1) or g.def[1] + (i - 1))
      local ch, v = slider(nil, 'o' .. g.g .. i, a[i], -12, 12, nil, dflt, -1)
      if ch then
        a[i] = v
        if g.var and g.order ~= 'free' then S.susp[g.g] = false enforceOrder(a, g.order) end
        changed()
      end
      ImGui.PopID(ctx)
    end
    if g.var then
      ImGui.PushID(ctx, 'ar' .. g.g)
      if ImGui.Button(ctx, '+ ' .. g.g) then
        a[#a+1] = (a[#a] or 0) + 1
        if g.order ~= 'free' then S.susp[g.g] = false enforceOrder(a, g.order) end
        changed()
      end
      ImGui.SameLine(ctx)
      ImGui.BeginDisabled(ctx, #a <= 1)
      if ImGui.Button(ctx, '- ' .. g.g) then table.remove(a) changed() end
      ImGui.EndDisabled(ctx)
      ImGui.PopID(ctx)
    end
  end
end

local function drawHarmony()
  local ch, v
  local hv, av = VOICES[2], VOICES[3]
  local bw = (ImGui.GetContentRegionAvail(ctx) - 8) / 2
  if toggle(hv.on and 'Harmony: on' or 'Harmony: off', hv.on, rgba(hv.color, 255), false, bw) then
    setHarmony(not hv.on) changed()
  end
  tip('Writes the chord tones under each melody note to the Harmony track. Turning it off also turns the arpeggio off.')
  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, not hv.on)
  if toggle(av.on and 'Arpeggio: on' or 'Arpeggio: off', av.on, rgba(av.color, 255), false, bw) then
    av.on = not av.on changed()
  end
  ImGui.EndDisabled(ctx)
  if ImGui.IsItemHovered(ctx, ImGui.HoveredFlags_AllowWhenDisabled) then
    ImGui.SetTooltip(ctx, hv.on and 'Plays the chord of each step as an arpeggio on the Arpeggio track.'
      or 'The arpeggio plays the harmony\'s chords: switch Harmony on first.')
  end
  if not harmonyOn() then
    note('Switch Harmony on to set up the chords (the arpeggio needs them).')
    return
  end
  ImGui.Spacing(ctx)

  ch, v = combo('Method', 'method', indexOf(METHODS, H.method) - 1, 'rotational\0fixed shape\0autochordal\0')
  if ch then H.method = METHODS[v + 1] changed() end

  if H.method == 'auto' then
    local A = H.auto
    label('Chord size')
    if toggle('Auto', A.size == 'auto', nil, false, 56) then
      A.size = A.size == 'auto' and 3 or 'auto'
      changed()
    end
    tip('On: three-note chords. Off: pick the size with the slider.')
    ImGui.SameLine(ctx)
    ch, v = slider(nil, 'notes', A.size == 'auto' and 3 or A.size, 2, max(2, R.pcCount or 2), '%d notes', nil, -1)
    if ch then A.size = v changed() end
    if toggle('Include non-major/minor chords', A.sym, nil, false, -1) then A.sym = not A.sym changed() end
    tip('Also look for diminished, augmented, sus, quartal, 6th and other chord types.')
    local parts = {}
    for _, c in ipairs(R.detected or {}) do
      local ns = {}
      for _, p in ipairs(c.notes) do ns[#ns+1] = PCN[p + 1] end
      parts[#parts+1] = PCN[c.root + 1] .. ' ' .. fmtQ(c.quality, c.gen) .. ' [' .. table.concat(ns, ' ') .. ']'
    end
    note(table.concat(parts, '  |  '))
  else
    local cfg = H[H.method]
    local pi
    pi = 0
    ch, pi = combo('Preset', 'preset', 0, presetStr[H.method])
    if ch and pi > 0 then
      cfg.data = copy(presetsFor[H.method][pi])
      cfg.txt = table.concat(cfg.data, ' ')
      H.bad = false
      changed()
    end
    label(H.method == 'rot' and 'Intervals' or 'Positions')
    ImGui.SetNextItemWidth(ctx, -1)
    local txt
    ch, txt = ImGui.InputText(ctx, '##crit', cfg.txt)
    tip('Numbers separated by spaces.')
    if ch then
      cfg.txt = txt
      local p = parseCrit(txt)
      H.bad = p == nil
      if p then cfg.data = p changed() end
    end
    if H.bad then ImGui.TextColored(ctx, th().hot, 'invalid: use numbers separated by spaces') end
    if H.method == 'rot' then
      local n = #cfg.data
      ch, v = slider('Voice', 'voice', min(cfg.voice, n - 1), 0, n - 1, nil, 0, -1)
      if ch then cfg.voice = v cfg.touched = true changed() end
    else
      ch, v = slider('Role', 'role', cfg.role, 0, 11, ROLES[cfg.role + 1], 2, -1)
      if ch then cfg.role = v changed() end
    end
  end

  if VOICES[3].on then
    ch, v = combo('Arp pattern', 'arp', H.pat, 'up\0down\0up/down\0down/up\0random\0', H.pat == 4 and -70 or -1)
    if ch then if v == 4 then H.seed = H.seed + 1 end H.pat = v changed() end
    if H.pat == 4 then
      ImGui.SameLine(ctx)
      if ImGui.Button(ctx, 'reroll') then H.seed = H.seed + 1 changed() end
    end
  end
  if R.err then ImGui.TextColored(ctx, th().hot, R.err) end
end

local function drawLeft()
  local ch, v
  ImGui.SeparatorText(ctx, 'Pitch grid')
  ch, v = slider('Octaves', 'oct', S.n, 1, 4, nil, 1, -1)
  if ch then S.n = v changed() end
  tip('How many octaves the base sequence spans.')
  ch, v = slider('Divisions', 'div', S.d, 1, 12, nil, 2, -1)
  if ch then S.d = v changed() end
  tip('Number of equal divisions of the span; sets the base notes.')
  ch, v = slider('Root note', 'root', S.root, 36, 84, midiName(S.root), 60, -1)
  if ch then S.root = v changed() end

  ImGui.Spacing(ctx)
  ImGui.SeparatorText(ctx, 'Operation')
  ch, v = combo(nil, 'op', S.op - 1, OPSTR)
  if ch then switchOp(v + 1) end
  ImGui.Spacing(ctx)
  drawOffsets()
  ImGui.Spacing(ctx)
  if ImGui.Button(ctx, 'Reset offsets') then
    local op = OPS[S.op]
    S.off = {k = {}, l = {}, m = {}}
    for _, g in ipairs(op.groups) do S.off[g.g] = copy(g.def) end
    S.susp = {k = false, l = false, m = false}
    normalizeOffsets()
    changed()
  end

  ImGui.Spacing(ctx)
  ImGui.SeparatorText(ctx, 'Harmony')
  drawHarmony()
end

-- ── ui: score (ladder + step strip) ─────────────────────
local PADL, PADR = 44, 10

local function drawLadder(w)
  local t, res, N = th(), R.result, #R.result
  local h = 250
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  ImGui.Dummy(ctx, w, h)
  local dl = ImGui.GetWindowDrawList(ctx)
  ImGui.DrawList_AddRectFilled(dl, x0, y0, x0 + w, y0 + h, t.roll, 3)
  local lo, hi = math.huge, -math.huge
  local function ext(v) if v < lo then lo = v end if v > hi then hi = v end end
  for _, v in ipairs(res) do ext(v) end
  for _, v in ipairs(R.base) do ext(v) end
  if harmonyOn() then for _, c in ipairs(R.chords) do for _, v in ipairs(c) do ext(v) end end end
  local rng = max(1, hi - lo)
  local function Y(v) return y0 + 16 + (1 - (v - lo) / rng) * (h - 32) end
  local cw = (w - PADL - PADR) / N
  local function X(i) return x0 + PADL + (i + 0.5) * cw end

  local baseSet = {}
  for _, b in ipairs(R.base) do
    baseSet[b] = true
    local y = Y(b)
    ImGui.DrawList_AddLine(dl, x0 + PADL - 6, y, x0 + w - PADR, y, t.rule, 1)
    ImGui.DrawList_AddText(dl, x0 + 4, y - 6, t.dim, midiName(S.root + b))
  end

  if sel then
    ImGui.DrawList_AddRectFilled(dl, X(sel.s) - cw / 2, y0, X(sel.e) + cw / 2, y0 + h, withA(t.hot, 0x30), 3)
  end
  local pi = playIdx()
  if pi then ImGui.DrawList_AddLine(dl, X(pi), y0, X(pi), y0 + h, t.hot, 1.5) end

  local line = withA(t.dim, 0x80)
  for i = 2, N do ImGui.DrawList_AddLine(dl, X(i - 2), Y(res[i-1]), X(i - 1), Y(res[i]), line, 1.5) end

  for i, v in ipairs(res) do
    local x, y, isBase = X(i - 1), Y(v), baseSet[v]
    if harmonyOn() then
      for ci, ct in ipairs(R.chords[i]) do
        if ct ~= v then ImGui.DrawList_AddCircleFilled(dl, x, Y(ct), 3, ci == 1 and t.accent or t.accent2) end
      end
    end
    ImGui.DrawList_AddCircleFilled(dl, x, y, isBase and 6 or 4.5, isBase and t.text or t.accent)
    if sel and i - 1 >= sel.s and i - 1 <= sel.e then ImGui.DrawList_AddCircle(dl, x, y, 8, t.hot, 0, 2) end
    if cw >= 24 then
      local s = tostring(v)
      ImGui.DrawList_AddText(dl, x - #s * 3.2, y - 22, t.dim, s)
    end
  end
end

local function drawStrip(w)
  local t, N = th(), #R.result
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  local h = 24
  ImGui.InvisibleButton(ctx, '##sel', w, h)
  tip('Drag across the steps to select a range, then use the Transform tab.')
  local cw = (w - PADL - PADR) / N
  local function idx()
    local mx = ImGui.GetMousePos(ctx)
    return clamp(floor((mx - x0 - PADL) / cw), 0, N - 1)
  end
  if ImGui.IsItemActivated(ctx) then anchor = idx() sel = {s = anchor, e = anchor} end
  if anchor and ImGui.IsItemActive(ctx) then
    local i = idx()
    sel = {s = min(anchor, i), e = max(anchor, i)}
  end
  if ImGui.IsItemDeactivated(ctx) then anchor = nil end

  local dl = ImGui.GetWindowDrawList(ctx)
  ImGui.DrawList_AddText(dl, x0 + 4, y0 + 5, t.dim, 'steps')
  for i = 0, N - 1 do
    local on = sel and i >= sel.s and i <= sel.e
    local ed = false
    for _, e in ipairs(S.edits) do if e.on and i >= e.s and i <= e.e then ed = true break end end
    local col = on and (ed and t.hot or t.accent2) or (ed and withA(t.accent, 0x60) or t.frame)
    local x = x0 + PADL + i * cw
    ImGui.DrawList_AddRectFilled(dl, x, y0 + 2, x + cw - 1.5, y0 + h - 2, col, 2)
    if cw >= 16 then ImGui.DrawList_AddText(dl, x + 2, y0 + 5, on and t.onAccent or t.dim, tostring(i)) end
  end
end

-- ── ui: tab "Transform" ─────────────────────────────────
local function addEdit(tp)
  if not sel then return end
  local s, e = sel.s, sel.e
  if tp == 'swap' and e - s ~= 1 then return end
  if tp ~= 'swap' and e - s < 1 then return end
  if tp == 'swap' or tp == 'inv' or tp == 'ret' then
    for i = #S.edits, 1, -1 do
      local d = S.edits[i]
      if d.tp == tp and d.s == s and d.e == e then table.remove(S.edits, i) end
    end
  end
  S.edits[#S.edits+1] = {id = editId, tp = tp, s = s, e = e, on = true}
  editId = editId + 1
  changed()
end

local function overlaps(s, e)
  for _, d in ipairs(S.edits) do if d.s <= e and d.e >= s then return true end end
  return false
end

local function uiTransform()
  local cnt = sel and (sel.e - sel.s + 1) or 0
  ImGui.SeparatorText(ctx, 'Apply to selection')
  if sel then
    ImGui.TextDisabled(ctx, string.format('Selected: steps %d-%d (%d)', sel.s, sel.e, cnt))
  else
    ImGui.TextDisabled(ctx, 'Nothing selected. Drag across the step strip above.')
  end
  local btns = {{'swap', 'P'}, {'inv', 'I'}, {'ret', 'R'}, {'ri', 'RI'}, {'ir', 'IR'}}
  for _, b in ipairs(btns) do
    ImGui.BeginDisabled(ctx, b[1] == 'swap' and cnt ~= 2 or cnt < 2)
    if ImGui.Button(ctx, XS[b[1]] .. '##x' .. b[1], 48, 0) then addEdit(b[1]) end
    ImGui.EndDisabled(ctx)
    if ImGui.IsItemHovered(ctx, ImGui.HoveredFlags_AllowWhenDisabled) then ImGui.SetTooltip(ctx, XL[b[1]]) end
    ImGui.SameLine(ctx)
  end
  ImGui.NewLine(ctx)
  note('P swaps exactly two steps. I, R, RI and IR need two or more.')

  ImGui.Spacing(ctx)
  ImGui.BeginDisabled(ctx, not sel)
  if ImGui.Button(ctx, 'Deselect') then sel = nil end
  ImGui.EndDisabled(ctx)
  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, not sel or not overlaps(sel.s, sel.e))
  if ImGui.Button(ctx, 'Remove edits in selection') then
    for i = #S.edits, 1, -1 do
      local d = S.edits[i]
      if d.s <= sel.e and d.e >= sel.s then table.remove(S.edits, i) end
    end
    changed()
  end
  ImGui.EndDisabled(ctx)

  ImGui.Spacing(ctx)
  ImGui.SeparatorText(ctx, 'Applied edits (' .. #S.edits .. ')')
  if #S.edits == 0 then
    ImGui.TextDisabled(ctx, 'None yet.')
  else
    for i = #S.edits, 1, -1 do
      local e = S.edits[i]
      ImGui.PushID(ctx, e.id)
      if toggle(string.format('%s [%d-%d]', XL[e.tp], e.s, e.e), e.on, nil, true) then e.on = not e.on changed() end
      tip('Click to switch this edit on or off.')
      ImGui.SameLine(ctx)
      if ImGui.SmallButton(ctx, 'x') then table.remove(S.edits, i) changed() end
      tip('Delete this edit.')
      ImGui.PopID(ctx)
    end
    ImGui.Spacing(ctx)
    if ImGui.Button(ctx, 'Clear all edits') then S.edits = {} changed() end
  end
end

-- ── ui: tab "Voicing" ───────────────────────────────────
local function stepMax(i)
  if H.method == 'rot' then return max(0, #H.rot.data - 1) end
  if H.method == 'pos' then return 11 end
  return max(0, #((R.lists or {})[i + 1] or {}) - 1)
end

local function histoTip(i)
  local v = R.result[i + 1]
  local body
  if H.method == 'auto' then
    local l = R.lists[i + 1]
    if #l == 0 then body = 'no chord'
    else
      local o = l[stepVal(i) % #l + 1]
      body = PCN[o.chord.root + 1] .. ' ' .. fmtQ(o.chord.quality, o.chord.gen) .. ' - voice ' .. o.voice
    end
  else
    local id = identifyChord(R.chords[i + 1], v)
    body = id and (PCN[id.root + 1] .. ' ' .. fmtQ(id.q, id.gen) .. ' - voice ' .. id.voice) or ''
  end
  return 'step ' .. i .. '  ' .. body
end

local function drawHisto(w)
  local t, N = th(), #R.result
  local ov = ovOf()
  local x0, y0 = ImGui.GetCursorScreenPos(ctx)
  local h = 110
  ImGui.InvisibleButton(ctx, '##histo', w, h)
  local cw = (w - PADL - PADR) / N
  local function pos()
    local mx, my = ImGui.GetMousePos(ctx)
    return clamp(floor((mx - x0 - PADL) / cw), 0, N - 1), 1 - clamp((my - y0 - 6) / (h - 12), 0, 1)
  end
  if ImGui.IsItemActive(ctx) then
    local i, p = pos()
    local val = round(p * stepMax(i))
    if ov[i] ~= val then ov[i] = val changed() end
  end
  if ImGui.IsItemHovered(ctx) and R.chords then ImGui.SetTooltip(ctx, histoTip((pos()))) end

  local dl = ImGui.GetWindowDrawList(ctx)
  ImGui.DrawList_AddRectFilled(dl, x0, y0, x0 + w, y0 + h, t.roll, 3)
  ImGui.DrawList_AddText(dl, x0 + 4, y0 + h - 22, t.dim, 'voice')
  ImGui.DrawList_AddLine(dl, x0 + PADL, y0 + h - 6, x0 + w - PADR, y0 + h - 6, t.rule, 1)
  for i = 0, N - 1 do
    local sm = stepMax(i)
    local bh = (h - 12) * (sm > 0 and min(stepVal(i), sm) / sm or 0)
    local x = x0 + PADL + i * cw
    ImGui.DrawList_AddRectFilled(dl, x, y0 + h - 6 - max(bh, 2), x + cw - 1.5, y0 + h - 6,
      ov[i] ~= nil and t.hot or t.accent2, 2)
  end
end

local function uiVoicing(w)
  ImGui.SeparatorText(ctx, 'Voice per step')
  if not (harmonyOn() and R.chords) then
    ImGui.TextDisabled(ctx, 'Turn Harmony on in the left panel to choose a chord voice for each step.')
    return
  end
  local ov = ovOf()
  note('Drag in the graph to choose which chord voice each melody step takes. Orange bars are defaults, red bars are your overrides.')
  ImGui.Spacing(ctx)
  if ImGui.Button(ctx, 'Randomize') then
    for i = 0, #R.result - 1 do ov[i] = math.random(0, stepMax(i)) end
    changed()
  end
  tip('Random voice for every step.')
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, 'Clear overrides') then
    for k in pairs(ov) do ov[k] = nil end
    changed()
  end
  tip('Back to the default voicing.')
  ImGui.Spacing(ctx)
  drawHisto(w)
end

-- ── ui: tab "Tracks" ────────────────────────────────────
local function uiTracks()
  ImGui.SeparatorText(ctx, 'Voices')
  note('Each voice is one looping MIDI item on its own track. Items you move or extend in REAPER are kept when you regenerate.')
  ImGui.Spacing(ctx)
  local ch, v
  for _, vc in ipairs(VOICES) do
    ImGui.PushID(ctx, vc.key)
    local x, y = ImGui.GetCursorScreenPos(ctx)
    ImGui.DrawList_AddRectFilled(ImGui.GetWindowDrawList(ctx), x, y + 1, x + 5, y + 21, rgba(vc.color, 255), 2)
    ImGui.SetCursorPosX(ctx, ImGui.GetCursorPosX(ctx) + 12)
    local locked = vc.key == 'arp' and not harmonyOn()
    ImGui.BeginDisabled(ctx, locked)
    if toggle(vc.on and 'on' or 'off', vc.on, rgba(vc.color, 255), false, 46) then
      if vc.key == 'harmony' then setHarmony(not vc.on) else vc.on = not vc.on end
      changed()
    end
    ImGui.EndDisabled(ctx)
    if ImGui.IsItemHovered(ctx, ImGui.HoveredFlags_AllowWhenDisabled) then
      ImGui.SetTooltip(ctx, locked and 'The arpeggio needs the Harmony voice on.'
        or 'Write this voice to its track. Turning it off removes its item.')
    end
    ImGui.SameLine(ctx)
    local cc, col = ImGui.ColorEdit3(ctx, '##color', vc.color, ImGui.ColorEditFlags_NoInputs)
    if cc then vc.color = col & 0xFFFFFF changed() end
    ImGui.SameLine(ctx)
    ImGui.SetNextItemWidth(ctx, 150)
    local nm
    ch, nm = ImGui.InputText(ctx, '##nm', vc.name)
    if ch then vc.name = nm changed() end
    tip('Track name.')
    ImGui.SameLine(ctx)
    ch, v = slider(nil, 'vel' .. vc.key, vc.vel, 1, 127, 'vel %d', vc.dvel, 200)
    if ch then vc.vel = v changed() end
    ImGui.PopID(ctx)
  end
end

-- ── ui: tab "Output" ────────────────────────────────────
local function uiOutput()
  local ch, v
  ImGui.SeparatorText(ctx, 'Grid')
  ch, v = combo('Step', 'step', W.step - 1, STEPSTR, ROW_W)
  if ch then W.step = v + 1 changed() end
  tip('Length of each step of the sequence.')
  ch, v = slider('Note length', 'len', W.len, 10, 100, '%d%%', 90, ROW_W)
  if ch then W.len = v changed() end
  tip('Note length as a percentage of its step.')

  ImGui.Spacing(ctx)
  ImGui.SeparatorText(ctx, 'Dynamics')
  ch, v = slider('Accent', 'acc', W.acc, -64, 64, nil, 16, ROW_W)
  if ch then W.acc = v changed() end
  tip('Velocity added to notes that belong to the base sequence.')

  ImGui.Spacing(ctx)
  ImGui.SeparatorText(ctx, 'MIDI')
  ch, v = slider('Channel', 'ch', W.chan, 1, 16, 'ch %d', 1, ROW_W)
  if ch then W.chan = v changed() end

  ImGui.Spacing(ctx)
  ImGui.SeparatorText(ctx, 'Options')
  if toggle('Add ReaSynth to new tracks', S.addSynth, nil, false, 240) then S.addSynth = not S.addSynth markSave() end
  tip('Only affects tracks created from now on.')
end

-- ── ui: right panel + top bar ───────────────────────────
local TABS = {'Transform', 'Voicing', 'Tracks', 'Output'}

local function uiRight()
  local w = ImGui.GetContentRegionAvail(ctx)
  ImGui.TextDisabled(ctx, string.format('%d notes | base %s | min %d | span %d',
    #R.result, table.concat(R.base, ' '), R.minI, R.span))
  drawLadder(w)
  drawStrip(w)
  ImGui.Spacing(ctx)
  S.tab = clamp(S.tab or 1, 1, #TABS)
  for i, name in ipairs(TABS) do
    if i > 1 then ImGui.SameLine(ctx) end
    if tabButton(name, S.tab == i) then S.tab = i markSave() end
  end
  ImGui.Separator(ctx)
  ImGui.Spacing(ctx)
  if S.tab == 1 then uiTransform()
  elseif S.tab == 2 then uiVoicing(w)
  elseif S.tab == 3 then uiTracks()
  else uiOutput() end
end

local function uiTopBar()
  local t = th()
  if accentButton('Generate') then generate(false) end
  tip('Writes every voice as a looping MIDI item on its own track (one undo step).')
  ImGui.SameLine(ctx)
  if toggle('Live', W.live) then W.live = not W.live pending = W.live markSave() end
  tip('Rewrites the items on every change (no undo points).')
  ImGui.SameLine(ctx)
  local playing = (r.GetPlayState() & 1) == 1
  if toggle(playing and 'Stop' or 'Play', playing, t.ok, false, 64) then togglePlay() end
  tip('Plays from the start of the piece. The space bar plays / stops from the edit cursor, also while this window is focused.')

  local w = ImGui.GetWindowWidth(ctx)
  ImGui.SameLine(ctx, w - 200)
  local armed = clearAt and r.time_precise() - clearAt < 3
  if not armed then clearAt = nil end
  if ImGui.Button(ctx, armed and 'Confirm clear##c' or 'Clear all##c') then
    if armed then clearAt = nil clearAll() else clearAt = r.time_precise() end
  end
  tip('Removes the generated items and the tracks this script created, and turns Live off. Click twice.')
  ImGui.SameLine(ctx, w - 70)
  if ImGui.Button(ctx, S.dark and 'Bright' or 'Dark') then S.dark = not S.dark markSave() end
  if msg ~= '' then
    ImGui.TextColored(ctx, msgBad and t.hot or t.ok, msg)
  else
    ImGui.TextDisabled(ctx, 'Ready.')
  end
end

-- ── keyboard: hand shortcuts back to REAPER ─────────────
-- While no text field / slider is being edited the window lets REAPER have the keyboard, so space plays / stops
-- and Ctrl+Z / Ctrl+S work as usual. If a key still changed nothing (REAPER never saw it), the action is run here.
local function imguiConst(name)
  local ok, v = pcall(function() return ImGui[name] end)
  if ok then return v end
end
local okWant, WANT_KB = pcall(function() return ImGui.SetNextFrameWantCaptureKeyboard end)
local MOD_CTRL = imguiConst('Mod_Shortcut') or imguiConst('Mod_Ctrl') or 0
local MOD_SHIFT = imguiConst('Mod_Shift') or 0
local KEY_FWD = {
  {id = imguiConst('Key_Space'), cmd = 40044, state = function() return r.GetPlayState() end},
  {id = imguiConst('Key_Z'), ctrl = true, cmd = 40029, state = function() return r.Undo_CanUndo2(0) end},
  {id = imguiConst('Key_Z'), ctrl = true, shift = true, cmd = 40030, state = function() return r.Undo_CanRedo2(0) end},
  {id = imguiConst('Key_Y'), ctrl = true, cmd = 40030, state = function() return r.Undo_CanRedo2(0) end},
  {id = imguiConst('Key_S'), ctrl = true, cmd = 40026, state = function() return r.IsProjectDirty(0) end},
}
local keyPending

local function passKeys(now)
  local editing = ImGui.IsAnyItemActive(ctx)
  if okWant and WANT_KB then WANT_KB(ctx, editing) end
  if editing then keyPending = nil return end
  local p = keyPending
  if p then
    if now - p.t > 0.2 then
      if p.k.state() == p.before then r.Main_OnCommand(p.k.cmd, 0) end
      keyPending = nil
    end
    return
  end
  local mods = ImGui.GetKeyMods(ctx)
  local ctrl, shift = (mods & MOD_CTRL) ~= 0, (mods & MOD_SHIFT) ~= 0
  for _, k in ipairs(KEY_FWD) do
    if k.id and ctrl == (k.ctrl or false) and shift == (k.shift or false) and ImGui.IsKeyPressed(ctx, k.id, false) then
      keyPending = {t = now, k = k, before = k.state()}
      return
    end
  end
end

-- ── main loop ───────────────────────────────────────────
local function frame()
  local now = r.time_precise()
  if dirty then compute() dirty = false end
  if W.live and pending and now - tWrite > 0.12 then generate(true) tWrite = now end
  if saveDue and now - saveAt > 0.6 then saveState() end

  ImGui.SetNextWindowSize(ctx, 1120, 820, ImGui.Cond_FirstUseEver)
  local nc, nv = pushTheme()
  local visible, open = ImGui.Begin(ctx, 'melodythesaurus', true)
  if visible then
    uiTopBar()
    ImGui.Separator(ctx)
    if ImGui.BeginChild(ctx, 'left', 340, 0, CF_BORDER) then drawLeft() ImGui.EndChild(ctx) end
    if dirty then compute() dirty = false end
    ImGui.SameLine(ctx)
    if ImGui.BeginChild(ctx, 'right', 0, 0, 0) then uiRight() ImGui.EndChild(ctx) end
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
    r.ShowConsoleMsg('melodythesaurus error:\n' .. tostring(open) .. '\n')
    saveState()
    return
  end
  if open then r.defer(loop) else saveState() end
end

-- ── init ────────────────────────────────────────────────
for _, g in ipairs(OPS[S.op].groups) do S.off[g.g] = copy(g.def) end
loadState()
normalizeOffsets()
relink()
compute()
dirty = false

local missing = false
for _, v in ipairs(VOICES) do
  local tr = findTrack(v.trackGuid)
  if v.on and (not tr or not voiceItem(tr, v.key)) then missing = true end
end
if W.live or missing then generate(false) end
saveState()

r.atexit(saveState)
r.defer(loop)
