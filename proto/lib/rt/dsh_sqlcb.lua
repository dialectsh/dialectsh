-- SPDX-License-Identifier: MIT
-- rt/dsh_sqlcb.lua: a database's callbacks in dsh scripts (spec/16 §6.7 "Callbacks"): db.function, db.aggregate,
-- db.window, db.collation, db.authorizer, db.progress, db.trace and db.backup, over the native handle's methods
-- (core/mod_sqlite_cb.c). Loaded by lib/rt/dsh.lua, which hands it the database's method table. MIT
-- SQL values reach a block as dsh values: INTEGER an Int, REAL the number of its shortest decimal text (as a row's
-- cell), TEXT text, BLOB Bytes, NULL null. A block gives back null, a Boolean, a number, text or Bytes.
local type, select, getmetatable, mtype = type, select, getmetatable, math.type
return function(M, DBM, DB, arity)
  local fail, kind = M.fail, M.kind
  local BYTES
  local function bytes()
    BYTES = BYTES or M.ext("dbytes")
    return BYTES
  end
  local function isbytes(v)
    local s = getmetatable(v) ~= nil and M.objects[getmetatable(v)]
    return s and s.name == "Bytes"
  end
  local function real(v)
    if v ~= v or v == math.huge or v == -math.huge then return v end
    return M.parse(M.numstr(v)) or v
  end
  -- the arguments as dsh values: ty has a letter for each (core/mod_sqlite_cb.c types)
  local function invals(ty, ...)
    local n = select("#", ...)
    local a = table.pack(...)
    for i = 1, n do
      local c = ty:sub(i, i)
      if c == "b" then a[i] = bytes().new(a[i])
      elseif c == "f" then a[i] = real(a[i]) end
    end
    return table.unpack(a, 1, n)
  end
  local function outval(what, v)
    local t = type(v)
    if v == nil or t == "boolean" or t == "string" then return v end
    if t == "number" then
      if v ~= v then fail(what .. " gave NaN, which SQLite stores as NULL; give null for no value") end
      return v
    end
    if M.israt(v) then
      if not M.finite(v) then fail(what .. " gave the fraction " .. M.numstr(v) .. ", which has no decimal form; give x.toDouble()") end
      return M.todouble(v)
    end
    if isbytes(v) then return v.s, "b" end
    fail(what .. " gave " .. kind(v) .. "; it gives text, a number, a Boolean, Bytes or null")
  end
  local function h(d)
    if getmetatable(d) ~= DB then fail("not a database") end
    if not d.h then fail("the database is closed") end
    return d.h
  end
  local function name(n, what)
    if type(n) ~= "string" then fail(what .. " needs a name (text), not " .. kind(n)) end
    return n
  end
  local function count(n, what)
    if mtype(n) ~= "integer" or n < -1 or n > 127 then fail(what .. ": the number of arguments is -1 (any) to 127, not " .. M.str(n)) end
    return n
  end
  local function block(f, what)
    if type(f) ~= "function" then fail(what .. " takes a block, not " .. kind(f)) end
    return f
  end
  local function ok(what, r, e)
    if not r then fail(what .. ": " .. tostring(e)) end
  end

  -- db.function(name, nargs[, deterministic]) { a, b -> … }; db.function(name, nargs, null) removes it
  DBM["function"] = function(d, n, k, a, b)
    local what = "db.function"
    local det, f = false, a
    if b ~= nil then det, f = a, b end
    name(n, what) count(k, what)
    if det ~= true and det ~= false then fail(what .. ": deterministic is true or false, not " .. kind(det)) end
    if f == nil then ok(what, h(d):func(n, k, nil)) return end
    block(f, what)
    local function call(ty, ...) return outval(what .. " " .. n, f(invals(ty, ...))) end
    ok(what, h(d):func(n, k, call, det, true))
  end
  -- a fold: init, step { acc, x… -> acc }, then final { acc -> value } (none: acc itself). The state is per group;
  -- final runs for an empty group too, with init
  local function fold(d, what, n, k, init, step, inverse, final)
    name(n, what) count(k, what)
    if step == nil then ok(what, h(d):aggregate(n, k, nil)) return end
    block(step, what)
    if final ~= nil then block(final, what) end
    if inverse ~= nil then block(inverse, what) end
    local function st(s, ty, ...) if s == nil then s = {init} end s[1] = step(s[1], invals(ty, ...)) return s end
    local function inv(s, ty, ...) s[1] = inverse(s[1], invals(ty, ...)) return s end
    local function fin(s)
      local v = s == nil and init or s[1]
      if final ~= nil then v = final(v) end
      return outval(what .. " " .. n, v)
    end
    if inverse == nil then ok(what, h(d):aggregate(n, k, st, fin, nil, nil, false, true)) return end
    ok(what, h(d):aggregate(n, k, st, fin, fin, inv, false, true))
  end
  -- db.aggregate(name, nargs, init, step[, final]): the trailing block is the last of them
  function DBM.aggregate(d, n, k, init, step, final)
    fold(d, "db.aggregate", n, k, init, step, nil, final)
  end
  -- db.window(name, nargs, init, step, inverse[, final]): an aggregate that a window frame can also take rows out of;
  -- final gives the value of the frame as it is, so it must not change the state
  function DBM.window(d, n, k, init, step, inverse, final)
    if step ~= nil and inverse == nil then fail("db.window needs step and inverse blocks (db.aggregate has no inverse)") end
    fold(d, "db.window", n, k, init, step, inverse, final)
  end
  -- db.collation(name) { a, b -> Int }: below 0, 0 or above 0 as a sorts before, with or after b
  function DBM.collation(d, n, f)
    local what = "db.collation"
    name(n, what)
    if f == nil then ok(what, h(d):collation(n, nil)) return end
    block(f, what)
    local function cmp(a, b)
      local r = f(a, b)
      if mtype(r) ~= "integer" and not (type(r) == "number" and r == r) then fail(what .. " " .. n .. " gave " .. kind(r) .. "; it gives an Int") end
      return r
    end
    ok(what, h(d):collation(n, cmp))
  end
  -- the authorizer's action codes (sqlite3.h) by name
  local ACTIONS = {"createIndex", "createTable", "createTempIndex", "createTempTable", "createTempTrigger",
    "createTempView", "createTrigger", "createView", "delete", "dropIndex", "dropTable", "dropTempIndex",
    "dropTempTable", "dropTempTrigger", "dropTempView", "dropTrigger", "dropView", "insert", "pragma", "read",
    "select", "transaction", "update", "attach", "detach", "alterTable", "reindex", "analyze", "createVtable",
    "dropVtable", "function", "savepoint", "recursive"}
  -- db.authorizer { action, a, b, database, trigger -> true | false | "ignore" }: after the built-in checks
  function DBM.authorizer(d, f)
    local what = "db.authorizer"
    if f == nil then h(d):authorizer(nil) return end
    block(f, what)
    local function auth(op, a, b, c, e)
      local r = f(ACTIONS[op] or op, a, b, c, e)
      if r == true then return 0 elseif r == false then return 1 elseif r == "ignore" then return 2 end
      fail(what .. " gave " .. M.str(r) .. "; it gives true (allow), false (deny) or \"ignore\"")
    end
    h(d):authorizer(auth)
  end
  -- db.progress(steps) { -> Boolean }: about every steps steps of a statement; true interrupts it
  function DBM.progress(d, n, f)
    local what = "db.progress"
    if mtype(n) ~= "integer" then fail(what .. " needs a number of steps (an Int), not " .. kind(n)) end
    if f == nil or n < 1 then h(d):progress(0) return end
    block(f, what)
    h(d):progress(n, function() return f() == true end)
  end
  -- db.trace { sql -> }: each statement as it starts, its parameters written in
  function DBM.trace(d, f)
    if f == nil then h(d):trace(nil) return end
    block(f, "db.trace")
    h(d):trace(function(s, e) f(e or s) end)
  end
  -- db.backup(target[, pages]) { remaining, total -> }: the whole database copied over target's
  function DBM.backup(d, t, p, f)
    local what = "db.backup"
    if f == nil and type(p) == "function" then p, f = nil, p end
    if getmetatable(t) ~= DB then fail(what .. " needs a target database, not " .. kind(t)) end
    if p ~= nil and mtype(p) ~= "integer" then fail(what .. ": pages is an Int, not " .. kind(p)) end
    if f ~= nil then block(f, what) end
    local prog = f and function(_, rem, tot) f(rem, tot) end
    ok(what, h(d):backup(h(t), p or -1, prog))
  end
  arity["function"], arity.aggregate, arity.window, arity.collation = 4, 5, 6, 2
  arity.authorizer, arity.progress, arity.trace, arity.backup = 1, 2, 1, 3
end
