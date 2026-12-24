-- SPDX-License-Identifier: MIT
-- The collector takes cursors away while SQLite works for their connection: in the question before a journal is removed
-- (the commit itself), in a callback, and right after a call whose connection nobody holds. What was written stays, and
-- the connection commits on.
local q = require("dsql")
local real = R.need("sqlitefile").hook()
local function collect() collectgarbage() collectgarbage() end
local asked = 0
q.hook(function(...) asked = asked + 1 collect() return real(...) end)
local dir = os.tmpname()
local function clean(path) for _, s in ipairs{"", "-journal", "-wal"} do os.remove(path .. s) end end
local function order(a, b) return a < b and -1 or a > b and 1 or 0 end
local function open(path) return assert(q.open(path, "rwc", 0, -1)) end
local function rows(h) local _, r = h:exec("select count(*), count(distinct a) from t", {}, 0) return r[1][1], r[1][2] end
-- a statement whose first row is read, and its cursor forgotten
local alive = setmetatable({}, {__mode = "k"})
local function drop(h, a, b)
  local _, cur = h:iter("insert into t values (" .. a .. "), (" .. b .. ") returning a", {}, 0)
  cur:step()
  alive[cur] = true
end
local function left() local n = 0 for _ in pairs(alive) do n = n + 1 end return n end

for _, mode in ipairs{"delete", "truncate", "wal", "memory"} do
  for _, collation in ipairs{true, false} do
    local path = mode == "memory" and ":memory:" or dir
    clean(dir)
    local h = open(path)
    if mode ~= "memory" then h:exec("pragma locking_mode = exclusive; pragma journal_mode = " .. mode, {}, 0) end
    h:exec("create table t(a)", {}, 0)
    if mode ~= "memory" then h:close() h = open(path) end
    if collation then h:collation("k", order) end
    collectgarbage("stop")
    for i = 1, 5 do
      drop(h, 10 * i, 10 * i + 1)
      local ok, e = h:exec("insert into t values (" .. 10 * i + 2 .. ")", {}, 0)
      if not ok then print(e) end
    end
    collectgarbage("restart")
    collect()
    print(mode, collation, "cursors left", left(), "in a transaction", h:intx(), rows(h))
    h:close()
    if mode ~= "memory" then h = open(path) print("", "in the file", rows(h)) h:close() end
  end
end

-- in a callback: the statement that runs is another one, and fails; what the collected cursor wrote is kept
for _, sql in ipairs{"select f(1)", "select a from t order by a || '' collate k", "insert into t select 99 from t order by a || '' collate k"} do
  clean(dir)
  local h = open(dir)
  h:exec("create table t(a); insert into t values (1), (2), (3)", {}, 0)
  h:collation("k", function() collect() error({}, 0) end)
  h:func("f", 1, function() collect() error({}, 0) end)
  collectgarbage("stop")
  drop(h, 10, 11)
  print(pcall(h.exec, h, sql, {}, 0) and "no error" or "failed", "cursors left", left(), rows(h))
  collectgarbage("restart")
  h:close()
  h = open(dir)
  print("", "in the file", rows(h))
  h:close()
end

-- a connection and a cursor that only the running call holds
clean(dir)
for i = 1, 5 do
  open(dir):exec("create table if not exists t(a); insert into t values (" .. i .. ")", {}, 0)
  local _, cur = open(dir):iter("insert into t values (" .. 10 * i .. ") returning a", {}, 0)
  cur:step()
  cur = nil
  collect()
end
local h = open(dir)
print("dropped connections", rows(h))
h:close()
clean(dir)
print("asked", asked > 0)
