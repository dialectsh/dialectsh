-- SPDX-License-Identifier: MIT
-- rt/bash_read.lua: read and mapfile.
local R, vp = R, vp
local X = R.need("bash")
local BB = X.BB
local concat, sort = table.concat, table.sort
local sub, find, match, gsub = string.sub, string.find, string.match, string.gsub
local tointeger = math.tointeger
local say, scalar, isname = X.say, X.scalar, X.isname
local usage = R.need("bash_options").usage

-- read, mapfile ---------------------------------------------------------------------------------
-- a trapped signal while waiting: its trap runs, then the wait goes on (bash)
-- (posix mode: a trapped signal ends the read once its trap ran, "trap": status 128 + its number)
local function intr(S)
  S.lasttrap = nil
  R.checksig(S)
  return S.opts.posix and S.lasttrap
end
local function readbyte(S, fd, timeout)
  local dl = timeout and vp.now() + timeout
  while true do
    if dl then
      local r, _, no = vp.poll({{fd = fd}}, math.floor(math.min(math.max(0, dl - vp.now()) * 1000, 2147483647)))
      if not r and no == 4 then
        if intr(S) then
          return nil, "trap"
        end
        goto again
      end
      if not r or not r[1] then
        return nil, "timeout"
      end
    end
    do
      local c, e, no = vp.read(fd, 1)
      if c or no ~= 4 then
        return c, e
      end
      if intr(S) then
        return nil, "trap"
      end
    end
    ::again::
  end
end
-- split a line into n fields by IFS (the last takes the rest); protected: positions escaped by a backslash
-- an IFS value's characters: whitespace (ws) and others, and a pattern class of their single bytes (false: none);
-- by the value and whether characters are multibyte (a function of those two only)
local IFSC, nifsc = {[true] = {}, [false] = {}}, 0
local function ifsclass(ifs, mbm)
  local c = IFSC[mbm][ifs]
  if c then
    return c[1], c[2], c[3], c[4]
  end
  local ws, other = {}, {}
  do
    local k = 1
    while k <= #ifs do
      local c = R.chat(mbm, ifs, k)
      if find(" \t\n\r\v\f", c, 1, true) then
        ws[c] = true
      else
        other[c] = true
      end
      k = k + #c
    end
  end
  local t = {}
  for c in pairs(ws) do
    t[#t + 1] = c
  end
  for c in pairs(other) do
    if #c == 1 then
      t[#t + 1] = c
    end
  end
  for k, c in ipairs(t) do
    if not match(c, "%w") then
      t[k] = "%" .. c
    end
  end
  sort(t)
  local cls = #t > 0 and "[" .. concat(t) .. "]" or false
  local wide = false
  for c in pairs(other) do
    if #c > 1 then
      wide = true
    end
  end
  if nifsc >= 64 then
    IFSC, nifsc = {[true] = {}, [false] = {}}, 0
  end
  IFSC[mbm][ifs] = {ws, other, cls, wide}
  nifsc = nifsc + 1
  return ws, other, cls, wide
end
local function ifssplit(S, s, n, prot, ifs)
  ifs = ifs or scalar(S, "IFS")
  if ifs == nil then
    ifs = " \t\n"
  end
  -- (no delimiters: the line is the one field)
  if ifs == "" then
    return s == "" and {} or {s}
  end
  local mbm = X.ismb(S) and true or false
  local ws, other, cls, wide = ifsclass(ifs, mbm)
  -- a delimiter of several bytes (a multibyte character): each of its bytes maps to where it starts (dstart)
  local dstart = {}
  if wide then
    local k = 1
    while k <= #s do
      local c = R.chat(true, s, k)
      if #c > 1 and other[c] and not (prot and prot[k]) then
        for j = k, k + #c - 1 do
          dstart[j] = k
        end
      end
      k = k + #c
    end
  end
  local function isws(i)
    return ws[sub(s, i, i)] and not (prot and prot[i])
  end
  local function isd(i)
    if dstart[i] then
      return true
    end
    local c = sub(s, i, i)
    return (ws[c] or other[c]) and not (prot and prot[i])
  end
  local function dlen(i)
    local k = dstart[i]
    if not k then
      return 1
    end
    local e = k
    while dstart[e + 1] == k do
      e = e + 1
    end
    return e - i + 1
  end
  local fields = {}
  local i, L = 1, #s
  -- nextd(j): the first delimiter at j or after it (L + 1: none); with no position protected and no delimiter of
  -- several bytes, found by a pattern of IFS's bytes instead of byte by byte
  local dcls
  if not (prot and next(prot)) and not next(dstart) then
    dcls = cls
  end
  local function nextd(j)
    if dcls ~= nil then
      return dcls and find(s, dcls, j) or L + 1
    end
    while j <= L and not isd(j) do
      j = j + 1
    end
    return j
  end
  -- (ib: where the rest starts past blanks only, a space, tab or newline: the last name's when its rest still has a
  -- delimiter in it, so whitespace of IFS's not a blank, \r, stays there, bash)
  local function isbl(j)
    return isws(j) and find(" \t\n", sub(s, j, j), 1, true)
  end
  local ib = i
  while ib <= L and isbl(ib) do
    ib = ib + 1
  end
  while i <= L and isws(i) do
    i = i + 1
  end
  while i <= L do
    if n and #fields == n - 1 then
      -- the rest, with trailing IFS whitespace removed
      local e = L
      while e >= i and isws(e) do
        e = e - 1
      end
      -- (whitespace stripped there that is not a blank or a newline, \r: the delimiter it uncovers stays, bash)
      local odd = find(sub(s, e + 1, L), "[^ \t\n]")
      local eu = e
      do
        local multi = nextd(i) <= e
        if multi then
          while e >= i and ws[sub(s, e, e)] do
            e = e - 1
          end
        end
      end
      -- a single trailing non-whitespace delimiter (and the whitespace before it) is removed too
      -- (only when it is the one delimiter left: the rest is then a single field)
      -- (not one that escaped whitespace stripped after it uncovers, bash)
      if not S.zsh and e == eu and not odd and e >= i and isd(e) and not isws(e) then
        local k = (dstart[e] or e) - 1
        -- the whitespace that belongs to that delimiter
        while k >= i and isws(k) do
          k = k - 1
        end
        if nextd(i) > k then
          e = k
        end
      end
      if nextd(i) <= e then
        i = ib
      end
      fields[#fields + 1] = {i, e}
      i = L + 1
      break
    end
    local a = i
    i = nextd(i)
    fields[#fields + 1] = {a, i - 1}
    -- skip one delimiter with surrounding whitespace
    while i <= L and isws(i) do
      i = i + 1
    end
    ib = i
    if i <= L and isd(i) and not isws(i) then
      i = i + dlen(i)
      ib = i
      while ib <= L and isbl(ib) do
        ib = ib + 1
      end
      while i <= L and isws(i) do
        i = i + 1
      end
    end
    -- a final delimiter ends the last field
  end
  local o = {}
  for k, f in ipairs(fields) do
    o[k] = sub(s, f[1], f[2])
  end
  return o
end
X.ifssplit = ifssplit
-- an indexed array read or mapfile fills, through a name reference: one to an element, an associative array or a
-- readonly one is refused (true), the dynamic ones too
-- a name a reference may have: a variable's, or an element's whose subscript (not empty) closes at its end
function X.refname(v)
  if isname(v) then
    return true
  end
  local nm = match(v, "^[%a_][%w_]*%[")
  if not nm then
    return false
  end
  local d, i = 0, #nm
  while i <= #v do
    local c = sub(v, i, i)
    if c == "[" then
      d = d + 1
    elseif c == "]" then
      d = d - 1
      if d == 0 then
        return i == #v and i > #nm + 1
      end
    end
    i = i + 1
  end
  return false
end
function X.arrtarget(S, bn, n)
  if find(n, "[", 1, true) then
    say(S, bn .. ": `" .. n .. "': not a valid identifier")
    return true
  end
  local r = S.vars[n]
  if r and r.A or not r and X.DYNAA[n] and not (S.undyn and S.undyn[n]) then
    say(S, bn .. ": " .. n .. ": not an indexed array")
    return true
  end
  if X.isro(S, n) then
    X.rosay(S, n)
    return true
  end
  if X.noasg(S, n) then
    return true
  end
end
-- Without terminal modes, a deadline or a character limit, use vp.readdelim.
-- The common case needs neither a buffer of pieces nor a table of protected bytes.
local function readline(S, fd, delim, raw)
  local pieces
  local t, how, why, no = vp.readdelim(fd, delim, not raw)
  while how == nil and no == 4 do
    if intr(S) then
      return 128 + (tointeger(S.lasttrap) or 0)
    end
    pieces = pieces or {}
    pieces[#pieces + 1] = t
    t, how, why, no = vp.readdelim(fd, delim, not raw)
  end
  if how == nil then
    if why and why ~= "" then
      say(S, (S.selread and "" or "read: ") .. fd .. ": read error: " .. tostring(why))
      return 1
    end
    t = ""
  end
  if pieces then
    pieces[#pieces + 1] = t
    t = concat(pieces)
  end
  local st = how and 0 or 1
  if raw or not find(t, "\\", 1, true) then
    if not S.zsh and find(t, "\0", 1, true) then
      t = gsub(t, "%z", "")
    end
    return st, t
  end
  local buf, prot = {}, {}
  -- (bash drops a NUL byte; a backslash protects the byte after it, a newline after it and a NUL after it go with
  -- it, one at the end of input is dropped)
  local n, i = 0, 1
  while true do
    local b = find(t, "\\", i, true)
    local seg = sub(t, i, b and b - 1 or -1)
    if not S.zsh and find(seg, "\0", 1, true) then
      seg = gsub(seg, "%z", "")
    end
    buf[#buf + 1] = seg
    n = n + #seg
    if not b then
      break
    end
    local d = sub(t, b + 1, b + 1)
    if d ~= "" and (S.zsh or d ~= "\0") and d ~= "\n" then
      buf[#buf + 1] = d
      n = n + 1
      prot[n] = true
    end
    i = b + 2
  end
  return st, concat(buf), prot
end

local function readchars(S, fd, delim, raw, deadline, nchars, exact, mbm, ttys)
  local nread = 0
  local buf, prot = {}, {}
  local count = 0
  local st = 0
  local pend
  local function rest(c, left, protect)
    local b = string.byte(c)
    local need = (b >= 0xF0 and b <= 0xF4) and 3 or (b >= 0xE0 and b < 0xF0) and 2 or (b >= 0xC2 and b < 0xE0) and 1 or 0
    for _ = 1, need do
      local d = readbyte(S, fd, left)
      if d == nil or d == "" then
        break
      end
      if d == delim and not exact then
        pend = d
        break
      end
      local x = string.byte(d)
      if x < 0x80 or x > 0xBF then
        buf[#buf + 1] = d
        if protect then
          prot[#buf] = true
        end
        break
      end
      buf[#buf + 1] = d
      if protect then
        prot[#buf] = true
      end
    end
  end
  local okl, rv = pcall(function()
    while true do
      -- (-n0 or -N0: nothing is read, but a closed descriptor still fails, the name emptied, bash)
      if nchars and count >= nchars then
        if nchars == 0 and not vp.dup2(fd, fd) then
          st = 1
        end
        break
      end
      local left = deadline and math.max(0, deadline - vp.now())
      -- (input that keeps coming does not keep it from timing out; that is looked at every 1024 bytes, so input
      -- that is there already is read as a whole first, as bash's buffered read takes it)
      nread = nread + 1
      if left == 0 and not pend and nread % 1024 == 0 then
        st = 142
        break
      end
      local c, why
      if pend then
        c = pend
        pend = nil
      else
        c, why = readbyte(S, fd, left)
      end
      if why == "timeout" then
        st = 142
        break
      end
      -- (nothing is assigned)
      if why == "trap" then
        return 128 + (tointeger(S.lasttrap) or 0)
      end
      if c == nil then
        -- (a closed descriptor given by -u was told as an option; the standard input closed is a read error, bash)
        if why and why ~= "" then
          say(S, (S.selread and "" or "read: ") .. fd .. ": read error: " .. tostring(why))
          return 1
        end
        R.checksig(S)
        st = 1
        break
      end
      if c == "" then
        st = 1
        break
      end
      -- (-d '\\': the backslash escapes first)
      if not exact and c == delim and (raw or c ~= "\\") then
        break
      end
      -- bash drops a NUL byte
      if not S.zsh and c == "\0" then
        goto nextc
      end
      if c == "\\" and not raw then
        -- In sh the input limit applies before unescaping. Leave the following
        -- character for the next read when the backslash exhausts the limit.
        if S.dialect == "sh" and nchars then
          count = count + 1
          if count >= nchars then break end
        end
        local d, why2 = readbyte(S, fd, left)
        if why2 == "timeout" then
          st = 142
          break
        end
        if why2 == "trap" then
          return 128 + (tointeger(S.lasttrap) or 0)
        end
        -- (a backslash at the end of input: no line was ended)
        if d == nil or d == "" then
          st = 1
          break
        end
        -- (a NUL after it is dropped and takes the escape with it, bash)
        if not S.zsh and d == "\0" then
          goto nextc
        end
        if d == "\n" then
          -- a line continuation (with any delimiter)
          if S.dialect == "sh" and nchars then count = count + 1 end
        else
          buf[#buf + 1] = d
          prot[#buf] = true
          count = count + 1
          if mbm then
            rest(d, left, true)
          end
        end
      else
        buf[#buf + 1] = c
        count = count + 1
        if mbm then
          rest(c, left)
        end
      end
      ::nextc::
    end
  end)
  if ttys then
    require("dtty").setmode(fd, ttys)
  end
  if not okl then
    error(rv, 0)
  end
  if rv then
    return rv
  end
  local line = concat(buf)
  if S.dialect == "sh" and nchars and st == 1 then
    if exact then return 1 end
    st = count == 0 and 2 or 0
  end
  return st, line, prot
end

-- (a name is looked at when it is given its value: those before it are assigned)
-- (a name or an array element, the subscript's brackets balanced and the last character the closing one)
local function badname(S, n)
  if not S.bash and not isname(n) then
    R.say(S, "read: " .. n .. ": bad variable name")
    return true
  end
  if not X.lvname(S, n) then
    say(S, "read: `" .. n .. "': not a valid identifier")
    return true
  end
end
-- Assign an element through its subscript, refusing a readonly variable.
-- (any name that cannot take its value: status 1 for the last name, 2 for another or REPLY by default, bash)
local function put(S, n, v, last)
  if not S.bash then
    R.set(S, n, v)
    return
  end
  if not S.zsh and X.setplain(S, n, v) then return end
  local failure = last and 1 or 2
  local nn, ix = match(n, "^([%a_][%w_]*)%[(.*)%]$")
  if X.noasg(S, nn or n) then
    return failure
  end
  if nn then
    if (ix == "*" or ix == "@") and not (S.vars[X.deref(S, nn)] or {}).A then
      say(S, n .. ": bad array subscript")
      return failure
    end
    local k = X.aindex(S, nn, ix, nil, not S.shopt.array_expand_once, not find(ix, "[$`'\"\\]"))
    if k == "" and (S.vars[X.deref(S, nn)] or {}).A then
      say(S, n .. ": bad array subscript")
      return failure
    end
    local ok, e = pcall(X.assignel, S, nn, n, k, false, v)
    if not ok then
      if type(e) == "table" and e.ro then
        return failure
      end
      error(e, 0)
    end
    return
  end
  local r = S.vars[n]
  if r and r.ro and not r.n then
    X.rosay(S, n)
    return failure
  end
  local ok, e = pcall(X.assign, S, n, nil, false, v)
  if not ok then
    if type(e) == "table" and e.ro then
      return failure
    end
    error(e, 0)
  end
end

BB.read = function(S, a)
  local i = 2
  local raw, arr, delim, prompt, nchars, exact, timeout, fd, silent = false, nil, "\n", nil, nil, false, nil, 0, false
  if a[i] == "-r" then
    raw = true
    i = i + 1
  end
  while a[i] and sub(a[i], 1, 1) == "-" and a[i] ~= "-" do
    if a[i] == "--" then
      i = i + 1
      break
    end
    local s = a[i]
    local j = 2
    while j <= #s do
      local c = sub(s, j, j)
      local function arg()
        local v = sub(s, j + 1)
        if v == "" then
          i = i + 1
          v = a[i]
        end
        j = #s
        return v
      end
      if not S.bash and not find("rdnNpt", c, 1, true) then
        R.say(S, "read: unsupported option -" .. c)
        return 2
      end
      if find("adinNptu", c, 1, true) and j == #s and a[i + 1] == nil then
        return usage(S, "read", "-" .. c .. ": option requires an argument")
      end
      if c == "r" then
        raw = true
      elseif c == "s" then
        silent = true
      elseif c == "e" or c == "E" then
        -- (line editing: none here)
      elseif c == "a" then
        arr = arg()
      elseif c == "d" then
        delim = arg()
        delim = sub(delim, 1, 1)
        if delim == "" then
          delim = "\0"
        end
      elseif c == "p" then
        prompt = arg()
      elseif c == "i" then
        arg()
      elseif c == "n" or c == "N" then
        -- (a count from 0 to INT_MAX)
        local v = arg() or ""
        nchars = (match(v, "^%s*%+?%d+%s*$") or match(v, "^%s*%-0+%s*$")) and tointeger(tonumber(v))
        nchars = nchars and math.abs(nchars)
        exact = exact or c == "N"
        if not nchars or nchars > 2147483647 then
          say(S, "read: " .. v .. ": " .. (match(v, "^0x") and "invalid hex number" or "invalid number"))
          return S.dialect == "sh" and 2 or 1
        end
      elseif c == "t" then
        local t = arg()
        local sg, ds = match(tostring(t), "^([+-]?)([%d.]*)$")
        if ds and find(ds, "%..*%.") then
          ds = nil
        end
        timeout = ds and (tonumber(ds) or (match(ds, "^%.?$") and 0)) or nil
        if timeout and sg == "-" and timeout > 0 then
          timeout = nil
        end
        if not timeout then
          say(S, "read: " .. tostring(t) .. ": invalid timeout specification")
          return S.dialect == "sh" and 2 or 1
        end
        timeout = math.floor(timeout * 1e6 + 1e-6) / 1e6
        -- (bash keeps microseconds: less than one is -t 0)
      elseif c == "u" then
        local u = arg()
        fd = X.fdarg(u)
        if not fd then
          say(S, "read: " .. tostring(u) .. ": invalid file descriptor specification")
          return 1
        end
        -- (each -u is checked as it comes, bash)
        if not vp.dup2(fd, fd) then
          say(S, "read: " .. fd .. ": invalid file descriptor: Bad file descriptor")
          return 1
        end
      else
        say(S, "read: -" .. c .. ": invalid option")
        vp.write(2, "read: usage: read [-rs] [-a array] [-d delim] [-n nchars] [-N nchars] [-p prompt] [-t timeout] [-u fd] [name ...]\n")
        return 2
      end
      j = j + 1
    end
    i = i + 1
  end
  local count = #a - i + 1
  -- (no -t: TMOUT, a number above 0, is the timeout)
  if S.bash and timeout == nil then
    local tm = R.get(S, "TMOUT")
    local v = tm and match(tm, "^%+?[%d.]*$") and not find(tm, "%..*%.") and tonumber((gsub(tm, "^%+", "")))
    if v then
      v = math.floor(v * 1e6 + 1e-6) / 1e6
    end
    if v and v > 0 then
      timeout = v
    end
  end
  -- (-t 0: whether input is there, before any name is looked at)
  if timeout == 0 then
    local r = vp.poll({{fd = fd}}, 0)
    if not (r and r[1]) then return 1 end
    if not S.zsh then return 0 end
    timeout = nil
  end
  -- Positive timeouts apply only to input other than regular files.
  if timeout then
    local st = require("dfs").fstat(fd)
    if st and st.type == "f" then
      timeout = nil
    end
  end
  if a[i] and badname(S, a[i]) then
    return 1
  end
  if prompt and vp.isatty(fd) then
    vp.write(2, prompt)
  end
  local deadline = timeout and vp.now() + timeout
  -- -n/-N in a UTF-8 locale count characters: the bytes that go on one are read with it (one that does not ends
  -- it and is part of it, as bash takes it; the delimiter is taken next)
  local mbm = nchars and X.mb(S)
  -- from a terminal: -s reads without echo, -n/-N/-d a character at a time (bash); the modes are put back however
  -- the read ends (a trap's exit too)
  local ttys = (silent or nchars or delim ~= "\n") and vp.isatty(fd) and require("dtty").readmode(fd, not silent, not (nchars or delim ~= "\n")) or nil
  local st, line, prot
  if not deadline and not nchars and not ttys then
    st, line, prot = readline(S, fd, delim, raw)
  else
    st, line, prot = readchars(S, fd, delim, raw, deadline, nchars, exact, mbm, ttys)
  end
  if not line then
    return st
  end
  if a.observe then
    local result = a.observe(line, prot or {}, st)
    if result then return result end
  end
  -- (-a's name is looked at once the line is read, bash)
  if arr and not isname(arr) then
    say(S, "read: `" .. arr .. "': not a valid identifier")
    return 1
  end
  if exact then
    -- (the whole text to the first name or the array's only element; the other names emptied)
    if arr then
      do
        local d, dix = X.deref(S, arr)
        if dix then
          arr = d .. "[" .. dix .. "]"
        elseif d ~= "\0" then
          arr = d
        end
      end
      if X.arrtarget(S, "read", arr) then
        return 1
      end
      X.setarr(S, arr, false, function()
        return line == "" and {} or {line}
      end)
      return st
    end
    local err = put(S, a[i] or "REPLY", line, count == 1)
    if err then return err end
    for k = i + 1, #a do
      if badname(S, a[k]) then return 1 end
      err = put(S, a[k], "", k == #a)
      if err then return err end
    end
    return st
  end
  if arr then
    local f = ifssplit(S, line, nil, prot)
    do
      local d, dix = X.deref(S, arr)
      if dix then
        arr = d .. "[" .. dix .. "]"
      elseif d ~= "\0" then
        arr = d
      end
    end
    if X.arrtarget(S, "read", arr) then
      return 1
    end
    X.setarr(S, arr, false, function()
      return f
    end)
    return st
  end
  if count == 0 then
    return put(S, "REPLY", line, false) or st
  end
  local ifs = scalar(S, "IFS") or " \t\n"
  -- A single name takes the whole line with empty IFS, or with default IFS
  -- when no whitespace needs trimming. Recheck subscripts after the read.
  if count == 1 and not find(a[i], "[", 1, true) then
    if ifs == "" or ifs == " \t\n" and not find(line, "^[ \t\n]") and not find(line, "[ \t\n]", -1) then
      return put(S, a[i], line, true) or st
    end
  end
  local f = ifssplit(S, line, count, prot, ifs)
  for k = i, #a do
    local n = a[k]
    if badname(S, n) then return 1 end
    local err = put(S, n, f[k - i + 1] or "", k == #a)
    if err then return err end
  end
  return st
end

-- a builtin's options as bash's getopt reads them: letters grouped, an option's argument attached or the next
-- word, -- ends them, a lone - is no option. spec: the letters, each taking an argument followed by ":".
-- Returns the options in order ({letter, argument}) and the index of the first operand, or nil and the status
function X.getopt(S, a, i, spec, usage, each)
  local o = {}
  while a[i] and sub(a[i], 1, 1) == "-" and #a[i] > 1 do
    local w = a[i]
    if w == "--" then
      i = i + 1
      break
    end
    local k = 2
    while k <= #w do
      local c = sub(w, k, k)
      local at = find(spec, c, 1, true)
      if not at or c == ":" then
        say(S, a[1] .. ": -" .. c .. ": invalid option")
        if usage then
          vp.write(2, a[1] .. ": usage: " .. usage .. "\n")
        end
        return nil, 2
      end
      if sub(spec, at + 1, at + 1) == ":" then
        local v = sub(w, k + 1)
        if v == "" then
          i = i + 1
          v = a[i]
          if v == nil then
            say(S, a[1] .. ": -" .. c .. ": option requires an argument")
            if usage then
              vp.write(2, a[1] .. ": usage: " .. usage .. "\n")
            end
            return nil, 2
          end
        end
        o[#o + 1] = {c, v}
        if each then
          local st = each(c, v)
          if st then
            return nil, st
          end
        end
        break
      end
      o[#o + 1] = {c}
      if each then
        local st = each(c)
        if st then
          return nil, st
        end
      end
      k = k + 1
    end
    i = i + 1
  end
  return o, i
end
local MFUSAGE = "mapfile [-d delim] [-n count] [-O origin] [-s count] [-t] [-u fd] [-C callback] [-c quantum] [array]"
BB.mapfile = function(S, a)
  local delim, count, origin, skip, trim, fd = "\n", 0, 0, 0, false, 0
  local cb, quantum, haveO = nil, 5000, false
  -- (each option is taken as it comes: a bad value stops before a later bad option is seen, bash)
  local function opt1(c, v)
    if c == "d" then
      delim = sub(v, 1, 1)
      -- (a count, an origin or a number to skip: a decimal number, not negative: -0 is 0; at most 2^32 - 1)
    elseif c == "n" or c == "s" or c == "O" then
      local x = match(v, "^%s*[+-]?%d+%s*$") and tointeger(tonumber(v))
      if not x or x < 0 or x > 4294967295 then
        say(S, a[1] .. ": " .. v .. ": " .. (c == "O" and "invalid array origin" or "invalid line count"))
        return 1
      end
      if c == "n" then
        count = x
      elseif c == "s" then
        skip = x
      else
        origin = x
        haveO = true
      end
    elseif c == "t" then
      trim = true
    elseif c == "u" then
      fd = X.fdarg(v)
      if not fd then
        say(S, a[1] .. ": " .. v .. ": invalid file descriptor specification")
        return 1
      end
      if not vp.dup2(fd, fd) then
        say(S, a[1] .. ": " .. fd .. ": invalid file descriptor: Bad file descriptor")
        return 1
      end
    elseif c == "C" then
      cb = v
    elseif c == "c" then
      quantum = match(v, "^%s*%+?%d+%s*$") and tointeger(tonumber(v))
      if not quantum or quantum <= 0 or quantum > 4294967295 then
        say(S, a[1] .. ": " .. v .. ": invalid callback quantum")
        return 1
      end
    end
  end
  local opts, i = X.getopt(S, a, 2, "d:n:O:s:tu:C:c:", MFUSAGE:gsub("^mapfile", a[1]), opt1)
  if not opts then
    return i
  end
  if a[i] == "" then
    say(S, a[1] .. ": empty array variable name")
    return 2
  end
  local name = a[i] or "MAPFILE"
  if not isname(name) then
    say(S, a[1] .. ": `" .. name .. "': not a valid identifier")
    return 1
  end
  -- (through a name reference)
  do
    local d, dix = X.deref(S, name)
    if dix then
      name = d .. "[" .. dix .. "]"
    elseif d ~= "\0" then
      name = d
    end
  end
  -- (before any input is read)
  if X.arrtarget(S, a[1], name) then
    return 1
  end
  local d = delim == "" and "\0" or delim
  -- A callback may read the same descriptor. With a count, read ahead only
  -- on regular files where we can return the unused part of the last block.
  local st = not cb and count > 0 and require("dfs").fstat(fd)
  local blocks = not cb and (count == 0 or st and st.type == "f" and vp.seek(fd, 0, "cur"))
  local buf, bp, eof = "", 1, false
  local r = S.vars[name]
  if r and r.ro then
    X.rosay(S, name)
    return 1
  end
  if X.noasg(S, name) then
    return 1
  end
  if r and r.A then
    say(S, a[1] .. ": " .. name .. ": not an indexed array")
    return 1
  end
  if not r then
    r = {a = {}}
    S.vars[name] = r
  end
  -- (no target: an array now, bash)
  if r.n and (r.v == nil or r.v == "") then
    say(S, "warning: " .. name .. ": removing nameref attribute")
    r.n = nil
    r.v = nil
  end
  -- (a scalar becomes element 0)
  if not r.a then
    r.a = {[0] = r.v}
    r.v = nil
  end
  if not haveO then
    r.a = {}
  end
  r.decl = nil
  local k = origin
  local taken = 0
  local j = 0
  local function nextline()
    if blocks then
      while true do
        local e = find(buf, d, bp, true)
        if e then
          local l = sub(buf, bp, trim and e - 1 or e)
          bp = e + 1
          j = j + 1
          if count > 0 and j == count + skip and e < #buf and not vp.seek(fd, e - #buf, "cur") then
            say(S, a[1] .. ": cannot restore file position")
            return nil, 1
          end
          return l
        end
        if eof then
          if bp > #buf then
            return nil
          end
          local l = sub(buf, bp)
          bp = #buf + 1
          j = j + 1
          return l
        end
        local c, _, no = vp.read(fd, 65536)
        if c and c ~= "" then
          buf = sub(buf, bp) .. c
          bp = 1
        elseif not c and no == 4 then
          R.checksig(S)
        else
          eof = true
        end
      end
    end
    local t = {}
    while true do
      local c, _, no = vp.read(fd, 1)
      if not c and no == 4 then
        R.checksig(S)
      else
        if not c or c == "" then
          break
        end
        t[#t + 1] = c
        if c == d then
          break
        end
      end
    end
    if #t == 0 then
      return nil
    end
    j = j + 1
    local l = concat(t)
    if trim and sub(l, -1) == d then
      l = sub(l, 1, -2)
    end
    return l
  end
  while count == 0 or taken < count do
    local l, err = nextline()
    if err then
      return err
    end
    if l == nil then
      break
    end
    if j > skip then
      -- -C: evaluated every quantum elements, before the element is assigned, with its index and value appended
      -- (set -e holds there even when mapfile is tested, bash)
      -- (break or continue there: the jump is made once mapfile is done, the callback no more run, bash)
      if cb and not S.pendjump and (taken + 1) % quantum == 0 then
        local ok, e = pcall(X.noexempt, S, BB.eval, S, {"eval", "--", cb .. " " .. k .. " " .. X.quote(l)})
        if not ok then
          if type(e) == "table" and (e.k == "break" or e.k == "cont") then
            S.pendjump = e
          else
            error(e, 0)
          end
        end
        -- (the array as the callback left it: unset, it is made again; readonly, the rest is refused)
        r = S.vars[name]
        if not r then
          r = {a = {}}
          S.vars[name] = r
        end
        if r.ro then
          X.rosay(S, name)
          return 1
        end
        if not r.a and not r.A then
          r.a = {[0] = r.v}
          r.v = nil
        end
        if r.A then
          say(S, a[1] .. ": " .. name .. ": not an indexed array")
          return 1
        end
      end
      local nul = find(l, "\0", 1, true)
      X.AMAX[r.a] = nil
      X.aput(r.a, k, X.attrval(S, r, nul and sub(l, 1, nul - 1) or l))
      k = (k + 1) & 0xFFFFFFFF
      taken = taken + 1
    end
  end
  r.v = nil
  return 0
end
BB.readarray = BB.mapfile
