-- SPDX-License-Identifier: MIT
-- tasks and watching for dsh scripts: task(name, [opts], body), watch(patterns) { changed -> }. MIT
-- A script that defines tasks runs them when its body has ended (__d.finish, emitted on its last line): the tasks
-- named in its arguments, else "default", else it lists them. Each task runs at most once, after its deps; it is
-- skipped when it has outputs and inputs and every output is newer than every input (make's rule, by mtime).
-- opts: [deps: [names], inputs: [files or globs], outputs: [files], desc: text]
-- The make frontend (lib/fe_make.lua, lib/rt/make.lua) puts its rules here too: o.add, o.resolver.
local vp = vp
local M = {}
function M.new(d, E, DM, S)
  local fail, str = DM.fail, DM.str
  local tasks, order, state = {}, {}, {}
  local o = {}
  local function strings(x, what)
    if x == nil then return {} end
    if type(x) == "string" then return {x} end
    if not DM.islist(x) then fail("task: " .. what .. " is a list of strings, not " .. DM.kind(x)) end
    local t = {} for i = 1, x.n do if type(x[i]) ~= "string" then fail("task: " .. what .. " holds " .. DM.kind(x[i])) end t[i] = x[i] end return t end
  -- a dsh pattern is glob()'s, so ** works; make's prerequisites keep sh's globbing
  local function matches(p, dsh) if not dsh then return E.sh.glob(p) end local g, t = d.glob(p), {} for i = 1, g.n do t[i] = g[i] end return t end
  local function files(l, dsh) local t = {}
    for _, p in ipairs(l) do
      if p:find("[*?[]") then
        local g = matches(p, dsh)
        for _, f in ipairs(g) do
          t[#t + 1] = f
        end
      else
        t[#t + 1] = p
      end
    end
    return t
  end
  -- a file's facts: under a look policy asked as File.stat asks (lib/rt/dsh_file.lua); a denial is an error, not a missing file
  local function stat(f)
    if not (DM.hostfs and R.eventmode("look") ~= "allow") then return vp.stat(f) end
    local st, w, m = DM.hostfs("lookstat", f) if not st and w == "policy" then fail(m) end return st end
  local function mtime(f) local st = stat(f) return st and (st.mtns or st.mtime) end
  -- add a task record {name, body, deps, inputs, outputs, desc, quiet}; other frontends (make) use this directly
  function o.add(t)
    -- A deferred make rule already has a place in the task list.
    local prev = tasks[t.name]
    if prev and not (prev.resolve and t.mk) then fail("task " .. t.name .. " is defined twice") end
    t.deps, t.inputs, t.outputs = t.deps or {}, t.inputs or {}, t.outputs or {}
    tasks[t.name] = t
    if not prev then order[#order + 1] = t.name end end
  function o.has(name) return tasks[name] ~= nil end
  function o.task(name) return tasks[name] end
  -- make's -k: a failed task (or one whose deps failed) is marked and the others go on; o.failed(name) tells
  o.keep = false
  function o.failed(name) return state[name] == "failed" end
  -- failed because a dep failed (not its own body)
  local depfail = {}
  function o.depfailed(name) return depfail[name] == true end
  -- forget the tasks that failed or were cut short (make: what an optional makefile needed may be asked for again)
  function o.forget(keep)
    for n, s in pairs(state) do
      if s ~= "done" and not (keep and keep[n]) then
        state[n] = nil depfail[n] = nil
        if tasks[n] then
          tasks[n].via = nil
        end
      end
    end
  end
  -- oncycle(name, from): a cycle is dropped (make warns and goes on) instead of failing
  o.oncycle = nil
  local dropped = {}
  o.running = 0                                   -- task bodies running now (onExit is refused inside one)
  o.resolver = nil                                -- resolver(name): may add a task for a name nobody defined (make's pattern rules)
  -- runpar, for ninja: order(a, b) sorts the tasks (the first ready one starts first); halt() true: no new task starts
  o.order, o.halt = nil, nil
  function o.define(name, opts, body)
    if type(opts) == "function" and body == nil then opts, body = nil, opts end
    if type(name) ~= "string" or not name:find("^[^%s%z]+$") then fail("task needs a name without blanks, not " .. str(name)) end
    local deps0 = opts ~= nil and DM.ismap(opts) and opts.i.deps ~= nil and opts.v.deps
    if body == nil and deps0 and #strings(deps0, "deps") > 0 then body = function() end end   -- an aggregate task: its deps only
    if type(body) ~= "function" then fail("task " .. name .. " needs a body: task(\"" .. name .. "\") { … }") end
    if tasks[name] then fail("task " .. name .. " is defined twice") end
    if opts ~= nil and not DM.ismap(opts) then
      fail("task " .. name .. ": options are named: task(\"" .. name .. "\", deps = […], inputs = […], outputs = […]) { … }")
    end
    local get = function(k) return opts and opts.v[k] end
    if opts then
      for _, k in ipairs(opts.k) do
        if not (k == "deps" or k == "inputs" or k == "outputs" or k == "desc") then
          fail("task " .. name .. ": unknown option '" .. str(k) .. "'")
        end
      end
    end
    o.add{name = name, body = body, deps = strings(get("deps"), "deps"), inputs = strings(get("inputs"), "inputs"), outputs = strings(get("outputs"),
        "outputs"), desc = get("desc"), dsh = true}
  end
  -- make's rule: no outputs: always runs; outputs and no inputs: runs when one is missing; else when an input is newer or missing
  local function uptodate(t)
    -- the task decides (make: lib/rt/make.lua)
    if t.stale then return not t.stale(t) end
    if #t.outputs == 0 then return false end
    if t.native or t.start then   -- make: a phony prerequisite forces, across a normal edge only. A dsh task goes by its own files (spec/10)
      for _, dep in ipairs(t.deps) do
        local d = tasks[dep]
        if d and d.ran and #d.outputs == 0 and not (t.orderonly and t.orderonly[dep]) then
          return false
        end
      end
    end
    local newest = -math.huge
    -- make's "no rule to make": a missing input file, or inputs that match no file at all, are errors, not a quiet rerun
    -- or "up to date"; a glob that matches nothing beside others that match is an optional part
    if t.dsh and #t.inputs > 0 then local any = false
      for _, p in ipairs(t.inputs) do
        if p:find("[*?[]") then if #matches(p, true) > 0 then any = true end
      elseif not mtime(p) then
        fail("task " .. t.name .. ": the input " .. p .. " does not exist; a task that makes it goes in deps = [\"…\"]")
      else
        any = true
      end
    end
      if not any then fail("task " .. t.name .. ": the inputs " .. table.concat(t.inputs, ", ") .. " match no file") end end
    for _, f in ipairs(files(t.inputs, t.dsh)) do local m = mtime(f) if not m then return false end if m > newest then newest = m end end
    for _, f in ipairs(t.outputs) do local m = mtime(f) if not m or m < newest then return false end end
    return true end
  -- an error that ends the whole run even under keep: exit, a signal, make's "Stop."
  local function fatal(e) return type(e) == "table" and (e.k == "exit" or e.k == "sig" or e.fatal) end
  local function run(name, path)
    local t = tasks[name]
    if t and t.resolve then t.resolve(name, path) t = tasks[name] end
    if not t and o.resolver then o.resolver(name, path) t = tasks[name] end
    if not t then fail("no task " .. name .. (path[1] and " (needed by " .. path[#path] .. ")" or "") .. "; tasks: " .. table.concat(order, ", ")) end
    if state[name] == "done" then return end
    if state[name] == "failed" then return false end
    if state[name] == "running" then
      if o.oncycle and path[1] then dropped[path[#path] .. "\0" .. name] = true o.oncycle(name, path[#path]) return end
      local c = {} for _, p in ipairs(path) do c[#c + 1] = p end c[#c + 1] = name fail("task cycle: " .. table.concat(c, " -> ")) end
    -- via: the task that first needed this one (make's target-specific variables are inherited along it)
    if t.via == nil then t.via = path[#path] or false end
    state[name] = "running" path[#path + 1] = name
    local bad = false
    for _, dep in ipairs(t.deps) do
      if o.keep then
        local ok, r = pcall(run, dep, path)
        if not ok then
          if fatal(r) then
            path[#path] = nil state[name] = nil error(r, 0)
          end o.err = o.err or r bad = true
        elseif r == false then
          bad = true
        end
      else run(dep, path) end end
    path[#path] = nil
    if bad then state[name] = "failed" depfail[name] = true return false end
    if uptodate(t) then if not t.quiet then E.io.stderr:write(name .. ": up to date\n") end else t.ran = true o.running = o.running + 1
      local ok, e = pcall(function() if t.native then t.body(t) else t.body() end end) o.running = o.running - 1
      if not ok then if o.keep and not fatal(e) then o.err = o.err or e state[name] = "failed" return false end error(e, 0) end end
    state[name] = "done" end
  function o.run(names) for _, n in ipairs(names) do run(n, {}) end end
  -- at most n tasks at a time: a task with t.start (make's recipes) runs as a job; others (dsh bodies) run in turn
  -- between polls. After a failure no new task starts; the running ones end, then the first failure is raised.
  -- gate (a jobserver): gate.acquire() -> true when one more job may start beyond the first; gate.release() when it ends
  function o.runpar(names, n, gate)
    local need, seen, pending
    local function passed(name, dep, waits)
      for _, x in ipairs(waits) do
        if x ~= dep and state[x] ~= "done" and state[x] ~= "failed" and not dropped[name .. "\0" .. x] then return false end end
      return true end
    local function walk(name, path)
      if state[name] == "done" or seen[name] == "done" then return end
      if seen[name] == "walking" then
        if o.oncycle and path[1] then dropped[path[#path] .. "\0" .. name] = true o.oncycle(name, path[#path]) return end
        local c = {} for _, p in ipairs(path) do c[#c + 1] = p end c[#c + 1] = name fail("task cycle: " .. table.concat(c, " -> ")) end
      if not tasks[name] and o.resolver then o.resolver(name, path) end
      local t = tasks[name]
      if not t then
        fail("no task " .. name .. (path[1] and " (needed by " .. path[#path] .. ")" or "") .. "; tasks: " .. table.concat(order, ", "))
      end
      if t.via == nil then t.via = path[#path] or false end
      seen[name] = "walking" path[#path + 1] = name
      -- A make barrier delays rule selection too. Other paths can still reach a shared prerequisite.
      for _, dep in ipairs(t.deps) do
        local w = t.waits and t.waits[dep]
        if state[dep] ~= "done" and not dropped[name .. "\0" .. dep] then
          if w and not passed(name, dep, w) then pending[#pending + 1] = {name, dep, w}
          else walk(dep, path) end end end
      path[#path] = nil seen[name] = "done" need[#need + 1] = t end
    local function collect()
      need, seen, pending = {}, {}, {}
      for _, g in ipairs(names) do walk(g, {}) end
      -- ninja: the ready task that comes first in o.order starts first
      if o.order then table.sort(need, o.order) end end
    collect()
    local running, first = {}, nil
    -- lo: the first task in need not yet done or failed (the scans start there: a long build stays linear)
    local lo = 1
    local function ready(t) if state[t.name] then return false end
      for _, dep in ipairs(t.deps) do if not dropped[t.name .. "\0" .. dep] then
          if state[dep] == "failed" and o.keep then state[t.name] = "failed" depfail[t.name] = true return false end
          if state[dep] ~= "done" then return false end end end
      return true end
    -- a failure: with keep (make -k) it is kept for the end and the rest goes on
    -- (a signal does not wait for the tasks that still run: whoever runs the tasks ends them)
    local function signalled(e)
      if type(e) == "table" and e.k == "sig" then error(e, 0) end
    end
    local function failure(t, e)
      signalled(e)
      state[t.name] = "failed" if o.keep and not fatal(e) then o.err = o.err or e else first = first or e end end
    while true do
      local started = false
      while need[lo] and (state[need[lo].name] == "done" or state[need[lo].name] == "failed") do lo = lo + 1 end
      if not first and not (o.halt and o.halt()) then for i = lo, #need do local t = need[i]
        if #running >= n then break end
        if ready(t) then
          if uptodate(t) then if not t.quiet then E.io.stderr:write(t.name .. ": up to date\n") end state[t.name] = "done" started = true
          elseif t.start then
            local token = false
            if gate and #running > 0 then token = gate.acquire() end
            if not gate or #running == 0 or token then
              t.ran = true local ok, j = pcall(t.start, t)
              -- nil: not now (ninja: its pool is full)
              if ok and j == nil then t.ran = nil if token then gate.release() end
            elseif ok then
              state[t.name] = "running" running[#running + 1] = {t = t, j = j, token = token} started = true
            else
              if token then
                gate.release()
              end failure(t, j) started = true
            end
          end
            if first then break end
        else
          state[t.name] = "running" t.ran = true o.running = o.running + 1
          local ok, e = pcall(function()
            if t.native then
              t.body(t)
            else
              t.body()
            end
          end) o.running = o.running - 1
            if ok then state[t.name] = "done" else failure(t, e) end started = true if first then break end end end end end
      -- A skipped or failed prerequisite can also release a wait during the scan.
      -- Walk again from the goals to keep dependency order and cycle detection across the barrier.
      if not first then for _, p in ipairs(pending) do
        if passed(p[1], p[2], p[3]) then
          local ok, e = pcall(collect)
          if not ok then signalled(e) first = e end
          lo, started = 1, true
          break end end end
      while need[lo] and (state[need[lo].name] == "done" or state[need[lo].name] == "failed") do lo = lo + 1 end
      local left = need[lo] ~= nil
      if not left and #running == 0 then if first then error(first, 0) end return end
      if o.halt and #running == 0 and o.halt() then return end
      if #running == 0 and not started then if first then error(first, 0) end
        local l = {}
        for _, t in ipairs(need) do
          if state[t.name] ~= "done" then
            l[#l + 1] = t.name
          end
        end fail("tasks cannot start: " .. table.concat(l, ", "))
      end
      if #running > 0 and not started then E.sh.sleep(0.005) end
      if gate and #running == 0 and not started and left then E.sh.sleep(0.005) end
      for i = #running, 1, -1 do local r = running[i]
        if r.j:ended() then table.remove(running, i) if r.token then gate.release() end
          local ok, e = pcall(r.j.wait, r.j)
          -- (before t.failed, for which every error is a failure of its task)
          if not ok then signalled(e) end
          if ok then state[r.t.name] = "done" if r.t.done then r.t.done(r.t) end else failure(r.t, r.t.failed and r.t.failed(e, r.t, #running) or e) end
          if r.t.mark then os.remove(r.t.mark) end end end
      if first and #running == 0 then error(first, 0) end
    end end
  -- tests: test("name") { … } is the task "test:name"; the task "test" runs them all, goes on after a failure, and sums up
  local tests = {}
  -- a failed test's message: the thrown value or the error's text, never a runtime table
  local function why(e)
    if type(e) == "string" then return DM.luaerr(e) end
    local v = DM.caught(e) return type(v) == "string" and v or str(v) end
  function o.test(name, body)
    if type(name) ~= "string" or type(body) ~= "function" then fail("test(\"name\") { … }") end
    tests[#tests + 1] = "test:" .. name
    o.add{name = "test:" .. name, body = body, desc = "a test"}
    if not tasks.test then o.add{name = "test", desc = "run the tests", native = true, body = function()
        local bad = 0
        for _, n in ipairs(tests) do
          if state[n] == "done" then goto next end   -- run already (named on its own): once per task
          state[n] = "done"
          local ok, e = pcall(tasks[n].body)
          -- exit(), a signal or a cancellation ends the whole run, as it does for other tasks
          if not ok and (fatal(e) or DM.control(e)) then error(e, 0) end
          if ok then d.println("ok " .. n:sub(6)) else bad = bad + 1 d.println("BAD " .. n:sub(6) .. ": " .. why(e)) end
          ::next:: end
        d.println((bad == 0 and "ok" or "BAD") .. ": " .. #tests .. " tests, " .. bad .. " failed")
        if bad > 0 then E.os.exit(1) end end} end end
  -- cli(args) in a task parses the values shared by the tasks. The script's args keeps the whole command line.
  local values
  function o.values() return values end
  function o.finish(args)
    if #order == 0 then return end
    -- the task names: the arguments before --, except name=value ones; those and the ones after -- are for the tasks (args)
    local names, after = {}, false
    values = DM.newlist()
    for i = 1, args.n do local a = args[i]
      if not after and a == "--" then after = true
      elseif after or (not tasks[a] and type(a) == "string" and a:find("=", 1, true)) then
        values.n = values.n + 1 values[values.n] = a
      else names[#names + 1] = a end end
    local function list() for _, n in ipairs(order) do d.println(n .. (tasks[n].desc and "  " .. str(tasks[n].desc) or "")) end end
    for _, a in ipairs(names) do
      if a == "\0help" then   -- after cli(args)'s help (lib/pure/dcli.lua)
        d.println("")
        d.println("Tasks:")
        for _, n in ipairs(order) do d.println("  " .. n .. (tasks[n].desc and "  " .. str(tasks[n].desc) or "")) end
        return
      end
      if (a == "--help" or a == "-h" or a == "--tasks") and not tasks[a] then
        list()
        return
      end
    end   -- the list, as with no default; nothing runs
    if #names == 0 then
      if tasks.default then names = {"default"}
    elseif values.n > 0 then
      fail("the arguments name no task (a value for a task goes after its name: dialectsh f.dsh release -- minor); tasks: " .. table.concat(order, ", "))
      else list() return end end
    for _, n in ipairs(names) do if not tasks[n] and not o.resolver then   -- make { } decides its goals as they come
        fail("no task " .. str(n) .. "; tasks: " .. table.concat(order, ", ")
            .. "; a value for a task goes after -- (dialectsh f.dsh release -- minor) or as name=value, and the task reads it from args")
      end
    end
    o.run(names) end
  -- watch(patterns) { changed -> }: the body runs with the list of files that changed, appeared or went; until Ctrl-C
  function o.watch(pats, body, every)
    local l = strings(pats, "watch patterns") every = every or 0.3
    if type(body) ~= "function" then fail("watch needs a body: watch([\"*.c\"]) { changed -> … }") end
    local function snap()
      local s = {}
      for _, f in ipairs(files(l, true)) do
        local st = stat(f)
        if st then
          s[f] = (st.mtns or st.mtime) .. "/" .. st.size
        end
      end
      return s
    end
    local last = snap()
    while true do
      E.sh.sleep(every)
      local now, ch = snap(), DM.newlist()
      for f, v in pairs(now) do if last[f] ~= v then ch.n = ch.n + 1 ch[ch.n] = f end end
      for f in pairs(last) do if not now[f] then ch.n = ch.n + 1 ch[ch.n] = f end end
      if ch.n > 0 then table.sort(ch, function(a, b) return a < b end) last = now
        local r = body(ch) if r == false then return end
        if r ~= nil and r ~= true then
          fail("the watch body's value decides: false stops watching, true or nothing goes on; it gave " .. DM.str(r)
              .. " (end the body with a Boolean, or a statement)")
        end
      end
    end end
  return o end
return M
