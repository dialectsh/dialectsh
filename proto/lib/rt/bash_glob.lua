-- SPDX-License-Identifier: MIT
-- rt/bash_glob.lua - bash's pathname expansion where glibc's glob cannot do it (extglob, globstar, nocaseglob), and
-- its results by bash's rules (dots, GLOBIGNORE, the locale's order, GLOBSORT). Part of rt/bash.lua, which passes
-- X (R.bx) and the pattern helpers it shares: mbmap, bashclass, patmatch, egesc.
local vp = vp
local sub, find, match, gsub, byte = string.sub, string.find, string.match, string.gsub, string.byte
local concat = table.concat
return function(X, h)
local mbmap, bashclass, patmatch, egesc = h.mbmap, h.bashclass, h.patmatch, h.egesc
-- pathname expansion that glibc's glob cannot do: extglob operators, ** under globstar, nocaseglob.
-- pat: the pattern with quoted characters escaped; dot: leading dots match wildcards (dotglob)
local function hasglob(c, ext)
  local i, n = 1, #c
  while i <= n do
    local ch = sub(c, i, i)
    if ch == "\\" then i = i + 2
    else
      if ch == "*" or ch == "?" or ch == "[" then return true end
      if ext and (ch == "+" or ch == "@" or ch == "!") and sub(c, i + 1, i + 1) == "(" then return true end
      i = i + 1
    end
  end
  return false
end
function X.needwalk(S, pat)
  local sh = S.shopt
  if sh.nocaseglob then return true end
  if sh.extglob and find(pat, "[%?%*%+@!]%(") then return true end
  if sh.globstar and find(pat, "**", 1, true) then return true end
  -- (glob(3) with leading dots matching finds nothing for a pattern with a slash: */ under dotglob; Bionic's glob
  -- cannot match leading dots at all: vp.GLOBDOT)
  if sh.dotglob and (find(pat, "/", 1, true) or not vp.GLOBDOT) then return true end
  if find(pat, "[%?%[]") and X.ismb(S) then return true end -- (? and [...] take characters: glob(3) is not to be trusted with them)
  -- (bash's own classes, and a quoted dot (dir/"."), glob(3) does not take as bash does)
  if find(pat, "[.", 1, true) or find(pat, "[:word:]", 1, true) or find(pat, "[:ascii:]", 1, true) or find(pat, "\\.") then return true end
  return false
end
-- an extglob group's pattern with only its alternatives that start with a dot (nil: none), the rest after it kept
local function dotalts(c)
  local op, d, i, n, st, alts = sub(c, 1, 1), 0, 3, #c, 3, {}
  while i <= n do
    local ch = sub(c, i, i)
    if ch == "\\" then i = i + 1
    elseif ch == "(" then d = d + 1
    elseif ch == ")" then
      if d == 0 then
        alts[#alts + 1] = sub(c, st, i - 1)
        local keep = {} for _, a in ipairs(alts) do if sub(a, 1, 1) == "." or sub(a, 1, 2) == "\\." then keep[#keep + 1] = a end end
        local suffix = sub(c, i + 1)
        if #keep == 0 then
          if (op == "*" or op == "?") and (sub(suffix, 1, 1) == "." or sub(suffix, 1, 2) == "\\.") then
            return suffix
          end
          return nil
        end
        return op .. "(" .. concat(keep, "|") .. ")" .. sub(c, i + 1)
      end
      d = d - 1
    elseif ch == "|" and d == 0 then alts[#alts + 1] = sub(c, st, i - 1) st = i + 1 end
    i = i + 1
  end
end
function X.walkglob(S, pat, dot, shext)
  local mbon = X.ismb(S)
  local sh = S.shopt or {globskipdots = S.dialect == "sh", extglob = shext}
  local fl = (sh.extglob and "e" or "") .. (sh.nocaseglob and "i" or "")
  -- components, split at slashes outside ( )
  local comps, cur, depth, i, n = {}, {}, 0, 1, #pat
  while i <= n do
    local ch = sub(pat, i, i)
    if ch == "\\" then cur[#cur + 1] = sub(pat, i, i + 1) i = i + 2
    else
      if ch == "(" then depth = depth + 1 elseif ch == ")" and depth > 0 then depth = depth - 1 end
      if ch == "/" and depth == 0 then comps[#comps + 1] = concat(cur) cur = {} else cur[#cur + 1] = ch end
      i = i + 1
    end
  end
  comps[#comps + 1] = concat(cur)
  local out = {}
  -- (zsh, S.shopt.zglob: **/ never goes through a symbolic link, ***/ does; ** or *** not before a slash is *)
  local zs = sh.zglob
  -- With GLOB_STAR_SHORT a leading ** in **.ext means **/*.ext.
  -- Keep explicit **/ components and quoted stars unchanged.
  if zs and X.Z.opt(S, "globstarshort") then
    local expanded = {}
    for k, component in ipairs(comps) do
      local prefix = match(component, "^%*%*%*?")
      if prefix and (#prefix < #component or k == #comps) then
        expanded[#expanded + 1] = prefix
        component = sub(component, #prefix)
      end
      expanded[#expanded + 1] = component
    end
    comps = expanded
  end
  local function isstar(k) local c = comps[k] if zs then return k < #comps and (c == "**" or c == "***") end return c == "**" and sh.globstar end
  -- (a ** at the end lists the directory before it as dir/ when all before it is plain text, src/**, else bare, bash)
  local globbed, any = {}, false
  for k = 1, #comps do globbed[k] = any if isstar(k) or hasglob(comps[k], sh.extglob) then any = true end end
  -- (a directory before a ** that another ** found does not count: **/**/x does not go through links, bash)
  local starb, sb = {}, false for k = 1, #comps do starb[k] = sb if isstar(k) then sb = true end end
  -- (a doubled slash in the pattern stays in the result: src//**, bash)
  local function join(p, name) if p == "" then return name elseif p == "/" then return p .. name end return p .. "/" .. name end
  -- (withdots: . and .. too, for a component with a leading dot when globskipdots is off)
  local function entries(p, withdots)
    local l = vp.readdir(p == "" and "." or p) or {}
    local o = {}
    for _, e in ipairs(l) do if withdots or e ~= "." and e ~= ".." then o[#o + 1] = e end end
    table.sort(o)
    return o
  end
  local function isdir(p, nolink)
    local st = vp.stat(p, nolink) return st and st.type == "d"
  end
  local function unesc(c) return (gsub(c, "\\(.)", "%1")) end
  local walk
  -- ** : zero or more directories. A symbolic link to a directory is not walked through; what follows the ** is
  -- matched in it when a directory came before the ** (src/**/*.txt, not **/*.txt), and **/ lists it (bash)
  -- (zsh's ***: through links too, never into a directory the walk is already in)
  local follow = zs and {}
  local function descend(p, i, last, based)
    local thru = zs and comps[i] == "***"
    for _, e in ipairs(entries(p)) do
      if dot or sub(e, 1, 1) ~= "." then
        local q = join(p, e)
        local real = isdir(q, true)
        local key
        if thru and not real then local st = vp.stat(q) if st and st.type == "d" then key = st.dev .. ":" .. st.ino real = not follow[key] end end
        if last then out[#out + 1] = q elseif real then walk(q, i + 1, true)
        elseif not zs and (based or i + 1 == #comps and comps[i + 1] == "") and isdir(q) then walk(q, i + 1, true, true) end
        if real then
          if key then follow[key] = true end
          descend(q, i, last, based)
          if key then follow[key] = nil end
        end
      end
    end
  end
  -- (linked: p is a symbolic link the walk went into; a ** there matches no directory below it, bash)
  function walk(p, i, gl, linked)
    if i > #comps then out[#out + 1] = p return end
    local c, last = comps[i], i == #comps
    if isstar(i) then
      -- Adjacent globstars share one traversal. A literal prefix before **/** still
      -- counts as globbed for the trailing slash, but allows the same links as **.
      local based = p ~= "" and not starb[i]
      if S.dialect == "bash" then
        while comps[i + 1] == "**" do i = i + 1 end
        last = i == #comps
      end
      if last then
        if p ~= "" and vp.readdir(p) then
          out[#out + 1] = (globbed[i] or sub(p, -1) == "/") and p or p .. "/"
        end
      elseif p == "" or vp.readdir(p) then
        walk(p, i + 1, gl, linked)
      end
      if not linked then descend(p, i, last, based) end
    elseif not hasglob(c, sh.extglob) then
      local q = c == "" and (p == "" and "" or p .. "/") or join(p, unesc(c))
      if c == "" and p == "" and i == 1 then walk("/", i + 1) return end
      if c == "" and p == "" then return end
      if last then if vp.stat(q, true) then out[#out + 1] = q end
      elseif isdir(q) then walk(q, i + 1) end
    else
      local explicitdot = sub(unesc(c), 1, 1) == "."
      -- (a group first: a name with a leading dot matches only by the alternatives that start with one, bash)
      local grp = not explicitdot and sh.extglob and match(c, "^[@?*+!]%(")
      local dotc = grp and sub(c, 1, 1) ~= "!" and dotalts(c)
      local cc = bashclass(c) if sh.extglob then cc = egesc(cc, shext) end
      local dc = dotc and (sh.extglob and egesc(bashclass(dotc), shext) or bashclass(dotc))
      local ff = mbon and fl or fl .. "c"
      for _, e in ipairs(entries(p, (explicitdot or dotc) and sh.globskipdots == false)) do
        local isdot = byte(e, 1) == 46
        local pc = cc
        -- (a group's leading-dot names: by its dot alternatives only, none for !( ); none at all: no match)
        if isdot and (not dot or e == "." or e == "..") and not explicitdot and grp then pc = dc or nil end
        -- (any other pattern: a leading dot only when the component starts with one itself, bash)
        if isdot and not dot and not explicitdot and not grp then pc = nil end
        local mc, me = pc, e if mbon and pc then mc, me = mbmap(pc, e) end
        if pc and vp.fnmatch(mc, me, ff) then
          local q = join(p, e)
          if last then out[#out + 1] = q elseif isdir(q) then walk(q, i + 1, true) end
        end
      end
    end
  end
  walk("", 1)
  table.sort(out)
  -- Separated globstars can reach the same file via different matching ancestors.
  if sb and S.dialect == "bash" then return out end
  local u = {} for _, x in ipairs(out) do if x ~= u[#u] then u[#u + 1] = x end end
  return u
end
-- the last component of a path, trailing slashes left off: match(p, "([^/]*)/*$") without its quadratic search
local function lastcomp(p)
  local e = #p
  while e > 0 and byte(p, e) == 47 do e = e - 1 end
  local s = e
  while s > 0 and byte(p, s) ~= 47 do s = s - 1 end
  return sub(p, s + 1, e)
end
-- pathname expansion results, bash rules: . and .. skipped (globskipdots, dotglob), GLOBIGNORE, locale order
-- pat: what was expanded; a last component that is . or .. itself is no match to skip (/et[c]/.)
function X.globpost(S, g, pat)
  local sh = S.shopt
  local component = pat and lastcomp(pat)
  local name = component and gsub(component, "\\(.)", "%1")
  local lit = name == "." or name == ".."
  local pdot = name and sub(name, 1, 1) == "."
  if sh.extglob and component and match(component, "^[@?*+]%(") then
    pdot = dotalts(component) ~= nil
  end
  -- (glob(3) lets ? and [...] match a leading dot: a name starting with one is kept only where the pattern's
  -- component starts with one too, as bash matches; ** and extglob groups are walked, right already)
  local pcs
  if pat and not sh.dotglob and not find(pat, "**", 1, true) then
    pcs = {} for c in (pat .. "/"):gmatch("([^/]*)/") do pcs[#pcs + 1] = c end
  end
  -- (. or .. that a pattern matched before the last component: skipped as at the end, .*/x, bash)
  local mid
  -- (not past a **, which can stand for no directory: a/**/../x)
  if pat and sh.globskipdots ~= false and not (sh.globstar and find(pat, "**", 1, true)) then
    mid = {} for c in (pat .. "/"):gmatch("([^/]*)/") do mid[#mid + 1] = c end
  end
  -- the pattern components a result's component at the same place is checked at: 1, a name with a leading dot
  -- that the component matched without one (pcs); 2, a . or .. it matched before the last component (mid)
  local chk, first = {}, nil
  for k, pc in ipairs(pcs or {}) do
    if sub(pc, 1, 1) ~= "." and sub(pc, 1, 2) ~= "\\." and not match(pc, "^[@?*+!]%(") and find(pc, "[%*%?%[]") then
      chk[k] = 1 first = first or k end
  end
  for k, pc in ipairs(mid or {}) do
    if find(pc, "[%*%?%[]") then chk[k] = (chk[k] or 0) | 2 if not first or k < first then first = k end end
  end
  -- (only a result with a component that starts with a dot is looked at, from the first checked component on)
  local function dotbad(p)
    if not first or sub(p, 1, 1) ~= "." and not find(p, "/.", 1, true) then return false end
    local at, i = 1, 1
    while i < first do
      local q = find(p, "/", at, true) if not q then return false end
      at, i = q + 1, i + 1
    end
    while true do
      local q = find(p, "/", at, true)
      local m = chk[i]
      if m and byte(p, at) == 46 then
        local c = sub(p, at, q and q - 1 or #p)
        local dd = c == "." or c == ".."
        if m & 2 ~= 0 and q and dd or m & 1 ~= 0 and not dd then return true end
      end
      if not q then return false end
      at, i = q + 1, i + 1
    end
  end
  local gi = S.vars.GLOBIGNORE and S.vars.GLOBIGNORE.v
  if gi == "" then gi = nil end
  -- A globstar walks through directories without selecting each as a result.
  local recursive = gi and sh.globstar and pat and find("/" .. pat .. "/", "/**/", 1, true)
  local gcs
  if gi and pat and not recursive then gcs = {} for c in (pat .. "/"):gmatch("([^/]*)/") do gcs[#gcs + 1] = c end end
  local o = {}
  for i = 1, #g do
    local p = g[i]
    -- (only a name that ends in a dot or a slash can be . or ..)
    local e = byte(p, -1)
    local b = (e == 46 or e == 47) and lastcomp(p)
    local keep = not dotbad(p)
    -- (globskipdots off: . and .. stay when the pattern's own component starts with a dot; dotglob's * never gives them, bash)
    if (b == "." or b == "..") and (gi or not lit and (sh.globskipdots ~= false or sh.dotglob and not pdot)) then keep = false end
    -- (GLOBIGNORE: a pattern that matches the result or a directory leading to it that a glob found, build/* for
    -- build/a/b; not a directory named as it is, d for d/x, bash)
    if keep and gi then for _, gp in ipairs(X.colonsplit(gi)) do if gp ~= "" then
      local hit, at, k = false, 0, 0
      repeat local q = find(p, "/", at + 1, true) local part = q and sub(p, 1, q - 1) or p k = k + 1
        -- An ignore pattern ending in * can also exclude a whole subtree.
        local globbed = not q or recursive and sub(gp, -1) == "*" or
          gcs and gcs[k] and find(gcs[k], "[%*%?%[]")
        if part ~= "" and globbed and patmatch(S, gp, part, nil, true, "/" .. (sh.nocaseglob and "i" or "")) then hit = true end at = q
      until hit or not q
      if hit then keep = false break end end end end
    if keep then o[#o + 1] = p end
  end
  local l = S.vars.LC_ALL and S.vars.LC_ALL.v ~= "" and S.vars.LC_ALL.v or S.vars.LC_COLLATE and S.vars.LC_COLLATE.v ~= "" and S.vars.LC_COLLATE.v or S.vars.LANG and S.vars.LANG.v
  if l and l ~= "" and l ~= "C" and l ~= "POSIX" and #l <= 60 then
    table.sort(o, function(a, b) local c = vp.coll(a, b, l) if c == 0 then return a < b end return c < 0 end)
  end
  local gs = S.vars.GLOBSORT and S.vars.GLOBSORT.v
  if gs and gs ~= "" and #o > 1 then o = X.globsort(o, gs) end
  return o
end
-- GLOBSORT (bash 5.3): the order of pathname expansion's results by a key, name order among equals; a leading -
-- reverses the whole order, + is the default; blanks before it are skipped. Any other key is name order.
-- numeric: the names that are all digits first, by value, the others after them by name.
-- (nosort, the directory's own order, is not done: name order)
local GSTAT = {size = true, mtime = true, atime = true, ctime = true, blocks = true}
function X.globsort(o, gs)
  local sign, key = match(gs, "^%s*([-+]?)(.*)$")
  if key ~= "name" and key ~= "numeric" and not GSTAT[key] then return o end
  local rank = {} for i, p in ipairs(o) do rank[p] = i end
  local kv = {}
  for _, p in ipairs(o) do
    if key == "numeric" then kv[p] = match(p, "^%d+$") and tonumber(p) or false
    elseif key ~= "name" then local st = vp.stat(p) or vp.stat(p, true) kv[p] = st and st[key] or 0 end
  end
  local function less(a, b)
    local x, y = kv[a], kv[b]
    if key == "numeric" then if x and y then if x ~= y then return x < y end elseif x or y then return x and true or false end
    elseif key ~= "name" and x ~= y then return x < y end
    return rank[a] < rank[b]
  end
  local r = table.move(o, 1, #o, 1, {})
  table.sort(r, sign == "-" and function(a, b) return less(b, a) end or less)
  return r
end
end
