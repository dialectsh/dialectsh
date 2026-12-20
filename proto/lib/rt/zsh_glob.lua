-- SPDX-License-Identifier: MIT
-- rt/zsh_glob.lua: zsh globbing and word fields for lib/rt/zsh.lua: glob qualifiers, **/, NOMATCH and NULL_GLOB,
-- Z.fields; the shared names go through J (rt/zsh_opts.lua). MIT
local J = R.need("zsh_opts")
local arith, byte, concat, find, flatten, gsub = J.arith, J.byte, J.concat, J.find, J.flatten, J.gsub
local match, mods, opt, pmatch, refuse, say, sort = J.match, J.mods, J.opt, J.pmatch, J.refuse, J.say, J.sort
local sub, Z, zp = J.sub, J.Z, J.zp
-- globbing: qualifiers *(.) *(/) *(N) *(om[1]), **/, NOMATCH, NULL_GLOB ------------------------------------
local function quals(S, qs)
  -- (alts: the tests of each comma-separated part; a file is taken when all of one part's tests pass)
  local Q = {alts = {{}}, text = qs}
  local i, n = 1, #qs
  -- (^ negates every qualifier after it up to the next comma, N, D and n too)
  local neg = false
  local function test(f)
    local ng = neg
    local ts = Q.alts[#Q.alts]
    ts[#ts + 1] = function(p, st, lst)
      local r = f(p, st, lst)
      if ng then return not r end
      return r
    end
  end
  local function bit(b) test(function(_, st) return st ~= nil and st.mode & b ~= 0 end) end
  while i <= n do
    local c = sub(qs, i, i) i = i + 1
    if c == "^" then neg = not neg
    elseif c == "-" then Q.follow = not Q.follow
    elseif c == "N" then Q.null = not neg
    elseif c == "D" then Q.dots = not neg
    elseif c == "n" then Q.numeric = not neg
    elseif c == "." then test(function(_, st) return st and st.type == "f" end)
    elseif c == "/" then test(function(_, st) return st and st.type == "d" end)
    elseif c == "@" then test(function(_, _, lst) return lst and lst.type == "l" end)
    elseif c == "=" then test(function(_, st) return st and st.type == "s" end)
    elseif c == "p" then test(function(_, st) return st and st.type == "p" end)
    elseif c == "%" then
      local d = sub(qs, i, i)
      if d == "b" or d == "c" then i = i + 1 end
      test(function(_, st)
        return st and (st.type == "b" or st.type == "c") and (d ~= "b" or st.type == "b") and (d ~= "c" or st.type == "c")
      end)
    elseif c == "*" then test(function(p, st) return st and st.type == "f" and vp.access(p, "x") end)
    elseif c == "r" or c == "w" or c == "x" then test(function(p) return vp.access(p, c) end)
    elseif c == "F" then
      -- (a directory with any entry in it, dot files too)
      test(function(p, st)
        if not st or st.type ~= "d" then return false end
        for _, e in ipairs(vp.readdir(p) or {}) do if e ~= "." and e ~= ".." then return true end end
        return false
      end)
    elseif c == "U" then test(function(_, st) return st ~= nil and st.own end)
    elseif c == "G" then test(function(_, st) return st ~= nil and st.grp end)
    elseif c == "R" then bit(4) elseif c == "W" then bit(2) elseif c == "X" then bit(1)
    elseif c == "A" then bit(32) elseif c == "I" then bit(16) elseif c == "E" then bit(8)
    elseif c == "s" then bit(2048) elseif c == "S" then bit(1024) elseif c == "t" then bit(512)
    elseif c == "P" then
      local delim = sub(qs, i, i)
      local stop = find(qs, delim, i + 1, true)
      if delim == "" or not stop then refuse(S, "unterminated glob qualifier P") end
      local key = neg and "after" or "before"
      Q[key] = Q[key] or {}
      table.insert(Q[key], sub(qs, i + 1, stop - 1))
      i = stop + 1
    elseif c == "Y" then
      local num = match(qs, "^%d+", i) if not num then refuse(S, "glob qualifier Y without a number") end
      i = i + #num Q.limit = tonumber(num)
    elseif c == "o" or c == "O" then
      local k = sub(qs, i, i) i = i + 1
      if not find("nLmacdN", k, 1, true) then refuse(S, "glob qualifier o" .. k) end
      if k == "N" then Q.sort = nil else Q.sort = {k, c == "O"} end
    elseif c == "[" then
      local e = find(qs, "]", i, true) if not e then refuse(S, "glob qualifier [") end
      local a, b = match(sub(qs, i, e - 1), "^([^,]*),?(.*)$")
      Q.sel = {arith(S, a), b ~= "" and arith(S, b) or nil}
      i = e + 1
    elseif c == ":" then
      local ms = {}
      local rest = sub(qs, i - 1)
      for m, count in rest:gmatch(":(%a)(%d*)") do
        local n = tonumber(count)
        ms[#ms + 1] = {m, n and n > 0 and n or nil}
      end
      -- (:s/l/r/, :gs and :& take text, which is read only in ${name:s/l/r/})
      if find(rest, ":g?[s&]") then refuse(S, "glob qualifier :s or :&") end
      Q.mods = ms i = n + 1
    elseif c == "m" or c == "a" or c == "c" or c == "L" then
      -- (times: m, a, c in days, or M w h m s units; L size in bytes, or k m p: [-+]n, less or more than n, else exactly)
      local unit = match(sub(qs, i, i), c == "L" and "^[kKmMpP]$" or "^[Mwhms]$") if unit then i = i + 1 end
      local cmp = match(sub(qs, i, i), "^[-+]$") if cmp then i = i + 1 end
      local num = match(qs, "^%d+", i) if not num then refuse(S, "glob qualifier " .. c .. " without a number") end
      i = i + #num num = tonumber(num)
      local field = c == "m" and "mtime" or c == "a" and "atime" or c == "c" and "ctime" or "size"
      local div
      if c == "L" then div = ({k = 1024, K = 1024, m = 1048576, M = 1048576, p = 512, P = 512})[unit or ""] or 1
      else div = ({M = 2592000, w = 604800, h = 3600, m = 60, s = 1})[unit or ""] or 86400 end
      local now = os.time()
      test(function(_, st)
        if not st or not st[field] then return false end
        local x = c == "L" and st.size or (now - st[field])
        local q = c == "L" and math.ceil(x / div) or math.floor(x / div)
        if cmp == "-" then return q < num elseif cmp == "+" then return q > num end
        return q == num
      end)
    elseif c == "," then Q.alts[#Q.alts + 1] = {} neg = false
    else refuse(S, "glob qualifier " .. c) end
  end
  return Q
end
-- the trailing (...) of a glob word, as qualifiers: none with a | in it (that is a group), nor (#...)
local function qualsplit(s)
  if sub(s, -1) ~= ")" then return nil end
  local d, i = 0, #s
  while i >= 1 do local c = sub(s, i, i)
    if c == ")" then d = d + 1 elseif c == "(" then d = d - 1 if d == 0 then break end end
    i = i - 1 end
  if i < 1 then return nil end
  local inner = sub(s, i + 1, -2)
  if find(inner, "|", 1, true) or sub(inner, 1, 1) == "#" then return nil end
  if i > 1 and sub(s, i - 1, i - 1) == "\\" then return nil end
  return sub(s, 1, i - 1), inner
end
-- NUMERIC_GLOB_SORT's order: runs of digits compared as numbers
local function nless(a, b)
  local i, n = 1, math.min(#a, #b)
  while i <= n and byte(a, i) == byte(b, i) do i = i + 1 end
  if i > n then return #a < #b end
  while i > 1 and find(sub(a, i - 1, i - 1), "%d") do i = i - 1 end
  local da, db = match(a, "^%d+", i), match(b, "^%d+", i)
  if da and db then
    da, db = match(da, "^0*(.-)$"), match(db, "^0*(.-)$")
    if #da ~= #db then return #da < #db end
    if da ~= db then return da < db end
  end
  return a < b
end
-- the fields of one word, as zsh globs them
function Z.fields(S, out, fr)
  fr = flatten(fr)
  for k, f in ipairs(fr) do
    if f.rc then
      for _, x in ipairs(f[2]) do
        local one = {} for j, g in ipairs(fr) do one[j] = g end
        one[k] = {4, {x}}
        Z.fields(S, out, one)
      end
      return
    end
  end
  -- (brace expansion comes after parameter expansion in zsh: {1..$n}, {${#a}..1}; the ranges not seen at compile time)
  if not (S.optoff and S.optoff.braceexpand) then
    for k1, f in ipairs(fr) do
      local b1 = f[1] == 1 and find(f[2], "{[^{}]*$")
      if b1 then
        local mid = {sub(f[2], b1 + 1)}
        for k2 = k1 + 1, #fr do local g = fr[k2]
          local e2 = g[1] == 1 and find(g[2], "}", 1, true)
          if e2 then
            mid[#mid + 1] = sub(g[2], 1, e2 - 1)
            local a1, a2, st = match(concat(mid), "^(%-?%d+)%.%.(%-?%d+)%.?%.?(%-?%d*)$")
            if not a1 then break end
            a1, a2, st = tonumber(a1), tonumber(a2), math.abs(tonumber(st) or 1)
            if st == 0 then st = 1 end
            if math.abs(a2 - a1) / st > 100000 then break end
            local pre = {} for j = 1, k1 - 1 do pre[j] = fr[j] end pre[#pre + 1] = {1, sub(f[2], 1, b1 - 1)}
            local post = {{1, sub(g[2], e2 + 1)}} for j = k2 + 1, #fr do post[#post + 1] = fr[j] end
            for x = a1, a2, a1 <= a2 and st or -st do
              local one = {} for _, h in ipairs(pre) do one[#one + 1] = h end
              one[#one + 1] = {3, tostring(x)}
              for _, h in ipairs(post) do one[#one + 1] = h end
              Z.fields(S, out, one)
            end
            return
          end
          local v = g[2]
          if type(v) == "table" then if #v ~= 1 then break end v = v[1] end
          mid[#mid + 1] = v
        end
      end
    end
  end
  local Q
  local last = fr[#fr]
  if last and last[1] == 1 and opt(S, "bareglobqual") and not S.opts.noglob then
    local head, qs = qualsplit(last[2])
    if head then
      local pre = {} for k = 1, #fr - 1 do pre[k] = fr[k] end
      local pat = {} for _, f in ipairs(pre) do if f[1] == 1 then pat[#pat + 1] = f[2] end end pat[#pat + 1] = head
      if R.ispat(concat(pat), true) or qs == "N" or match(qs, "^[%.%/@=p%*rwxNDon%^%-%+%[%],:OLmacdkKMwhsP%d%%FUGRWXAIEStY]+$") then
        Q = quals(S, qs)
        fr = pre fr[#fr + 1] = {1, head}
      end
    end
  end
  -- (EXTENDED_GLOB: pat~excl, the matches of pat that excl does not match)
  local excl
  if opt(S, "extendedglob") and not S.opts.noglob then
    for k, f in ipairs(fr) do
      local t = f[1] == 1 and find(f[2], "~", 2, true)
      if t and not (k == 1 and t == 1) then
        local right = {sub(f[2], t + 1)}
        for j = k + 1, #fr do
          local g = fr[j]
          local v = type(g[2]) == "table" and concat(g[2], " ") or g[2]
          right[#right + 1] = g[1] == 1 and v or gsub(v, "[%*%?%[%]\\()|]", "\\%0")
        end
        local left = {} for j = 1, k - 1 do left[j] = fr[j] end
        if t > 1 then left[#left + 1] = {1, sub(f[2], 1, t - 1)} end
        fr = left excl = zp(S, concat(right))
        break
      end
    end
  end
  -- the pattern text: bare groups and EXTENDED_GLOB operators made bash's (not under noglob: the text as it is)
  for k, f in ipairs(fr) do if f[1] == 1 and not S.opts.noglob and find(f[2], "[(^#~<]") then fr[k] = {1, J.zrx.noglob(S, zp(S, f[2]))} end end
  local sh = S.shopt
  local snull, sfail, sdot, sstar, seg, szg = sh.nullglob, sh.failglob, sh.dotglob, sh.globstar, sh.extglob, sh.zglob
  sh.nullglob = true sh.failglob = false sh.globstar = true sh.extglob = true sh.zglob = true
  if Q and Q.dots then sh.dotglob = true end
  local got = {}
  local ok, e = pcall(R.fields, S, got, fr)
  sh.nullglob, sh.failglob, sh.dotglob, sh.globstar, sh.extglob, sh.zglob = snull, sfail, sdot, sstar, seg, szg
  if not ok then error(e, 0) end
  if excl then local o = {} for _, x in ipairs(got) do if not pmatch(S, excl, x) then o[#o + 1] = x end end got = o end
  if #got == 0 then
    -- a pattern that matched nothing: NOMATCH's error, (N) or NULL_GLOB's nothing, or the word itself
    local lit = {}
    sh.nullglob = false sh.failglob = false
    local ok2, e2 = pcall(R.fields, S, lit, fr)
    sh.nullglob, sh.failglob = snull, sfail
    if not ok2 then error(e2, 0) end
    if #lit > 0 and not S.opts.noglob then
      if (Q and Q.null) or opt(S, "nullglob") or opt(S, "cshnullglob") then return out end
      if opt(S, "nomatch") then
        local t = {} for _, f in ipairs(flatten(fr)) do t[#t + 1] = type(f[2]) == "table" and concat(f[2], " ") or f[2] end
        say(S, "no matches found: " .. gsub(concat(t), "@%(", "(") .. (Q and "(" .. Q.text .. ")" or ""))
        error({k = "exit", n = 1, err = true, zerr = true}, 0)
      end
      for _, x in ipairs(lit) do out[#out + 1] = x end
    end
    return out
  end
  local numeric = opt(S, "numericglobsort")
  if Q and Q.numeric ~= nil then numeric = Q.numeric end
  if Q then
    local o = {}
    for _, p in ipairs(got) do
      local lst = vp.stat(p, true)
      local st = lst
      if lst and lst.type == "l" then st = vp.stat(p) end
      if Q.follow and lst and lst.type == "l" then lst = st end
      -- (a link is what it is, unless - follows it)
      local cur = Q.follow and st or lst
      -- (a word with qualifiers names files that exist, globbed or not)
      local okq = false
      if lst then
        for _, ts in ipairs(Q.alts) do
          local all = true
          for _, t in ipairs(ts) do if not t(p, cur, lst) then all = false break end end
          if all then okq = true break end
        end
      end
      if okq then o[#o + 1] = p end
    end
    if Q.sort then
      local k, desc = Q.sort[1], Q.sort[2]
      local key = {}
      for _, p in ipairs(o) do
        local st = vp.stat(p) or {}
        if k == "n" then
          key[p] = p
        elseif k == "L" then
          key[p] = st.size or 0
        elseif k == "m" then
          key[p] = -(st.mtime or 0)
        elseif k == "a" then
          key[p] = -(st.atime or 0)
        elseif k == "c" then
          key[p] = -(st.ctime or 0)
        elseif k == "d" then
          local _, dd = gsub(p, "/", "")
          key[p] = -dd
        end
      end
      local idx = {} for i2, p in ipairs(o) do idx[p] = i2 end
      local lt = (k == "n" and numeric) and nless or function(x, y) return x < y end
      sort(o, function(a, b) local ka, kb = key[a], key[b] if ka == kb then return idx[a] < idx[b] end if desc then return lt(kb, ka) end return lt(ka, kb) end)
    elseif numeric then sort(o, nless) end
    if Q.sel then
      local a, b = Q.sel[1], Q.sel[2] or Q.sel[1]
      local nn = #o
      if a < 0 then a = nn + 1 + a end if b < 0 then b = nn + 1 + b end
      local sel = {} for k2 = math.max(a, 1), math.min(b, nn) do sel[#sel + 1] = o[k2] end o = sel
    end
    if Q.limit then for k2 = #o, Q.limit + 1, -1 do o[k2] = nil end end
    if Q.mods then o = mods(S, o, Q.mods) end
    if #o == 0 and not Q.null and not opt(S, "nullglob") and opt(S, "nomatch") then
      local t = {} for _, f in ipairs(fr) do t[#t + 1] = type(f[2]) == "table" and concat(f[2], " ") or f[2] end
      say(S, "no matches found: " .. gsub(concat(t), "@%(", "(") .. "(" .. Q.text .. ")")
      error({k = "exit", n = 1, err = true, zerr = true}, 0)
    end
    for _, x in ipairs(o) do
      for _, arg in ipairs(Q.before or {}) do out[#out + 1] = arg end
      out[#out + 1] = x
      for _, arg in ipairs(Q.after or {}) do out[#out + 1] = arg end
    end
    return out
  end
  if numeric then sort(got, nless) end
  for _, x in ipairs(got) do out[#out + 1] = x end
  return out
end

return J
