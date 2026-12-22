-- SPDX-License-Identifier: MIT
-- rt/zsh_zparseopts.lua: zsh's zparseopts builtin (zsh/zutil), for lib/rt/zsh_b.lua (moved out of it). MIT
local J = R.need("zsh_opts")
local B, BB, concat, match, sub, X, Z = J.B, J.BB, J.concat, J.match, J.sub, J.X, J.Z

-- zparseopts [-D -E -F -K -M] [-a array] [-A assoc] [-|--] spec...
-- spec: name, then + (each occurrence kept), then : (an argument), :- (an argument in the same element), :: (an optional
-- argument in the same word), then =array. A name -foo is the option --foo; \ escapes; the first character is taken as
-- it is. Later specs are tried first, as zsh scans them
local function zpospec(sp)
  local name, k = {}, 1
  local n = #sp
  while k <= n do
    local c = sub(sp, k, k)
    if c == "\\" and k < n then name[#name + 1] = sub(sp, k + 1, k + 1) k = k + 2
    elseif k > 1 and (c == "+" or c == ":" or c == "=") then break
    else name[#name + 1] = c k = k + 1 end
  end
  local s = {name = concat(name)}
  if sub(sp, k, k) == "+" then s.plus = true k = k + 1 end
  if sub(sp, k, k + 1) == "::" then s.arg = "opt" k = k + 2
  elseif sub(sp, k, k + 1) == ":-" then s.arg = "join" k = k + 2
  elseif sub(sp, k, k) == ":" then s.arg = "req" k = k + 1 end
  if sub(sp, k, k) == "=" then s.arr = sub(sp, k + 1) end
  s.opt = "-" .. s.name
  return s
end
B.zparseopts = function(S, a)
  local i = 2
  local o = {}
  while a[i] and match(a[i], "^%-") do
    local x = a[i]
    if x == "-" or x == "--" then i = i + 1 break end
    if x == "-a" or x == "-A" then o[sub(x, 2)] = a[i + 1] i = i + 2
    elseif match(x, "^%-[DEFKM]+$") then for c in sub(x, 2):gmatch(".") do o[c] = true end i = i + 1
    else break end
  end
  local specs = {}
  for k = i, #a do
    local s = zpospec(a[k])
    specs[#specs + 1] = s
  end
  local byname = {}
  for _, s in ipairs(specs) do byname[s.name] = byname[s.name] or s end
  -- (-M: =name maps the option onto that spec)
  local function target(s)
    if o.M and s.arr and byname[s.arr] and byname[s.arr] ~= s then return byname[s.arr] end
    return s
  end
  -- (the whole word, or for an option with an argument its start: the later spec first, as zsh scans)
  local function lookup(w)
    for k = #specs, 1, -1 do local s = specs[k]
      if s.opt == w then return s, true end
      if s.arg and #w > #s.opt and sub(w, 1, #s.opt) == s.opt then return s, false end
    end
  end
  local pos = S.pos
  local found = {}
  local keep, used = {}, {}
  -- (-M: a mapped option shares its target's slot, which keeps the name it was first given and the last value)
  local function add(s, val, arg)
    found[#found + 1] = {t = target(s), s = s, val = val, arg = arg}
  end
  local function merged(first, last)
    if first == last or first.s == last.s then return last end
    local val = {first.s.opt .. sub(last.val[1], #last.s.opt + 1), last.val[2]}
    return {t = last.t, s = first.s, val = val, arg = last.arg}
  end
  local function fail(msg)
    Z.callerror(S, msg, S.cname and "zsh" or S.srcfile or S.file or "zsh", "zparseopts")
    return 1
  end
  for _, s in ipairs(specs) do
    if not s.arr and not o.a and not o.A then return fail("no default array defined: " .. s.opt:sub(2)) end
  end
  local j = 1
  while j <= #pos do
    local w = pos[j]
    if w == "-" or w == "--" then if not o.E then used[j] = true end break end
    if sub(w, 1, 1) ~= "-" then
      if not o.E then break end
      j = j + 1
    else
      local s, whole = lookup(w)
      local consumed = {j}
      local ok = true
      if s and whole then
        if s.arg == "req" or s.arg == "join" then
          if not pos[j + 1] then return fail("missing argument for option: " .. w) end
          add(s, s.arg == "join" and {s.opt .. pos[j + 1]} or {s.opt, pos[j + 1]}, pos[j + 1]) consumed[2] = j + 1
        elseif s.arg == "opt" and pos[j + 1] and sub(pos[j + 1], 1, 1) ~= "-" then
          -- (an optional argument: the next word unless it starts with -, joined to the option)
          add(s, {s.opt .. pos[j + 1]}, pos[j + 1]) consumed[2] = j + 1
        else add(s, {s.opt}, "") end
      else
        if s then
          local rest = sub(w, #s.opt + 1)
          add(s, s.arg == "req" and {s.opt, rest} or {s.opt .. rest}, rest)
        else
          -- single letters run together, -ab1
          local k, n = 2, #w
          local got = {}
          while k <= n do
            local c = sub(w, k, k)
            local t
            for q = #specs, 1, -1 do if specs[q].name == c then t = specs[q] break end end
            if not t then ok = false break end
            if t.arg then
              local rest = sub(w, k + 1)
              if rest ~= "" then got[#got + 1] = {t, t.arg == "req" and {t.opt, rest} or {t.opt .. rest}, rest}
              elseif t.arg == "opt" and pos[j + 1] and sub(pos[j + 1], 1, 1) ~= "-" then
                got[#got + 1] = {t, {t.opt .. pos[j + 1]}, pos[j + 1]}
                consumed[2] = j + 1
              elseif t.arg == "opt" then got[#got + 1] = {t, {t.opt}, ""}
              else
                if not pos[j + 1] then return fail("missing argument for option: " .. t.opt) end
                got[#got + 1] = {t, t.arg == "join" and {t.opt .. pos[j + 1]} or {t.opt, pos[j + 1]}, pos[j + 1]} consumed[2] = j + 1
              end
              break
            end
            got[#got + 1] = {t, {t.opt}, ""}
            k = k + 1
          end
          if ok then for _, g in ipairs(got) do add(g[1], g[2], g[3]) end
          else
            if o.F then return fail("bad option: " .. (#got > 0 and "-" .. sub(w, #got + 2, #got + 2) or w)) end
            if not o.E then break end
          end
        end
      end
      if ok then for _, c in ipairs(consumed) do used[c] = true end end
      j = (consumed[2] or j) + 1
    end
  end
  -- what each option keeps: the last occurrence, or every one with +
  local per = {}
  local order = {}
  for _, f in ipairs(found) do
    local t = f.t
    if not per[t] then per[t] = {} order[#order + 1] = t end
    if t.plus then per[t][#per[t] + 1] = f else per[t] = {merged(per[t][1] or f, f)} end
  end
  -- arrays: each spec's own, or the default one
  local arrs, anames = {}, {}
  local function arrof(t) return t.arr and not (o.M and byname[t.arr]) and t.arr or o.a end
  for _, s in ipairs(specs) do local n = arrof(s) if n and not arrs[n] then arrs[n] = {} anames[#anames + 1] = n end end
  -- (in the order found: each occurrence of a + option where it was; another option once, at its first place, with
  -- its last value)
  local placed = {}
  for _, f in ipairs(found) do
    local t = f.t
    local n = arrof(t)
    local g = t.plus and f or not placed[t] and per[t][1]
    if n and g then placed[t] = true for _, y in ipairs(g.val) do arrs[n][#arrs[n] + 1] = y end end
  end
  for _, n in ipairs(anames) do
    if #arrs[n] > 0 or not o.K then X.setarr(S, n, false, function() return arrs[n] end) end
  end
  if o.A then
    local e, have = {}, {}
    if o.K then
      local old = Z.get(S, o.A)
      if type(old) == "table" and old.keys then for k, key in ipairs(old.keys) do have[key] = #e + 2 e[#e + 1] = key e[#e + 1] = old[k] end end
    end
    for _, t in ipairs(order) do
      local vals = {} for _, f in ipairs(per[t]) do vals[#vals + 1] = f.arg end
      local v = concat(vals)
      local key = t.plus and t.opt or per[t][1].s.opt
      if have[key] then e[have[key]] = v else e[#e + 1] = key e[#e + 1] = v end
    end
    local r = S.vars[o.A]
    if not (r and r.A) then BB.typeset(S, {"typeset", "-gA", o.A}) end
    X.setarr(S, o.A, false, function() return e end, "A")
  end
  if o.D then
    local rest = {}
    for k = 1, #pos do if not used[k] then rest[#rest + 1] = pos[k] end end
    S.pos = rest
  end
  return 0
end
return J
