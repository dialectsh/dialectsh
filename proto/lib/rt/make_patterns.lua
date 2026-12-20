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
    local cands = {}
    for k, r in ipairs(implicit) do
      if r.recipe.has then
        local slash = find(r.tp, "/", 1, true)
        local stem = pmatch(r.tp, slash and name or base)
        -- (the stem of an implicit rule, with its directory, is never empty; a nonterminal match-anything rule makes no intermediate, GNU)
        if stem and (stem ~= "" or not slash and dir ~= "") and not (r.tp == "%" and nomatchall and not r.terminal) then cands[#cands + 1] = {r = r, stem = stem, k = k, dir = slash and "" or dir} end end end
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

function M.directory_search(vp, words, pmatch, value, who, errw, files, paths)
  -- Search directories in declaration order. Within a directory prefer the first library pattern.
  local function searchdirs(names)
    local function check(dir, pattern)
      for _, name in ipairs(names) do
        if not pattern or pmatch(pattern, name) then
          local path = gsub(dir, "/+$", "") .. "/" .. name
          if (files[path] and files[path].target) or vp.stat(path) then return path end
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

function M.implicit_search(implicit, candidates, stemdeps, sxprereqs, exists, special, ought, vsearch, files)
  local search
  -- the rule for name: {rule, stem, prereqs, order, inter = {names made through another rule}} or nil
  function search(name, depth, nomatchall, pass)
    local cands = candidates(implicit, name, nomatchall)
    local function deps(c)
      if c.r.sx then
        -- The second pass tries chaining with the same expanded prerequisites.
        if not c.normal then
          c.normal, c.order, c.waits = sxprereqs(c.r.sx, name, c.stem, c.dir)
        end
        return c.normal, c.order, c.waits
      end
      return stemdeps(c.r.prereqs, c.r.order, c.r.waits, c.stem, c.dir) end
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
    for _, c in ipairs(cands) do
      local ps, ords, waits = deps(c) local ok = true
      for _, p in ipairs(ps) do if not there(p) then ok = false break end end
      if ok then for _, p in ipairs(ords) do if not there(p) then ok = false break end end end
      if ok then return {r = c.r, stem = c.dir .. c.stem, base = c.stem, dir = c.dir, prereqs = ps, order = ords, waits = waits, inter = {}} end end
    if depth >= 4 then return nil end
    for _, c in ipairs(cands) do if not c.r.terminal then -- (a terminal rule's prerequisites are never made by implicit rules)
      local ps, ords, waits = deps(c) local ok, inter = true, {}
      for _, p in ipairs(ps) do if not there(p) then
          if p == name or not search(p, depth + 1, true, pass) then ok = false break end inter[#inter + 1] = p end end
      if ok then for _, p in ipairs(ords) do if not there(p) and (p == name or not search(p, depth + 1, true, pass)) then ok = false break end end end
      if ok then return {r = c.r, stem = c.dir .. c.stem, base = c.stem, dir = c.dir, prereqs = ps, order = ords, waits = waits, inter = inter} end end end
    if pass.retry and depth == 0 then return search(name, depth, nomatchall, {compatibility = true}) end
  end

  return search
end

return M
