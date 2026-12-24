-- SPDX-License-Identifier: MIT
-- rt/zsh_glob.lua: zsh globbing and word fields for lib/rt/zsh.lua: glob qualifiers, **/, NOMATCH and NULL_GLOB,
-- Z.fields; the shared names go through J (rt/zsh_opts.lua). MIT
local J = R.need("zsh_opts")
local arith, byte, concat, find, flatten, gsub = J.arith, J.byte, J.concat, J.find, J.flatten, J.gsub
local match, mods, opt, pmatch, refuse, say, sort = J.match, J.mods, J.opt, J.pmatch, J.refuse, J.say, J.sort
local sub, Z, zp = J.sub, J.Z, J.zp
-- globbing: qualifiers *(.) *(/) *(N) *(om[1]), **/, NOMATCH, NULL_GLOB ------------------------------------
local function globmods(S, text, i)
  local list = {}
  local function field(delim)
    local start = i
    while i <= #text do
      local c = sub(text, i, i)
      if c == delim then
        local value = sub(text, start, i - 1)
        i = i + 1
        return value
      end
      i = i + (c == "\\" and 2 or 1)
    end
    refuse(S, "glob modifier :s without its last " .. delim)
  end
  while i <= #text do
    local global, code, nextpos = match(text, "^:(g?)([%a&])()", i)
    if not code then refuse(S, "glob modifier " .. sub(text, i)) end
    i = nextpos
    local m = {code, g = global == "g"}
    if code == "s" then
      local delim = sub(text, i, i)
      i = i + 1
      m[2] = field(delim)
      m[3] = field(delim)
    elseif code == "h" or code == "t" then
      local digits = match(text, "^%d*", i)
      i = i + #digits
      if tonumber(digits) ~= 0 then m[2] = tonumber(digits) end
    end
    list[#list + 1] = m
  end
  return list
end

-- The e and + qualifiers run once per candidate. REPLY contains the
-- candidate name. The command can change it or return a list in reply.
local function predicate(S, Q, p, code)
  J.X.assign(S, "REPLY", nil, false, p)
  if S.vars.reply then J.BB.unset(S, {"unset", "reply"}) end
  local st, line, noerr = S.st, S.line, S.noerr
  S.noerr = noerr + 1
  local ok, r = pcall(J.X.eval, S, code, "eval")
  S.st, S.line, S.noerr = st, line, noerr
  if not ok then error(r, 0) end
  local reply = Z.get(S, "reply") or Z.get(S, "REPLY") or p
  Q.reply = type(reply) == "table" and reply or {reply}
  return r == 0
end

local function quals(S, Q, qs, quoted)
  -- (alts: the tests of each comma-separated part; a file is taken when all of one part's tests pass)
  local alts = {{}}
  Q.groups[#Q.groups + 1] = alts
  local i, n = 1, #qs
  -- (^ negates every qualifier after it up to the next comma, N, D and n too)
  local neg, follow = false, false
  local function test(f)
    local ng, target = neg, follow
    if target then Q.follow = true end
    local ts = alts[#alts]
    ts[#ts + 1] = function(p, st, lst)
      local r = f(p, target and st or lst)
      if ng then return not r end
      return r
    end
  end
  local function bit(b) test(function(_, st) return st ~= nil and st.mode & b ~= 0 end) end
  while i <= n do
    local c = sub(qs, i, i) i = i + 1
    if c == "^" then neg = not neg
    elseif c == "-" then follow = not follow
    elseif c == "N" then Q.null = not neg
    elseif c == "M" then Q.mark = not neg
    elseif c == "D" then Q.dots = not neg
    elseif c == "n" then Q.numeric = not neg
    elseif c == "." then test(function(_, st) return st and st.type == "f" end)
    elseif c == "/" then test(function(_, st) return st and st.type == "d" end)
    elseif c == "@" then test(function(_, st) return st and st.type == "l" end)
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
    elseif c == "+" or c == "e" then
      local code
      if c == "+" then
        code = match(qs, "^[%a_][%w_]*", i)
        if not code then refuse(S, "expected function after glob qualifier +") end
        i = i + #code
      else
        local delim = sub(qs, i, i)
        local stop = find(qs, delim, i + 1, true)
        if delim == "" or not stop then refuse(S, "unterminated glob qualifier e") end
        code = quoted or sub(qs, i + 1, stop - 1)
        quoted = nil
        i = stop + 1
      end
      Q.eval = true
      test(function(p) return predicate(S, Q, p, code) end)
    elseif c == "P" then
      local delim = sub(qs, i, i)
      local stop = find(qs, delim, i + 1, true)
      if delim == "" or not stop then refuse(S, "unterminated glob qualifier P") end
      local key = neg and "after" or "before"
      Q[key] = Q[key] or {}
      table.insert(Q[key], sub(qs, i + 1, stop - 1))
      i = stop + 1
    elseif c == "Y" then
      if neg then
        Q.limit = nil
      else
        local num = match(qs, "^%d+", i)
        if not num then
          say(S, "number expected after Y")
          error({k = "exit", n = 1, err = true, zerr = true}, 0)
        end
        i = i + #num
        Q.limit = tonumber(num)
      end
    elseif c == "o" or c == "O" then
      local k = sub(qs, i, i) i = i + 1
      if not find("nLmacdN", k, 1, true) then refuse(S, "glob qualifier o" .. k) end
      if k == "N" then
        Q.sort = nil
      else
        Q.sort = Q.sort or {}
        Q.sort[#Q.sort + 1] = {field = k, descending = (c == "O") ~= neg}
      end
    elseif c == "[" then
      local e = find(qs, "]", i, true) if not e then refuse(S, "glob qualifier [") end
      local a, b = match(sub(qs, i, e - 1), "^([^,]*),?(.*)$")
      Q.sel = {arith(S, a), b ~= "" and arith(S, b) or nil}
      i = e + 1
    elseif c == ":" then
      local extra = globmods(S, qs, i - 1)
      if Q.mods then table.move(extra, 1, #extra, #Q.mods + 1, Q.mods) else Q.mods = extra end
      i = n + 1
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
    elseif c == "," then
      alts[#alts + 1] = {}
      neg, follow = false, false
    else refuse(S, "glob qualifier " .. c) end
  end
end

-- Every explicit qualifier group must match. Commas within a group are alternatives.
local function accepts(Q, p, cur, lst)
  Q.reply = nil
  for _, alts in ipairs(Q.groups) do
    local saved, hit = Q.reply, false
    for _, tests in ipairs(alts) do
      Q.reply = saved
      hit = true
      for _, test in ipairs(tests) do
        if not test(p, cur, lst) then hit = false break end
      end
      if hit then break end
    end
    if not hit then return false end
  end
  return true
end
-- the trailing (...) of a glob word, as qualifiers: none with a | in it (that is a group), nor (#...)
local function qualsplit(S, s)
  if sub(s, -1) ~= ")" then return nil end
  local d, i = 0, #s
  while i >= 1 do local c = sub(s, i, i)
    if c == ")" then d = d + 1 elseif c == "(" then d = d - 1 if d == 0 then break end end
    i = i - 1 end
  if i < 1 then return nil end
  local inner = sub(s, i + 1, -2)
  if opt(S, "extendedglob") and sub(inner, 1, 2) == "#q" then return sub(s, 1, i - 1), sub(inner, 3), true end
  if not opt(S, "bareglobqual") or find(inner, "|", 1, true) or sub(inner, 1, 1) == "#" then return nil end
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
-- Each extra sort qualifier breaks ties in the preceding keys.
local function sortmatches(paths, order, numeric)
  local keys, index = {}, {}
  for i, path in ipairs(paths) do
    local st, key = nil, {}
    for j, spec in ipairs(order) do
      local k = spec.field
      if k == "n" then
        key[j] = path
      elseif k == "d" then
        local _, depth = gsub(path, "/", "")
        key[j] = -depth
      else
        st = st or vp.stat(path) or {}
        if k == "L" then key[j] = st.size or 0
        else key[j] = -(st[k .. "time"] or 0) end
      end
    end
    keys[path], index[path] = key, i
  end
  sort(paths, function(a, b)
    for i, spec in ipairs(order) do
      local x, y = keys[a][i], keys[b][i]
      if x ~= y then
        if spec.descending then x, y = y, x end
        if spec.field == "n" and numeric then return nless(x, y) end
        return x < y
      end
    end
    return index[a] < index[b]
  end)
end

local function unmatched(S, out, original, Q)
  local null = opt(S, "nullglob")
  if Q and Q.null ~= nil then null = Q.null end
  if S.opts.noglob or null then return out end
  local lit, saved = {}, S.opts.noglob
  S.opts.noglob = true
  local ok, e = pcall(R.fields, S, lit, original)
  S.opts.noglob = saved
  if not ok then error(e, 0) end
  if #lit > 0 and opt(S, "cshnullglob") then
    if out.csh == nil then out.csh = false end
    return out
  end
  if #lit > 0 and opt(S, "nomatch") then
    say(S, "no matches found: " .. concat(lit, " "))
    error({k = "exit", n = 1, err = true, zerr = true}, 0)
  end
  return table.move(lit, 1, #lit, #out + 1, out)
end
-- CSH_NULL_GLOB is decided once for a list of words. Keep the result on
-- the list so nested expansions do not influence their caller.
function Z.checkglob(S, out)
  if out.csh == false then
    say(S, "no match")
    error({k = "exit", n = 1, err = true, zerr = true}, 0)
  end
  out.csh = nil
  return out
end
-- Only an explicit (#q...) requests filename generation in a [[ ... ]] operand.
function Z.condstr(S, fr)
  if S.opts.noglob or not opt(S, "extendedglob") then return R.str(S, fr) end
  return concat(Z.checkglob(S, Z.fields(S, {}, fr)), " ")
end
-- Assignment words are normally joined. GLOB_ASSIGN promotes multiple
-- filename matches to an array, even for an originally numeric variable.
function Z.assignword(S, name, fr)
  if S.opts.noglob or not opt(S, "globassign") then
    return J.X.tassign(S, name, nil, false, R.astr(S, fr))
  end
  local values = {}
  Z.fields(S, values, fr)
  Z.checkglob(S, values)
  local r = S.vars[name]
  if #values > 0 and r and not J.X.isro(S, name) then
    r.i, r.F, r.E, r.zbase = nil, nil, nil, nil
  end
  if #values > 1 then
    return J.X.tsetarr(S, name, false, function() return values end)
  end
  return J.X.tassign(S, name, nil, false, values[1] or "")
end
-- An ordinary array glues its first and last elements to the surrounding
-- text. Each resulting word gets its own RC_EXPAND_PARAM and brace expansion.
local function arraywords(S, out, fr)
  local one = {}
  for _, f in ipairs(fr) do
    if not f.rc and (f[1] == 4 or f[1] == 5) and #f[2] > 1 then
      for i, v in ipairs(f[2]) do
        if i > 1 then
          Z.fields(S, out, one)
          one = {}
        end
        one[#one + 1] = {f[1], {v}}
      end
    else
      one[#one + 1] = f
    end
  end
  return Z.fields(S, out, one)
end

local function alternatives(S, out, fr, k)
  for _, alt in ipairs(fr[k].brace) do
    local one = table.move(fr, 1, k - 1, 1, {})
    table.move(alt, 1, #alt, k, one)
    table.move(fr, k + 1, #fr, k + #alt, one)
    Z.fields(S, out, one)
  end
  return out
end

-- BRACE_CCL takes the union of single bytes and ascending ranges.
-- The resulting characters are literal even when they are glob operators.
local function charalts(text)
  local seen, alts = {}, {}
  for i = 1, #text do
    local b = byte(text, i)
    if b == 45 and i > 1 and i < #text and byte(text, i - 1) <= byte(text, i + 1) then
      for c = byte(text, i - 1), byte(text, i + 1) do seen[c] = true end
    else
      seen[b] = true
    end
  end
  for c = 0, 255 do
    if seen[c] then alts[#alts + 1] = {{3, string.char(c)}} end
  end
  return alts
end

local function charbraces(S, fr)
  local result, count = {}, 1
  for _, f in ipairs(fr) do
    local pos = 1
    if f[1] == 1 then
      local text = f[2]
      for first, body, last in text:gmatch("(){([^{}]+)}()") do
        if first > pos then result[#result + 1] = {1, sub(text, pos, first - 1)} end
        local alts = charalts(body)
        count = count * #alts
        if count > R.need("../bash/brace").MAXARGS then J.X.bracemax(S, tostring(count)) end
        result[#result + 1] = {brace = alts}
        pos = last
      end
    end
    if pos == 1 then result[#result + 1] = f
    elseif pos <= #f[2] then result[#result + 1] = {1, sub(f[2], pos)} end
  end
  return result
end

-- the fields of one word, as zsh globs them
function Z.fields(S, out, fr, equal)
  fr = flatten(fr)
  -- A literal equals sign plus both options suppresses splitting like an
  -- assignment. Unquoted literal wildcards still participate in globbing.
  if equal and opt(S, "magicequalsubst") and opt(S, "kshtypeset") then
    for i, f in ipairs(fr) do
      if f[1] == 2 then fr[i] = {3, f[2]}
      elseif f[1] == 4 or f[1] == 5 then
        fr[i] = {3, concat(f[2], R.ifs1(S, R.get(S, "IFS")))}
      end
    end
  end
  local ccl = opt(S, "braceccl") and not opt(S, "ignorebraces")
  if ccl then fr = charbraces(S, fr) end
  local brace, multiple
  for k, f in ipairs(fr) do
    if f.brace and not brace then brace = k end
    if not f.rc and (f[1] == 4 or f[1] == 5) and #f[2] > 1 then multiple = true end
  end
  -- (an array's elements are words of their own before globbing too: $a.c* with a=(x y) gives x and y.c*, and a y.c*
  -- that matches nothing is a no-match error, not dropped)
  if multiple and not brace and not S.opts.noglob then
    for _, f in ipairs(fr) do
      if f[1] == 1 and find(f[2], "[%*%?%[%(<^#~]") then return arraywords(S, out, fr) end
    end
  end
  if brace and multiple then return arraywords(S, out, fr) end
  for k, f in ipairs(fr) do
    if f.rc then
      for _, x in ipairs(f[2]) do
        local one = {} for j, g in ipairs(fr) do one[j] = g end
        one[k] = {4, x == "" and {} or {x}}
        Z.fields(S, out, one)
      end
      return out
    end
  end
  if brace then return alternatives(S, out, fr, brace) end
  -- (brace expansion comes after parameter expansion in zsh: {1..$n}, {${#a}..1}; the ranges not seen at compile time)
  if not opt(S, "ignorebraces") then
    for k1, f in ipairs(fr) do
      local b1 = f[1] == 1 and find(f[2], "{[^{}]*$")
      if b1 then
        local mid = {sub(f[2], b1 + 1)}
        for k2 = k1 + 1, #fr do local g = fr[k2]
          local e2 = g[1] == 1 and find(g[2], "}", 1, true)
          if e2 then
            mid[#mid + 1] = sub(g[2], 1, e2 - 1)
            local text = concat(mid)
            local range, big = R.need("../bash/brace").zsequence(text)
            if big then J.X.bracemax(S, big) end
            if not range and not (ccl and #text > 0) then break end
            local one = table.move(fr, 1, k1 - 1, 1, {})
            one[k1] = {1, sub(f[2], 1, b1 - 1)}
            one[k1 + 2] = {1, sub(g[2], e2 + 1)}
            table.move(fr, k2 + 1, #fr, k1 + 3, one)
            if not range then
              one[k1 + 1] = {brace = charalts(text)}
              return Z.fields(S, out, one)
            end
            for _, value in ipairs(range) do
              one[k1 + 1] = {3, value}
              Z.fields(S, out, one)
            end
            return out
          end
          local v = g[2]
          if type(v) == "table" then if #v ~= 1 then break end v = v[1] end
          mid[#mid + 1] = v
        end
      end
    end
  end
  local original = fr
  local Q
  local last = fr[#fr]
  if last and last[1] == 1 and not S.opts.noglob then
    -- Keep a quoted predicate separate from the glob syntax, including
    -- any parentheses or alternative operators within the shell code.
    local text, first, quoted = last[2], #fr
    local left, body = fr[first - 2], fr[first - 1]
    if left and left[1] == 1 and body[1] == 3 and match(left[2], "%([^()]*e.$") and sub(left[2], -1) == sub(text, 1, 1) then
      text, first, quoted = left[2] .. text, first - 2, body[2]
    end
    local head, qs, explicit = qualsplit(S, text)
    if head then
      local pre = {} for k = 1, first - 1 do pre[k] = fr[k] end
      local pat = {} for _, f in ipairs(pre) do if f[1] == 1 then pat[#pat + 1] = f[2] end end pat[#pat + 1] = head
      if explicit or R.ispat(concat(pat), true) or match(qs, "^[%.%/@=p%*rwxNDon%^%-%+%[%],:OLmacdkKMwhsP%d%%FUGRWXAIEStY]+$") then
        Q = {groups = {}}
        local previous = {}
        while sub(head, -1) == ")" do
          local base, part, marked = qualsplit(S, head)
          if not marked then break end
          previous[#previous + 1] = part
          head = base
        end
        for i = #previous, 1, -1 do quals(S, Q, previous[i]) end
        quals(S, Q, qs, quoted)
        fr = pre fr[#fr + 1] = {1, head}
      end
    end
  end
  local off = S.zdisabled
  if not S.opts.noglob and not (off and off["["]) then
    for _, f in ipairs(fr) do
      if f[1] == 1 and find(f[2], "[", 1, true) then
        if J.zrx.badbracket(R.pat(S, fr)) then
          if opt(S, "badpattern") then
            say(S, "bad pattern: " .. R.str(S, original))
            error({k = "exit", n = 1, err = true, zerr = true}, 0)
          end
          out[#out + 1] = R.str(S, original)
          return out
        end
        break
      end
    end
  end
  -- (EXTENDED_GLOB: pat~excl, the matches of pat that excl does not match)
  local excl
  if opt(S, "extendedglob") and not S.opts.noglob and not (off and off["~"]) then
    for k, f in ipairs(fr) do
      local t = f[1] == 1 and J.zrx.exclusion(f[2], 1, k < #fr)
      if t then
        local right = {sub(f[2], t + 1)}
        for j = k + 1, #fr do
          local g = fr[j]
          local v = type(g[2]) == "table" and concat(g[2], " ") or g[2]
          right[#right + 1] = g[1] == 1 and v or gsub(v, "[%*%?%[%]\\()|~#%^]", "\\%0")
        end
        local left = {} for j = 1, k - 1 do left[j] = fr[j] end
        if t > 1 then left[#left + 1] = {1, sub(f[2], 1, t - 1)} end
        local text, pos = concat(right), 1
        excl = {}
        repeat
          local stop = J.zrx.exclusion(text, pos) or #text + 1
          excl[#excl + 1] = zp(S, sub(text, pos, stop - 1))
          pos = stop + 1
        until pos > #text
        fr = left
        break
      end
    end
  end
  -- the pattern text: bare groups and EXTENDED_GLOB operators made bash's (not under noglob: the text as it is)
  for k, f in ipairs(fr) do
    if f[1] == 1 and not S.opts.noglob and (off or find(f[2], "[(^#~<]") or find(f[2], "%[:%u+:%]")) then
      if fr == original then fr = table.move(fr, 1, #fr, 1, {}) end
      local pat = J.zrx.noglob(S, zp(S, f[2], true))
      if off and not R.ispat(pat, true) then fr[k] = {3, f[2]}
      else fr[k] = {1, pat} end
    end
  end
  local sh = S.shopt
  local snull, sfail, sdot, sstar, seg, szg = sh.nullglob, sh.failglob, sh.dotglob, sh.globstar, sh.extglob, sh.zglob
  sh.nullglob = true sh.failglob = false sh.globstar = true sh.extglob = true sh.zglob = true
  if Q and Q.dots ~= nil then sh.dotglob = Q.dots end
  local got = {}
  local ok, e = pcall(R.fields, S, got, fr)
  sh.nullglob, sh.failglob, sh.dotglob, sh.globstar, sh.extglob, sh.zglob = snull, sfail, sdot, sstar, seg, szg
  if not ok then error(e, 0) end
  if excl then
    for _, pattern in ipairs(excl) do
      local keep = {}
      for _, x in ipairs(got) do
        if not pmatch(S, pattern, x) then keep[#keep + 1] = x end
      end
      got = keep
    end
  end
  -- Keep the original spelling, including qualifiers, for diagnostics and NONOMATCH.
  if #got == 0 then return unmatched(S, out, original, Q) end
  local mark = opt(S, "markdirs")
  if Q and Q.mark ~= nil then mark = Q.mark end
  local function markdirs(paths)
    for i, path in ipairs(paths) do
      if sub(path, -1) ~= "/" and (vp.stat(path) or {}).type == "d" then
        paths[i] = path .. "/"
      end
    end
  end
  local numeric = opt(S, "numericglobsort")
  if Q and Q.numeric ~= nil then numeric = Q.numeric end
  if Q then
    local o = {}
    for _, p in ipairs(got) do
      local lst = vp.stat(p, true)
      -- A minus changes only later tests in this alternative. A dangling
      -- link still has its own attributes when its target cannot be read.
      local target = Q.follow and lst and lst.type == "l" and vp.stat(p)
      local okq = lst and accepts(Q, p, target, lst)
      if okq and Q.reply then
        table.move(Q.reply, 1, #Q.reply, #o + 1, o)
      elseif okq then
        o[#o + 1] = p
      end
    end
    if Q.sort then
      sortmatches(o, Q.sort, numeric)
    elseif numeric then sort(o, nless)
    elseif Q.eval then sort(o) end
    if Q.sel then
      local a, b = Q.sel[1], Q.sel[2] or Q.sel[1]
      local nn = #o
      if a < 0 then a = nn + 1 + a end if b < 0 then b = nn + 1 + b end
      local sel = {} for k2 = math.max(a, 1), math.min(b, nn) do sel[#sel + 1] = o[k2] end o = sel
    end
    if Q.limit then for k2 = #o, Q.limit + 1, -1 do o[k2] = nil end end
    if mark then markdirs(o) end
    if Q.mods then
      o = mods(S, o, Q.mods)
      if not Q.sort then sort(o, numeric and nless or nil) end
    end
    if #o == 0 then return unmatched(S, out, original, Q) end
    if opt(S, "cshnullglob") then out.csh = true end
    for _, x in ipairs(o) do
      for _, arg in ipairs(Q.before or {}) do out[#out + 1] = arg end
      out[#out + 1] = x
      for _, arg in ipairs(Q.after or {}) do out[#out + 1] = arg end
    end
    return out
  end
  if numeric then sort(got, nless) end
  local csh = opt(S, "cshnullglob")
  if (mark or csh) and not S.opts.noglob then
    for _, f in ipairs(fr) do
      if f[1] == 1 and R.ispat(f[2], true) then
        if csh then out.csh = true end
        if mark then markdirs(got) end
        break
      end
    end
  end
  for _, x in ipairs(got) do out[#out + 1] = x end
  return out
end

return J
