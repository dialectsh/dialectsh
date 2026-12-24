-- SPDX-License-Identifier: MIT
-- jq engine of dialectsh: the jq language (target: jq 1.8), used by the `jq` command (lib/cmd/jq.lua) and by dsh
-- `jq { }` blocks (lib/rt/dsh_jq.lua). Originally written by Jan Kotek for
-- Appubox (a jq 1.7 subset).
-- The prelude (PRELUDE below: map, paths, walk, INDEX, the regex builtins, ...) is taken or adapted from
-- jq's src/builtin.jq. jq is copyright (C) 2012 Stephen Dolan, MIT licence (licenses/jq.txt).
--   local jq = R.need("jq")
--   jq.compile(src [, {named = {{k, v}...}, positional = {...}}]) -> prog | error {compile_errors=} / {unsupported=msg}
--   jq.exec(prog, value, emit [, ctx]) calls emit(v) for each output; ctx: next_input, filename(), debug_opts, stderr
--   jq.parse_json_stream, jq.dump, jq.to_lua, jq.from_lua
-- Values inside the engine: jq.null, booleans, numbers (floats, or LNUM boxes that keep a number literal the
-- way jq does), strings, arrays (ARR metatable, no holes), objects (OBJ: {k = {keys in order}, v = {key = value}}).
-- Unsupported syntax or builtins raise {unsupported = msg}; the jq command turns that into exit 3 (never a silent
-- difference).
-- the running program's context (jq.exec sets it, and restores the caller's afterwards)
local function stderr_write(s) io.stderr:write(s) end
local CTX = { err = stderr_write }
-- the context of the running program, for code that cannot hold CTX itself (jq.exec replaces CTX)
local function ctx() return CTX end
local M = {}
local J = R.need("jq_value")
J.M = M
local ARR, concat, err, floor, fmt = J.ARR, J.concat, J.err, J.floor, J.fmt
local fmt_double, kind, LNUM, make_number = J.fmt_double, J.kind, J.LNUM, J.make_number
local newarr, newobj, NULL, num, numstr, OBJ, ocopy = J.newarr, J.newobj, J.NULL, J.num, J.numstr, J.OBJ, J.ocopy
local oset, truthy, unsupported = J.oset, J.truthy, J.unsupported
M.ARR, M.OBJ, M.LNUM, M.null = ARR, OBJ, LNUM, NULL
M.unsupported = unsupported
M.kind = kind
M.fmt_double = fmt_double
M.make_number = make_number

R.need("jq_json")
local sanitize_utf8, tojson = J.sanitize_utf8, J.tojson

R.need("jq_ops")
local arith, array_slot, BADP, badpath, cmp = J.arith, J.array_slot, J.BADP, J.badpath, J.cmp
local delpaths, equal, getpath, index, jv_set = J.delpaths, J.equal, J.getpath, J.index, J.jv_set
local negate, pathapp, pathiter, set_check, setpath = J.negate, J.pathapp, J.pathiter, J.set_check, J.setpath
local tdesc, trunc = J.tdesc, J.trunc

R.need("jq_parse")
local cerr, parse_program = J.cerr, J.parse_program

---------------------------------------------------------------------------------------------------------------
-- evaluator (continuation passing: ev(node, input, env, k, path) calls k(value, path) per output; path is nil
-- in value mode and a path array in path mode)
---------------------------------------------------------------------------------------------------------------
-- name/arity -> function(node, input, env, k, path, args)
local BUILTIN = {}
local ev, ev_own, own_ok

local function lookup_var(env, name)
  while env do
    if env.vars and env.vars[name] ~= nil then return env.vars[name] end
    env = env.parent
  end
end
local function lookup_func(env, key)
  while env do
    if env.funcs and env.funcs[key] then return env.funcs[key], env end
    env = env.parent
  end
end
local function bindvar(env, name, v) return { parent = env, vars = { [name] = v } } end

local function notpath(v) err("Invalid path expression with result " .. trunc(v)) end
local function emitv(k, path, v) if path then return k(v, setmetatable({ bad = v }, BADP)) end return k(v) end

-- one value from an expression (first output); for args that must be single
local function each(node, input, env, f) return ev(node, input, env, function(v) return f(v) end, nil) end

-- (jq writes a NUL in @csv, @tsv, @sh and @html as the two characters \0)
local function apply_format(name, v)
  local kv = kind(v)
  if name == "text" then return kv == "string" and v or tojson(v)
  elseif name == "json" then return tojson(v)
  elseif name == "csv" or name == "tsv" then
    if kv ~= "array" then err(tdesc(v) .. " cannot be " .. name .. "-formatted, only array") end
    local out = {}
    for i = 1, #v do
      local x, kx = v[i], kind(v[i])
      -- (jq 1.8: NaN is an empty field)
      if kx == "number" then out[i] = num(x) ~= num(x) and "" or numstr(x)
      elseif kx == "boolean" then out[i] = x and "true" or "false"
      elseif kx == "null" then out[i] = ""
      elseif kx == "string" then
        if name == "csv" then out[i] = '"' .. x:gsub('[%z"]', { ["\0"] = "\\0", ['"'] = '""' }) .. '"'
        else out[i] = x:gsub("[%z\\\t\n\r]", { ["\0"] = "\\0", ["\\"] = "\\\\", ["\t"] = "\\t", ["\n"] = "\\n", ["\r"] = "\\r" }) end
      else err(tdesc(x) .. " is not valid in a csv row") end
    end
    return concat(out, name == "csv" and "," or "\t")
  elseif name == "html" then
    local s = kv == "string" and v or tojson(v)
    return (s:gsub("[%z<>&'\"]", { ["\0"] = "\\0", ["<"] = "&lt;", [">"] = "&gt;", ["&"] = "&amp;", ["'"] = "&apos;", ['"'] = "&quot;" }))
  elseif name == "uri" then
    local s = kv == "string" and v or tojson(v)
    return (s:gsub("[^%w%-_%.~]", function(c) return fmt("%%%02X", c:byte()) end))
  elseif name == "sh" then
    local function one(x)
      local kx = kind(x)
      if kx == "string" then return "'" .. x:gsub("[%z']", { ["\0"] = "\\0", ["'"] = "'\\''" }) .. "'" end
      if kx == "array" or kx == "object" then err(tdesc(x) .. " can not be escaped for shell") end
      return tojson(x)
    end
    if kv == "array" then local out = {}; for i = 1, #v do out[i] = one(v[i]) end; return concat(out, " ") end
    return one(v)
  elseif name == "base64" then
    local s = kv == "string" and v or tojson(v)
    local b = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    return ((s:gsub(".", function(x)
      local r, byte = "", x:byte()
      for i = 8, 1, -1 do r = r .. (byte % 2 ^ i - byte % 2 ^ (i - 1) > 0 and "1" or "0") end
      return r
    end) .. "0000"):gsub("%d%d%d?%d?%d?%d?", function(x)
      if #x < 6 then return "" end
      local c = 0
      for i = 1, 6 do c = c + (x:sub(i, i) == "1" and 2 ^ (6 - i) or 0) end
      return b:sub(c + 1, c + 1)
    end) .. ({ "", "==", "=" })[#s % 3 + 1])
  elseif name == "base64d" then
    -- jq 1.8: stops at the first '=', any other byte outside the alphabet is an error, one byte left over too
    local s = kv == "string" and v or tojson(v)
    local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local out, code, nread = {}, 0, 0
    for i = 1, #s do
      local c = s:sub(i, i)
      if c == "=" then break end
      local d = B64:find(c, 1, true)
      if not d then err(tdesc(s) .. " is not valid base64 data") end
      code = (code << 6) | (d - 1)
      nread = nread + 1
      if nread == 4 then
        out[#out + 1] = string.char((code >> 16) & 0xFF, (code >> 8) & 0xFF, code & 0xFF)
        nread, code = 0, 0
      end
    end
    if nread == 3 then out[#out + 1] = string.char((code >> 10) & 0xFF, (code >> 2) & 0xFF)
    elseif nread == 2 then out[#out + 1] = string.char((code >> 4) & 0xFF)
    elseif nread == 1 then err(tdesc(s) .. " trailing base64 byte found") end
    return sanitize_utf8(concat(out))
  elseif name == "urid" then
    local s = kv == "string" and v or tojson(v)
    local bad = false
    local out = s:gsub("%%(..?)", function(h)
      if #h == 2 and h:match("^%x%x$") then return string.char(tonumber(h, 16)) end
      bad = true
    end)
    if bad or s:sub(-1) == "%" or not utf8.len(out) then err(tdesc(s) .. " is not a valid uri encoding") end
    return out
  end
  err(name .. " is not a valid format")
end

local function match_pattern(pat, v, env, k)
  -- binds variables from pattern; calls k(newenv) for each binding (patterns with computed keys may generate)
  if pat.t == "pvar" then return k(bindvar(env, pat.name, v)) end
  if pat.t == "parr" then
    local function step(i, e)
      if i > #pat.elems then return k(e) end
      local x = index(v, (i - 1) + 0.0)
      return match_pattern(pat.elems[i], x, e, function(e2) return step(i + 1, e2) end)
    end
    return step(1, env)
  end
  if pat.t == "pobj" then
    local function step(i, e)
      if i > #pat.entries then return k(e) end
      local ent = pat.entries[i]
      return ev(ent.key, v, e, function(key)
        if kind(key) ~= "string" then err("Cannot index " .. kind(v) .. " with " .. kind(key) .. " (" .. trunc(key) .. ")") end
        local x = index(v, key)
        local e2 = e
        if ent.bind then e2 = bindvar(e2, ent.bind, x) end
        if ent.pat then return match_pattern(ent.pat, x, e2, function(e3) return step(i + 1, e3) end) end
        return step(i + 1, e2)
      end, nil)
    end
    return step(1, env)
  end
end

-- an error that a postfix '?' on one index step skips (jq errors, not halt, break or internal errors)
local function optional_err(e) return type(e) == "table" and e.jqerr ~= nil and not e.halt end
local function run_try(body, catch, input, env, k, path)
  -- errors raised by downstream consumers (inside k) must pass through: wrap them
  local function kk(v, p)
    local ok, e = pcall(k, v, p)
    if not ok then error({ passthru = e }, 0) end
  end
  local ok, e = pcall(ev, body, input, env, kk, path)
  if ok then return end
  if type(e) == "table" and e.passthru then error(e.passthru, 0) end
  if type(e) == "table" and e.jqerr ~= nil then
    if e.halt then error(e, 0) end
    if catch then
      local ev_ = e.jqerr
      return ev(catch, ev_, env, function(v) return emitv(k, path, v) end, nil)
    end
    return
  end
  -- breaks, unsupported, internal errors
  error(e, 0)
end

local function call_closure(cl, input, k, path) return ev(cl.node, input, cl.env, k, path) end

local function cartesian(args, input, env, f)
  local vals = {}
  local function step(i)
    if i > #args then return f(vals) end
    return ev(args[i], input, env, function(v) vals[i] = v; return step(i + 1) end, nil)
  end
  return step(1)
end

ev = function(n, input, env, k, path)
  local t = n.t
  if t == "id" then return k(input, path)
  elseif t == "paren" then return ev(n.e, input, env, k, path)
  elseif t == "lit" then return emitv(k, path, n.v)
  elseif t == "str" then
    local parts, out = n.parts, {}
    -- jq: the last interpolation is the outermost loop
    local function step(i)
      if i < 1 then return emitv(k, path, concat(out, "", 1, #parts)) end
      local part = parts[i]
      if type(part) == "string" then out[i] = part; return step(i - 1) end
      return ev(part.e, input, env, function(v)
        out[i] = n.fmt and apply_format(n.fmt, v) or (kind(v) == "string" and v or tojson(v))
        return step(i - 1)
      end, nil)
    end
    return step(#parts)
  elseif t == "format" then return emitv(k, path, apply_format(n.name, input))
  elseif t == "index" then
    local opt = n.opt
    -- A simple field read needs no closures for the target or key.
    if not path and not opt and n.target.t == "id" and n.key.t == "lit" then
      return k(index(input, n.key.v))
    end
    return ev(n.target, input, env, function(tv, tp)
      return ev(n.key, input, env, function(key)
        local np = pathapp(tp, key)
        if opt then
          local ok, r = pcall(index, tv, key)
          if ok then return k(r, np) end
          if not optional_err(r) then error(r, 0) end
          return
        end
        return k(index(tv, key), np)
      end, nil)
    end, path)
  elseif t == "slice" then
    local opt = n.opt
    return ev(n.target, input, env, function(tv, tp)
      local function withto(from)
        local function f(to)
          local key = newobj(); oset(key, "start", from); oset(key, "end", to)
          local np = pathapp(tp, key)
          if opt then
            local ok, r = pcall(index, tv, key)
            if ok then return k(r, np) end
            if not optional_err(r) then error(r, 0) end
            return
          end
          return k(index(tv, key), np)
        end
        if n.to then return ev(n.to, input, env, f, nil) end
        return f(NULL)
      end
      if n.from then return ev(n.from, input, env, withto, nil) end
      return withto(NULL)
    end, path)
  elseif t == "iter" then
    local opt = n.opt
    return ev(n.target, input, env, function(tv, tp)
      local kv = kind(tv)
      pathiter(tp, tv)
      if kv == "array" then for i = 1, #tv do k(tv[i], pathapp(tp, (i - 1) + 0.0)) end
      elseif kv == "object" then
        local keys = {}; for i, key in ipairs(tv.k) do keys[i] = key end
        for _, key in ipairs(keys) do k(tv.v[key], pathapp(tp, key)) end
      elseif not opt then err("Cannot iterate over " .. kind(tv) .. " (" .. trunc(tv) .. ")") end
    end, path)
  elseif t == "pipe" then
    local b = n.b
    return ev(n.a, input, env, function(v, p) return ev(b, v, env, k, p) end, path)
  elseif t == "comma" then
    ev(n.a, input, env, k, path); return ev(n.b, input, env, k, path)
  elseif t == "neg" then
    return ev(n.e, input, env, function(v) return emitv(k, path, negate(v)) end, nil)
  elseif t == "arith" then
    return ev(n.b, input, env, function(b)
      return ev(n.a, input, env, function(a) return emitv(k, path, arith(n.op, a, b)) end, nil)
    end, nil)
  elseif t == "cmp" then
    return ev(n.b, input, env, function(b)
      return ev(n.a, input, env, function(a)
        local op, r = n.op, nil
        if op == "==" then r = equal(a, b) elseif op == "!=" then r = not equal(a, b) end
        local c = (r == nil) and cmp(a, b)
        if r ~= nil then elseif op == "<" then r = c < 0
        elseif op == "<=" then r = c <= 0 elseif op == ">" then r = c > 0 else r = c >= 0 end
        return emitv(k, path, r)
      end, nil)
    end, nil)
  elseif t == "and" or t == "or" then
    return ev(n.a, input, env, function(a)
      if t == "and" and not truthy(a) then return emitv(k, path, false) end
      if t == "or" and truthy(a) then return emitv(k, path, true) end
      return ev(n.b, input, env, function(b) return emitv(k, path, truthy(b)) end, nil)
    end, nil)
  elseif t == "alt" then
    local any = false
    local ok, e = pcall(ev, n.a, input, env, function(v, p)
      if truthy(v) then any = true; local ok2, e2 = pcall(k, v, p); if not ok2 then error({ passthru = e2 }, 0) end end
    end, path)
    if not ok then
      if type(e) == "table" and e.passthru then error(e.passthru, 0) end
      -- grep-pcre: jq 1.7.1 propagates errors of the left side (`"x" | gsub("("; "y")` must fail)
      error(e, 0)
    end
    if not any then return ev(n.b, input, env, k, path) end
    return
  elseif t == "array" then
    local r = newarr()
    if n.e then ev(n.e, input, env, function(v) r[#r + 1] = v end, nil) end
    return emitv(k, path, r)
  elseif t == "object" then
    local entries = n.entries
    local function step(i, acc)
      if i > #entries then return emitv(k, path, acc) end
      local ent = entries[i]
      ev(ent.key, input, env, function(key)
        if kind(key) ~= "string" then
          err("Cannot use " .. tdesc(key) .. " as object key")
        end
        ev(ent.val, input, env, function(val)
          local o = ocopy(acc); oset(o, key, val); step(i + 1, o)
        end, nil)
      end, nil)
    end
    return step(1, newobj())
  elseif t == "if" then
    local function branch(i)
      if i > #n.conds then
        if n.els then return ev(n.els, input, env, k, path) end
        return k(input, path)
      end
      return ev(n.conds[i][1], input, env, function(c)
        if truthy(c) then return ev(n.conds[i][2], input, env, k, path) end
        return branch(i + 1)
      end, nil)
    end
    return branch(1)
  elseif t == "try" then return run_try(n.body, n.catch, input, env, k, path)
  elseif t == "var" then
    if n.name == "ENV" then return emitv(k, path, M.environ()) end
    local v = lookup_var(env, n.name)
    if v == nil then
      if n.name == "__prog_args" then unsupported("$__prog_args") end
      cerr("$" .. n.name .. " is not defined")
    end
    return emitv(k, path, v)
  elseif t == "as" then
    return ev(n.src, input, env, function(v)
      return match_pattern(n.pat, v, env, function(e2) return ev(n.body, input, e2, k, path) end)
    end, nil)
  elseif t == "asalt" then
    -- every variable of every alternative is bound (null where the pattern has none); an error in an alternative
    -- (destructuring or anything after it) tries the next one, and the last one's error stands
    local names = {}
    local function collect(p)
      if p.t == "pvar" then names[p.name] = true
      elseif p.t == "parr" then for _, x in ipairs(p.elems) do collect(x) end
      elseif p.t == "pobj" then for _, x in ipairs(p.entries) do if x.bind then names[x.bind] = true end if x.pat then collect(x.pat) end end end
    end
    for _, p in ipairs(n.pats) do collect(p) end
    local base = { parent = env, vars = {} }
    for name in pairs(names) do base.vars[name] = NULL end
    return ev(n.src, input, env, function(v)
      for i, pat in ipairs(n.pats) do
        local run = function() match_pattern(pat, v, base, function(e2) ev(n.body, input, e2, k, path) end) end
        if i == #n.pats then run() break end
        local ok, e = pcall(run)
        if ok then break end
        if not (type(e) == "table" and e.jqerr ~= nil and not e.halt) then error(e, 0) end
      end
    end, nil)
  elseif t == "reduce" then
    -- the state is updated in place where nothing else can see it (own_ok, ev_own below)
    local upd, owned = n.upd, own_ok(n.upd)
    return ev(n.init, input, env, function(init)
      local acc = init
      local own = owned and { set = {} } or nil
      local last, got
      local function keep(r) last = r; got = true end
      ev(n.src, input, env, function(v)
        return match_pattern(n.pat, v, env, function(e2)
          last, got = NULL, false
          if own then ev_own(upd, acc, e2, keep, own) else ev(upd, acc, e2, keep, nil) end
          if got then acc = last else acc = NULL end
        end)
      end, nil)
      return emitv(k, path, acc)
    end, nil)
  elseif t == "foreach" then
    local upd, owned = n.upd, own_ok(n.upd)
    return ev(n.init, input, env, function(init)
      local acc = init
      local own = owned and { set = {} } or nil
      return ev(n.src, input, env, function(v)
        return match_pattern(n.pat, v, env, function(e2)
          local got = false
          local function out(r)
            got = true
            acc = r
            if n.ext then
              return ev(n.ext, r, e2, function(x)
                -- (an extracted container may share parts of the state: give up ownership)
                if own and type(x) == "table" and getmetatable(x) ~= LNUM and x ~= NULL then own.set = {} end
                return emitv(k, path, x)
              end, nil)
            end
            if own then own.set = {} end
            return emitv(k, path, r)
          end
          if own then ev_own(upd, acc, e2, out, own) else ev(upd, acc, e2, out, nil) end
          -- (jq takes the state out of its variable first: an update with no output leaves null)
          if not got then acc = NULL end
        end)
      end, nil)
    end, nil)
  elseif t == "label" then
    local token = {}
    local e2 = { parent = env, labels = { [n.name] = token } }
    local ok, e = pcall(ev, n.body, input, e2, k, path)
    if not ok and not (type(e) == "table" and e.brk == token) then error(e, 0) end
    return
  elseif t == "break" then
    local e = env
    while e do
      if e.labels and e.labels[n.name] then error({ brk = e.labels[n.name] }, 0) end
      e = e.parent
    end
    cerr("$*label-" .. n.name .. " is not defined")
  elseif t == "def" then
    local e2 = { parent = env, funcs = {} }
    e2.funcs[n.name .. "/" .. #n.params] = { params = n.params, body = n.body, env = e2 }
    return ev(n.rest, input, e2, k, path)
  elseif t == "assign" then return M.assign(n, input, env, k, path)
  elseif t == "call" then
    local key = n.name .. "/" .. #n.args
    local f, fenv = lookup_func(env, key)
    if f then
      if f.closure then return call_closure(f.closure, input, k, path) end
      -- user function: bind params
      local e2 = { parent = f.env, funcs = {} }
      local varparams = {}
      for i, p in ipairs(f.params) do
        e2.funcs[p.name .. "/0"] = { closure = { node = n.args[i], env = env } }
        if p.var then varparams[#varparams + 1] = i end
      end
      if #varparams == 0 then return ev(f.body, input, e2, k, path) end
      local function step(j, e)
        if j > #varparams then return ev(f.body, input, e, k, path) end
        local i = varparams[j]
        return ev(n.args[i], input, env, function(v) return step(j + 1, bindvar(e, f.params[i].name, v)) end, nil)
      end
      return step(1, e2)
    end
    local b = BUILTIN[key]
    if b then return b(n, input, env, k, path, n.args) end
    for a = 0, 4 do
      if a ~= #n.args and (BUILTIN[n.name .. "/" .. a] or M.prelude_has(n.name .. "/" .. a)) then
        cerr(n.name .. "/" .. #n.args .. " is not defined")
      end
    end
    if M.JQ18[key] then unsupported("builtin " .. key) end
    cerr(key .. " is not defined")
  end
  error("jq internal: unknown node " .. tostring(t))
end
M.ev = ev

-- paths of an expression evaluated on input
local function paths_of(node, input, env, f)
  ev(node, input, env, function(_, p) if badpath(p) then notpath(p.bad) end f(p) end, newarr())
end

---------------------------------------------------------------------------------------------------------------
-- in-place updates. jq changes a value in place when its reference count is 1; here an update keeps `own.set`, the
-- containers it made itself. Each of them is referred to only by its owned parent (or, for the root, by the update
-- that holds it), so writing into one cannot be seen anywhere else. Whatever might make a second reference
-- (handing a value to other jq code, several outputs from one input) takes the containers out of the set first.
---------------------------------------------------------------------------------------------------------------
local arith_own, setpath_own
do
local function iscont(v) local mt = getmetatable(v); return mt == ARR or mt == OBJ end
-- v and the owned containers below it (an owned container's children that are not owned own nothing)
local function disown(own, v)
  local set = own.set
  if type(v) ~= "table" or not set[v] then return end
  set[v] = nil
  if getmetatable(v) == ARR then for i = 1, #v do disown(own, v[i]) end
  else for _, key in ipairs(v.k) do disown(own, v.v[key]) end end
end
-- every owned container anywhere in v (v may be a new container holding owned ones)
local function disown_all(own, v)
  if next(own.set) == nil or type(v) ~= "table" or not iscont(v) then return end
  own.set[v] = nil
  if getmetatable(v) == ARR then for i = 1, #v do disown_all(own, v[i]) end
  else for _, key in ipairs(v.k) do disown_all(own, v.v[key]) end end
end
-- an expression whose outputs cannot contain its input (it never reads `.`); conservative
local input_free
input_free = function(n)
  if n == nil then return true end
  local t = n.t
  if t == "lit" or t == "var" then return true
  elseif t == "pipe" then return input_free(n.a)
  elseif t == "paren" or t == "neg" then return input_free(n.e)
  elseif t == "array" then return input_free(n.e)
  elseif t == "arith" or t == "cmp" or t == "and" or t == "or" or t == "alt" or t == "comma" then
    return input_free(n.a) and input_free(n.b)
  elseif t == "index" then return input_free(n.target) and input_free(n.key)
  elseif t == "slice" then return input_free(n.target) and input_free(n.from) and input_free(n.to)
  elseif t == "iter" then return input_free(n.target)
  elseif t == "str" then
    for _, part in ipairs(n.parts) do if type(part) == "table" and not input_free(part.e) then return false end end
    return true
  elseif t == "object" then
    for _, e in ipairs(n.entries) do if not (input_free(e.key) and input_free(e.val)) then return false end end
    return true
  elseif t == "as" then return input_free(n.src) and input_free(n.body)
  elseif t == "reduce" or t == "foreach" then return input_free(n.init) and input_free(n.src)
  end
  return false
end
-- update forms that ev_own runs with the state owned: assignments, setpath, `. + X`, pipes and ifs of them
own_ok = function(n)
  if n.own_ok ~= nil then return n.own_ok end
  local t, r = n.t, false
  if t == "assign" or t == "id" then r = true
  elseif t == "call" then r = n.name == "setpath" and #n.args == 2
  elseif t == "arith" then r = n.op == "+" and n.a.t == "id"
  elseif t == "paren" then r = own_ok(n.e)
  elseif t == "pipe" then r = own_ok(n.a) and own_ok(n.b)
  elseif t == "if" then
    r = true
    for _, c in ipairs(n.conds) do if not own_ok(c[2]) then r = false end end
    if n.els and not own_ok(n.els) then r = false end
  end
  n.own_ok = r
  return r
end
-- setpath, writing into owned containers and owning the copies it makes
setpath_own = function(own, v, path, i, newv)
  if i > #path then return newv end
  local key = path[i]
  local kk = kind(key)
  local sub = index(v, key)
  if kk ~= "object" then set_check(v, key) end
  local nv = setpath_own(own, sub, path, i + 1, newv)
  local set = own.set
  if set[v] and kk ~= "object" then
    if kk == "string" then oset(v, key, nv)
    else
      local idx = array_slot(#v, key)
      for j = #v + 1, idx do v[j] = NULL end
      v[idx + 1] = nv
    end
    return v
  end
  local r = jv_set(v, key, nv)
  set[r] = true
  return r
end
-- arith, appending to an owned array or object in place
arith_own = function(own, op, a, b)
  if op == "+" and own.set[a] then
    local ma, mb = getmetatable(a), getmetatable(b)
    if ma == ARR and mb == ARR then
      local n0 = #a
      for i = 1, #b do a[n0 + i] = b[i] end
      return a
    elseif ma == OBJ and mb == OBJ then
      for _, key in ipairs(b.k) do oset(a, key, b.v[key]) end
      return a
    end
  end
  local r = arith(op, a, b)
  if type(r) == "table" and r ~= a and r ~= b and iscont(r) then own.set[r] = true end
  return r
end
-- every output of node (in order)
local function collect(node, input, env)
  local out = {}
  ev(node, input, env, function(v) out[#out + 1] = v end, nil)
  return out
end
-- an update with its input owned (reduce, foreach): only own_ok forms get here
ev_own = function(n, input, env, k, own)
  local t = n.t
  if t == "assign" then return M.assign(n, input, env, k, nil, own)
  elseif t == "id" then return k(input)
  elseif t == "paren" then return ev_own(n.e, input, env, k, own)
  elseif t == "pipe" then
    local b = n.b
    return ev_own(n.a, input, env, function(v) return ev_own(b, v, env, k, own) end, own)
  elseif t == "if" then
    local function branch(i)
      if i > #n.conds then
        if n.els then return ev_own(n.els, input, env, k, own) end
        return k(input)
      end
      local cs = collect(n.conds[i][1], input, env)
      -- (several branches start from the same input: it is no longer ours to change)
      if #cs > 1 then disown(own, input) end
      for _, c in ipairs(cs) do
        if truthy(c) then ev_own(n.conds[i][2], input, env, k, own) else branch(i + 1) end
      end
    end
    return branch(1)
  elseif t == "arith" then
    local xs = collect(n.b, input, env)
    if #xs > 1 then disown(own, input) end
    local free = input_free(n.b)
    for _, x in ipairs(xs) do
      if not free then disown_all(own, x) end
      k(arith_own(own, "+", input, x))
    end
    return
  end
  if t == "call" then
    -- (setpath, unless the program defines its own)
    if lookup_func(env, "setpath/2") then disown(own, input) return ev(n, input, env, k, nil) end
    local ps, vs = collect(n.args[1], input, env), collect(n.args[2], input, env)
    if #ps * #vs > 1 then disown(own, input) end
    local free = input_free(n.args[2])
    for _, p in ipairs(ps) do
      if kind(p) ~= "array" then err("Path must be specified as an array") end
      if #p > J.MAX_DEPTH then err("Path too deep") end
      for _, v in ipairs(vs) do
        if not free then disown_all(own, v) end
        k(setpath_own(own, input, p, 1, v))
      end
    end
    return
  end
  error("jq internal: ev_own " .. tostring(t))
end

-- own: the update's set (reduce/foreach, whose state may be owned), or nil (a fresh set per result)
function M.assign(n, input, env, k, path, own)
  if path then notpath(input) end
  local op = n.op
  local shared = own ~= nil
  if op == "|=" then
    own = own or { set = {} }
    local acc, dels = input, newarr()
    local rhs = n.rhs
    local function upd(p)
      local old = getpath(acc, p)
      -- (the old value goes to other jq code)
      disown(own, old)
      local got, newv = false, nil
      local token = {}
      local ok, e = pcall(ev, rhs, old, env, function(v) newv = v; got = true; error({ brk = token }, 0) end, nil)
      if not ok and not (type(e) == "table" and e.brk == token) then error(e, 0) end
      if got then acc = setpath_own(own, acc, p, 1, newv) else dels[#dels + 1] = p end
    end
    if shared then
      -- (the input itself changes: its paths are taken first)
      local ps = {}
      paths_of(n.lhs, input, env, function(p) ps[#ps + 1] = p end)
      for i = 1, #ps do upd(ps[i]) end
    else
      paths_of(n.lhs, input, env, upd)
    end
    if #dels > 0 then acc = delpaths(acc, dels) end
    return k(acc)
  end
  local aop = op ~= "=" and op ~= "//=" and op:sub(1, 1)
  local function apply(rv, own1)
    local acc = input
    local function one(p)
      if op == "=" then acc = setpath_own(own1, acc, p, 1, rv)
      elseif op == "//=" then
        local old = getpath(acc, p)
        acc = setpath_own(own1, acc, p, 1, truthy(old) and old or rv)
      else
        acc = setpath_own(own1, acc, p, 1, arith_own(own1, aop, getpath(acc, p), rv))
      end
    end
    if shared then
      local ps = {}
      paths_of(n.lhs, input, env, function(p) ps[#ps + 1] = p end)
      for i = 1, #ps do one(ps[i]) end
    else
      paths_of(n.lhs, input, env, one)
    end
    return acc
  end
  if not shared then
    return ev(n.rhs, input, env, function(rv) return k(apply(rv, { set = {} })) end, nil)
  end
  local rvs = collect(n.rhs, input, env)
  if #rvs > 1 then disown(own, input) end
  local free = input_free(n.rhs)
  for _, rv in ipairs(rvs) do
    if not free then disown_all(own, rv) end
    k(apply(rv, own))
  end
end
end

J.apply_format, J.arith_own, J.BUILTIN, J.cartesian, J.ctx = apply_format, arith_own, BUILTIN, cartesian, ctx
J.each, J.emitv, J.ev, J.notpath, J.paths_of, J.setpath_own = each, emitv, ev, notpath, paths_of, setpath_own
R.need("jq_builtins")
BUILTIN["modulemeta/0"] = function(_, input, env, k)
  while env and not env.modulemeta do env = env.parent end
  if not env then unsupported("modulemeta in embedded jq") end
  return k(env.modulemeta(input))
end

-- jq 1.8.2's `builtins` (name/arity). One of these the engine lacks compiles and fails loudly when evaluated (exit 3);
-- any other unknown name is "not defined" at compile time, as in jq.
local JQ18 = {}
for _, key in ipairs({
  "IN/1", "IN/2", "INDEX/1", "INDEX/2", "JOIN/2", "JOIN/3", "JOIN/4", "abs/0", "acos/0", "acosh/0", "add/0",
  "add/1", "all/0", "all/1", "all/2", "any/0", "any/1", "any/2", "arrays/0", "ascii_downcase/0", "ascii_upcase/0",
  "asin/0", "asinh/0", "atan/0", "atan2/2", "atanh/0", "booleans/0", "bsearch/1", "builtins/0", "capture/1",
  "capture/2", "cbrt/0", "ceil/0", "combinations/0", "combinations/1", "contains/1", "copysign/2", "cos/0",
  "cosh/0", "debug/0", "debug/1", "del/1", "delpaths/1", "drem/2", "empty/0", "endswith/1", "env/0", "erf/0",
  "erfc/0", "error/0", "error/1", "exp/0", "exp10/0", "exp2/0", "explode/0", "expm1/0", "fabs/0", "fdim/2",
  "finites/0", "first/0", "first/1", "flatten/0", "flatten/1", "floor/0", "fma/3", "fmax/2", "fmin/2", "fmod/2",
  "format/1", "frexp/0", "from_entries/0", "fromdate/0", "fromdateiso8601/0", "fromjson/0", "fromstream/1",
  "gamma/0", "get_jq_origin/0", "get_prog_origin/0", "get_search_list/0", "getpath/1", "gmtime/0", "group_by/1",
  "gsub/2", "gsub/3", "halt/0", "halt_error/0", "halt_error/1", "has/1", "have_decnum/0", "have_literal_numbers/0",
  "hypot/2", "implode/0", "in/1", "index/1", "indices/1", "infinite/0", "input/0", "input_filename/0",
  "input_line_number/0", "inputs/0", "inside/1", "isempty/1", "isfinite/0", "isinfinite/0", "isnan/0",
  "isnormal/0", "iterables/0", "j0/0", "j1/0", "jn/2", "join/1", "keys/0", "keys_unsorted/0", "last/0", "last/1",
  "ldexp/2", "length/0", "lgamma/0", "lgamma_r/0", "limit/2", "localtime/0", "log/0", "log10/0", "log1p/0",
  "log2/0", "logb/0", "ltrim/0", "ltrimstr/1", "map/1", "map_values/1", "match/1", "match/2", "max/0", "max_by/1",
  "min/0", "min_by/1", "mktime/0", "modf/0", "modulemeta/0", "nan/0", "nearbyint/0", "nextafter/2", "nexttoward/2",
  "normals/0", "not/0", "now/0", "nth/1", "nth/2", "nulls/0", "numbers/0", "objects/0", "path/1", "paths/0",
  "paths/1", "pick/1", "pow/2", "range/1", "range/2", "range/3", "recurse/0", "recurse/1", "recurse/2",
  "remainder/2", "repeat/1", "reverse/0", "rindex/1", "rint/0", "round/0", "rtrim/0", "rtrimstr/1", "scalars/0",
  "scalb/2", "scalbln/2", "scan/1", "scan/2", "select/1", "setpath/2", "significand/0", "sin/0", "sinh/0",
  "skip/2", "sort/0", "sort_by/1", "split/1", "split/2", "splits/1", "splits/2", "sqrt/0", "startswith/1",
  "stderr/0", "strflocaltime/1", "strftime/1", "strings/0", "strptime/1", "sub/2", "sub/3", "tan/0", "tanh/0",
  "test/1", "test/2", "tgamma/0", "to_entries/0", "toboolean/0", "todate/0", "todateiso8601/0", "tojson/0",
  "tonumber/0", "tostream/0", "tostring/0", "transpose/0", "trim/0", "trimstr/1", "trunc/0", "truncate_stream/1",
  "type/0", "unique/0", "unique_by/1", "until/2", "utf8bytelength/0", "values/0", "walk/1", "while/2",
  "with_entries/1", "y0/0", "y1/0", "yn/2",
}) do JQ18[key] = true end
M.JQ18 = JQ18

-- jq-defined builtins: jq 1.8.2's builtin.jq definitions, except where a native builtin above does the same faster
local PRELUDE = [==[
def values: select(. != null);
def nulls: select(. == null);
def booleans: select(type == "boolean");
def numbers: select(type == "number");
def strings: select(type == "string");
def arrays: select(type == "array");
def objects: select(type == "object");
def iterables: select(type|. == "array" or . == "object");
def scalars: select(type|. != "array" and . != "object");
def map(f): [.[] | f];
def map_values(f): .[] |= f;
def recurse(f): def r: ., (f | r); r;
def recurse(f; cond): def r: ., (f | select(cond) | r); r;
def to_entries: [keys_unsorted[] as $k | {key: $k, value: .[$k]}];
def with_entries(f): to_entries | map(f) | from_entries;
def in(xs): . as $x | xs | has($x);
def all(generator; condition): isempty(generator|condition and empty);
def any(generator; condition): isempty(generator|condition or empty)|not;
def all(condition): all(.[]; condition);
def any(condition): any(.[]; condition);
def all: all(.[]; .);
def any: any(.[]; .);
def nth($n): .[$n];
def nth($n; g): if $n < 0 then error("nth doesn't support negative indices") else first(skip($n; g)) end;
def add(f): reduce f as $x (null; . + $x);
def abs: if . < 0 then - . else . end;
def have_decnum: true;
def have_literal_numbers: true;
def JOIN($idx; idx_expr): [.[] | [., $idx[idx_expr]]];
def JOIN($idx; stream; idx_expr): stream | [., $idx[idx_expr]];
def JOIN($idx; stream; idx_expr; join_expr): stream | [., $idx[idx_expr]] | join_expr;
def isfinite: type == "number" and (isinfinite | not);
def first: .[0];
def last: .[-1];
def until(cond; next): def _until: if cond then . else (next|_until) end; _until;
def while(cond; update): def _while: if cond then ., (update | _while) else empty end; _while;
def repeat(f): def _repeat: f, _repeat; _repeat;
def reverse: [.[length - 1 - range(0;length)]];
def paths: path(..) | select(length > 0);
def paths(node_filter): path(..|select(node_filter))|select(length > 0);
def walk(f): def w: if type == "object" then map_values(w) elif type == "array" then map(w) else . end | f; w;
def transpose: [range(0; map(length)|max // 0) as $i | [.[][$i]]];
def todate: strftime("%Y-%m-%dT%H:%M:%SZ");
def IN(s): any(s == .; .);
def IN(src; s): any(src == s; .);
def INDEX(stream; idx_expr): reduce stream as $row ({}; .[$row|idx_expr|tostring] = $row);
def INDEX(idx_expr): INDEX(.[]; idx_expr);
def finites: select(isfinite);
def normals: select(isnormal);
def error(msg): msg | error;
def combinations: if length == 0 then [] else .[0][] as $x | (.[1:] | combinations) as $w | [$x] + $w end;
def combinations(n): . as $dot | [range(n) | $dot] | combinations;
def indices($i): if type == "array" and ($i|type) == "array" then .[$i]
  elif type == "array" then .[[$i]]
  elif type == "string" and ($i|type) == "string" then _strindices($i)
  else .[$i] end;
def index($i): indices($i) | .[0];
def rindex($i): indices($i) | .[-1:][0];
def ltrimstr($left): if startswith($left) then .[$left | length:] end;
def rtrimstr($right): if endswith($right) then .[:length - ($right | length)] end;
def trimstr($val): ltrimstr($val) | rtrimstr($val);
def pick(pathexps): . as $top | reduce path(pathexps) as $p (null; setpath($p; $top | getpath($p)));
def debug(msg): (msg | debug | empty), .;
def match(re; mode): _match_impl(re; mode; false)|.[];
def match($val): ($val|type) as $vt | if $vt == "string" then match($val; null)
   elif $vt == "array" and ($val | length) > 1 then match($val[0]; $val[1])
   elif $vt == "array" and ($val | length) > 0 then match($val[0]; null)
   else error( $vt + " not a string or array") end;
def test(re; mode): _match_impl(re; mode; true);
def test($val): ($val|type) as $vt | if $vt == "string" then test($val; null)
   elif $vt == "array" and ($val | length) > 1 then test($val[0]; $val[1])
   elif $vt == "array" and ($val | length) > 0 then test($val[0]; null)
   else error( $vt + " not a string or array") end;
def capture(re; mods): match(re; mods) | reduce ( .captures | .[] | select(.name != null) | { (.name) : .string } ) as $pair ({}; . + $pair);
def capture($val): ($val|type) as $vt | if $vt == "string" then capture($val; null)
   elif $vt == "array" and ($val | length) > 1 then capture($val[0]; $val[1])
   elif $vt == "array" and ($val | length) > 0 then capture($val[0]; null)
   else error( $vt + " not a string or array") end;
def scan($re; $flags):
  match($re; "g" + $flags)
    | if (.captures|length > 0)
      then [ .captures | .[] | .string ]
      else .string
      end;
def scan($re): scan($re; null);
def split($re; flags): [ splits($re; flags) ];
def truncate_stream(stream):
  . as $n | null | stream | . as $input | if (.[0]|length) > $n then setpath([0];$input[0][$n:]) else empty end;
]==]
local PRELUDE_ENV
local prelude_keys = {}
function M.prelude_has(key) return prelude_keys[key] ~= nil end
local function prelude_env()
  if PRELUDE_ENV then return PRELUDE_ENV end
  local ast = parse_program(PRELUDE .. " .")
  local env = { funcs = {} }
  local node = ast
  while node.t == "def" do
    local key = node.name .. "/" .. #node.params
    env.funcs[key] = { params = node.params, body = node.body, env = env }
    prelude_keys[key] = true
    node = node.rest
  end
  -- error/1 native is better (message value); remove prelude copy
  env.funcs["error/1"] = nil; prelude_keys["error/1"] = nil
  PRELUDE_ENV = env
  return env
end

local environ_cache
function M.environ()
  if CTX.environ then
    if CTX.env_obj then return CTX.env_obj end
    local o = newobj()
    for key, val in CTX.environ() do oset(o, key, sanitize_utf8(val)) end
    CTX.env_obj = o
    return o
  end
  if environ_cache then return environ_cache end
  local o = newobj()
  local f = io.open("/proc/self/environ", "rb")
  if f then
    local s = f:read("a"); f:close()
    for entry in s:gmatch("([^%z]+)") do
      local key, val = entry:match("^([^=]*)=(.*)$")
      if key then oset(o, key, sanitize_utf8(val)) end
    end
  end
  environ_cache = o
  return o
end

-- Name resolution before anything runs (jq 1.7.1 block_compile / expand_call_arglist): undefined functions,
-- variables and labels are compile errors (exit 3, no output). As in jq, a block's own code is checked first and
-- its subfunctions (def bodies, call arguments) only when that found nothing; a def nothing calls is dropped
-- unchecked (block_drop_unreferenced). -> list of {msg, pos}
local function resolve_names(ast, globals, imports)
  local queued = {}
  local all = {}
  local function has_func(sc, key)
    while sc and sc ~= PRELUDE_ENV do
      if sc.funcs and sc.funcs[key] then return sc.funcs[key] end
      sc = sc.parent
    end
    return BUILTIN[key] ~= nil or prelude_keys[key] ~= nil
  end
  local function has_name(sc, field, name)
    while sc do
      if sc[field] and sc[field][name] then return true end
      sc = sc.parent
    end
    return false
  end
  local block
  -- a constant key that is not a string (jq: gen_const_object / gen_destructure)
  local function constkey(key, ctx)
    while key.t == "paren" do key = key.e end
    if key.t == "lit" and key.pos and kind(key.v) ~= "string" then
      ctx.errs[#ctx.errs + 1] = { msg = "Cannot use " .. kind(key.v) .. " (" .. tojson(key.v) .. ") as object key", pos = key.pos, len = key.len }
    end
  end
  local function walk(n, sc, ctx)
    if type(n) ~= "table" then return end
    local t = n.t
    if t == "call" then
      local key = n.name .. "/" .. #n.args
      local f = has_func(sc, key)
      if not f then
        -- a jq 1.7.1 builtin this engine lacks compiles (jq would run it) and fails loudly only when evaluated
        if not JQ18[key] then
          ctx.errs[#ctx.errs + 1] = { msg = key .. " is not defined", pos = n.pos, len = n.len }
        end
      elseif type(f) == "table" and not queued[f] then
        queued[f] = true
        local inner = { parent = f.env, funcs = {}, vars = {} }
        for _, p in ipairs(f.params) do
          inner.funcs[p.name .. "/0"] = true
          if p.var then inner.vars[p.name] = true end
        end
        ctx.subs[#ctx.subs + 1] = { f.body, inner }
      end
      for _, a in ipairs(n.args) do ctx.subs[#ctx.subs + 1] = { a, sc } end
    elseif t == "var" then
      if n.name ~= "ENV" and not globals[n.name] and not has_name(sc, "vars", n.name) then
        ctx.errs[#ctx.errs + 1] = { msg = "$" .. n.name .. " is not defined", pos = n.pos, len = n.len }
      end
    elseif t == "break" then
      if not has_name(sc, "labels", n.name) then
        ctx.errs[#ctx.errs + 1] = { msg = "$*label-" .. n.name .. " is not defined", pos = n.pos, len = n.len }
      end
    elseif t == "def" then
      local key = n.name .. "/" .. #n.params
      local outer = { parent = sc, funcs = {} }
      outer.funcs[key] = { body = n.body, params = n.params, env = outer }
      walk(n.rest, outer, ctx)
    elseif t == "as" or t == "asalt" or t == "reduce" or t == "foreach" then
      walk(n.src, sc, ctx)
      local psc = { parent = sc, vars = {} }
      local function pat(p)
        if p.t == "pvar" then psc.vars[p.name] = true
        elseif p.t == "parr" then for _, e in ipairs(p.elems) do pat(e) end
        elseif p.t == "pobj" then
          for _, e in ipairs(p.entries) do
            if e.bind then psc.vars[e.bind] = true end
            constkey(e.key, ctx)
            if e.key.t ~= "lit" then walk(e.key, psc, ctx) end
            if e.pat then pat(e.pat) end
          end
        end
      end
      for _, p in ipairs(n.pats or { n.pat }) do pat(p) end
      if t == "as" or t == "asalt" then walk(n.body, psc, ctx)
      else walk(n.init, sc, ctx); walk(n.upd, psc, ctx); walk(n.ext, psc, ctx) end
    elseif t == "label" then
      walk(n.body, { parent = sc, labels = { [n.name] = true } }, ctx)
    elseif t == "str" then
      for _, part in ipairs(n.parts) do if type(part) == "table" then walk(part.e, sc, ctx) end end
    elseif t == "object" then
      for _, e in ipairs(n.entries) do constkey(e.key, ctx); walk(e.key, sc, ctx); walk(e.val, sc, ctx) end
    elseif t == "if" then
      for _, c in ipairs(n.conds) do walk(c[1], sc, ctx); walk(c[2], sc, ctx) end
      walk(n.els, sc, ctx)
    else
      for _, f in ipairs({ "target", "key", "from", "to", "a", "b", "e", "body", "catch", "lhs", "rhs" }) do
        if n[f] then walk(n[f], sc, ctx) end
      end
    end
  end
  block = function(n, sc)
    local ctx = { errs = {}, subs = {} }
    walk(n, sc, ctx)
    for _, e in ipairs(ctx.errs) do all[#all + 1] = e end
    if #ctx.errs == 0 then for _, sub in ipairs(ctx.subs) do block(sub[1], sub[2]) end end
  end
  block(ast, imports)
  return all
end
-- "MSG at <top-level>, line N:\nLINE" + one space per byte before the location (locfile_locate)
-- at: where the search for the line begins, {ls, line} of an earlier error of the same text (kept up to date here)
local function locate(src, pos, msg, len, at)
  if pos > #src then pos = math.max(#src, 1) end
  local ls, line = 1, 1
  if at and at.ls and at.ls <= pos then ls, line = at.ls, at.line end
  while true do
    local nl = src:find("\n", ls, true)
    if not nl or nl >= pos then break end
    ls = nl + 1; line = line + 1
  end
  if at then at.ls, at.line = ls, line end
  local le = src:find("\n", ls, true)
  local text = src:sub(ls, le and le - 1 or #src)
  text = text:match("^[^%z]*")
  len = math.max(1, math.min(len or 1, #text - (pos - ls)))
  return msg .. " at <top-level>, line " .. line .. ", column " .. (pos - ls + 1) .. ":\n    " .. text .. "\n    "
    .. string.rep(" ", pos - ls) .. string.rep("^", len)
end
---------------------------------------------------------------------------------------------------------------
-- public API
---------------------------------------------------------------------------------------------------------------
-- compile: returns prog = {ast, env}
function M.compile(src, opts)
  opts = opts or {}
  -- (jq reads the program text as a jv string: bad UTF-8 becomes U+FFFD)
  src = sanitize_utf8(src)
  local okp, ast, meta = pcall(parse_program, src)
  if not okp then
    local e = ast
    if type(e) == "table" and e.compile and e.pos then error({ compile_errors = { locate(src, e.pos, "jq: error: " .. e.compile, e.len) } }, 0) end
    error(e, 0)
  end
  local env = { parent = prelude_env(), vars = {} }
  local named = newobj()
  for _, kv in ipairs(opts.named or {}) do env.vars[kv[1]] = kv[2]; oset(named, kv[1], kv[2]) end
  local globals = { ARGS = true }
  for key in pairs(env.vars) do globals[key] = true end
  local imports
  if opts.readfile then
    local link = R.need("jq_modules")(opts, env)
    imports = link(meta, opts.origin, 0)
  elseif #meta.v.deps > 0 then unsupported("modules in embedded jq") end
  local errs = resolve_names(ast, globals, imports)
  if #errs > 0 then
    local msgs, at = {}, {}
    for i, e in ipairs(errs) do msgs[i] = locate(src, e.pos, "jq: error: " .. e.msg, e.len, at) end
    error({ compile_errors = msgs }, 0)
  end
  local args = newobj()
  oset(args, "positional", newarr(opts.positional or {}))
  oset(args, "named", named)
  env.vars["ARGS"] = args
  env.vars["__prog_name"] = nil
  return { ast = ast, env = imports or env }
end
-- the program's syntax and names, nothing compiled (dialectsh --check on a dsh jq { } block): -> a list of
-- {pos = byte index in src, msg = text}, empty when it is good; vars: the names of the variables bound from outside
function M.syntax(src, vars)
  if src:find("[\128-\255]") then src = sanitize_utf8(src) end
  local okp, ast, meta = pcall(parse_program, src)
  if not okp then
    local e = ast
    if type(e) == "table" and e.compile then return { { pos = e.pos or #src + 1, msg = e.compile } } end
    if type(e) == "table" and e.unsupported then return { { pos = #src + 1, msg = "unsupported: " .. tostring(e.unsupported) } } end
    -- (an empty program: the parser's own message, as jq.compile gives it)
    if type(e) == "table" and e.compile_errors then
      local o = {}
      for i, m in ipairs(e.compile_errors) do o[i] = { pos = #src + 1, msg = (tostring(m):gsub("^jq: error: ", "")) } end
      return o
    end
    error(e, 0)
  end
  local globals = { ARGS = true }
  if #meta.v.deps > 0 then return { { pos = 1, msg = "unsupported: modules in embedded jq" } } end
  for _, n in ipairs(vars or {}) do globals[n] = true end
  local o = {}
  for i, e in ipairs(resolve_names(ast, globals)) do o[i] = { pos = e.pos, msg = e.msg } end
  return o
end
-- exec: calls emit(value) for each output; errors propagate as {jqerr=}, {unsupported=}, {compile=}
function M.exec(prog, input, emit, ctx)
  local saved = CTX
  ctx = ctx or {}
  if not ctx.err then ctx.err = stderr_write end
  CTX = ctx
  local ok, e = pcall(ev, prog.ast, input, prog.env, function(v) emit(v) end, nil)
  CTX = saved
  if not ok then
    if type(e) == "table" and e.brk then error({ jqerr = "break" }, 0) end
    -- jq's own stack lives on the heap; ours is Lua's, so very deep non-tail recursion is refused loudly
    if type(e) == "string" and (e:find("stack overflow", 1, true) or e:find("error in error handling", 1, true)) then
      unsupported("recursion or nesting deeper than dialectsh's jq evaluator allows (Lua stack exhausted)")
    end
    error(e, 0)
  end
end

-- the stream events of a value ([path, leaf] and closing [path]), as --stream hands them out
function M.tostream_list(v)
  local out = {}
  M.tostream(v, function(e) out[#out + 1] = e end)
  return out
end
-- -C colours: jq 1.8's defaults for null:false:true:numbers:strings:arrays:objects:object keys, then $JQ_COLORS
-- over them field by field; a field other than digits and ';' rejects the whole setting (defaults + jq's warning)
local DEFCOLORS = { "0;90", "0;39", "0;39", "0;39", "0;32", "1;39", "1;39", "1;34" }
function M.colors(spec)
  local c, warn = {}, nil
  for i, d in ipairs(DEFCOLORS) do c[i] = d end
  if spec and spec ~= "" then
    local i = 0
    for f in (spec .. ":"):gmatch("([^:]*):") do
      i = i + 1
      if i > 8 then break end
      if not f:match("^[0-9;]*$") or #f > 12 then
        for j, d in ipairs(DEFCOLORS) do c[j] = d end
        warn = "Failed to set $JQ_COLORS\n"
        break
      end
      -- (an empty object-key field keeps its default)
      if not (i == 8 and f == "") then c[i] = f end
    end
  end
  for i = 1, 8 do c[i] = "\27[" .. c[i] .. "m" end
  return c, warn
end
function M.errmsg(e)
  if type(e) ~= "table" then return tostring(e) end
  if e.unsupported then return "jq-lite: unsupported: " .. e.unsupported end
  if e.compile then return "jq: error: " .. e.compile end
  if e.parse then return "jq: error: " .. e.parse end
  if e.jqerr ~= nil then
    if kind(e.jqerr) == "string" then return "jq: error: " .. e.jqerr end
    return "jq: error (not a string): " .. tojson(e.jqerr)
  end
  return tostring(e)
end

return M
