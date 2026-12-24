-- SPDX-License-Identifier: MIT
-- rt/bash_history.lua: history expansion and the history and fc builtins.
local R, vp = R, vp
local X = R.need("bash")
local BB = X.BB
local concat = table.concat
local sub, find, match, gsub = string.sub, string.find, string.match, string.gsub
local tointeger = math.tointeger
local say = X.say
local out = R.need("bash_options").out

local OPENEND = {["do"] = true, ["then"] = true, ["else"] = true, ["{"] = true, ["("] = true, ["|"] = true, ["&&"] = true,
  ["||"] = true, [";"] = true, ["&"] = true, ["in"] = true}
function X.histjoin(lines)
  local here = false
  for _, l in ipairs(lines) do
    if find(l, "<<", 1, true) then
      here = true
    end
  end
  local o = ""
  for k, l in ipairs(lines) do
    l = gsub(l, "\n$", "")
    if k == 1 then
      o = l
    elseif here then
      o = o .. "\n" .. l
    elseif match(o, "\\$") and #match(o, "\\*$") % 2 == 1 then
      o = sub(o, 1, -2) .. l
    elseif l == "" then
    else
      local w = match(o, "(%S+)%s*$")
      o = o .. ((not w or OPENEND[w] or match(w, "[|&;({]$")) and " " or "; ") .. l
    end
  end
  -- (bash keeps the newline that ends the here-document)
  if here then
    return o .. "\n"
  end
  return (gsub(o, "\\$", ""))
end
-- the history list: S.hist the entries, S.histt their times (seconds; false: none, which a script's entries have
-- while HISTTIMEFORMAT is not set); S.histline: the entry of the line being run. S.histbase: the entries HISTSIZE
-- dropped from the front (numbers go on from them, as bash's history_base); S.histnew: the entries this session added
-- that the file does not have yet (bash's history_lines_this_session, written at the end)
local function histdel(S, k)
  table.remove(S.hist, k)
  if S.histt then
    table.remove(S.histt, k)
  end
  if S.histline and S.histline >= k then
    S.histline = nil
  end
  local n = S.histnew or 0
  if n > 0 and k > #S.hist + 1 - n then
    S.histnew = n - 1
  end
end
local function histclear(S)
  S.hist = {}
  S.histt = {}
  S.histline = nil
  S.histnew = 0
  S.histbase = 0
end
-- HISTSIZE: at most that many entries (unset, empty, not a number or negative: no limit; 0: none)
function X.histlimit(S, name)
  local r = S.vars[name or "HISTSIZE"]
  local v = r and r.v ~= nil and match(tostring(r.v), "^%s*(%d+)%s*$")
  return v and tointeger(tonumber(v)) or nil
end
function X.histtrim(S)
  local m = X.histlimit(S)
  local H = S.hist
  if not m or not H or #H <= m then
    return
  end
  local k = #H - m
  table.move(H, k + 1, #H, 1)
  for i = #H, m + 1, -1 do
    H[i] = nil
  end
  local T = S.histt
  if T then
    table.move(T, k + 1, k + m, 1)
    for i = #T, m + 1, -1 do
      T[i] = nil
    end
  end
  S.histbase = (S.histbase or 0) + k
  if S.histline then
    S.histline = S.histline > k and S.histline - k or nil
  end
end
function X.histpush(S, e, t)
  S.hist = S.hist or {}
  S.histt = S.histt or {}
  if t == nil then
    t = (S.inter or S.vars.HISTTIMEFORMAT and S.vars.HISTTIMEFORMAT.v ~= nil) and os.time() or false
  end
  local n = #S.hist + 1
  S.hist[n] = e
  S.histt[n] = t
  local m = X.histlimit(S)
  if m and n > m then
    X.histtrim(S)
    n = #S.hist
    if m == 0 then
      return nil
    end
  end
  return n
end
-- A script must assign HISTTIMEFORMAT to enable multiline entries. An interactive shell also
-- uses an inherited setting. With a timestamp on the first line, each #<digits> starts an entry
-- that runs up to the next timestamp. Otherwise each nonempty command line stands alone.
local function histentries(S, h, emit)
  local stamp, lines
  local fmt = S.vars.HISTTIMEFORMAT
  local first = true
  while true do
    local l, err = h:read("l")
    if err then
      return nil
    end
    local ts = l and match(l, "^#(%d+)$")
    if ts or not l then
      if lines and #lines > 0 then
        emit(concat(lines, "\n"), stamp)
      end
      if not l then
        return true
      end
      if lines or first and fmt and fmt.v ~= nil and (S.inter or fmt.histassigned or fmt.tmp) then
        lines = {}
      end
      stamp = ts
    elseif lines then
      lines[#lines + 1] = l
    elseif l ~= "" then
      emit(l, stamp)
      stamp = nil
    end
    first = false
  end
end
-- a file's text read through the open hook, as the reader histentries wants: its lines, one read("l") at a time
local function histlines(S, f)
  local text = R.source(S, f)
  if not text then
    return nil
  end
  local pos = 1
  return {read = function()
      if pos > #text then
        return nil
      end
      local e = text:find("\n", pos, true)
      local l
      if e then
        l = text:sub(pos, e - 1)
        pos = e + 1
      else
        l = text:sub(pos)
        pos = #text + 1
      end
      return l
    end}
end
local function histread(S, h)
  local t0 = os.time()
  return histentries(S, h, function(e, ts)
    X.histpush(S, e, ts and tointeger(tonumber(ts)) or t0)
  end)
end
X.histread = histread
-- the history file's text for entries f..l (#<seconds> lines before them when HISTTIMEFORMAT is set, as bash)
local function histtext(S, f, l)
  local H, T, o = S.hist, S.histt or {}, {}
  local stamp = S.vars.HISTTIMEFORMAT and S.vars.HISTTIMEFORMAT.v ~= nil
  for k = f, l do
    if stamp and T[k] then
      o[#o + 1] = "#" .. tostring(T[k]) .. "\n"
    end
    o[#o + 1] = H[k] .. "\n"
  end
  return concat(o)
end
-- the file a history file name stands for: a link is followed, so that the link stays (a dotfiles repository's)
local function histreal(f)
  local st = vp.stat(f)
  if not st then
    return f
  end
  local r = vp.realpath(f)
  return r or f
end
-- a history file replaced whole: written beside it and renamed over it, so that a failure (a full disk, a signal)
-- leaves the old file as it was; the new one keeps its owner and mode. The user's bash shares the file
function X.histreplace(f, text)
  local dfs = require("dfs")
  -- Resolve links even when the final file still needs to be created.
  local ref, base, real = vp.openrec(f)
  if not ref or ref < 0 then
    return nil
  end
  -- the file replaced is asked about first as a write of its name, as sed -i does
  local st = not base and dfs.fstat(ref)
  vp.close(ref)
  if st and st.type == "p" then
    local fd = R.open(R.cur, f, "w")
    if not fd then
      return nil
    end
    local ok = vp.write(fd, text) ~= nil
    return vp.close(fd) and ok
  end
  if not base and (not st or st.type ~= "f") then
    return nil
  end
  f = real
  if not R.askreplace(R.cur, f) then
    return nil
  end
  local tmp = f .. ".dsh-" .. tostring(select(2, vp.self()) or os.time()) .. "-" .. tostring(math.random(1 << 30))
  local fd = R.open(R.cur, tmp, "p")
  if not fd then
    return nil
  end
  local ok = vp.write(fd, text) ~= nil and dfs.fsync(fd)
  local old = ok and R.open(R.cur, f, "r")
  if old then
    if not dfs.keepid(fd, old) then
      dfs.fchmod(fd, 384)
    end
    vp.close(old)
  end
  vp.close(fd)
  if not ok or not dfs.rename(tmp, f) then
    os.remove(tmp)
    return nil
  end
  return true
end
-- entries appended to a history file (made 0600 when it is not there, bash)
function X.histappend(f, text)
  f = histreal(f)
  -- (a new file is made private, O_EXCL; one that is there is appended to)
  local fd
  if not vp.stat(f) then
    fd = R.open(R.cur, f, "p")
  end
  if not fd then
    fd = R.open(R.cur, f, "a")
  end
  if not fd then
    return nil
  end
  local ok = vp.write(fd, text) ~= nil
  vp.close(fd)
  return ok
end
-- the file cut to its last n entries (a #<seconds> line goes with the entry after it), through X.histreplace
function X.histcut(S, f, n)
  local h = histlines(S, f)
  if not h then
    return true
  end
  local ents = {}
  local ok = histentries(S, h, function(e, ts)
    ents[#ents + 1] = (ts and "#" .. ts .. "\n" or "") .. e .. "\n"
  end)
  if not ok then
    return nil
  end
  if #ents <= n then
    return true
  end
  return X.histreplace(f, concat(ents, "", #ents - n + 1, #ents))
end
-- an interactive shell's history at its start (bash's load_history): HISTSIZE 500 and HISTFILESIZE as HISTSIZE when
-- not set, the file cut to HISTFILESIZE entries, then read
function X.histload(S)
  if not S.vars.HISTSIZE then
    S.vars.HISTSIZE = {v = "500"}
  end
  if not S.vars.HISTFILESIZE then
    local r = S.vars.HISTSIZE
    S.vars.HISTFILESIZE = {v = r and r.v or "500"}
  end
  local hf = R.get(S, "HISTFILE")
  -- (not when the start-up files made a list already: history -s in .bashrc)
  if not hf or hf == "" or #S.hist > 0 then
    return
  end
  local fm = X.histlimit(S, "HISTFILESIZE")
  if fm and vp.stat(hf) then
    X.histcut(S, hf, fm)
  end
  local f = histlines(S, hf)
  if f then
    histread(S, f)
  end
  X.histtrim(S)
  S.histnew = 0
end
-- at the end of an interactive shell (bash's maybe_save_shell_history): the entries this session added are appended
-- to HISTFILE, or the list written whole when HISTSIZE dropped some of them and histappend is off; then the file is
-- cut to HISTFILESIZE. Nothing is written when the session added nothing
function X.histsave(S)
  local n, H = S.histnew or 0, S.hist
  if n <= 0 or not H or not S.opts.history then
    return
  end
  local hf = R.get(S, "HISTFILE")
  if not hf or hf == "" then
    return
  end
  S.histnew = 0
  local ok
  if n <= #H or S.shopt.histappend then
    ok = X.histappend(hf, histtext(S, math.max(1, #H - n + 1), #H))
  else
    ok = X.histreplace(hf, histtext(S, 1, #H))
  end
  if not ok then
    say(S, hf .. ": cannot write the history file")
    return
  end
  local fm = X.histlimit(S, "HISTFILESIZE")
  if fm and not X.histcut(S, hf, fm) then
    say(S, hf .. ": cannot write the history file")
  end
end
-- History expansion and word selection share the quoting rules. A command substitution
-- starts unquoted and restores the enclosing quote after its matching parenthesis.
local function histstep(s, i, c, stack)
  local q = stack.quote
  if c == "\\" and q ~= "'" then
    return i + 2
  end
  if q == "'" or q == "$'" then
    if c == "'" then
      stack.quote = nil
    end
  elseif c == '"' then
    stack.quote = not q and '"'
  elseif not q and c == "'" then
    stack.quote = "'"
  elseif c == "$" and sub(s, i + 1, i + 1) == "(" then
    stack[#stack + 1] = q or false
    stack.quote = nil
    return i + 2, true
  elseif not q and c == "$" and sub(s, i + 1, i + 1) == "'" then
    stack.quote = "$'"
    return i + 2
  elseif not q and c == "(" and #stack > 0 then
    stack[#stack + 1] = "("
    return i + 1, true
  elseif not q and c == ")" and #stack > 0 then
    local outer = table.remove(stack)
    if outer == "(" then
      return i + 1, true
    end
    stack.quote = outer
  elseif not q and find(c, "[ \t\n;&|<>()]") then
    return i + 1, true
  end
  return i + 1
end
-- history expansion of a line read at the prompt (set -H, on in an interactive shell): !! !n !-n !str !?str?
-- with word designators (:n :^ :$ :* :n-m, or ! followed by ^ $ * directly) and the modifiers h t r e p q s/old/new/
-- g& &, and ^old^new at the start. Not in single quotes, not after a backslash, nor before a blank, = or (.
-- Returns the line (nil and the message when an event or a word is not there) and whether to only print it
local function histwords(s)
  local o, i, n = {}, 1, #s
  while i <= n do
    local c = sub(s, i, i)
    if find(c, "^%s") then
      i = i + 1
    elseif find(c, "^[;&|<>()]") then
      local m = match(s, "^[;&|<>]+", i) or c
      o[#o + 1] = m
      i = i + #m
    else
      local j, stack = i, {}
      while j <= n do
        local d = sub(s, j, j)
        if not stack.quote and #stack == 0 and find(d, "^[%s;&|<>()]") then
          break
        end
        j = histstep(s, j, d, stack)
      end
      o[#o + 1] = sub(s, i, j - 1)
      i = j
    end
  end
  return o
end
-- Read a substitution field up to its delimiter or the end of the line. In the replacement an unescaped & is the match.
local function histfield(l, i, delim, old)
  local o = {}
  while i <= #l do
    local c = sub(l, i, i)
    if c == "\n" then
      break
    end
    if c == delim then
      i = i + 1
      break
    end
    local d = sub(l, i + 1, i + 1)
    if c == "\\" and (d == delim or old and d == "&") then
      c = d
      i = i + 1
    elseif old and c == "&" then
      c = old
    end
    o[#o + 1] = c
    i = i + 1
  end
  return concat(o), i
end
local function histmods(S, t, l, i)
  local start, p = i, false
  while sub(l, i, i) == ":" do
    local m = sub(l, i + 1, i + 1)
    i = i + 2
    if m == "h" then
      t = match(t, "^(.*)/[^/]*$") or t
    elseif m == "t" then
      t = match(t, "([^/]*)$") or t
    elseif m == "r" then
      t = match(t, "^(.*)%.[^./]*$") or t
    elseif m == "e" then
      t = match(t, "(%.[^./]*)$") or ""
    elseif m == "p" then
      p = true
    elseif m == "q" then
      t = X.quote(t)
    else
      local g = m == "g"
      if g then
        m = sub(l, i, i)
        i = i + 1
      end
      local old, new = S.histsearch, S.histrepl
      if m == "s" then
        local d = sub(l, i, i)
        if d == "" or d == "\n" then
          return nil, ":s: missing delimiter"
        end
        old, i = histfield(l, i + 1, d)
        if old == "" then
          old = S.histsearch
        end
        new, i = histfield(l, i, d, old)
      elseif m ~= "&" then
        return nil, (m == "\n" and "" or m) .. ": unrecognized history modifier"
      end
      if not old then
        return nil, sub(l, start, i - 1) .. ": no previous substitution"
      end
      S.histsearch, S.histrepl = old, new
      local a = find(t, old, 1, true)
      if not a then
        return nil, sub(l, start, i - 1) .. ": substitution failed"
      end
      -- Always advance in the original text, even when the replacement contains the search string.
      local o, k = {}, 1
      repeat
        o[#o + 1] = sub(t, k, a - 1)
        o[#o + 1] = new
        k = a + #old
        a = g and find(t, old, k, true)
      until not a
      o[#o + 1] = sub(t, k)
      t = concat(o)
    end
  end
  return t, p, i
end
function X.histexp(S, l, context, stack)
  local H = S.hist or {}
  if not context and match(l, "^%^[^^]*%^") then
    l = "!!:s" .. l
  end
  local out, i, n, pr, changed = {}, 1, #l, false, false
  stack.quote = context
  local boundary = not context
  while i <= n do
    local c = sub(l, i, i)
    local quoted = stack.quote and stack.quote ~= '"'
    if c == "#" and not stack.quote and boundary and S.shopt.interactive_comments ~= false then
      out[#out + 1] = sub(l, i)
      break
    elseif not quoted and c == "$" and sub(l, i + 1, i + 2) == "{!" then
      out[#out + 1] = sub(l, i, i + 2)
      i = i + 3
      boundary = false
    elseif not quoted and c == "!" and i < n and not find(sub(l, i + 1, i + 1), "^[%s=;&|<>()\"]") then
      local j, ev = i + 1, nil
      local spec
      local d = sub(l, j, j)
      if d == "!" then
        ev = H[#H]
        spec = "!!"
        j = j + 1
      elseif find(d, "^[%$%^%*:]") then
        ev = H[#H]
        spec = "!"
      elseif match(l, "^%-?%d", j) then
        local num = match(l, "^%-?%d+", j)
        j = j + #num
        local k = tonumber(num)
        ev = H[k < 0 and #H + 1 + k or k - (S.histbase or 0)]
        spec = "!" .. num
      elseif d == "?" then
        local e = find(l, "?", j + 1, true)
        local s = sub(l, j + 1, (e or n + 1) - 1)
        s = gsub(s, "\n$", "")
        j = (e or n) + 1
        for k = #H, 1, -1 do
          if find(H[k], s, 1, true) then
            ev = H[k]
            break
          end
        end
        spec = "!?" .. s
      else
        local s = match(l, "^[^%s:;&|<>()\"]+", j)
        j = j + #s
        for k = #H, 1, -1 do
          if sub(H[k], 1, #s) == s then
            ev = H[k]
            break
          end
        end
        spec = "!" .. s
      end
      if not ev then
        return nil, spec .. ": event not found"
      end
      local t = ev
      local wd = match(l, "^:?[%$%^%*]", j) or match(l, "^:%d+%-%d*", j) or match(l, "^:%d+%*?", j) or match(l, "^:%-%d+", j)
      if wd then
        j = j + #wd
        local w = histwords(ev)
        local x = gsub(wd, "^:", "")
        local function rng(a, b)
          if not w[a + 1] or (b and b + 1 > #w) then
            return nil
          end
          return concat(w, " ", a + 1, (b or #w - 1) + 1)
        end
        if x == "$" then
          t = w[#w]
        elseif x == "^" then
          t = w[2]
        elseif x == "*" then
          t = #w > 1 and concat(w, " ", 2) or ""
        elseif match(x, "^%d+$") then
          t = w[tonumber(x) + 1]
        elseif match(x, "^%d+%*$") then
          t = rng(tonumber(match(x, "%d+")))
        elseif match(x, "^%d+%-$") then
          t = rng(tonumber(match(x, "%d+")), #w - 2)
        elseif match(x, "^%d+%-%d+$") then
          local a, b = match(x, "^(%d+)%-(%d+)$")
          t = rng(tonumber(a), tonumber(b))
        elseif match(x, "^%-%d+$") then
          t = rng(0, tonumber(sub(x, 2)))
        end
        if not t then
          return nil, spec .. wd .. ": bad word specifier"
        end
      end
      if sub(l, j, j) == ":" then
        local p
        t, p, j = histmods(S, t, l, j)
        if not t then
          return nil, p
        end
        if p then
          pr = true
        end
      end
      out[#out + 1] = t
      changed = true
      i = j
      boundary = false
    else
      local start = i
      i, boundary = histstep(l, i, c, stack)
      out[#out + 1] = sub(l, start, i - 1)
    end
  end
  return concat(out), pr, changed
end
function X.histadd(S)
  local b = X.ibuf
  X.ibuf = nil
  -- (until this line is kept)
  S.histline = nil
  if not b or not S.hist or not S.opts.history then
    return
  end
  local e = b.paste and X.histjoin({concat(b)}) or X.histjoin(b)
  if not find(e, "%S") then
    return
  end
  local hc = R.get(S, "HISTCONTROL") or ""
  local function has(w)
    return find(":" .. hc .. ":", ":" .. w .. ":", 1, true) or (w ~= "erasedups" and find(":" .. hc .. ":", ":ignoreboth:", 1, true))
  end
  if has("ignorespace") and match(e, "^[ \t]") then
    return
  end
  if has("ignoredups") and S.hist[#S.hist] == e then
    return
  end
  -- HISTIGNORE: patterns a whole entry matches (& the previous entry)
  local hi = R.get(S, "HISTIGNORE")
  if hi and hi ~= "" then
    for _, p in ipairs(X.colonsplit(hi)) do
      if p == "&" then
        if S.hist[#S.hist] == e then
          return
        end
      elseif p ~= "" and X.match(S, e, p) then
        return
      end
    end
  end
  if has("erasedups") then
    for k = #S.hist, 1, -1 do
      if S.hist[k] == e then
        histdel(S, k)
      end
    end
  end
  S.histline = X.histpush(S, e)
  if S.histline then
    S.histnew = (S.histnew or 0) + 1
  end
end
-- history and line editing belong to an interactive shell: a script sees bash's non-interactive answers. The list
-- is kept in memory; the file is HISTFILE: ~/.bash_history by default in an interactive shell (X.main), read at
-- the start and written at the end of an interactive shell (X.histload, X.histsave), or on request
local function histfile(S, f, who)
  f = f or R.get(S, "HISTFILE")
  -- (none is assumed)
  if not f or f == "" then
    say(S, who .. ": HISTFILE: parameter null or not set")
    return nil
  end
  return f
end
BB.history = function(S, a)
  -- (a script keeps a list too: what it reads under set -o history, and history -s)
  if not S.hist then
    S.hist = {}
  end
  if not S.histt then
    S.histt = {}
  end
  -- (HISTSIZE made smaller since)
  X.histtrim(S)
  local opts, i = X.getopt(S, a, 2, "cd:anrwps", "history [-c] [-d offset] [n] or history -a|-r|-w [filename] or history -s arg [arg...]")
  if not opts then
    return i
  end
  local has, del, file = {}, nil, nil
  for _, o in ipairs(opts) do
    has[o[1]] = true
    if o[1] == "d" then
      del = o[2]
    end
    if find("anrw", o[1], 1, true) then
      if file and file ~= o[1] then
        say(S, "history: cannot use more than one of -anrw")
        return 1
      end
      file = o[1]
    end
  end
  -- the line being run: history -s and -p take its place (bash: when it was kept)
  local function dropline()
    if S.histline and S.histline == #S.hist then
      histdel(S, #S.hist)
    end
    S.histline = nil
  end
  local kept = S.histline and S.histline == #S.hist
  if has.c then
    histclear(S)
  end
  if has.s then
    -- (bash: -s then takes away what it stored, as the line it replaces)
    if has.c and kept then
      return 0
    end
    dropline()
    if a[i] and X.histpush(S, concat(a, " ", i)) then
      S.histnew = (S.histnew or 0) + 1
    end
    return 0
  end
  local H = S.hist
  if del then
    local x, y = match(del, "^(%-?%d+)%-(%-?%d+)$")
    if not x and not tointeger(tonumber(del)) then
      say(S, "history: " .. del .. ": invalid number")
      return 1
    end
    local function pos(s)
      local n = tointeger(tonumber(s))
      if not n then
        return nil
      end
      if n < 0 then
        n = #H + n + 1
      else
        n = n - (S.histbase or 0)
      end
      return n
    end
    local f, l = pos(x or del), pos(y or del)
    if not f or not l or f < 1 or l > #H or f > l then
      say(S, "history: " .. del .. ": history position out of range")
      return 1
    end
    for _ = f, l do
      histdel(S, f)
    end
    return 0
  end
  if has.p then
    dropline()
    say(S, R.need("hints").text("bash", "history: -p", nil, S))
    return 1
  end
  if file == "w" or file == "a" then
    -- -a takes the last histnew entries, including any imported by -r.
    local f = histfile(S, a[i], "history")
    if not f then
      return 1
    end
    local n = S.histnew or 0
    if file == "a" and n <= 0 then
      return 0
    end
    local ok
    if file == "w" then
      ok = X.histreplace(f, histtext(S, 1, #H))
    else
      ok = X.histappend(f, histtext(S, math.max(1, #H - n + 1), #H))
    end
    if not ok then
      say(S, "history: " .. f .. ": cannot create")
      return 1
    end
    -- Exporting a copy leaves the pending entries for the normal exit save.
    local hf = R.get(S, "HISTFILE")
    if file == "a" or f == hf or hf and hf ~= "" and histreal(f) == histreal(hf) then
      S.histnew = 0
    end
    return 0
  elseif file == "r" then
    local f = histfile(S, a[i], "history")
    if not f then
      return 1
    end
    local h = histlines(S, f)
    -- (bash: silently)
    if not h then
      return 1
    end
    local ok = histread(S, h)
    X.histtrim(S)
    return ok and 0 or 1
  elseif file == "n" then
    local f = histfile(S, a[i], "history")
    if not f then
      return 1
    end
    say(S, R.need("hints").text("bash", "history: -n", nil, S))
    return 1
  elseif has.c then
    return 0
  end
  if a[i] and not tointeger(tonumber(a[i])) then
    say(S, "history: " .. a[i] .. ": numeric argument required")
    return 2
  end
  if a[i + 1] then
    -- (bash: the command is abandoned; under -c that ends the shell)
    say(S, "history: too many arguments")
    if S.script then
      error({k = "exit", n = 1, err = true}, 0)
    end
    error({k = "abort", n = 2, soft = true}, 0)
  end
  local n = #H
  if a[i] then
    n = tointeger(tonumber(a[i]))
    if n < 0 then
      say(S, "history: " .. a[i] .. ": numeric argument required")
      return 1
    end
  end
  -- HISTTIMEFORMAT: each entry's time by strftime (in the shell's TZ and LC_TIME) before it
  local tf = S.vars.HISTTIMEFORMAT and S.vars.HISTTIMEFORMAT.v
  local zone, loc
  if tf then
    local function lv(k)
      local r = S.vars[k]
      return r and r.v ~= nil and r.v ~= "" and tostring(r.v) or nil
    end
    local zr = S.vars.TZ
    local zv = zr and zr.x and zr.v ~= nil and tostring(zr.v) or nil
    if zv ~= os.getenv("TZ") then
      zone = zv or false
    end
    loc = lv("LC_ALL") or lv("LC_TIME") or lv("LANG")
  end
  local function stamp(t)
    if not t then
      return "??"
    end
    local s = vp.strftime(tostring(tf), t, zone, loc)
    -- (a time in the history file whose year does not fit the C library's)
    if s == "" and vp.strftime("%Y", t, zone) == "" then
      s = t .. ": invalid timestamp"
    end
    return s
  end
  for k = math.max(1, #H - n + 1), #H do
    local ts = tf and tf ~= "" and stamp(S.histt[k]) or ""
    out(string.format("%5d  %s%s\n", k + (S.histbase or 0), ts, H[k]))
  end
  return 0
end
-- fc: the entry named by a number (negative: back from this fc) or the latest that starts with a string
local function fcfind(S, s, cur)
  local H = S.hist
  local n = tointeger(tonumber(s))
  if n then
    if n < 0 then
      n = cur + n
    elseif n == 0 then
      n = cur - 1
    else
      n = n - (S.histbase or 0)
    end
    if n < 1 then
      n = 1
    end
    if n > cur then
      n = cur
    end
    return n
  end
  for k = cur - 1, 1, -1 do
    if sub(H[k], 1, #s) == s then
      return k
    end
  end
end
BB.fc = function(S, a)
  local H = S.hist or {}
  local i, ed, list, nonum, rev, re = 2, nil, false, false, false, false
  while a[i] and (match(a[i], "^%-%a") or a[i] == "--") do
    local x = a[i]
    if x == "-e" then
      ed = a[i + 1]
      i = i + 1
      if not ed then
        say(S, "fc: -e: option requires an argument")
        return 2
      end
    elseif x == "--" then
      i = i + 1
      break
    else
      for c in sub(x, 2):gmatch(".") do
        if c == "l" then
          list = true
        elseif c == "n" then
          nonum = true
        elseif c == "r" then
          rev = true
        elseif c == "s" then
          re = true
        else
          say(S, "fc: -" .. c .. ": invalid option")
          vp.write(2, "fc: usage: fc [-e ename] [-lnr] [first] [last] or fc -s [pat=rep] [command]\n")
          return 2
        end
      end
    end
    i = i + 1
  end
  -- cur: this fc's place; a script's list (history -s) does not hold it: it would come next, and what fc runs
  -- takes the last entry's place (bash)
  local cur, at = #H, #H
  -- (the line is kept: interactive, or set -o history in a script)
  local held = S.histline and S.histline == #H
  if not held then
    cur = #H + 1
    if #H == 0 then
      if re then
        say(S, "fc: no command found")
        return 1
      end
      return 0
    end
  end
  if re then
    local pat, rep
    if a[i] and find(a[i], "=", 1, true) then
      pat, rep = match(a[i], "^([^=]*)=(.*)$")
      i = i + 1
    end
    local k = fcfind(S, a[i] or "-1", cur)
    if not k or k >= cur then
      say(S, "fc: no command found")
      return 1
    end
    local c = H[k]
    if pat and pat ~= "" then
      local o, p = {}, 1
      while true do
        local s, e = find(c, pat, p, true)
        if not s then
          break
        end
        o[#o + 1] = sub(c, p, s - 1) .. rep
        p = e + 1
      end
      c = concat(o) .. sub(c, p)
    end
    H[at] = c
    vp.write(2, c .. "\n")
    return X.eval(S, c, "fc")
  end
  if list then
    -- a number from the last entry on (or past it) is taken as not given (bash); a negative one counts back
    -- from this fc, clamped at the first; a text names the latest entry it starts
    local function lpos(s, dflt)
      local n = tointeger(tonumber(s))
      -- (bash keeps a number not negative in 32 bits: 4294967295 is -1; a negative one counts back as it is)
      if n and n >= 0 then
        n = ((n + 0x80000000) & 0xFFFFFFFF) - 0x80000000
        if n > 0 then
          n = math.max(n - (S.histbase or 0), 1)
        end
      end
      if not n then
        local k = fcfind(S, s, cur)
        if not k or k >= cur then
          return nil
        end
        return k
      end
      if n < 0 then
        n = n < -cur and 1 or cur + n
      elseif n == 0 then
        n = cur - 1
      elseif n >= cur - 1 then
        return dflt
      end
      return math.max(n, 1)
    end
    local f = math.max(1, cur - 16)
    if a[i] then
      f = lpos(a[i], f)
    end
    local l = cur - 1
    if a[i + 1] then
      l = lpos(a[i + 1], l)
    end
    if not f or not l then
      say(S, "fc: no command found")
      return 1
    end
    if l < 1 then
      l = 1
    end
    local ks = {}
    if f <= l then
      for k = f, l do
        ks[#ks + 1] = k
      end
    else
      for k = f, l, -1 do
        ks[#ks + 1] = k
      end
    end
    if rev then
      local r = {}
      for k = #ks, 1, -1 do
        r[#r + 1] = ks[k]
      end
      ks = r
    end
    -- (posix mode: no blank)
    for _, k in ipairs(ks) do
      out((nonum and "" or tostring(k + (S.histbase or 0))) .. (S.opts.posix and "\t" or "\t ") .. H[k] .. "\n")
    end
    return 0
  end
  local f = fcfind(S, a[i] or "-1", cur)
  local l = a[i + 1] and fcfind(S, a[i + 1], cur) or f
  if not f or not l or f >= cur or l >= cur then
    say(S, "fc: history specification out of range")
    return 1
  end
  local ks = {}
  if f <= l then
    for k = f, l do
      ks[#ks + 1] = H[k]
    end
  else
    for k = f, l, -1 do
      ks[#ks + 1] = H[k]
    end
  end
  ed = ed or R.get(S, "FCEDIT") or R.get(S, "EDITOR") or "vi"
  -- (the editor wants a name: a private new file made through the open hook, and removed through it)
  local dir = R.get(S, "TMPDIR")
  if not dir or dir == "" then
    dir = "/tmp"
  end
  local uniq = "/bash-fc." .. tostring(select(2, vp.self()) or os.time()) .. "." .. tostring(math.random(1 << 30))
  local tmp = dir:gsub("/+$", "") .. uniq
  local fd, why = R.open(S, tmp, "p")
  -- (an unusable TMPDIR falls back to /tmp, as bash does; a policy denial, why == true, does not)
  if not fd and why ~= true and dir ~= "/tmp" then
    tmp = "/tmp" .. uniq
    fd, why = R.open(S, tmp, "p")
  end
  if not fd then
    say(S, "fc: cannot create a temporary file")
    return 1
  end
  local wok = vp.write(fd, concat(ks, "\n") .. "\n")
  vp.close(fd)
  if not wok then
    R.remove(tmp)
    say(S, "fc: cannot create a temporary file")
    return 1
  end
  local r = X.eval(S, ed .. " " .. R.quote(tmp), "fc")
  local t = R.source(S, tmp)
  R.remove(tmp)
  if r ~= 0 or not t then
    if held then
      histdel(S, cur)
    end
    return r ~= 0 and r or 1
  end
  H[at] = gsub(t, "\n$", "")
  vp.write(2, t)
  return X.eval(S, t, "fc")
end

return {
  histwords = histwords,
}
