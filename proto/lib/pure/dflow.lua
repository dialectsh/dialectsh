-- SPDX-License-Identifier: MIT
-- pure/dflow.lua: stdin, stdout and stderr and destructuring loops of dialectsh script, values to and from the sh
-- library (command words, awk variables, sh(name = x) { }), json { } numbers, Lua's errors in dsh words, what catch
-- gets, try / catch / finally and call traces (spec/10 "Errors", "Call traces"). A part of lib/rt/dshcore.lua, which
-- loads it at once, where this code was (part("dflow", I)), at both levels; I holds the locals of dshcore.lua it uses.
-- Returns nothing: it is the last part of dshcore.lua.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable = type, select, tostring, getmetatable, setmetatable
local rawequal, rawget, concat, mtype, fmt = rawequal, rawget, table.concat, math.type, string.format
local host, where, control, iter, spec, D, OBJ, SM = I.host, I.where, I.control, I.iter, I.spec, I.D, I.OBJ, I.SM
local BOX, LIST, MAP, RANGE, THROWN, STREAMCLOSE = I.BOX, I.LIST, I.MAP, I.RANGE, I.THROWN, I.STREAMCLOSE
local fail, isnum, israt, kind, numstr, str, todouble, cend = I.fail, I.isnum, I.israt, I.kind, I.numstr, I.str, I.todouble, I.cend
local newlist, newmap, put, tolist, rb, rsteps, regclass, tojson = I.newlist, I.newmap, I.put, I.tolist, I.rb, I.rsteps, I.regclass, I.tojson
-- loops -----------------------------------------------------------------------------
-- stdin: the script's standard input, through the host (M.hoststdin("line") -> the next line without its end, or nil;
-- ("all") -> the rest); for (line in stdin) reads as the lines come (design note item 7)
local STDIN = {__name = "stdin"}
local SIN = setmetatable({}, STDIN)
M.hoststdin = function() fail("stdin is not available here") end
local function stdintext()
  local t = M.hoststdin("all")
  local n = #t
  while n > 0 and t:byte(n) == 10 do
    n = n - 1
    if t:byte(n) == 13 then n = n - 1 end
  end
  return t:sub(1, n)
end
-- readText, readLines and lineSequence as a File's, so one function reads a File or stdin
do
  local function stdinlines()
    local o = newlist()
    while true do
      local l = M.hoststdin("line")
      if l == nil then return o end
      o.n = o.n + 1
      o[o.n] = l
    end
  end
  local function stdinseq()
    local S = M.ext("dseq")
    return S.seq(
      S.source(function()
        local l = M.hoststdin("line")
        if l == nil then return nil end
        return true, l
      end)
    )
  end
  -- readText() and readBytes() are exact, as a File's; text() drops the final line ends, as $(cat) does
  M.register(STDIN, {
    name = "stdin",
    m = {
      text = function() return stdintext() end,
      readText = function() return M.hoststdin("all") end,
      readBytes = function() return M.ext("dbytes").new(M.hoststdin("all")) end,
      lines = stdinlines,
      readLines = stdinlines,
      lineSequence = stdinseq,
      readLine = function() return M.hoststdin("line1") end,
      isTty = function() return M.hoststdin("tty", 0) end
    },
    arity = {
      text = 0, readText = 0, readBytes = 0, lines = 0, readLines = 0, lineSequence = 0, readLine = 0, isTty = 0
    },
    str = function() return "stdin" end
  })
end
D.stdin = SIN
-- stdout and stderr: the script's output streams, as objects only to ask isTty() beside stdin.isTty();
-- writing stays println/eprintln
for fd, name in ipairs({"stdout", "stderr"}) do
  local mt = {__name = name}
  M.register(mt, {
    name = name,
    m = {isTty = function() return M.hoststdin("tty", fd) end},
    arity = {isTty = 0},
    str = function() return name end
  })
  D[name] = setmetatable({}, mt)
end
function D.each(x, ...)
  local m = getmetatable(x)
  if m == STDIN then
    local i = 0
    return function()
      local l = M.hoststdin("line")
      if l == nil then return nil end
      i = i + 1
      return i, l
    end
  end
  local it = m ~= nil and iter and iter(x, m)
  if it then return it(x) end
  -- a sql cursor
  -- a Sequence
  local so = m ~= nil and spec(x, m)
  if so and so.each then return so.each(x) end
  if type(x) == "function" then
    -- an iterator and its closing value (run { }.stream()): break ends the command
    local close = select(3, ...) or STREAMCLOSE[x]
    return function()
      local v = x()
      if v ~= nil then return true, v end
    end, nil, nil, close
  end
  if m == LIST then
    local i, n, removals = 0, x.n, x.removals
    if x.dup ~= nil then fail(M.dupcol(x.dup, "a for loop over the rows")) end
    return function()
      if x.removals ~= removals or x.n ~= n then
        fail(
          ("the %s changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: %s"):format(
            "list",
            "for (x in l.toList())"
          )
        )
      end
      i = i + 1
      if i <= x.n then return i, x[i] end
    end
  end
  if m == RANGE then
    local a, z, s = rb(x)
    local q = rsteps(a, z, s)
    -- e: the last (i + s past it could wrap)
    local i, k, e = nil, 0, q and a + q * s
    return function()
      if not q or i == e then return nil end
      if i == nil then
        i = a
      else
        i = i + s
      end
      k = k + 1
      return k, i
    end
  end
  if m == MAP then
    local i, n, removals = 0, #x.k, x.removals
    return function()
      if x.removals ~= removals or #x.k ~= n then
        fail(
          ("the %s changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: %s"):format(
            "map",
            "for (k in m.keys)"
          )
        )
      end
      i = i + 1
      local k = x.k[i]
      if i <= #x.k then return i, M.entry(k, x.v[k]) end
    end
  end
  if type(x) == "string" then
    local i, p, z = 0, 1, #x
    return function()
      if p > z then return nil end
      i = i + 1
      local e = cend(x, p)
      local c = x:sub(p, e)
      p = e + 1
      return i, c
    end
  end
  if type(x) == "function" then
    local i = 0
    return function()
      local v = x()
      if v == nil then return nil end
      i = i + 1
      return i, v
    end
  end
  fail("a for loop needs a list, map, range, string or a stream of lines (stdin.lines(), run { … }.stream()), not " .. kind(x))
end
local function eachn(n)
  return function(x)
    local m = getmetatable(x)
    if m == MAP and n == 2 then
      local i, z, removals = 0, #x.k, x.removals
      return function()
        if x.removals ~= removals or #x.k ~= z then
          fail(
            ("the %s changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: %s"):format(
              "map",
              "for (k in m.keys)"
            )
          )
        end
        i = i + 1
        local k = x.k[i]
        if i <= #x.k then return i, k, x.v[k] end
      end
    end
    local it, _, _, close = D.each(x)
    return function()
      local i, v = it()
      if i == nil then return nil end
      return i, M.parts(n, v, "a for loop with " .. n .. " names")
    end, nil, nil, close
  end
end
-- for ((a, b, …) in x): any number of names
do
  local made = {}
  function D.eachn(n, x)
    local f = made[n]
    if not f then
      f = eachn(n)
      made[n] = f
    end
    return f(x)
  end
end

-- to and from the sh library ------------------------------------------------------------
local function lua(x, depth)
  local m = getmetatable(x)
  if m == LIST then
    local o = {}
    for i = 1, x.n do
      if x[i] == nil then fail("element " .. (i - 1) .. " of a list for a command is null") end
      o[i] = (depth or 0) < 4 and lua(x[i], (depth or 0) + 1) or x[i]
    end
    return o
  end
  if m == MAP then
    local o = {}
    for _, k in ipairs(x.k) do o[k] = lua(x.v[k], (depth or 0) + 1) end
    return o
  end
  if m == RANGE then return lua(tolist(x)) end
  if israt(x) then return todouble(x) end
  -- seconds and the like: the sh library knows Lua's numbers (a box too)
  -- Bytes: its text, exactly (.input(b))
  local s = m ~= nil and OBJ[m]
  if s and s.text then return s.text(x) end
  return x
end
D.lua = lua
-- a number as text for another program (a command word, an awk variable): a rational needs a decimal form
-- NaN and Infinity are no command word, sleep or wait
function M.nonfinite(x) return type(x) == "number" and (x ~= x or x == math.huge or x == -math.huge) end
function M.finitesecs(s, what)
  if M.nonfinite(s) then fail(what .. " needs seconds (a finite number 0 or more), not " .. str(s)) end
  return s
end
local function argtext(x, what)
  if M.nonfinite(x) then
    fail(str(x) .. " is not " .. (what or "a command argument")
      .. ": a Double that is NaN or infinite has no value to give; check it first")
  end
  if israt(x) then
    fail(numstr(x) .. " has a fraction part, so it is not " .. (what or "a command argument")
      .. " (an exact number, as '/' gives, is not turned into a decimal quietly): for a decimal write x.toDouble() (sleep ${d.toDouble()}) or \"%.2f\".format(x); for an integer a.floorDiv(b) or x.roundToInt()")
  end
  return str(x)
end
M.argtext = argtext
-- a value for the sh library where text is meant (.input, .env, .cwd): numbers as dsh shows them, a fraction refused
function D.textnums(x) return M.textnums(x) end
function M.textnums(x)
  if isnum(x) then return argtext(x) end
  local m = getmetatable(x)
  if m == LIST then
    local o = newlist(x.n)
    for i = 1, x.n do
      local v = x[i]
      o[i] = isnum(v) and argtext(v) or v
    end
    return o
  end
  if m == MAP then
    -- a record too: .env(Vars(…)) is a map to the sh library
    local o = newmap()
    for _, k in ipairs(x.k) do
      local v = x.v[k]
      put(o, k, isnum(v) and argtext(v) or v)
    end
    return o
  end
  return x
end
-- an awk variable: a number awk can read (a fraction with a finite decimal form)
function M.awktext(x)
  if israt(x) and not M.finite(x) then
    fail(numstr(x) .. " has no decimal form for awk; round it: x.decimal(n), or x.toDouble()")
  end
  return str(x)
end
-- a value as command arguments: numbers and Booleans as dsh shows them, a list one argument per element
function D.arg(x)
  local t = type(x)
  if t == "number" or t == "boolean" or getmetatable(x) == BOX then return argtext(x) end
  local m = getmetatable(x)
  if m == LIST or m == RANGE then
    local l = tolist(x)
    local o = {}
    for i = 1, l.n do
      local v = l[i]
      local tv = type(v)
      if getmetatable(v) == BOX then argtext(v) end
      if v == nil or tv == "table" then
        fail("element " .. (i - 1) .. " of a list for a command is " .. kind(v) .. (v == nil and "" or "; give strings"))
      end
      o[i] = (tv == "number" or tv == "boolean") and argtext(v) or v
    end
    return o
  end
  if m == MAP then fail("a map is not a command argument; give a string or a list") end
  local s = m ~= nil and OBJ[m]
  if s and s.noarg then fail(s.noarg) end
  return lua(x)
end
-- a named value of sh(name = x) { }: one word (lib/dsh/sh.lua), so a list or null is an error naming the way
function D.shone(n, x)
  if x == nil then
    fail("sh(" .. n .. " = …): the value is null; a sh variable is one word, so give text (" .. n .. " = x ?: \"\")")
  end
  local m = getmetatable(x)
  if m == LIST or m == RANGE then
    fail("sh(" .. n
      .. " = …): a list is not one word; give its elements in order, sh(xs) { … \"$@\" … }, or join them: " .. n
      .. " = xs.joinToString(\" \")")
  end
  return D.arg(x)
end
-- sh(a, b, n = x) { }: the values come worked out in the order written, the k named ones last; sh takes them first
function D.shfront(k, ...)
  local n = select("#", ...)
  local t, o = {...}, {}
  for i = 1, k do o[i] = t[n - k + i] end
  for i = 1, n - k do o[k + i] = t[i] end
  return table.unpack(o, 1, n)
end
function D.collect(it)
  local o = newlist()
  for v in it do
    o.n = o.n + 1
    o[o.n] = v
  end
  return o
end
-- a json { } number with a point or an exponent: the exact number, as parseJson reads it
-- a number of a json { } block: exact, or the error parseJson gives (it was null)
function D.jn(t)
  local v, why = M.jnum(t)
  if v == nil then fail(why) end
  return v
end

-- Lua's own runtime errors in dsh words: a name called that holds no function, a stack overflow.
-- file: the script, for a message whose place is in the runtime. Text that is not Lua's comes back as it is.
local LUATYPE = {
  ["nil"] = "null", number = "a number", string = "a string", boolean = "a Boolean", table = "an object",
  ["function"] = "a function", userdata = "an object", list = "a list", map = "a map or a data class value",
  range = "a range", thrown = "a thrown value"
}
local function luaerr(e, file)
  if type(e) ~= "string" then return e end
  local pre, body = e:match("^(.-:%d+: )(.*)$")
  if not pre then pre, body = "", e end
  if body:find("^stack overflow") or body:find("^C stack overflow") then
    if pre == "" or pre:find("/lib/rt/", 1, true) or pre:find("^dialectsh%a*:") or pre:find("^%.%.%.") then
      pre = file and file .. ": " or ""
    end
    return pre .. "too many nested calls (stack overflow); does a function call itself without end?"
  end
  local t, n = body:match("^attempt to call a (%a+) value %(%a+ '([^']*)'%)$")
  if n then n = n:gsub("^__p%d+_", ""):gsub("^__v_", ""):gsub("^__s%.", "") end
  -- the compiler's Lua names (keywords, shadowing parameters, session)
  if t then return pre .. "'" .. n .. "' is " .. (LUATYPE[t] or "a " .. t) .. ", not a function" end
  t = body:match("^attempt to call a (%a+) value$")
  if t then return pre .. (LUATYPE[t] or "a " .. t) .. " is not a function" end
  return e
end
M.luaerr = luaerr
-- what catch (e) gets: a thrown value, a command failure, or the text of any other error; never a runtime table
-- a runtime error as the catch sees it (spec/10 "Errors"): Error(message, file, line, kind); its text is "file:line:
-- message"
regclass("error", "")
local function errval(text, k)
  local f, l, msg = text:match("^(.-):(%d+): (.*)$")
  local o = newmap()
  put(o, "message", msg or text)
  put(o, "file", f)
  put(o, "line", l and math.tointeger(tonumber(l)))
  put(o, "kind", k or "error")
  o.cls, o.cid = "Error", "error"
  return o
end
M.errval = errval
-- for lib/pure/dnet.lua (json = x, r.json())
M.tojson = function(v) return tojson(v) end
M.parsejson = function(s) return SM.parseJson(s) end
local function caught(e)
  local m = getmetatable(e)
  if m == THROWN then return e.value end
  local t = type(e)
  if t == "string" then
    local s, l = where()
    return errval(luaerr(M.unclip(e, s), s and l and s .. ":" .. l))
  end
  if t == "number" or t == "boolean" or m == BOX or (m ~= nil and spec(e, m)) then return e end
  if t == "table" then
    for _, k in ipairs{"m", "msg", "message"} do
      local v = rawget(e, k)
      if type(v) == "string" then return v end
    end
  end
  return "error"
end
M.caught = caught
-- try { } catch (e) { } finally { }: pcall_ lets control (signals, exit) through
-- a stack overflow is raised wherever the stack ran out, often in the runtime: while the stack is still there, name the
-- script's line (a message handler of xpcall)
-- Lua's own message names a long source as "...tail" (LUA_IDSIZE): the script's whole name s comes back, the line kept
function M.unclip(e, s)
  if type(e) ~= "string" or not s then return e end
  local t, rest = e:match("^%.%.%.(.-)(:%d+: .*)$")
  if t and #t > 0 and #s > #t and s:sub(-#t) == t then return s .. rest end
  return e
end
local function placed(e)
  if type(e) == "string" and e:find("stack overflow", 1, true) then
    local s, l = where()
    e = M.unclip(e, s)
    if s and l and not e:find("^" .. s:gsub("%p", "%%%0") .. ":%d+: ") then
      e = s .. ":" .. l .. ": stack overflow"
    end
  end
  return e
end
M.placed = placed
-- call traces (spec/10 "Call traces"): an error on its way out is traced where it was raised, by the host (host.trace:
-- level 2 reads this state's frames, level 3 the C side reads the script's state). A try that lets the error through
-- (finally only, or no catch of its kind) traces it in its handler, as the frames are gone once it is raised again,
-- unless a try around it will take it; M.pendtr is the error traced last, so the raise again, seen by an outer handler,
-- keeps the first trace. A catch that takes the error forgets it
function M.traced(e)
  if host.trace == nil or control(e) then return end
  if M.pendtr ~= nil and rawequal(M.pendtr, e) then return end
  M.pendtr = e
  -- flags: 1 while the script's end runs its tasks (the top level's line there is not the script's), 2 when e is a
  -- task's failure nobody awaited (no stack of its own)
  local fl = M.infinish and 1 or 0
  -- in a task's own code (a try that lets the error through, a runtime block) the trace is the task's part: its
  -- frames are gone once the error goes on, so the host gives them back (flag 4) and they stay with the task (f.trs,
  -- for the error f.tre), where an await of it finds them
  local cur = M.SCHED and M.SCHED.current()
  if cur then fl = fl | 4 end
  local f, a = M.taskof, nil
  if f ~= nil and rawequal(M.taskerr, e) then
    -- the tasks e came through (M.taskerr), innermost first: the stack each failed on (dsched f.eco) and its line
    -- (below
    -- 0 when its failure ended the task that started it: f.lost); a task whose own part was kept starts there (its part
    -- has the tasks before it)
    local l = {}
    while f and #l < 64 do
      table.insert(l, 1, f)
      if f.trs and rawequal(f.tre, f.val) then break end
      f = f.from
    end
    a = {}
    for _, g in ipairs(l) do
      a[#a + 1] = g.trs and rawequal(g.tre, g.val) and g.trs or g.eco or false
      a[#a + 1] = g.lost and -(g.line or 0) or g.line or 0
    end
    if M.tasknever then fl = fl | 2 end
  end
  local ok, snap
  if a then
    ok, snap = pcall(host.trace, e, fl, table.unpack(a))
  else
    ok, snap = pcall(host.trace, e, fl)
  end
  if cur then cur.trs, cur.tre = ok and snap or nil, e end
end
-- a catch took the error: the trace and the task it came from are forgotten
function M.untrace()
  M.pendtr = nil
  if M.taskof ~= nil then M.taskerr, M.taskof, M.tasknever = nil, nil, nil end
end
-- the try bodies running, per coroutine, innermost last: true (a catch takes every error), the catches' test by kind
-- (takes), or false (finally only). An error one of them takes needs no trace: tracing it would cost each caught error
M.TS = setmetatable({}, {__mode = "k"})
function M.escapes(e)
  local st = M.TS[coroutine.running()]
  if st then
    for i = #st, 1, -1 do
      local t = st[i]
      if t == true then return false end
      if t then
        local ok, ce = pcall(caught, e)
        if ok then
          local ok2, y = pcall(t, ce)
          if ok2 and y then return false end
        end
      end
    end
  end
  return true
end
function M.placedt(e)
  e = placed(e)
  if M.escapes(e) then M.traced(e) end
  return e
end
-- as pcall, for a runtime block that runs the script's code, cleans up and raises its error again (db.use { },
-- useWriter { }, a task's body …): the error keeps the trace of where it was raised
function M.tpcall(f, ...) return xpcall(f, M.placedt, ...) end
-- exit and signals (control) go through catch at once, at both levels (spec/10). finally runs on them, in the main body
-- as in an async task, and on a task's cancellation (spec/16 §8.3); the main body's
-- finally blocks share the onExit budget (M.unwinding). At level 3 none runs on a signal (M.NOSIGFINALLY: the bridge is
-- closed)
function M.runsfinally(e)
  if type(e) ~= "table" then return M.exitreq == true end
  if e.k == "cancel" then return true end
  if e.k == "exit" or e.k == "sig" and not M.NOSIGFINALLY then
    if M.unwinding then M.unwinding() end
    return true
  end
  return false
end
-- the cancellation of another task, met by awaiting it, is catchable (as kotlinx's CancellationException): the catch
-- gets an Error of kind "cancelled"; the caller's own cancellation never is
function M.foreign(e)
  if type(e) == "table" and e.k == "cancel" and e.foreign then
    local f = M.SCHED and M.SCHED.current()
    return not (f and f.cancelreq)
  end
end
-- a finally that runs on the way out of exit() or a signal: its own failure is told (as an onExit block's is) and the
-- exit goes on; a second signal takes over
M.hostewrite = function() end
-- exit() inside such a finally does not start a new exit: the first status wins
function M.finctl(finally, orig)
  local cs = M.cleanstate
  if cs then cs.n = cs.n + 1 end
  local ok, e = xpcall(finally, placed)
  if cs then cs.n = math.max(0, cs.n - 1) end
  if ok then return end
  if control(e) then
    if type(e) == "table" and e.k == "exit" and type(orig) == "table" and (orig.k == "exit" or orig.k == "sig") then
      return
    end
    error(e, 0)
  end
  local okm, t = pcall(tostring, luaerr(e))
  M.hostewrite("finally: " .. (okm and t or "error") .. "\n")
end
-- a finally run while an error goes on: an error of its own is traced afresh, even the same text (M.pendtr is set
-- aside, and back when the finally ends well); so is a task's kept part (f.trs, f.tre), which an error of the finally
-- with the same text would otherwise take as its own at the await
local function finerr(finally)
  local p, cur = M.pendtr, M.SCHED and M.SCHED.current()
  local trs, tre
  if cur then
    trs, tre = cur.trs, cur.tre
    cur.trs, cur.tre = nil, nil
  end
  M.pendtr = nil
  finally()
  M.pendtr = p
  if cur then cur.trs, cur.tre = trs, tre end
end
function M.try(_)
  local running, TS, placedt = coroutine.running, M.TS, M.placedt
  return function(body, catch, finally, takes)
    -- takes(e): one of the catch clauses (by kind) takes it
    -- e, v: a tag of return/break/continue from the body and the value. While the body runs this try is on M.TS
    local co = running()
    local st = TS[co]
    if not st then
      st = {}
      TS[co] = st
    end
    local n = #st + 1
    st[n] = catch and (takes or true) or false
    local ok, e, v = xpcall(body, placedt)
    st[n] = nil
    if ok then
      if finally then finally() end
      return e, v
    end
    if catch and M.foreign(e) then
      local r = errval(e.msg, "cancelled")
      r.cls = "Cancelled"
      if takes and not takes(r) then
        if finally then finerr(finally) end
        error(e, 0)
      end
      M.untrace()
      local ok2, e2, v2 = xpcall(catch, M.placedt, r)
      if not ok2 and control(e2) then
        if finally and M.runsfinally(e2) then M.finctl(finally, e2) end
        error(e2, 0)
      end
      if finally then finerr(finally) end
      if not ok2 then error(e2, 0) end
      return e2, v2
    end
    if control(e) then
      if finally and M.runsfinally(e) then M.finctl(finally, e) end
      error(e, 0)
    end
    -- may be false or null: a thrown value is caught whatever it is
    local ce = catch and caught(e)
    if not catch or (takes and not takes(ce)) then
      if finally then finerr(finally) end
      error(e, 0)
    end
    M.untrace()
    local ok2, e2, v2 = xpcall(catch, M.placedt, ce)
    if not ok2 and control(e2) then
      if finally and M.runsfinally(e2) then M.finctl(finally, e2) end
      error(e2, 0)
    end
    if finally then finerr(finally) end
    if not ok2 then error(e2, 0) end
    return e2, v2
  end
end
end
