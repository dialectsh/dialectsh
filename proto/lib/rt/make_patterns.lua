-- SPDX-License-Identifier: MIT
local find, match, sub, gsub, concat = string.find, string.match, string.sub, string.gsub, table.concat
local M = {}

-- Keep the pattern cache local to one make invocation.
function M.bind(words, join)
  -- a pattern's text before and after its % (post nil when it has none). A backslash quotes a % and a backslash
  -- quotes the backslash before a %; other backslashes, and anything after the %, stay as written
  local pcache = {}
  local function pparse(pat)
    local c = pcache[pat] if c then return c[1], c[2] end
    local pre, post, o, i = nil, nil, {}, 1
    if not find(pat, "\\", 1, true) then pre, post = match(pat, "^(.-)%%(.*)$") pre = pre or pat
    else
      while true do local a, b, bs = find(pat, "(\\*)%%", i)
        if not a then o[#o + 1] = sub(pat, i) break end
        o[#o + 1] = sub(pat, i, a - 1) o[#o + 1] = string.rep("\\", #bs // 2)
        if #bs % 2 == 1 then o[#o + 1] = "%" i = b + 1 else post = sub(pat, b + 1) break end end
      pre = concat(o) end
    pcache[pat] = {pre, post} return pre, post end
  -- a pattern with one % -> the stem, or nil
  local function pmatch(pat, w)
    local pre, post = pparse(pat)
    if not post then return w == pre and "" or nil end
    if #w >= #pre + #post and sub(w, 1, #pre) == pre and sub(w, #w - #post + 1) == post then return sub(w, #pre + 1, #w - #post) end end
  local function psub(pat, rep, w)
    local stem = pmatch(pat, w)
    if not stem then return nil end
    local _, post = pparse(pat) if not post then return (pparse(rep)) end
    local rpre, rpost = pparse(rep) if not rpost then return rpre end
    return rpre .. stem .. rpost end
  local function patsubst(pat, rep, text)
    -- a pattern without % replaces whole words and keeps the blanks between them, as GNU does
    if not find(pat, "%", 1, true) then
      -- (an empty pattern matches no word)
      if pat == "" then return text end
      return (gsub(text, "%S+", function(w) if w == pat then return rep end end)) end
    local o = {} for _, w in ipairs(words(text)) do o[#o + 1] = psub(pat, rep, w) or w end return join(o) end
  local function filter(pats, text, keep)
    local ps = words(pats) local o = {}
    for _, w in ipairs(words(text)) do local hit = false for _, p in ipairs(ps) do if pmatch(p, w) then hit = true break end end
      if hit == keep then o[#o + 1] = w end end
    return join(o) end
  local function candidates(implicit, name, nomatchall)
    local dir, base = match(name, "^(.*/)([^/]*)$") if not dir then dir, base = "", name end
    local member = name:match("^[^()]+(%([^()]+%))$")
    local cands = {}
    for k, r in ipairs(implicit) do
      if r.recipe.has then
        local slash = find(r.tp, "/", 1, true)
        local part = member and r.tp:sub(1,1) == "("
        local stem = pmatch(r.tp, part and member or slash and name or base)
        -- (the stem of an implicit rule, with its directory, is never empty; a nonterminal match-anything rule makes no intermediate, GNU)
        if stem and (stem ~= "" or not slash and dir ~= "") and not (r.tp == "%" and nomatchall and not r.terminal) then cands[#cands + 1] = {r = r, stem = stem, k = k, dir = (part or slash) and "" or dir} end end end
    -- (a rule other than a match-anything one matched: the nonterminal match-anything ones are out, GNU)
    local specific = false for _, c in ipairs(cands) do if c.r.tp ~= "%" then specific = true break end end
    if specific then for k = #cands, 1, -1 do if cands[k].r.tp == "%" and not cands[k].r.terminal then table.remove(cands, k) end end end
    -- shortest stem first, a slashless pattern's stem with the directory it was matched without (GNU: build/%.o's foo
    -- before %.o's build/foo)
    table.sort(cands, function(a, b) local la, lb = #a.dir + #a.stem, #b.dir + #b.stem if la ~= lb then return la < lb end return a.k < b.k end)
    return cands
  end
  return pmatch, patsubst, filter, candidates, pparse
end

-- Keep a deferred function call together. Only words containing a stem pick up the target directory.
function M.segments(text, stem)
  local segments, current, depth = {}, nil, 0
  local quoted = gsub(stem, "%$", "$$")
  for word in text:gmatch("%S+") do
    local hasStem = find(word, "%", 1, true) ~= nil
    if hasStem then word = gsub(word, "%%", function() return quoted end, 1) end
    if current then
      current.t = current.t .. " " .. word
      current.pct = current.pct or hasStem
    else
      current = {t = word, pct = hasStem}
    end
    local _, opens = gsub(word, "[({]", "")
    local _, closes = gsub(word, "[)}]", "")
    depth = depth + opens - closes
    if depth <= 0 then
      segments[#segments + 1] = current
      current, depth = nil, 0
    end
  end
  if current then segments[#segments + 1] = current end
  return segments
end

function M.directory_search(vp, exists, words, pmatch, value, who, errw, files, paths)
  -- Search directories in declaration order. Within a directory prefer the first library pattern.
  local function searchdirs(names)
    local function check(dir, pattern)
      for _, name in ipairs(names) do
        if not pattern or pmatch(pattern, name) then
          local path = gsub(dir, "/+$", "") .. "/" .. name
          if (files[path] and files[path].target) or exists(path) then return path end
        end
      end
    end
    for _, v in ipairs(paths()) do
      for _, dir in ipairs(v[2]) do
        local path = check(dir, v[1])
        if path then return path end
      end
    end
    for dir in value("VPATH"):gmatch("[^%s:]+") do
      local path = check(dir)
      if path then return path end
    end
  end

  local warned = {}
  local function vsearch(name)
    if sub(name, 1, 1) == "/" then return end
    local path = searchdirs({name})
    local names = {}
    local lib = match(name, "^%-l(.+)$")
    if path or not lib then return path end
    for _, pat in ipairs(words(value(".LIBPATTERNS"))) do
      if find(pat, "%", 1, true) then
        local candidate = gsub(pat, "%%", function() return lib end, 1)
        if vp.stat(candidate) then return candidate end
        names[#names + 1] = candidate
      elseif not warned[pat] then
        warned[pat] = true
        errw(who .. ": .LIBPATTERNS element '" .. pat .. "' is not a pattern\n")
      end
    end
    path = searchdirs(names)
    if path then return path end
    for _, dir in ipairs{"/lib/", "/usr/lib/", "/usr/local/lib/"} do
      for _, candidate in ipairs(names) do
        if vp.stat(dir .. candidate) then return dir .. candidate end
      end
    end
  end

  return vsearch
end

function M.prerequisite_lists(rulewords, expand, hasglob, globnames, filename, pparse)
  -- Normal and order-only lists, plus the prerequisites before each .WAIT.
  local function waitdeps(normal, order)
    local deps = table.move(normal, 1, #normal, 1, {})
    if order then table.move(order, 1, #order, #deps + 1, deps) end
    return deps end
  -- A later occurrence cannot delay a prerequisite already before the barrier.
  local function waitfor(waits, name, before)
    if not before or not before[1] or waits and waits[name] then return waits end
    for _, p in ipairs(before) do if p == name then return waits end end
    waits = waits or {} waits[name] = before return waits end
  local function prereqs(text, expanded)
    local normal, order = text, ""
    local b = find(text, "|", 1, true) if b then normal, order = sub(text, 1, b - 1), sub(text, b + 1) end
    local after, before
    local function list(s, prior) local o = {}
      local effective = before
      for w in rulewords(expanded and s or expand(s)) do
        if w == ".WAIT" then before = prior and waitdeps(prior, o) or waitdeps(o)
        else
          local first = #o + 1
          if hasglob(w) then for _, p in ipairs(globnames(w)) do o[#o + 1] = p end
          else o[first] = filename(w) end
          if before then for k = first, #o do after = waitfor(after, o[k], before) effective = before end end
        end
      end
      -- Only a barrier used by a prerequisite carries across the separator.
      before = effective
      return o end
    normal = list(normal)
    return normal, list(order, normal), after end
  -- Expand the names on both sides of a pattern rule's barriers with the same stem.
  local function stemdeps(normal, order, waits, stem, dir)
    local function names(p)
      local pre, post = pparse(p)
      local name = post and dir .. pre .. stem .. post or pre
      if name == "" then return {} end
      return globnames(name)
    end
    local function list(ps)
      local o = {}
      for _, p in ipairs(ps) do for _, n in ipairs(names(p)) do o[#o + 1] = n end end
      return o end
    local after
    if waits then
      after = {}
      for p, before in pairs(waits) do
        local deps = list(before)
        for _, n in ipairs(names(p)) do waitfor(after, n, deps) end end end
    return list(normal), list(order), after end
  return waitdeps, waitfor, prereqs, stemdeps
end

function M.implicit_search(implicit, candidates, stemdeps, sxprereqs, exists, special, ought, vsearch, files)
  local search
  -- the rule for name: {rule, stem, prereqs, order, inter = {names made through another rule}} or nil
  function search(name, depth, nomatchall, pass)
    local cands = candidates(implicit, name, nomatchall)
    -- (order-only prerequisites too must exist or be makeable, GNU)
    -- A prerequisite of an unrelated rule counts only on the compatibility pass.
    pass = pass or {}
    local function there(p)
      if exists(p) or special.phony[p] then return true end
      if not ought(p) then return vsearch(p) end
      if files[p].target or pass.compatibility then return true end
      local F = files[name]
      if F then
        for _, r in ipairs(F.rules) do
          for _, dep in ipairs(r.prereqs) do if dep == p then return true end end
          for _, dep in ipairs(r.order) do if dep == p then return true end end
        end
      end
      pass.retry = true
      return vsearch(p)
    end
    local function try(c, chain)
      local r, children, inter = c.r, {}, {}
      local function available(p, order)
        if there(p) or children[p] then return true end
        if not chain or p == name then return false end
        local child = search(p, depth + 1, true, pass)
        if not child then return false end
        children[p] = child
        if not order then inter[#inter + 1] = p end
        return true
      end
      local ps, ords, waits, named
      if r.sx then
        -- A failed prerequisite ends this attempt before subsequent
        -- functions (possibly with side effects) are expanded.
        named = {}
        ps, ords, waits = sxprereqs(r.sx, name, c.stem, c.dir, nil, named, available)
        if not ps then return end
      else
        ps, ords, waits = stemdeps(r.prereqs, r.order, r.waits, c.stem, c.dir)
        for _, p in ipairs(ps) do if not available(p) then return end end
        for _, p in ipairs(ords) do if not available(p, true) then return end end
      end
      return {r = r, named = named, stem = c.dir .. c.stem, base = c.stem, dir = c.dir,
        prereqs = ps, order = ords, waits = waits, inter = inter, children = children}
    end
    for _, c in ipairs(cands) do
      local found = try(c, false)
      if found then return found end
    end
    if depth >= 4 then return nil end
    for _, c in ipairs(cands) do
      if not c.r.terminal then
        local found = try(c, true)
        if found then return found end
      end
    end
    if pass.retry and depth == 0 then return search(name, depth, nomatchall, {compatibility = true}) end
  end

  return search
end

function M.sequence(name, F, ps, ords, inputs, inter, pattern, peers, members, files, prepare, serial, waitfor)
  local deps, oo = {}, {}
  -- a pattern rule's run waits for what explicit rules give its other targets too
  if peers then for _, m in ipairs(members) do local G = files[m]
      if m ~= name and G then prepare(G) for _, p in ipairs(G.prereqs) do deps[#deps + 1] = p end end end end
  -- Follow rule order, including each rule's order-only tail. The recipe
  -- rule goes first. A chained intermediate waits until the direct inputs
  -- have been checked, since they may allow the chain to be skipped.
  local late = {}
  local function append(list, first, last)
    for k = first, last do
      local p = list[k]
      local dest = inter[p] and late or deps
      dest[#dest + 1] = p
    end
  end
  local n, m = 0, 0
  local function rule(r)
    append(ps, n + 1, n + #r.prereqs)
    append(ords, m + 1, m + #r.order)
    n, m = n + #r.prereqs, m + #r.order
  end
  if pattern then rule(pattern) end
  if F.recipe then rule(F.recipe) end
  for _, r in ipairs(F.rules) do
    if r ~= F.recipe then rule(r) end
  end
  -- Aliases from directory search can contribute additional dependencies.
  append(ps, n + 1, #ps)
  append(ords, m + 1, #ords)
  table.move(late, 1, #late, #deps + 1, deps)
  for _, p in ipairs(ords) do oo[p] = true end
  for _, p in ipairs(ps) do oo[p] = nil end
  for k = #ps + 1, #inputs do
    deps[#deps + 1] = inputs[k]
    oo[inputs[k]] = nil
  end
  -- .WAIT, and .NOTPARALLEL: name, under -j: a prerequisite waits for the ones before it
  local waits
  if serial[name] then
    for k = 2, #deps do waits = waitfor(waits, deps[k], table.move(deps, 1, k - 1, 1, {})) end
  elseif not F.rules[1] then waits = pattern and pattern.waits
  elseif not pattern and not F.rules[2] then waits = F.rules[1].waits
  else
    -- The recipe's prerequisites come first. A later rule cannot delay a name already reached.
    local seen = {}
    local function barriers(r)
      for _, list in ipairs{r.prereqs, r.order} do for _, p in ipairs(list) do
        if not seen[p] and r.waits and r.waits[p] then waits = waits or {} waits[p] = r.waits[p] end
        seen[p] = true end end end
    local first = pattern or F.recipe
    if first then barriers(first) end
    for _, r in ipairs(F.rules) do if r ~= first then barriers(r) end end
  end
  return deps, oo, waits
end

function M.expansion(words, join, expand, expanding, files, file_, globnames, waitdeps, waitfor, prereqs, context)
  local function secondaryContext(name, F, stem, all, orders)
    local function unique(list)
      local result, seen = {}, {}
      for _, p in ipairs(list) do
        if not seen[p] then
          result[#result + 1] = p
          seen[p] = true
        end
      end
      return join(result)
    end
    return context(name, F, {
      ["@"] = name, ["*"] = stem, ["<"] = all[1] or "", ["^"] = unique(all),
      ["+"] = join(all), ["?"] = "", ["|"] = unique(orders), ["%"] = "",
    })
  end

  local function sxprereqs(text, name, stem, dir, ctx, named, available)
    local segs = M.segments(text, stem)
    if named then expanding[#expanding + 1] = {file = ""} end
    if not ctx then
      local F = files[name]
      ctx = secondaryContext(name, F, dir .. stem, F and F.prereqs or {}, F and F.order or {})
    end
    local normal, order, bar, before, waits = {}, {}, false
    for _, sg in ipairs(segs) do
      local expanded = expand(sg.t, ctx)
      if not bar then expanded = gsub(expanded, "|", " | ", 1) end
      for _, w in ipairs(words(expanded)) do
        local l = bar and order or normal
        if w == "|" then bar, before = true, nil
        elseif w == ".WAIT" then before = waitdeps(normal, order)
        else for _, p in ipairs(globnames((sg.pct and dir or "") .. w)) do
          l[#l + 1] = p
          if available and not available(p, bar) then
            expanding[#expanding] = nil
            return nil
          end
          if named and not sg.pct then named[p] = true end
          waits = waitfor(waits, p, before) end end end end
    if named then expanding[#expanding] = nil end
    return normal, order, waits end
  local function expandRule(F, r, all, orders)
    if not r.sx then return end
    local name = F.name
    local stem = r.stem or ""
    local ctx = secondaryContext(name, F, stem, all, orders)
    expanding[#expanding + 1] = r
    if r.static then r.prereqs, r.order, r.waits = sxprereqs(r.sx, name, stem, "", ctx)
    else r.prereqs, r.order, r.waits = prereqs(expand(r.sx, ctx), true) end
    expanding[#expanding] = nil
    for _, p in ipairs(r.prereqs) do file_(p).mentioned = true end
    for _, p in ipairs(r.order) do file_(p).mentioned = true end
    r.sx = nil
  end
  -- Make puts the rule with a recipe first. Literal prerequisites are
  -- already visible during expansion, even those from later declarations.
  local function collect(F)
    local ps, ords = {}, {}
    local function append(r)
      table.move(r.prereqs, 1, #r.prereqs, #ps + 1, ps)
      table.move(r.order, 1, #r.order, #ords + 1, ords)
    end
    if F.recipe then append(F.recipe) end
    for _, r in ipairs(F.rules) do
      if r ~= F.recipe then append(r) end
    end
    return ps, ords
  end

  local function prepare(F)
    if F.prereqs then return end
    if F.sx then
      local function visit(r)
        if not r.sx then return end
        if F.dc then expandRule(F, r, {}, {})
        else expandRule(F, r, collect(F)) end
      end
      if F.recipe then visit(F.recipe) end
      for _, r in ipairs(F.rules) do visit(r) end
    end
    F.prereqs, F.order = collect(F)
  end
  return sxprereqs, prepare, expandRule
end

-- GNU Make 4.4 walks its file table when removing intermediate files.
-- Its string hash is Bob Jenkins's public-domain lookup3, initialized
-- with the length added after mixing. Model the initial table. Collisions and later resizes
-- depend on other entries in the build graph, so break ties by name.
local function rotate(x, k)
  return ((x << k) | (x >> (32 - k))) & 0xffffffff
end

local function mix(a, b, c, k)
  return ((a - c) ~ rotate(c, k)) & 0xffffffff, b, (c + b) & 0xffffffff
end

local function finish(a, b, k)
  return ((a ~ b) - rotate(b, k)) & 0xffffffff
end

local function fileBucket(name)
  local a, b, c = 0xdeadbeef, 0xdeadbeef, 0xdeadbeef
  local data = name .. string.rep("\0", 12)
  for pos = 1, #name + 1, 12 do
    local x, y, z = string.unpack("<I4I4I4", data, pos)
    a, b, c = (a + x) & 0xffffffff, (b + y) & 0xffffffff, (c + z) & 0xffffffff
    if pos + 11 > #name then break end
    a, b, c = mix(a, b, c, 4)
    b, c, a = mix(b, c, a, 6)
    c, a, b = mix(c, a, b, 8)
    a, b, c = mix(a, b, c, 16)
    b, c, a = mix(b, c, a, 19)
    c, a, b = mix(c, a, b, 4)
  end
  c = finish(c, b, 14)
  a = finish(a, c, 11)
  b = finish(b, a, 25)
  c = finish(c, b, 16)
  a = finish(a, c, 4)
  b = finish(b, a, 14)
  return (finish(c, b, 24) + #name) & 1023
end

function M.cleanupOrder(names)
  if #names < 2 then return end
  local bucket = {}
  for _, name in ipairs(names) do bucket[name] = fileBucket(name) end
  table.sort(names, function(a, b)
    if bucket[a] == bucket[b] then return a < b end
    return bucket[a] < bucket[b]
  end)
end

return M
