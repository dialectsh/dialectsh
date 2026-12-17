-- SPDX-License-Identifier: MIT
-- nu/cmds.lua: builtin commands as a table with metadata (name, input kind, argument shapes, flags). MIT
-- ins: "stream" (lazy items), "list" (materialised), "value" (one value; lists map over items), "any", "none".
-- "manual" forwards block input or calls N.input only when it uses that input.
-- Every invocation goes through N.call, which calls R.hook({kind="exec"}) like sh does.
local N = R.need("value")
local NULL, throw, fail, list, rec, rset = N.NULL, N.throw, N.fail, N.list, N.rec, N.rset
local mtype, concat = math.type, table.concat
local C = {}
N.C = C

local function def(name, o, fn) o.name = name o.fn = fn o.ins = o.ins or "any" o.pos = o.pos or {} C[name] = o end
-- the table adapter (rt/vtable.lua), loaded on first use: table commands run on the shared store where nu's rules
-- and the store's agree, and otherwise keep their code below
local VT_
local function VT() VT_ = VT_ or R.need("vtable") return VT_ end
local function isclosure(v) return type(v) == "table" and v.t == "closure" end
-- x cannot be converted to the type ty (help: nu's hint, if any)
local function noconv(x, ty, help) fail("nu::shell::cant_convert", "Can't convert to "..ty..".", "can't convert "..N.describe(x).." to "..ty, help) end
N.noconv = noconv
-- a command given input it does not take (what: nu's list of the input types it does take)
local function badinput(x, what)
  fail("nu::shell::only_supports_this_input_type", "Input type not supported.", "only "..what.." input data is supported", nil, {{"input_type", N.describe(x)}})
end
N.badinput = badinput
local function needclosure(v, who) if not isclosure(v) then noconv(v, "Closure") end return v end
local function needint(v, who) if mtype(v) ~= "integer" then noconv(v, "int") end return v end
-- a range used as row or character positions must be an int range
local function intrange(r) if r.fl then fail("nu::shell::type_mismatch", "Type mismatch.", "expected an int range") end return r end
local function needstr(v, who) if type(v) ~= "string" then noconv(v, "string") end return v end
local function isrec(v) return type(v) == "table" and v.t == "rec" end
local function isstream(v) return type(v) == "table" and v.t == "stream" end
local function islist(v) return type(v) == "table" and v.t == "list" end
local function call(cl, a, b, c) return cl.f(a, a, b, c) end -- closure(item) with $in = item
local function val(x) return N.val(x) end
local function topath(v)
  if type(v) == "table" and v.t == "cpv" then return v.path end
  if type(v) == "string" then return {{k=v}} end
  if mtype(v) == "integer" then return {{k=v}} end
  throw("expected a cell path, got "..N.typeof(v))
end
N.topath = topath
local function pathstr(p) local o = {} for i, e in ipairs(p) do o[i] = tostring(e.k) end return concat(o, ".") end
local function mapover(v, f) -- scalar commands map over lists
  if isstream(v) then return N.map(v, f) end
  v = val(v)
  if islist(v) then local o = list() for i = 1, #v do o[i] = f(v[i]) end return o end
  return f(v)
end
-- Pull the source outside the protected call. Under do -i only a failed
-- row becomes null, including when a later command pulls it.
local function maprows(S, inp, convert)
  return N.map(inp, function(r)
    if not S.nupipe or S.nuignore_errors ~= S.nupipe then return convert(r) end
    local ok, v = pcall(convert, r)
    if ok then return v end
    if type(v) ~= "table" or v.k ~= "err" or v.unsup then error(v, 0) end
    if S.nupipe.files then S.nupipe.files.failed = true end
    return NULL
  end)
end
-- the offset of a zone at a time (datetimes, below)
local zoneoff
function N.zoneoff(S, t, zone) return zoneoff(S, t, zone) end
local function stable_sort(t, lt)
  local n = #t local idx = {} for i = 1, n do idx[i] = i end
  table.sort(idx, function(a, b) if lt(t[a], t[b]) then return true end if lt(t[b], t[a]) then return false end return a < b end)
  local o = {} for i = 1, n do o[i] = t[idx[i]] end return o
end

-- control / misc -------------------------------------------------------------------------------
def("echo", {ins="none", rest="any", out="value"}, function(S, inp, a)
  if #a == 0 then return "" elseif #a == 1 then return a[1] end
  local o = list() for i = 1, #a do o[i] = a[i] end return o
end)
def("print", {ins="manual", rest="any", flags={noeol={short="n"}, stderr={short="e"}}, out="none"}, function(S, inp, a, f)
  if #a > 0 then
    if type(inp) ~= "table" or inp.t ~= "blockinput" then N.close(inp) end
  else inp = N.input(S, inp) end
  local parts = {}
  -- a byte stream piped in (an external's output, open --raw, str join) goes out as it is, no newline added (nu 0.117)
  if #a == 0 and type(inp) == "table" and inp.t == "bytes" then
    local fd = f.stderr and (S.nuerr or 2) or 1
    while true do local d = N.bytes_read(inp) if d == nil then break end if d ~= "" then N.write(fd, d) end end
    return NULL
  end
  local vs = #a == 0 and {val(inp)} or a
  local eol = not f.noeol
  for i = 1, #vs do
    local v = val(vs[i])
    -- nothing prints nothing, not even its newline (nu 0.117)
    if v ~= NULL and v ~= nil then
      local s = N.display(v)
      -- a hex dump ends its line even with -n, as nu's
      if f.noeol and type(v) == "table" and v.t == "bin" then s = s.."\n" end
      parts[#parts + 1] = s
    end
  end
  if #parts == 0 then return NULL end
  N.write(f.stderr and (S.nuerr or 2) or 1, concat(parts, eol and "\n" or "")..(eol and "\n" or ""))
  return NULL
end)
-- an external's exit status is dropped with its output (nu)
def("ignore", {ins="any", out="none"}, function(S, inp) if type(inp) == "table" and inp.t == "bytes" then inp.chk = false end N.drain(inp) return NULL end)
def("describe", {ins="any", flags={}}, function(S, inp)
  if type(inp) == "table" and inp.t == "bytes" then N.close(inp) end
  if type(inp) == "table" and inp.asstring then return "string (stream)" end
  if type(inp) == "table" and inp.t == "bytes" then return inp.rawfile and "byte stream" or (inp.exact and "string" or "byte stream") end
  local st = type(inp) == "table" and inp.t == "stream"
  return N.describe(val(inp))..(st and " (stream)" or "")
end)
def("do", {ins="manual", pos={"closure"}, rest="any", flags={ignore_errors={short="i"}, capture_errors={short="c"}}, out="any"}, function(S, inp, a, f)
  local cl = needclosure(a[1], "do")
  local input, guard <close> = N.doinput(S, inp)
  local args = {table.unpack(a, 2)}
  local miss = cl.req and cl.req[#args + 1]
  local function need() if miss then fail("nu::shell::missing_parameter", "Missing parameter: "..miss..".", "missing parameter: "..miss) end end
  if f.ignore_errors then
    -- Only ignore row errors while pulling the result back in this pipeline.
    local previous = S.nuignore_errors
    S.nuignore_errors = S.nupipe
    local ok, r = pcall(function()
      need()
      local r = cl.f(input, table.unpack(args))
      -- an external's output stays a stream (for `complete`); its exit status is no longer an error
      if type(r) == "table" and r.t == "bytes" and r.p then r.chk = false return r end
      return val(r)
    end)
    S.nuignore_errors = previous
    if ok then return r end
    if type(r) == "table" and r.k == "err" and not r.unsup then
      -- A lazy conversion can fail in val after the closure returned its reads.
      N.failedfiles(S.nupipe)
      return NULL
    end
    error(r, 0)
  end
  need()
  local r = cl.f(input, table.unpack(args))
  -- -c: an external runs to its end here, and a non-zero exit status is the error (also under `complete`)
  if f.capture_errors and type(r) == "table" and r.t == "bytes" and r.p and r.p.id then
    local p, out = r.p, {}
    while true do local d = p.read() if d == nil then break end out[#out + 1] = d end
    local st = p.finish(true)
    if st ~= 0 then fail("nu::shell::non_zero_exit_code", "External command had a non-zero exit code", "exited with code "..st, nil, {{"exit_code", st}}, true) end
    local i = 0
    r.p = {id=true, held=true, errcap=p.errcap, errbuf=p.errbuf, read=function() i = i + 1 return out[i] end, finish=function() return st end}
  end
  return r
end)
def("with-env", {ins="manual", pos={"any", "closure"}, out="any"}, function(S, inp, a)
  local e, cl = a[1], needclosure(a[2], "with-env")
  local sc <close> = N.scope(S)
  if isrec(e) then for _, k in ipairs(e.k) do N.envset(S, k, e.v[k]) end
  elseif islist(e) and #e % 2 == 0 then for i = 1, #e, 2 do N.envset(S, e[i], e[i + 1]) end
  else throw("with-env: expected a record") end
  local input, guard <close> = N.doinput(S, inp)
  local r = cl.f(input)
  -- an external's output stays a byte stream (started inside the scope, so it saw the variables)
  if type(r) == "table" and r.t == "bytes" then return r end
  return val(r)
end)
def("load-env", {ins="manual", pos={"any"}, out="none"}, function(S, inp, a)
  local e = a[1] if e == nil then e = val(N.input(S, inp)) end
  if not isrec(e) then throw("load-env: expected a record") end
  for _, k in ipairs(e.k) do N.envset(S, k, e.v[k]) end return NULL
end)
def("cd", {ins="none", pos={"any"}, out="none"}, function(S, inp, a) N.cd(S, a[1] ~= nil and N.to_str(a[1]) or nil) return NULL end)
def("pwd", {ins="none", out="value"}, function(S)
  local d = S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd()
  if not d or d == "" or not vp.stat(d) then fail("nu::shell::error", "$env.PWD points to a non-existent directory", "$env.PWD = "..tostring(d or ""), "Use `cd` to reset $env.PWD into a good state") end
  return d end)
def("sleep", {ins="none", pos={"any"}, out="none"}, function(S, inp, a)
  local d = a[1] if not (type(d) == "table" and d.t == "dur") then throw("sleep: expected a duration") end
  vp.sleep(d.n / 1e9) return NULL end)
def("error make", {ins="none", pos={"any"}, flags={unspanned={short="u"}}, out="none"}, function(S, inp, a)
  local r = a[1]
  if type(r) == "string" then local v = N.rec() N.rset(v, "msg", r) error({k="err", msg=r, value=v, status=1}, 0) end
  if not isrec(r) then fail("nu::shell::cant_convert", "Can't convert to record.", "can't convert "..N.describe(r).." to record") end
  local m = r.v.msg
  if m == nil then N.colerr("msg") end
  if type(m) ~= "string" then fail("nu::shell::cant_convert", "Can't convert to string.", "can't convert "..N.typeof(m).." to string") end
  local function opt(k) local x = r.v[k] if x == nil or x == NULL then return nil end
    if type(x) ~= "string" then fail("nu::shell::cant_convert", "Can't convert to string.", "can't convert "..N.typeof(x).." to string") end return x end
  local code, help = opt("code"), opt("help")
  local lab = r.v.label
  if isrec(lab) and type(lab.v.text) == "string" then lab = lab.v.text else lab = nil end
  local v = N.copyrec(r)
  error({k="err", msg=m, value=v, status=1, code=code, help=help, label=lab}, 0)
end)
def("complete", {ins="any", out="value"}, function(S, inp) return N.complete(S, inp) end)
def("sh", {ins="any", pos={"string"}, out="bytes", lang="sh"}, function(S, inp, a, f, o) return N.sh(S, needstr(a[1], "sh"), inp, o) end)
def("run-external", {ins="any", rest="any", out="bytes"}, function(S, inp, a, f, o)
  local argv = {} for i = 1, #a do argv[i] = N.to_str(a[i]) end
  return N.ext(S, argv, inp, o)
end)
def("exit", {ins="none", pos={"any"}, out="none"}, function(S, inp, a) N.exitcode(N.isnull(a[1]) and 0 or needint(a[1])) return NULL end)
function N.exitcode(n) error({k="exit", n=(n or 0) & 255}, 0) end

-- iteration ----------------------------------------------------------------------------------------
def("each", {ins="stream", pos={"closure"}, flags={["keep-empty"]={short="k"}, flatten={short="f"}}, out="stream"}, function(S, inp, a, f)
  local cl = needclosure(a[1], "each")
  local keep = f["keep-empty"]
  if inp == NULL or inp == nil then return NULL end
  if type(inp) ~= "table" or not (inp.t == "list" or inp.t == "stream" or inp.t == "range") then
    -- a single value: closure runs once, result is not wrapped in a list
    local r = call(cl, inp)
    if f.flatten and keep and type(r) == "table" and r.t == "stream" then return r end
    if f.flatten and not keep and type(r) == "table" and (r.t == "list" or r.t == "stream") then
      local nx, c = N.iter(r)
      return N.stream(function()
        while true do local v = nx() if v == nil or v ~= NULL then return v end end
      end, c)
    end
    r = val(r) if r == nil then r = NULL end return r
  end
  if f.flatten then
    local nx, cl_ = N.iter(inp)
    local inner, closeinner
    return N.stream(function()
      while true do
        if inner then
          local v = inner()
          if v ~= nil then
            if v ~= NULL or keep then return v end
          else
            if closeinner then closeinner() end
            inner, closeinner = nil, nil
          end
        end
        if not inner then
          local v = nx() if v == nil then return nil end
          local r = call(cl, v)
          if type(r) == "table" and r.t == "bytes" then
            local s = r.exact and r.val or N.bytes_all(r)
            r = s == "" and NULL or utf8.len(s) and s or N.bin(s)
          end
          inner, closeinner = N.iter(r)
        end
      end
    end, function() if closeinner then closeinner() end if cl_ then cl_() end end)
  end
  return maprows(S, inp, function(v)
    local r = val(call(cl, v))
    if r == nil then r = NULL end
    if r ~= NULL or keep then return r end
  end)
end)
def("items", {ins="any", pos={"closure"}, out="stream"}, function(S, inp, a)
  local r = val(inp) local cl = needclosure(a[1], "items")
  if not isrec(r) then throw("items: expected a record") end
  local i = 0
  return N.stream(function() i = i + 1 local k = r.k[i] if not k then return nil end local x = val(cl.f(NULL, k, r.v[k])) return x == nil and NULL or x end)
end)
def("where", {ins="stream", pos={"rowcond"}, out="stream"}, function(S, inp, a)
  local cl = needclosure(a[1], "where")
  if type(inp) == "table" and inp.t == "stream" and inp.ts then return VT().where(S, inp, cl, call) end
  return maprows(S, inp, function(v)
    local r = val(call(cl, v))
    if type(r) ~= "boolean" then throw("where: the condition must be a boolean, got "..N.typeof(r)) end
    if r then return v end
  end)
end)
def("reduce", {ins="stream", pos={"closure"}, flags={fold={short="f", val="any"}}, out="value"}, function(S, inp, a, f)
  local cl = needclosure(a[1], "reduce")
  local nx, c = N.iter(inp)
  local acc = f.fold
  if acc == nil then acc = nx() if acc == nil then if c then c() end throw("reduce: empty input without --fold") end end
  while true do
    local v = nx() if v == nil then break end
    acc = val(cl.f(acc, v, acc))
  end
  if c then c() end
  return acc
end)
def("any", {ins="stream", pos={"closure"}, out="value"}, function(S, inp, a)
  local cl = needclosure(a[1], "any") local nx, c = N.iter(inp)
  while true do local v = nx() if v == nil then break end if val(call(cl, v)) == true then if c then c() end return true end end
  return false
end)
def("all", {ins="stream", pos={"closure"}, out="value"}, function(S, inp, a)
  local cl = needclosure(a[1], "all") local nx, c = N.iter(inp)
  while true do local v = nx() if v == nil then break end if val(call(cl, v)) ~= true then if c then c() end return false end end
  return true
end)
def("enumerate", {ins="stream", out="stream"}, function(S, inp)
  local nx, c = N.iter(inp) local i = -1
  return N.stream(function() local v = nx() if v == nil then return nil end i = i + 1 local r = rec() rset(r, "index", i) rset(r, "item", v) return r end, c)
end)
def("zip", {ins="stream", pos={"any"}, out="stream"}, function(S, inp, a)
  local nx, c = N.iter(inp)
  local o = a[1]
  if isclosure(o) then o = o.f(NULL) end
  local ny, c2 = N.iter(o)
  return N.stream(function() local x = nx() if x == nil then return nil end local y = ny() if y == nil then return nil end return list{x, y} end,
    function() if c then c() end if c2 then c2() end end)
end)

-- slicing ---------------------------------------------------------------------------------------------
-- the input of a slicing command as nu checks it at run time: an external's bytes are binary (a stream), a
-- list, stream, binary or (where ok) range passes, anything else is nu's only_supports_this_input_type
local function slicein(inp, what, range)
  if type(inp) == "table" then
    local t = inp.t
    if t == "bytes" and not inp.asstring then return {t="bin", s=inp.val or N.bytes_all(inp), stream=true} end
    if t == "list" or t == "stream" or t == "bin" or (range and t == "range") then return inp end
  end
  fail("nu::shell::only_supports_this_input_type", "Input type not supported.", "only "..what.." input data is supported")
end
local function needpos(n)
  if n < 0 then fail("nu::shell::needs_positive_value", "Negative value passed when positive one is required", "use a positive value") end
  return n
end
local function nonzero(n, why) if n == 0 then fail("nu::shell::incorrect_value", "Incorrect value.", why) end return n end
local function take_n(inp, n)
  local nx, c = N.iter(inp) local k = 0
  return N.stream(function() if k >= n then if c then c() c = nil end return nil end local v = nx() if v == nil then return nil end k = k + 1 return v end,
    function() if c then c() end end)
end
def("first", {ins="stream", pos={"int?"}, out="any"}, function(S, inp, a)
  inp = slicein(inp, "list<any>, binary, and range", true)
  if inp.t == "bin" then
    if a[1] == nil then if inp.s == "" then return NULL end return inp.s:byte(1) end
    return {t="bin", s=inp.s:sub(1, needpos(needint(a[1], "first"))), stream=inp.stream}
  end
  local ts = inp.t == "stream" and inp.ts
  if a[1] == nil then
    if ts then return VT().first(inp) end
    local nx, c = N.iter(inp) local v = nx() if c then c() end
    if v == nil then return NULL end return v
  end
  local n = needint(a[1], "first") if n < 0 then fail("nu::shell::needs_positive_value", "Negative value passed when positive one is required", "use a positive value") end
  if ts then return VT().take(inp, n) end
  -- Preserve the eager list shape of a decoded JSON array.
  local files = S.nupipe and S.nupipe.files
  if islist(inp) and files and files.decoded == "list" then return N.collect(take_n(inp, n)) end
  return take_n(inp, n)
end)
C.take = {name="take", ins="stream", pos={"any"}, out="stream", fn=function(S, inp, a)
  inp = slicein(inp, "table, list<any>, binary, and range", true)
  local n = needpos(needint(a[1], "take"))
  if inp.t == "bin" then return {t="bin", s=inp.s:sub(1, n), stream=inp.stream} end
  if inp.t == "stream" and inp.ts then return VT().take(inp, n) end
  return take_n(inp, n)
end}
def("last", {ins="any", pos={"any"}, out="any"}, function(S, inp, a)
  inp = slicein(inp, "list<any>, binary, and range", true)
  if inp.t == "bin" then
    if a[1] == nil then if inp.s == "" then return NULL end return inp.s:byte(-1) end
    local n = needpos(needint(a[1], "last"))
    return {t="bin", s=n == 0 and "" or inp.s:sub(-n), stream=inp.stream}
  end
  if inp.t == "stream" and inp.ts then return VT().last(inp, a[1] ~= nil and needpos(needint(a[1], "last")) or nil) end
  inp = N.collect(inp)
  if a[1] == nil then if #inp == 0 then return NULL end return inp[#inp] end
  local n = needpos(needint(a[1], "last")) local o = list() for i = math.max(1, #inp - n + 1), #inp do o[#o + 1] = inp[i] end return o
end)
def("skip", {ins="stream", pos={"any"}, out="stream"}, function(S, inp, a)
  inp = slicein(inp, "table, binary, and list<any>")
  local n = a[1] == nil and 1 or needpos(needint(a[1], "skip"))
  if inp.t == "bin" then return {t="bin", s=inp.s:sub(n + 1), stream=inp.stream} end
  if inp.t == "stream" and inp.ts then return VT().skip(inp, n) end
  local nx, c = N.iter(inp) local skipped = false
  return N.stream(function()
    if not skipped then skipped = true for _ = 1, n do if nx() == nil then return nil end end end
    return nx() end, c)
end)
-- Positions are zero-based. Stop before asking the producer for a row past the last one needed.
local function positions(inp, last, keep)
  if not (islist(inp) or isstream(inp) or type(inp) == "table" and inp.t == "range") then badinput(inp, "list or table") end
  local nx, close = N.iter(inp)
  local i = -1
  local out = N.stream(function()
    while i < last do
      local v = nx() if v == nil then return nil end
      i = i + 1
      if keep(i) then return v end
    end
  end, close)
  if islist(inp) then return N.collect(out) end
  return out
end
def("drop nth", {ins="stream", rest="any", out="list"}, function(S, inp, a)
  local gone, ranges, last = {}, {}, math.huge
  for _, x in ipairs(a) do
    if mtype(x) == "integer" then gone[x] = true
    elseif type(x) == "table" and x.t == "range" then
      if x.fl then fail("nu::shell::unsupported_input", "Unsupported input", "drop nth: expected int ranges") end
      local lo, hi = x.from or 0, x.to
      if lo < 0 or hi and (hi < lo or x.excl and hi == lo) then
        fail("nu::shell::unsupported_input", "Unsupported input", "drop nth: expected increasing row numbers")
      end
      if hi then ranges[#ranges + 1] = {lo, x.excl and hi - 1 or hi}
      else last = math.min(last, lo - 1) end
    else throw("drop nth: expected row numbers, got "..N.typeof(x)) end
  end
  return positions(inp, last, function(i)
    if gone[i] then return false end
    for _, r in ipairs(ranges) do if i >= r[1] and i <= r[2] then return false end end
    return true
  end)
end)
def("drop", {ins="any", pos={"any"}, out="list"}, function(S, inp, a)
  inp = slicein(inp, "table, list<any>, and binary")
  local n = a[1] == nil and 1 or needpos(needint(a[1], "drop"))
  if inp.t == "bin" then return N.bin(inp.s:sub(1, math.max(#inp.s - n, 0))) end
  inp = N.collect(inp)
  local o = list() for i = 1, #inp - n do o[i] = inp[i] end return o
end)
for _, nm in ipairs{"take while", "take until", "skip while", "skip until"} do
  local verb, kind = nm:match("(%a+) (%a+)")
  def(nm, {ins="stream", pos={"closure"}, out="stream"}, function(S, inp, a)
    local cl = needclosure(a[1], nm) local nx, c = N.iter(inp)
    local done = false
    return N.stream(function()
      while true do
        local v = nx() if v == nil then return nil end
        if verb == "take" then
          if done then return nil end
          local r = val(call(cl, v)) == true
          if kind == "until" then r = not r end
          if r then return v end done = true if c then c() c = nil end return nil
        else
          if done then return v end
          local r = val(call(cl, v)) == true
          if kind == "until" then r = not r end
          if not r then done = true return v end
        end
      end
    end, c)
  end)
end
def("slice", {ins="stream", pos={"any"}, out="list"}, function(S, inp, a)
  local r = a[1] if not (type(r) == "table" and r.t == "range") then throw("slice: expected a range") end
  intrange(r)
  local from, to = r.from or 0, r.to
  if (isstream(inp) or type(inp) == "table" and inp.t == "range") and from >= 0 and (not to or to >= 0) then
    local last = to and (r.excl and to - 1 or to) or math.huge
    return positions(inp, last, function(i) return i >= from end)
  end
  inp = N.collect(val(inp)) local n = #inp
  if from < 0 then from = n + from end
  if to == nil then to = n - 1 elseif to < 0 then to = n + to end
  if r.excl and r.to ~= nil then to = to - 1 end
  local o = list() for i = math.max(from, 0), math.min(to, n - 1) do o[#o + 1] = inp[i + 1] end return o
end)
def("collect", {ins="stream", pos={"closure"}, out="any"}, function(S, inp, a)
  local l = val(inp)
  if not (type(l) == "table" and l.t == "range") then l = N.collect(l) end
  -- Collecting a fallback after an ignored error cannot complete the failed read.
  N.collectfiles(S.nupipe)
  if a[1] ~= nil then return val(needclosure(a[1], "collect").f(l, l)) end
  return l
end)
def("every", {ins="stream", pos={"any"}, flags={skip={short="s"}}, out="stream"}, function(S, inp, a, f)
  local n = needpos(needint(a[1], "every")) local nx, c = N.iter(inp) local i = -1
  local keep = not f.skip
  return N.stream(function() while true do local v = nx() if v == nil then return nil end i = i + 1 if (n == 0 or i % n == 0) == keep then return v end end end, c)
end)
def("chunk-by", {ins="stream", pos={"closure"}, out="stream"}, function(S, inp, a)
  local cl = needclosure(a[1], "chunk-by")
  local nx, close = N.iter(inp)
  local group, key
  return N.stream(function()
    while true do
      local item = nx()
      if item == nil then local last = group group = nil return last end
      local k = val(call(cl, item))
      if group and N.eq(k, key) then group[#group + 1] = item
      else
        local prev = group
        group, key = list{item}, k
        if prev then return prev end
      end
    end
  end, close)
end)
def("generate", {ins="stream", pos={"closure", "any"}, out="stream"}, function(S, inp, a)
  local cl = needclosure(a[1], "generate") local state = a[2]
  local nx, close
  if not N.isnull(inp) then
    nx, close = N.iter(inp)
    if N.isnull(state) then state = nil end
  elseif state == nil then state = NULL end
  local done = false
  return N.stream(function()
    while not done do
      local r
      if nx then
        local item = nx() if item == nil then done = true return nil end
        r = val(cl.f(NULL, item, state))
      else r = val(cl.f(state, state)) end
      if not isrec(r) then done = true return nil end
      if r.v.next ~= nil then state = r.v.next else done = true end
      if r.v.out ~= nil then return r.v.out end
    end
  end, close)
end)
def("length", {ins="stream", out="value"}, function(S, inp)
  if inp == nil or inp == NULL then return 0 end
  if type(inp) == "table" and inp.t == "list" then return #inp end
  if type(inp) == "table" and inp.t == "stream" and inp.ts then return VT().length(inp) end
  if type(inp) == "table" and inp.t == "bin" then return #inp.s end
  if type(inp) == "table" and (inp.t == "stream" or inp.t == "range") then local nx, c = N.iter(inp) local n = 0 while nx() ~= nil do n = n + 1 end if c then c() end return n end
  throw("Command does not support "..N.describe(val(inp)).." input.")
end)
def("reverse", {ins="any", out="list"}, function(S, inp)
  if type(inp) == "table" and inp.t == "bytes" then throw("unsupported: reverse of an external's output") end
  if not (type(inp) == "table" and (inp.t == "list" or inp.t == "stream")) then slicein(NULL, "list<any>") end
  inp = N.collect(inp) local o = list() for i = #inp, 1, -1 do o[#o + 1] = inp[i] end return o
end)
def("append", {ins="stream", pos={"any"}, out="stream"}, function(S, inp, a)
  local nx, c = N.iter(inp) local second, state = nil, 1
  local extra = a[1]
  return N.stream(function()
    if state == 1 then local v = nx() if v ~= nil then return v end state = 2 second = N.iter(extra) end
    return second()
  end, c)
end)
def("prepend", {ins="stream", pos={"any"}, out="stream"}, function(S, inp, a)
  local first, nx, c = N.iter(a[1]), nil, nil
  nx, c = N.iter(inp) local state = 1
  return N.stream(function()
    if state == 1 then local v = first() if v ~= nil then return v end state = 2 end
    return nx()
  end, c)
end)
-- flatten, after nu's flat_value: a record cell spreads its columns into the row (a clashing name becomes
-- parent_child), a list cell gives one row per item, and with --all a table cell gives one row per inner record
local function twice(k) fail("nu::shell::column_defined_twice", "Record field or table column used twice: "..k, "field redefined here") end
local function flat_value(cols, item, all)
  if islist(item) then return item end
  if not isrec(item) then return {item} end
  local want = {} for _, c in ipairs(cols) do want[c] = true end
  local function need(k) return #cols == 0 or want[k] end
  local function allrecs(l) for j = 1, #l do if not isrec(l[j]) then return false end end return true end
  local retained = {}
  for _, k in ipairs(item.k) do
    local x = item.v[k]
    local will = (isrec(x) and need(k)) or (islist(x) and all and allrecs(x) and need(k))
    if not will then retained[k] = true end
  end
  local reserved = {}
  for _, k in ipairs(item.k) do
    local x = item.v[k]
    if isrec(x) and need(k) then for _, c in ipairs(x.k) do if retained[c] then reserved[k.."_"..c] = true end end end
  end
  local out = rec()
  local function put(r, k, v) if r.v[k] ~= nil then twice(k) end rset(r, k, v) end
  local inner
  for idx, k in ipairs(item.k) do
    local x = item.v[k]
    if isrec(x) then
      if need(k) then
        for _, c in ipairs(x.k) do
          local name = (out.v[c] ~= nil or retained[c] or reserved[c]) and k.."_"..c or c
          put(out, name, x.v[c])
        end
      else put(out, k, x) end
    elseif islist(x) then
      if need(k) and inner then throw("can only flatten one inner list at a time. tried flattening more than one column with inner lists... but is flattened already") end
      if all and allrecs(x) then
        if need(k) then inner = {kind="rows", recs=x, col=k, at=idx - 1} else put(out, k, x) end
      elseif #cols > 0 then
        if want[k] then inner = {kind="entries", items=x, col=k, at=idx - 1} else put(out, k, x) end
      else inner = {kind="entries", items=x, col=k, at=idx - 1} end
    else put(out, k, x) end
  end
  if not inner then return {out} end
  local o = {}
  if inner.kind == "entries" then
    for _, e in ipairs(inner.items) do
      local r, i = rec(), 0
      for _, k in ipairs(out.k) do
        if i == inner.at then put(r, inner.col, e) end
        put(r, k, out.v[k]) i = i + 1
      end
      if i == inner.at then put(r, inner.col, e) end
      o[#o + 1] = r
    end
  else
    for _, ir in ipairs(inner.recs) do
      local r, i = rec(), 0
      local function spread()
        for _, c in ipairs(ir.k) do put(r, (r.v[c] ~= nil or out.v[c] ~= nil) and inner.col.."_"..c or c, ir.v[c]) end
      end
      for _, k in ipairs(out.k) do
        if i == inner.at then spread() end
        put(r, k, out.v[k]) i = i + 1
      end
      if i == inner.at then spread() end
      o[#o + 1] = r
    end
  end
  return o
end
def("flatten", {ins="stream", rest="cellpath", flags={all={}}, out="list"}, function(S, inp, a, f)
  local cols = {} for i, p in ipairs(a) do cols[i] = tostring(topath(p)[1].k) end
  if isstream(inp) then
    local nx, close = N.iter(inp)
    local batch, i = {}, 1
    return N.stream(function()
      while i > #batch do
        local row = nx() if row == nil then return nil end
        batch, i = flat_value(cols, row, f.all), 1
      end
      i = i + 1
      return batch[i - 1]
    end, close)
  end
  inp = N.collect(val(inp))
  if isrec(inp) then inp = list{inp} end
  local o = list()
  for i = 1, #inp do for _, r in ipairs(flat_value(cols, inp[i], f.all)) do o[#o + 1] = r end end
  return o
end)
-- Keep only the previous window. Skip any gap on demand so early close does not pull another row.
local function windows(inp, n, stride, remainder)
  local nx, close = N.iter(inp)
  local prev, eof
  local out = N.stream(function()
    local w = list()
    if prev then
      if stride < #prev then table.move(prev, stride + 1, #prev, 1, w) end
      for i = #prev + 1, stride do if eof or nx() == nil then return nil end end
    end
    while #w < n and not eof do
      local x = nx()
      if x == nil then eof = true else w[#w + 1] = x end
    end
    if #w == 0 or (#w < n and not remainder) then return nil end
    prev = w
    return w
  end, close)
  if isstream(inp) then return out end
  return N.collect(out)
end
def("window", {ins="stream", pos={"any"}, flags={stride={short="s", val="any"}, remainder={short="r"}}, out="list"}, function(S, inp, a, f)
  local n = nonzero(needpos(needint(a[1], "window")), "use a value other than 0")
  local st = f.stride == nil and 1 or nonzero(needpos(needint(f.stride, "window")), "use a value other than 0")
  return windows(inp, n, st, f.remainder)
end)
def("chunks", {ins="any", pos={"any"}, out="list"}, function(S, inp, a)
  -- binary: chunks of bytes
  if type(inp) == "table" and inp.t == "bin" then
    local n = nonzero(needpos(needint(a[1], "chunks")), "`chunk_size` cannot be zero") local o = list()
    if n > 0 then for i = 1, #inp.s, n do o[#o + 1] = N.bin(inp.s:sub(i, i + n - 1)) end end
    return o
  end
  local n = nonzero(needpos(needint(a[1], "chunks")), "`chunk_size` cannot be zero")
  return windows(inp, n, n, true)
end)

-- sorting / grouping -----------------------------------------------------------------------------------
-- natural order: runs of digits compare as numbers (b9 < b10); on equal numbers the first run with fewer leading
-- zeros goes first (x1 < x01 < x001, as nu's natord)
local function natcmp(a, b)
  local i, j, tie = 1, 1, 0
  while i <= #a and j <= #b do
    local da, db = a:match("^%d+", i), b:match("^%d+", j)
    if da and db then
      local x, y = da:gsub("^0+", ""), db:gsub("^0+", "")
      if #x ~= #y then return #x < #y and -1 or 1 end
      if x ~= y then return x < y and -1 or 1 end
      if tie == 0 and #da ~= #db then tie = #da < #db and -1 or 1 end
      i, j = i + #da, j + #db
    else
      local ca, cb = a:sub(i, i), b:sub(j, j)
      if ca ~= cb then return ca < cb and -1 or 1 end
      i, j = i + 1, j + 1
    end
  end
  if i <= #a then return 1 elseif j <= #b then return -1 end
  return tie
end
local function cmpvals(a, b, ic, nat)
  if nat then
    if type(a) == "number" then a = mtype(a) == "integer" and tostring(a) or N.fmtfloat_plain(a) end
    if type(b) == "number" then b = mtype(b) == "integer" and tostring(b) or N.fmtfloat_plain(b) end
  end
  if ic and type(a) == "string" and type(b) == "string" then a, b = N.recase(a, false), N.recase(b, false) end
  if nat and type(a) == "string" and type(b) == "string" then return natcmp(a, b) end
  -- numbers by IEEE total order (NaN last), the rest by nu's order of values: by type, then by value
  if type(a) == "number" and type(b) == "number" then
    if a ~= a or b ~= b then if a ~= a and b ~= b then return 0 end return a ~= a and 1 or -1 end
    return a < b and -1 or (a > b and 1 or 0)
  end
  return N.order(a, b) or 0
end
def("sort", {ins="list", flags={reverse={short="r"}, ["ignore-case"]={short="i"}, values={short="v"}, natural={short="n"}}, out="list"}, function(S, inp, a, f)
  inp = val(inp)
  if isrec(inp) then
    local ks = stable_sort(inp.k, function(x, y)
      if f.values then x, y = inp.v[x], inp.v[y] end
      return cmpvals(x, y, f["ignore-case"], f.natural) < 0
    end)
    if f.reverse then for i = 1, #ks // 2 do ks[i], ks[#ks+1-i] = ks[#ks+1-i], ks[i] end end
    local r = rec() for _, k in ipairs(ks) do rset(r, k, inp.v[k]) end return r
  end
  inp = N.collect(inp)
  local ic = f["ignore-case"]
  local t = table.move(inp, 1, #inp, 1, {})
  -- nu sorts ascending, then reverses the whole list for -r
  local function done(o)
    if f.reverse then local n = #o for i = 1, n // 2 do o[i], o[n + 1 - i] = o[n + 1 - i], o[i] end end
    return list(o)
  end
  -- fast path: homogeneous numbers (no NaN) or strings
  do
    local kind
    for i = 1, #t do local x = t[i] local ty = type(x) if (ty ~= "number" and ty ~= "string") or x ~= x then kind = false break end if kind == nil then kind = ty elseif kind ~= ty then kind = false break end end
    if kind and not f.natural and not (ic and kind == "string") then
      return done(stable_sort(t, function(x, y) return x < y end))
    end
  end
  local ty = #t > 0 and N.tyof(inp)
  if ty and ty.k == "tab" then
    -- a table sorts by its common columns, in order
    if #ty.c == 0 then throw("expected name", {{"help", "requires a cell path or closure to sort data"}}) end
    return done(stable_sort(t, function(x, y)
      for _, col in ipairs(ty.c) do local c = cmpvals(x.v[col[1]], y.v[col[1]], ic, f.natural) if c ~= 0 then return c < 0 end end
      return false
    end))
  end
  return done(stable_sort(t, function(x, y) return cmpvals(x, y, ic, f.natural) < 0 end))
end)
-- a stable merge sort (a later item goes first only when lt says it is less), as Rust's: lt need not be an order
local function merge_sort(t, lt)
  local n = #t
  if n < 2 then return t end
  local src, dst, w = t, {}, 1
  while w < n do
    for lo = 1, n, 2 * w do
      local mid, hi = math.min(lo + w, n + 1), math.min(lo + 2 * w, n + 1)
      local i, j, k = lo, mid, lo
      while i < mid and j < hi do
        if lt(src[j], src[i]) then dst[k] = src[j] j = j + 1 else dst[k] = src[i] i = i + 1 end
        k = k + 1
      end
      while i < mid do dst[k] = src[i] i = i + 1 k = k + 1 end
      while j < hi do dst[k] = src[j] j = j + 1 k = k + 1 end
    end
    src, dst, w = dst, src, w * 2
  end
  return src
end
-- sort-by --custom: a closure (a, b) says whether a goes before b (anything but true is false); cell paths still
-- compare keys
local function sortcustom(inp, a, f)
  local v = val(inp)
  if not (islist(v) or (type(v) == "table" and v.t == "stream")) then badinput(v, "list") end
  v = N.collect(v)
  local cmps = {}
  for i, p in ipairs(a) do
    if isclosure(p) then cmps[i] = function(x, y) return val(p.f(NULL, x, y)) == true and -1 or 1 end
    else local path = topath(p) cmps[i] = function(x, y) return cmpvals(N.getp(x, path), N.getp(y, path), f["ignore-case"], f.natural) end end
  end
  local o = merge_sort(table.move(v, 1, #v, 1, {}), function(x, y)
    for _, c in ipairs(cmps) do local r = c(x, y) if r ~= 0 then return r < 0 end end
    return false
  end)
  local n = #o
  if f.reverse then for i = 1, n // 2 do o[i], o[n + 1 - i] = o[n + 1 - i], o[i] end end
  return list(o)
end
def("sort-by", {ins="stream", rest="cellpath", flags={reverse={short="r"}, ["ignore-case"]={short="i"}, natural={short="n"}, custom={short="c"}}, out="list"}, function(S, inp, a, f)
  if #a == 0 then N.drain(inp) fail("nu::shell::missing_parameter", "Missing parameter: comparator.", "missing parameter: comparator") end
  if not islist(inp) and not isstream(inp) then badinput(inp, "list or table") end
  if f.custom then return sortcustom(inp, a, f) end
  -- (one row is never compared: its keys are not read, nu)
  if islist(inp) and #inp == 1 then return list{inp[1]} end
  local r r, inp = VT().sortby(S, inp, a, f) if r ~= nil then return r end
  inp = N.collect(val(inp))
  local keyfns = {}
  for i, p in ipairs(a) do
    if isclosure(p) then keyfns[i] = function(r) return val(call(p, r)) end
    else local path = topath(p) keyfns[i] = function(r) return N.getp(r, path) end end
  end
  local ic = f["ignore-case"]
  local t = table.move(inp, 1, #inp, 1, {})
  local pairs_ = {} for i = 1, #t do local ks = {} for j, kf in ipairs(keyfns) do ks[j] = kf(t[i]) end pairs_[i] = {t[i], ks, i} end
  table.sort(pairs_, function(x, y)
    for j = 1, #keyfns do local c = cmpvals(x[2][j], y[2][j], ic, f.natural) if c ~= 0 then return c < 0 end end
    return x[3] < y[3]
  end)
  -- nu sorts ascending, then reverses the whole list for -r
  local o, n = list(), #pairs_
  for i = 1, n do o[i] = pairs_[f.reverse and n + 1 - i or i][1] end
  return o
end)
def("uniq", {ins="stream", flags={count={short="c"}, repeated={short="d"}, unique={short="u"}, ["ignore-case"]={short="i"}}, out="list"}, function(S, inp, a, f)
  local r r, inp = VT().uniq(S, inp, a, f) if r ~= nil then return r end
  inp = N.collect(val(inp)) local seen, order, cnt = {}, {}, {}
  for i = 1, #inp do
    local v = inp[i]
    local k = N.key(v, f["ignore-case"])
    if seen[k] == nil then seen[k] = v order[#order + 1] = k cnt[k] = 1 else cnt[k] = cnt[k] + 1 end
  end
  local o = list()
  for _, k in ipairs(order) do
    if f.repeated and cnt[k] < 2 then elseif f.unique and cnt[k] > 1 then
    elseif f.count then local r = rec() rset(r, "value", seen[k]) rset(r, "count", cnt[k]) o[#o + 1] = r
    else o[#o + 1] = seen[k] end
  end
  return o
end)
-- uniq-by: rows by the values of the columns given, with uniq's flags (-c -d -u -i) and --keep-last (-l: the last row
-- of each, where the first stood)
def("uniq-by", {ins="list", rest="cellpath", flags={count={short="c"}, repeated={short="d"}, unique={short="u"}, ["ignore-case"]={short="i"}, ["keep-last"]={short="l"}}, out="list"}, function(S, inp, a, f)
  if #a == 0 then fail("nu::shell::missing_parameter", "Missing parameter: columns.", "missing parameter: columns") end
  inp = N.collect(val(inp)) local seen, order, cnt = {}, {}, {}
  for i = 1, #inp do
    local ks = {} for j, p in ipairs(a) do ks[j] = N.key(N.getp(inp[i], topath(p)), f["ignore-case"]) end
    local k = concat(ks, "\0")
    if seen[k] == nil then order[#order + 1] = k cnt[k] = 1 seen[k] = inp[i] else cnt[k] = cnt[k] + 1 if f["keep-last"] then seen[k] = inp[i] end end
  end
  local o = list()
  for _, k in ipairs(order) do
    if f.repeated and cnt[k] < 2 then elseif f.unique and cnt[k] > 1 then
    elseif f.count then local r = rec() rset(r, "value", seen[k]) rset(r, "count", cnt[k]) o[#o + 1] = r
    else o[#o + 1] = seen[k] end
  end
  return o
end)
def("group-by", {ins="stream", rest="cellpath", flags={["to-table"]={}, prune={}}, out="value"}, function(S, inp, a, f)
  -- --to-table: one column per grouper and "items", so a grouper named items or two with one name are refused first
  if f["to-table"] then
    local seen, nc = {}, 0
    for _, gi in ipairs(a) do
      local n if isclosure(gi) then n = "closure_"..nc nc = nc + 1 else n = pathstr(topath(gi)) end
      if n == "items" then throw("grouper arguments can't be named `items`") end
      if seen[n] then throw("grouper arguments result in colliding column names") end
      seen[n] = true
    end
  end
  -- --prune: the grouping cell paths (not closures) are taken out of the rows put in the groups
  local pr
  if f.prune then
    local ps = {} for _, gi in ipairs(a) do if not isclosure(gi) then ps[#ps + 1] = topath(gi) end end
    if #ps > 0 then pr = function(r) for _, p in ipairs(ps) do r = N.rejectp(r, p) end return r end end
  end
  local r if not pr then r, inp = VT().groupby(S, inp, a, f) if r ~= nil then return r end end
  inp = N.collect(val(inp)) local g = a[1]
  local function put(l, x) l[#l + 1] = pr and pr(x) or x end
  local function optional(p)
    for _, el in ipairs(p) do if el.opt then return true end end
    return p.rootopt
  end
  local keyf
  if #a > 1 then
    -- several groupers: nested records, a null key leaving the row out at that level; --to-table: one column per
    -- grouper (a closure's is closure_N) and the groups by value
    local fs, names, opt, nc = {}, {}, {}, 0
    for i, gi in ipairs(a) do
      if isclosure(gi) then fs[i] = function(r) return val(call(gi, r)) end names[i] = "closure_"..nc nc = nc + 1
      else local p = topath(gi) opt[i] = optional(p) fs[i] = function(r) local v = N.getp(r, p, true) if v == nil then v = NULL end return v end names[i] = pathstr(p) end
    end
    if f["to-table"] then
      local o, idx = list(), {}
      for _, r in ipairs(inp) do
        local vs, ks = {}, {}
        for i = 1, #fs do
          vs[i] = fs[i](r)
          if opt[i] and vs[i] == NULL then goto skiprow end
          ks[i] = N.groupkey(vs[i])
        end
        local k = concat(ks, "\0") local row = idx[k]
        if not row then row = rec() for i = 1, #fs do rset(row, names[i], vs[i]) end rset(row, "items", list()) idx[k] = row o[#o + 1] = row end
        put(row.v.items, r)
        ::skiprow::
      end
      return o
    end
    local top = rec()
    for _, r in ipairs(inp) do
      local node = top
      for i = 1, #fs do
        local v = fs[i](r)
        if v == NULL then break end
        local k = N.to_str(v)
        local nx = node.v[k]
        if not nx then nx = i == #fs and list() or rec() rset(node, k, nx) end
        if i == #fs then put(nx, r) end
        node = nx
      end
    end
    return top
  end
  if g == nil then
    -- no grouper: group the values themselves; --to-table keeps them apart by value (1 and "1" are two groups) in
    -- the column "group"
    if f["to-table"] then
      local o, idx = list(), {}
      for i = 1, #inp do
        local x = inp[i] local k = N.groupkey(x) local row = idx[k]
        if not row then row = rec() rset(row, "group", x) rset(row, "items", list()) idx[k] = row o[#o + 1] = row end
        local l = row.v.items l[#l + 1] = x
      end
      return o
    end
    keyf = function(r) return N.to_str(r) end
    local r = rec()
    for _, x in ipairs(inp) do
      if x ~= NULL then
        local k = keyf(x)
        if not r.v[k] then rset(r, k, list()) end
        put(r.v[k], x)
      end
    end
    return r
  elseif isclosure(g) then
    -- a closure's key: its text, or with --to-table its value (1, "1" and true are three groups, as nu does)
    if f["to-table"] then local kv = {} keyf = function(r) local v = val(call(g, r)) local k = N.groupkey(v) kv[k] = v return k end
      local o, idx = list(), {}
      for i = 1, #inp do
        local k = keyf(inp[i]) local row = idx[k]
        if not row then row = rec() rset(row, "closure_0", kv[k]) rset(row, "items", list()) idx[k] = row o[#o + 1] = row end
        put(row.v.items, inp[i])
      end
      return o
    end
    keyf = function(r) local v = val(call(g, r)) if v ~= NULL then return N.to_str(v) end end
  else local path = topath(g) keyf = function(r) return N.to_str(N.getp(r, path)) end end
  local r = rec() local orig = {}
  -- a column: without --to-table a null key's rows are left out; with it, groups are kept apart by value (1, 1.0
  -- and "1" are three groups, null one more), as nu 0.117 does
  local path = not isclosure(g) and topath(g)
  if path then
    if f["to-table"] then
      local skipnull = optional(path)
      keyf = function(x) local v = N.getp(x, path, true) if not skipnull or v ~= NULL then return N.groupkey(v) end end
    else keyf = function(x) local v = N.getp(x, path, true) if v == NULL or v == nil then return nil end return N.to_str(v) end end
  end
  for i = 1, #inp do
    local k = keyf(inp[i])
    if k ~= nil then
      local l = r.v[k]
      if not l then l = list() rset(r, k, l) orig[k] = isclosure(g) and k or N.getp(inp[i], path) end
      put(l, inp[i])
    end
  end
  if f["to-table"] then
    local o = list() local kn = (not isclosure(g)) and pathstr(topath(g)) or "closure_0"
    for _, k in ipairs(r.k) do local row = rec() rset(row, kn, orig[k]) rset(row, "items", r.v[k]) o[#o + 1] = row end
    return o
  end
  return r
end)

-- records and tables ----------------------------------------------------------------------------------------
local function rows(inp) -- materialise input, record is a single row
  inp = val(inp)
  if isrec(inp) then return inp, true end
  return N.collect(inp), false
end
def("get", {ins="any", pos={"cellpath"}, rest="cellpath", flags={optional={short="o"}, ["ignore-case"]={short="i"}}, out="any"}, function(S, inp, a, f)
  if #a == 0 and not f["\0spread"] then return inp end
  if #a > 1 or f["\0spread"] then
    local o = list()
    if #a == 0 then N.close(inp) return o end
    inp = val(inp)
    local single = {optional=f.optional, ["ignore-case"]=f["ignore-case"]}
    for j = 1, #a do o[j] = C.get.fn(S, inp, {a[j]}, single) end
    return o
  end
  local path = topath(a[1])
  if f["ignore-case"] then
    -- case-insensitive column lookup
    local lp = {} for i, e in ipairs(path) do lp[i] = e end
    local ok, r = pcall(N.getp, inp, path)
    if ok then return r end
    throw("unsupported: get --ignore-case beyond exact matches")
  end
  if f.optional then local op = {} for i, e in ipairs(path) do op[i] = {k=e.k, opt=true} end path = op end
  if isstream(inp) then
    local cols = {rootopt=path.rootopt}
    for _, step in ipairs(path) do
      if type(step.k) ~= "string" then break end
      cols[#cols+1] = step
    end
    if #cols > 0 then inp = maprows(S, inp, function(row) return N.getp(row, cols) end) end
    if #cols == #path then return inp end
    path = {table.unpack(path, #cols+1)}
  end
  return N.getp(val(inp), path)
end)
local function rowpaths(inp, a)
  if not isstream(inp) or inp.ts then return false end
  for _, p in ipairs(a) do local first = topath(p)[1] if first and type(first.k) ~= "string" then return false end end
  return true
end
def("select", {ins="any", rest="cellpath", flags={optional={short="o"}}, out="any"}, function(S, inp, a, f)
  if #a == 0 then return inp end
  local function sel(r)
    if r == NULL and S.nupipe and S.nuignore_errors == S.nupipe then return NULL end
    if islist(r) then local o = list() for i = 1, #r do o[i] = sel(r[i]) end return o end
    local o = rec()
    for _, p in ipairs(a) do
      local path = topath(p)
      if f.optional then local q = {} for i, el in ipairs(path) do q[i] = {k=el.k, opt=true} end path = q end
      local name = pathstr(path)
      local x = N.getp(r, path)
      rset(o, name, x)
    end
    return o
  end
  local wanted, last = {}, -1
  for _, p in ipairs(a) do
    local path = topath(p)
    if #path ~= 1 or mtype(path[1].k) ~= "integer" then wanted = nil break end
    local k = path[1].k
    wanted[k], last = true, math.max(last, k)
  end
  if wanted then
    if isrec(inp) then inp = list{inp} end
    return positions(inp, last, function(i) return wanted[i] end)
  end
  if rowpaths(inp, a) then return maprows(S, inp, sel) end
  local r r, inp = VT().select(S, inp, a, f) if r ~= nil then return r end
  local v, single = rows(inp)
  if single then return sel(v) end
  local o = list() for i = 1, #v do
    if not isrec(v[i]) then throw("select: cannot select columns from a "..N.typeof(v[i])) end
    o[i] = sel(v[i]) end
  return o
end)
def("reject", {ins="any", rest="cellpath", flags={optional={short="o"}}, out="any"}, function(S, inp, a, f)
  local function rj(r) for _, p in ipairs(a) do r = N.rejectp(r, topath(p)) end return r end
  -- -o: every member of every path is optional
  if f.optional then for i, p in ipairs(a) do local q = {} for j, e in ipairs(topath(p)) do q[j] = {k=e.k, opt=true} end a[i] = {t="cpv", path=q} end
  end
  if rowpaths(inp, a) then return maprows(S, inp, rj) end
  if not f.optional then local r r, inp = VT().reject(S, inp, a, f) if r ~= nil then return r end end
  local v, single = rows(inp)
  if islist(v) then -- row indices
    local allint = #a > 0 for _, p in ipairs(a) do local pp = topath(p) if not (#pp == 1 and mtype(pp[1].k) == "integer") then allint = false end end
    if allint then
      local drop = {}
      for _, p in ipairs(a) do
        local el = topath(p)[1]
        if el.k >= #v and not el.opt then N.beyond(#v) end
        drop[el.k] = true
      end
      local o = list() for i = 1, #v do if not drop[i - 1] then o[#o + 1] = v[i] end end return o
    end
  end
  if single then return rj(v) end
  local o = list() for i = 1, #v do o[i] = rj(v[i]) end return o
end)
local function updater(mode)
  return function(S, inp, a)
    local r r, inp = VT().setcol(S, inp, a, mode, call) if r ~= nil then return r end
    local path, nv = topath(a[1]), a[2]
    local function edit(row)
      return N.setp(row, path, mode, function(old)
        if isclosure(nv) then return val(nv.f(mode == "insert" and row or old, row)) end
        return nv
      end)
    end
    if (isstream(inp) or (S.nuignore_errors and islist(inp))) and (#path == 0 or type(path[1].k) == "string") then
      return maprows(S, inp, edit)
    end
    local function replacement(old)
      if isclosure(nv) then return val(call(nv, old == nil and NULL or old)) end
      return nv
    end
    if isstream(inp) and #path > 0 and mtype(path[1].k) == "integer" then
      local at, rest = path[1].k, table.move(path, 2, #path, 1, {})
      if at < 0 then noconv(at, "cell path") end
      local insert = mode == "insert" and #rest == 0
      local nx, close = N.iter(inp)
      local i, pending = -1, nil
      return N.stream(function()
        if pending ~= nil then local row = pending pending = nil return row end
        i = i + 1
        if i == at and insert and not isclosure(nv) then return nv end
        local row = nx()
        if row == nil and i <= at then
          if mode == "update" or #rest > 0 then N.beyond(i) end
          if i < at then N.badinsert(i) end
          return replacement(NULL)
        end
        if i ~= at then return row end
        -- An insertion sees the current row and leaves it for the next pull.
        if insert then pending = row end
        return N.setp(row, rest, mode, replacement)
      end, close)
    end
    local v = val(inp)
    if type(v) == "table" and v.t == "range" then v = N.collect(v) end
    -- a row number addresses the list itself, a column name each row
    local single = not islist(v) or (#path > 0 and mtype(path[1].k) == "integer")
    if single then
      if isclosure(nv) and not (islist(v)) then
        return edit(v)
      end
      return N.setp(v, path, mode, replacement)
    end
    local o = list()
    for i = 1, #v do o[i] = edit(v[i]) end
    return o
  end
end
for _, m in ipairs{"update", "upsert", "insert"} do def(m, {ins="stream", pos={"cellpath", "any"}, out="any"}, updater(m)) end
def("join", {ins="any", pos={"any", "any", "any"}, flags={prefix={short="p", val="any"}, suffix={short="s", val="any"}, inner={short="i"}, left={short="l"}, right={short="r"}, outer={short="o"}, anti={short="a"}}, out="list"}, function(S, inp, a, f)
  return VT().join(S, inp, a, f)
end)
def("table", {ins="any", flags={theme={short="t", val="any"}, index={short="i", val="any"}, width={short="w", val="any"}, expand={short="e"}, ["expand-deep"]={short="d", val="any"}, flatten={}, ["flatten-separator"]={val="any"}, collapse={short="c"}, abbreviated={short="a", val="any"}, list={short="l"}, icons={short="o"}}, out="value"}, function(S, inp, a, f)
  local opts = {}
  for k, v in pairs(f) do
    if k == "index" then
      if v == false then opts.index = false elseif v ~= true then throw("unsupported: table --index "..N.to_str(v)) end
    elseif k == "theme" and v == "rounded" then
    elseif k == "expand" then opts.expand = v
    elseif v ~= nil and v ~= false then throw("unsupported: table --"..k) end
  end
  local t = VT().render(inp, opts)
  if t == nil then return val(inp) end
  return t
end)
local function checkrows(v)
  for _, row in ipairs(v) do if not isrec(row) then badinput(row, "record or table") end end
end
def("columns", {ins="any", out="list"}, function(S, inp)
  local v = val(inp)
  if isrec(v) then local o = list() for i, k in ipairs(v.k) do o[i] = k end return o end
  v = N.collect(v)
  if islist(v) then checkrows(v) if #v == 0 then return list() end end
  if islist(v) and #v > 0 and isrec(v[1]) then local o, seen = list(), {} for _, r in ipairs(v) do if isrec(r) then for _, k in ipairs(r.k) do if not seen[k] then seen[k] = true o[#o + 1] = k end end end end return o end
  throw("columns: expected a table or record")
end)
def("values", {ins="any", out="list"}, function(S, inp)
  local v = val(inp)
  if isrec(v) then local o = list() for i, k in ipairs(v.k) do o[i] = v.v[k] end return o end
  v = N.collect(v)
  if islist(v) then checkrows(v) if #v == 0 then return list() end end
  if islist(v) and #v > 0 and isrec(v[1]) then
    -- table: list of columns' values
    -- (every row's columns; a column's values from the rows that have it)
    local o, seen = list(), {} for _, r in ipairs(v) do if isrec(r) then for _, k in ipairs(r.k) do if not seen[k] then seen[k] = true
      local c = list() for i = 1, #v do if isrec(v[i]) and v[i].v[k] ~= nil then c[#c + 1] = v[i].v[k] end end o[#o + 1] = c end end end end return o end
  throw("values: expected a table or record")
end)
def("wrap", {ins="stream", pos={"string"}, out="stream"}, function(S, inp, a)
  local name = needstr(a[1], "wrap") local nx, c = N.iter(inp)
  local single = not (type(inp) == "table" and (inp.t == "list" or inp.t == "stream" or inp.t == "range"))
  if single then local r = rec() rset(r, name, val(inp)) return r end
  return N.stream(function() local v = nx() if v == nil then return nil end local r = rec() rset(r, name, v) return r end, c)
end)
def("rename", {ins="any", rest="string", flags={column={short="c", val="any"}}, out="any"}, function(S, inp, a, f)
  local function rn(r)
    if not isrec(r) then throw("rename: expected a record or table") end
    local o = rec()
    local map = {}
    if f.column then local c = f.column for _, k in ipairs(c.k) do map[k] = c.v[c.k[_]] end end
    for i, k in ipairs(r.k) do
      local nk = k
      if f.column then if map[k] ~= nil then nk = map[k] end elseif a[i] ~= nil then nk = a[i] end
      if o.v[nk] ~= nil then twice(nk) end
      rset(o, nk, r.v[k])
    end
    return o
  end
  for _, name in ipairs(a) do needstr(name) end
  if f.column ~= nil then
    if not isrec(f.column) then throw("rename: --column expects a record") end
    if #f.column.k == 0 then fail("nu::shell::type_mismatch", "Type mismatch.", "rename: --column needs at least one name") end
    for _, k in ipairs(f.column.k) do
      if type(f.column.v[k]) ~= "string" then fail("nu::shell::type_mismatch", "Type mismatch.", "rename: the new name of '"..k.."' must be a string") end
    end
  end
  if isstream(inp) and not inp.ts then return maprows(S, inp, rn) end
  local r r, inp = VT().rename(S, inp, a, f) if r ~= nil then return r end
  local v, single = rows(inp)
  if single then return rn(v) end
  local o = list() for i = 1, #v do o[i] = rn(v[i]) end return o
end)
def("transpose", {ins="list", rest="string", flags={["header-row"]={short="r"}, ["as-record"]={short="d"}, ["ignore-titles"]={short="i"}}, out="any"}, function(S, inp, a, f)
  for _, name in ipairs(a) do needstr(name) end
  local v = val(inp)
  if isrec(v) then v = list{v} end
  v = N.collect(v)
  if islist(v) and #v == 0 then return list() end
  if f["ignore-titles"] then throw("unsupported: transpose --ignore-titles") end
  local function result(o)
    if f["as-record"] and #o == 1 then return o[1] end
    return o
  end
  if f["header-row"] then
    local ks = {} local cols = {}
    local seen = {} for _, r in ipairs(v) do if not isrec(r) then throw("transpose: expected records") end for _, k in ipairs(r.k) do if not seen[k] then seen[k] = true cols[#cols + 1] = k end end end
    for i = 1, #v do if v[i].v[cols[1]] == nil then throw("Header row is incomplete and can't be used") end end
    local o = list()
    for j = 2, #cols do
      local r = rec() for i = 1, #v do local h = isrec(v[i]) and v[i].v[cols[1]]
        if h == nil or h == NULL then throw("Header row is incomplete and can't be used") end
        -- a number or a bool header is its text, as nu does; a list, record or other value is refused
        if type(h) == "number" or type(h) == "boolean" then h = N.to_str(h) end
        if type(h) ~= "string" then throw("Header row needs string headers") end
        if r.v[h] == nil then rset(r, h, v[i].v[cols[j]] == nil and NULL or v[i].v[cols[j]]) end end o[#o + 1] = r
    end
    return result(o)
  end
  local o = list()
  -- columns of the table become rows
  local ks = {}
  local seen = {}
  for i = 1, #v do if not isrec(v[i]) then throw("transpose: expected records") end for _, k in ipairs(v[i].k) do if not seen[k] then seen[k] = true ks[#ks + 1] = k end end end
  for _, k in ipairs(ks) do
    local r = rec()
    rset(r, a[1] or "column0", k)
    for i = 1, #v do rset(r, a[i + 1] or ("column"..i), v[i].v[k] == nil and NULL or v[i].v[k]) end
    o[#o + 1] = r
  end
  return result(o)
end)
def("merge", {ins="any", pos={"any"}, out="any"}, function(S, inp, a)
  local x, y = val(inp), a[1]
  if isclosure(y) then y = val(y.f(NULL)) end
  y = val(y)
  if isrec(x) and isrec(y) then local r = N.copyrec(x) for _, k in ipairs(y.k) do rset(r, k, y.v[k]) end return r end
  x, y = N.collect(x), N.collect(y)
  if islist(x) and islist(y) then
    checkrows(x) checkrows(y)
    local o = list() for i = 1, #x do
      local r = N.copyrec(x[i])
      if y[i] then for _, k in ipairs(y[i].k) do rset(r, k, y[i].v[k]) end end o[i] = r end
    return o
  end
  throw("merge: expected two records or two tables")
end)
def("compact", {ins="stream", rest="any", flags={empty={short="e"}}, out="stream"}, function(S, inp, a, f)
  local nx, c = N.iter(inp)
  local function isempty(v) return v == NULL or (f.empty and (v == "" or (islist(v) and #v == 0) or (isrec(v) and #v.k == 0))) end
  -- a record: its empty fields go (those of the columns named, when there are some), and it stays a record
  if isrec(inp) then
    local only if #a > 0 then only = {} for _, col in ipairs(a) do only[N.to_str(col)] = true end end
    local o = rec() for _, k in ipairs(inp.k) do local v = inp.v[k] if not (isempty(v) and (not only or only[k])) then rset(o, k, v) end end
    return o
  end
  return N.stream(function()
    while true do
      local v = nx() if v == nil then return nil end
      local keep = true
      if #a == 0 or not isrec(v) then keep = not isempty(v) else
        for _, col in ipairs(a) do local x = isrec(v) and v.v[N.to_str(col)] if x == nil or isempty(x) then keep = false end end
      end
      if keep then return v end
    end
  end, c)
end)
def("default", {ins="any", pos={"any"}, rest="cellpath", flags={empty={short="e"}}, out="any"}, function(S, inp, a, f)
  local dv, lazy = a[1], f["\0lazy"]
  local function fill(v)
    if v == NULL or v == nil or (f.empty and (v == "" or (islist(v) and #v == 0) or (isrec(v) and #v.k == 0))) then
      if lazy then dv, lazy = val(dv.f(NULL)), false end
      return dv
    end
    return v
  end
  if #a == 1 then
    if not isstream(inp) then return fill(val(inp)) end
    if not f.empty then return inp end
    local nx, close = N.iter(inp)
    local first = nx()
    if first == nil then N.close(inp) return fill(list()) end
    return N.stream(function()
      if first ~= nil then local v = first first = nil return v end
      return nx()
    end, close)
  end
  local paths = {} for i = 2, #a do paths[i-1] = topath(a[i]) end
  local function fix(r)
    if not isrec(r) then return r end
    for _, path in ipairs(paths) do r = N.setp(r, path, "upsert", fill) end
    return r
  end
  if isstream(inp) then return N.map(inp, fix) end
  return mapover(inp, fix)
end)
def("is-empty", {ins="any", rest="cellpath", out="value"}, function(S, inp, a)
  if #a > 0 then
    local nx, close = N.iter(inp)
    while true do
      local row = nx()
      if row == nil then if close then close() end return true end
      for _, p in ipairs(a) do
        if N.getp(row, topath(p)) ~= NULL then if close then close() end return false end
      end
    end
  end
  local v = val(inp)
  if v == NULL or v == nil then return true end
  if type(v) == "string" then return v == "" end
  if islist(v) then return #v == 0 end
  if isrec(v) then return #v.k == 0 end
  if type(v) == "table" and v.t == "range" then return false end
  return false
end)
def("is-not-empty", {ins="any", rest="cellpath", out="value"}, function(S, inp, a) return not C["is-empty"].fn(S, inp, a) end)
def("find", {ins="stream", rest="any", flags={regex={short="r", val="string"}, invert={short="v"}, ["ignore-case"]={short="i"}}, out="list"}, function(S, inp, a, f)
  -- (--regex takes the pattern; search terms beside it are refused, nu)
  if #a == 0 and f.regex == nil then return inp end
  local terms = a
  if f.regex ~= nil then
    if #a > 0 then fail("nu::shell::incompatible_parameters", "Incompatible parameters.", "cannot use a regex and search terms together") end
    terms = {f.regex} end
  if (type(inp) == "string" and inp:find("\n", 1, true)) or (type(inp) == "table" and inp.t == "bytes") then
    inp = C.lines.fn(S, inp, {}, {})
  end
  local ms, exact = {}, {}
  for i, t in ipairs(terms) do
    local text = N.to_str(t)
    if f.regex then ms[i] = N.reg(f["ignore-case"] and "(?i)"..text or text)
    else
      ms[i] = f["ignore-case"] and N.recase(text, false) or text
      exact[ms[i]] = true
    end
  end
  local ESC = "\27"
  local function hl(s)
    local subject = not f.regex and f["ignore-case"] and N.recase(s, false) or s
    for _, m in ipairs(ms) do
      local out, p = {}, 1
      local function highlight(i, e)
        out[#out + 1] = ESC.."[39m"..s:sub(p, i - 1)..ESC.."[0m"
        out[#out + 1] = ESC.."[41;39m"..s:sub(i, e - 1)..ESC.."[0m"
        p = e
      end
      if f.regex then N.rematch(m, s, highlight)
      else
        local init = 1
        while init <= #subject + 1 do
          local i, e = subject:find(m, init, true)
          if not i then break end
          highlight(i, e + 1)
          init = math.max(i, e) + 1
        end
      end
      if #out > 0 then
        out[#out + 1] = ESC.."[39m"..s:sub(p)..ESC.."[0m"
        return concat(out)
      end
    end
  end
  local function match(x)
    if type(x) == "string" then return hl(x) end
    if (type(x) == "number" or type(x) == "boolean") and not f.regex then return exact[N.to_str(x)] end
    if type(x) ~= "table" then return hl(N.to_str(x)) end
  end
  return N.map(inp, function(v)
    local hit, out = false, v
    if isrec(v) then
      out = rec()
      for _, k in ipairs(v.k) do
        local x = v.v[k]
        local h = match(x)
        if h then hit = true end
        rset(out, k, type(x) == "string" and h or x)
      end
    elseif type(v) ~= "table" then
      local h = match(v)
      if h then hit = true if type(v) == "string" then out = h end end
    else throw("unsupported: find on "..N.typeof(v)) end
    if f.invert then hit, out = not hit, v end
    if hit then return out end
  end)
end)

-- math ---------------------------------------------------------------------------------------------------
local function numlist(inp, who)
  local v = val(inp)
  if type(v) == "table" and v.t == "range" then v = N.collect(v) end
  if isrec(v) then local o = list() for _, k in ipairs(v.k) do o[#o + 1] = v.v[k] end return o, v end
  if not islist(v) then if type(v) == "number" then return list{v} end throw(who..": expected a list of numbers, got "..N.typeof(v)) end
  return v
end
local function columnwise(who, f)
  return function(S, inp, a)
    local v = val(inp)
    if type(v) == "table" and v.t == "range" then v = N.collect(v) end
    if who == "math avg" and #a == 0 then
      if type(v) == "number" then return v + 0.0 end
      if type(v) == "table" and (v.t == "fs" or v.t == "dur") then return v end
    end
    if #a > 0 then
      if isrec(v) then
        for _, p in ipairs(a) do
          v = N.setp(v, topath(p), "update", function(x)
            x = N.collect(x)
            return f(islist(x) and x or list{x})
          end)
        end
        return v
      end
      if not islist(v) then badinput(v, "record or table") end
      local r = rec()
      for _, p in ipairs(a) do
        local path, values = topath(p), list()
        for i, row in ipairs(v) do
          if not isrec(row) then badinput(row, "record or table") end
          values[i] = N.getp(row, path)
        end
        rset(r, pathstr(path), f(values))
      end
      return r
    end
    -- Only a list of records aggregates by column. Extrema compare mixed values directly.
    local records = islist(v) and isrec(v[1])
    if islist(v) then
      for _, row in ipairs(v) do
        if isrec(row) ~= records then
          if who == "math max" or who == "math min" then return f(v) end
          badinput(row, records and "record or table" or "list of scalars")
        end
      end
    end
    if records then
      local r, keys, seen = rec(), {}, {}
      for i = 1, #v do
        for _, k in ipairs(v[i].k) do if not seen[k] then seen[k] = true keys[#keys + 1] = k end end
      end
      for _, k in ipairs(keys) do local c = list() for i = 1, #v do local row = v[i] if isrec(row) and row.v[k] ~= nil then c[#c + 1] = row.v[k] end end rset(r, k, f(c)) end return r
    end
    if isrec(v) then local r = rec() for _, k in ipairs(v.k) do local x = v.v[k] if type(x) == "table" and x.t == "range" then x = N.collect(x) end rset(r, k, f(islist(x) and x or list{x})) end return r end
    if not islist(v) then throw(who..": expected a list, got "..N.typeof(v)) end
    return f(v)
  end
end
local function sum(l, who)
  if #l == 0 then fail("nu::shell::unsupported_input", "Unsupported input", "Empty input") end
  local acc = l[1]
  if type(acc) ~= "number" and not (type(acc) == "table" and (acc.t == "dur" or acc.t == "fs")) then throw("math "..who..": unsupported input "..N.typeof(acc)) end
  for i = 2, #l do acc = N.OPS["+"](acc, l[i]) end
  return acc
end
def("math sum", {ins="list", out="value"}, columnwise("math sum", function(l) return sum(l, "sum") end))
def("math product", {ins="list", out="value"}, columnwise("math product", function(l) if #l == 0 then fail("nu::shell::unsupported_input", "Unsupported input", "Empty input") end local acc = 1 for i = 1, #l do acc = N.OPS["*"](acc, l[i]) end return acc end))
def("math avg", {ins="list", out="value"}, columnwise("math avg", function(l)
  if #l == 0 then fail("nu::shell::unsupported_input", "Unsupported input", "Empty input") end
  local s = sum(l, "avg")
  if type(s) == "table" then return N.OPS["/"](s, #l) end
  return s / #l end))
local function minmax(who, lt)
  return columnwise(who, function(l)
    if #l == 0 then fail("nu::shell::unsupported_input", "Unsupported input", "Empty input") end
    local best = l[1]
    for i = 2, #l do if lt(N.order(l[i], best) or 0) then best = l[i] end end
    return best
  end)
end
def("math min", {ins="list", out="value"}, minmax("math min", function(c) return c < 0 end))
def("math max", {ins="list", out="value"}, minmax("math max", function(c) return c > 0 end))
def("math median", {ins="list", out="value"}, columnwise("math median", function(l)
  if #l == 0 then fail("nu::shell::unsupported_input", "Unsupported input", "Empty input") end
  local t = stable_sort(table.move(l, 1, #l, 1, {}), function(x, y) return N.cmp(x, y) < 0 end)
  local n = #t
  if n % 2 == 1 then return t[(n + 1) // 2] end
  -- even: the mean of the middle two; a number is a float, a filesize or duration its unit (truncated, as nu)
  local x, y = t[n // 2], t[n // 2 + 1]
  if type(x) == "table" and type(y) == "table" and x.t == y.t and (x.t == "dur" or x.t == "fs") then local m = N.OPS["+"](x, y).n return {t = x.t, n = m >= 0 and m // 2 or -((-m) // 2)} end
  if type(x) ~= "number" or type(y) ~= "number" then badinput(type(x) ~= "number" and x or y, "numeric") end
  return (x + 0.0 + y) / 2
end))
-- variance over numbers, filesizes or durations (one kind; nu takes their int value); unit is that kind or nil
local function typeof_key(v) return N.typeof(v).."\0"..N.key(v) end
local function variance(l, sample)
  if #l == 0 then fail("nu::shell::unsupported_input", "Unsupported input", "Empty input") end
  local unit = type(l[1]) == "table" and (l[1].t == "fs" or l[1].t == "dur") and l[1].t or nil
  local x = {}
  for i = 1, #l do local e = l[i]
    if unit then if type(e) ~= "table" or e.t ~= unit then badinput(e, "numeric") end x[i] = e.n
    elseif type(e) ~= "number" then badinput(e, "numeric") else x[i] = e end
  end
  l = x
  -- (floats: an integer sum may wrap)
  local s = 0.0 for i = 1, #l do l[i] = l[i] + 0.0 s = s + l[i] end
  local m, v = s / #l, 0
  for i = 1, #l do v = v + (l[i] - m) ^ 2 end
  local d = sample and #l - 1 or #l
  if d == 0 then fail("nu::shell::unsupported_input", "Unsupported input", "Empty input") end
  return v / d, unit
end
def("math variance", {ins="list", flags={sample={short="s"}}, out="value"}, function(S, inp, a, f)
  return columnwise("math variance", function(l) return (variance(l, f.sample)) end)(S, inp, a) end)
def("math stddev", {ins="list", flags={sample={short="s"}}, out="value"}, function(S, inp, a, f)
  return columnwise("math stddev", function(l)
    local v, unit = variance(l, f.sample) v = math.sqrt(v)
    if unit then return {t=unit, n=math.tointeger(v // 1) or 0} end
    return v end)(S, inp, a) end)
def("math mode", {ins="list", out="list"}, columnwise("math mode", function(l)
  local cnt, first, best = {}, {}, 0
  for i = 1, #l do local e = l[i]
    if e == e then local k = typeof_key(e)
      if not cnt[k] then cnt[k] = 0 first[#first + 1] = e end
      cnt[k] = cnt[k] + 1 if cnt[k] > best then best = cnt[k] end end end
  local o = list() for _, v in ipairs(first) do if cnt[typeof_key(v)] == best then o[#o + 1] = v end end
  return list(stable_sort(o, function(x, y) return (N.order(x, y) or 0) < 0 end))
end))
local function unary(who, f)
  local units = who == "abs" or who == "floor" or who == "ceil" or who == "round"
  local function one(x, fl, a)
    if units and type(x) == "table" and (x.t == "fs" or x.t == "dur") then
      if fl.precision ~= nil then throw("math round: --precision requires numbers") end
      if who == "abs" then return {t=x.t, n=f(x.n, fl, a)} end
      return x
    end
    if type(x) ~= "number" then throw("math "..who..": expected a number, got "..N.typeof(x)) end
    return f(x, fl, a)
  end
  return function(S, inp, a, fl)
    if #a > 0 and C["math "..who].rest then
      return mapover(inp, function(row)
        if not isrec(row) then badinput(row, "record") end
        for _, p in ipairs(a) do row = N.setp(row, topath(p), "update", function(x) return one(x, fl, a) end) end
        return row
      end)
    end
    if isstream(inp) then return N.map(inp, function(x) return one(x, fl, a) end) end
    local v = val(inp)
    if (units or who == "sqrt") and type(v) == "table" and v.t == "range" then
      return N.map(v, function(x) return one(x, fl, a) end)
    end
    if isrec(v) then local r = rec() for _, k in ipairs(v.k) do rset(r, k, one(v.v[k], fl, a)) end return r end
    return mapover(v, function(x) return one(x, fl, a) end)
  end
end
def("math abs", {ins="stream", out="value"}, unary("abs", function(x)
  if x == math.mininteger then fail("nu::shell::operator_overflow", "Operator overflow.", "absolute value operation overflowed") end
  return math.abs(x) end))
def("math floor", {ins="stream", out="value"}, unary("floor", function(x) return mtype(x) == "integer" and x or math.floor(x) end))
def("math ceil", {ins="stream", out="value"}, unary("ceil", function(x) return mtype(x) == "integer" and x or math.ceil(x) end))
local function domain(msg) fail("nu::shell::unsupported_input", "Unsupported input", msg) end
def("math ln", {ins="stream", out="value"}, unary("ln", function(x) if not (x > 0) then domain("'ln' undefined for values outside the open interval (0, Inf).") end return math.log(x) end))
def("math exp", {ins="stream", out="value"}, unary("exp", function(x) return math.exp(x) end))
def("math log", {ins="stream", pos={"any"}, out="value"}, unary("log", function(x, fl, a)
  local b = a[1] if type(b) ~= "number" then throw("math log: expected a numeric base") end
  if not (b > 0 and b ~= 1 and b - b == 0) then domain("Base has to be a finite number greater than 0 and not equal to 1") end
  if not (x > 0) then domain("'math log' undefined for values outside the open interval (0, Inf).") end
  return math.log(x, b) + 0.0 end))
def("math sqrt",{ins="stream", out="value"}, unary("sqrt", function(x) if x < 0 then domain("Can't square root a negative number") end return math.sqrt(x) end))
def("math round", {ins="stream", flags={precision={short="p", val="any"}}, out="value"}, unary("round", function(x, f)
  local p = f.precision
  if mtype(x) == "float" and (x ~= x or x == math.huge or x == -math.huge) then domain("cannot round non-finite number") end
  local function rnd(y) if y >= 0 then return math.floor(y + 0.5) end return -math.floor(-y + 0.5) end
  if p ~= nil then p = needint(p, "math round") local m, y = 10.0 ^ p, x * 10.0 ^ p
    if y >= 0 then return (math.floor(y + 0.5) + 0.0) / m end return -(math.floor(-y + 0.5) + 0.0) / m end
  if mtype(x) == "integer" then return x end
  local r = rnd(x) if mtype(r) ~= "integer" then r = r ~= r and 0 or (r > 0 and math.maxinteger or math.mininteger) end
  return r end))
for _, op in ipairs{"abs", "ceil", "floor", "round", "sqrt", "avg", "sum", "product", "median", "min", "max", "mode", "variance", "stddev"} do
  C["math "..op].rest = "cellpath"
  if op == "abs" or op == "ceil" or op == "floor" or op == "round" or op == "sqrt" then C["math "..op].cellupdate = true end
end
def("seq", {ins="none", rest="any", out="stream"}, function(S, inp, a)
  for _, x in ipairs(a) do if type(x) ~= "number" then noconv(x, "float") end end
  local from, step, to
  if #a == 1 then from, step, to = a[1], 1, a[1] elseif #a == 2 then from, step, to = a[1], 1, a[2] elseif #a == 3 then from, step, to = a[1], a[2], a[3] else throw("seq: expected 1-3 arguments") end
  if step == 0 then fail("nu::shell::incorrect_value", "Incorrect value.", "increment cannot be 0") end
  -- Check each indexed value against the bound, without accumulating rounding error.
  if mtype(from) == "float" or mtype(to) == "float" then step = step + 0.0 end
  local i = 0
  return N.stream(function()
    local cur = from + i * step
    if step > 0 and (cur > to or cur < from) or step < 0 and (cur < to or cur > from) then return nil end
    i = i + 1
    return cur
  end)
end)

-- strings --------------------------------------------------------------------------------------------------------
local function strcmd(name, extra)
  def("str "..name, {ins="stream", out="value", rest=extra.rest, pos=extra.pos, flags=extra.flags}, function(S, inp, a, f)
    return mapover(inp, function(x)
      if type(x) ~= "string" then badinput(x, "string, list<string>, table, and record") end
      return extra.fn(x, a, f)
    end)
  end)
end
-- trim ASCII whitespace (nu trims no other), or every leading/trailing copy of one character ch (a UTF-8 sequence)
local function trimset(s, left, right, ch)
  local function at(i) if ch then return s:sub(i, i + #ch - 1) == ch and #ch or nil end
    local b = s:byte(i) if b == 32 or (b and b >= 9 and b <= 13) then return 1 end return nil end
  local function atend(j) if ch then return j - #ch + 1 >= 1 and s:sub(j - #ch + 1, j) == ch and #ch or nil end
    local b = s:byte(j) if b == 32 or (b and b >= 9 and b <= 13) then return 1 end return nil end
  local i, j = 1, #s
  if left then while i <= j do local n = at(i) if not n then break end i = i + n end end
  if right then while j >= i do local n = atend(j) if not n then break end j = j - n end end
  return s:sub(i, j)
end
strcmd("trim", {flags={left={short="l"}, right={short="r"}, char={short="c", val="any"}}, fn=function(s, a, f)
  local l, r = f.left, f.right if not l and not r then l, r = true, true end
  local ch = f.char
  if ch ~= nil then needstr(ch)
    if ch == "" then ch = nil elseif utf8.len(ch) ~= 1 then fail("nu::shell::error", "Trim only works with single character", "needs single character") end end
  return trimset(s, l, r, ch) end})
-- Unicode full case mapping as Rust's str::to_uppercase/to_lowercase ("ß" becomes "SS", a final capital sigma "ς");
-- the tables (lib/pure/ucase.lua) load on the first text past ASCII, and invalid UTF-8 stays as it is
local UCT
local function inr(r, c) local lo, hi = 1, #r // 2 while lo <= hi do local m = (lo + hi) // 2 if c < r[2 * m - 1] then hi = m - 1 elseif c > r[2 * m] then lo = m + 1 else return true end end return false end
local function recase(s, up, fold)
  if not s:find("[\128-\255]") then if up then return s:upper() end return s:lower() end
  if not utf8.len(s) then return up and s:upper() or s:lower() end
  UCT = UCT or R.pure("ucase")
  local map, cs = up and UCT.upper or UCT.lower, {}
  for _, c in utf8.codes(s) do cs[#cs + 1] = c end
  local function cased(j, d)
    j = j + d
    while cs[j] ~= nil do local c = cs[j] if inr(UCT.ignorable, c) then j = j + d elseif inr(UCT.cased, c) then return true else return false end end
    return false
  end
  local o = {}
  for j, c in ipairs(cs) do
    if c == 0x3A3 and not up and not fold and cased(j, -1) and not cased(j, 1) then o[j] = "\u{3C2}"
    else local m = fold and UCT.fold[c] or map[c] if m == nil then o[j] = utf8.char(c) elseif type(m) == "number" then o[j] = utf8.char(m) else o[j] = m end end
  end
  return concat(o)
end
N.recase = recase
strcmd("upcase", {fn=function(s) return recase(s, true) end})
strcmd("downcase", {fn=function(s) return recase(s, false) end})
-- the names since nu 0.114
strcmd("uppercase", {fn=function(s) return recase(s, true) end})
strcmd("lowercase", {fn=function(s) return recase(s, false) end})
-- Unicode character classes of one character (Rust's char::is_alphanumeric, is_lowercase, is_uppercase): ASCII here,
-- other characters by PCRE2's Unicode properties
local UPAT, UCLS = {alnum="^[\\p{Alphabetic}\\p{N}]$", lower="^\\p{Lowercase}$", upper="^\\p{Uppercase}$"}, {}
local AREP = {alnum="^%w$", lower="^%l$", upper="^%u$"}
local function uis(cls, ch)
  if ch:byte() < 128 then return ch:find(AREP[cls]) ~= nil end
  local r = UCLS[cls] if not r then r = assert(require("pcre").compile(UPAT[cls], "u")) UCLS[cls] = r end
  return r:find(ch) ~= nil
end
local function uchars(s)
  local cs = {}
  if utf8.len(s) then for _, c in utf8.codes(s) do cs[#cs + 1] = utf8.char(c) end else for i = 1, #s do cs[i] = s:sub(i, i) end end
  return cs
end
-- case conversions as nu's (the heck crate): words are the runs of alphanumerics, split after a lowercase character
-- (digits keep the case before them) followed by a capital, and before the last capital of a run followed by a lowercase (HTMLFile)
local function words(s)
  local cs, o, i = uchars(s), {}, 1
  local n = #cs
  while i <= n do
    while i <= n and not uis("alnum", cs[i]) do i = i + 1 end
    local j = i while j <= n and uis("alnum", cs[j]) do j = j + 1 end
    local init, mode = i, "b"
    for k = i, j - 1 do
      local c = cs[k]
      if k < j - 1 then
        local nx = cs[k + 1]
        local nm = uis("lower", c) and "l" or uis("upper", c) and "u" or mode
        if nm == "l" and uis("upper", nx) then o[#o + 1] = concat(cs, "", init, k) init, mode = k + 1, "b"
        elseif mode == "u" and uis("upper", c) and uis("lower", nx) then o[#o + 1] = concat(cs, "", init, k - 1) init, mode = k, "b"
        else mode = nm end
      else o[#o + 1] = concat(cs, "", init, k) end
    end
    i = j
  end
  return o
end
local function lower(w) return recase(w, false) end
local function upper(w) return recase(w, true) end
local function cap(w) local n = utf8.offset(w, 2) or 2 return recase(w:sub(1, n - 1), true)..recase(w:sub(n), false) end
local function casecmd(name, sep, f1, fn)
  strcmd(name, {fn=function(s) local w = words(s) for i = 1, #w do w[i] = i == 1 and f1(w[i]) or fn(w[i]) end return concat(w, sep) end})
end
casecmd("snake-case", "_", lower, lower)
casecmd("kebab-case", "-", lower, lower)
casecmd("screaming-snake-case", "_", upper, upper)
casecmd("camel-case", "", lower, cap)
casecmd("pascal-case", "", cap, cap)
casecmd("title-case", " ", cap, cap)
-- the number of extended grapheme clusters (PCRE2's \X)
local GRE
local function graphemes(s)
  if not s:find("[\128-\255\r]") then return #s end
  GRE = GRE or assert(require("pcre").compile("\\X", "u"))
  local n, p = 0, 1
  while p <= #s do local _, e = GRE:find(s, p) if not e or e < p then break end n = n + 1 p = e + 1 end
  return n
end
-- the byte offsets (1-based) where the grapheme clusters of s start, and #s + 1 after the last
local function gstarts(s)
  local o = {}
  if not s:find("[\128-\255\r]") then for i = 1, #s + 1 do o[i] = i end return o end
  GRE = GRE or assert(require("pcre").compile("\\X", "u"))
  local p = 1
  while p <= #s do local _, e = GRE:find(s, p) if not e or e < p then e = p end o[#o + 1] = p p = e + 1 end
  o[#o + 1] = #s + 1
  return o
end
def("fill", {ins="stream", flags={width={short="w", val="any"}, alignment={short="a", val="any"}, character={short="c", val="any"}}, out="value"}, function(S, inp, a, f)
  local w = needint(f.width or 1, "fill")
  if w < 0 then fail("nu::shell::needs_positive_value", "Negative value passed when positive one is required", "use a positive value") end
  local al = f.alignment and N.to_str(f.alignment):lower() or "left"
  local AL = {left="left", l="left", right="right", r="right", center="center", c="center", middle="center", m="center",
    middleright="mr", mr="mr", centerright="mr", cr="mr"}
  if not AL[al] then fail("nu::shell::invalid_value", "Invalid value", "expected one of: left (l), right (r), center/middle (c/m), centerright/middleright (cr/mr), but got '"..N.to_str(f.alignment).."'") end
  al = AL[al]
  local ch = f.character and needstr(f.character) or " "
  return mapover(inp, function(x)
    if type(x) ~= "string" and type(x) ~= "number" then throw("fill: expected a string or number, got "..N.typeof(x)) end
    local s = N.to_str(x)
    local pad = w - graphemes(s)
    if pad <= 0 then return s end
    if al == "left" then return s..ch:rep(pad)
    elseif al == "right" then return ch:rep(pad)..s
    elseif al == "center" then return ch:rep(pad // 2)..s..ch:rep(pad - pad // 2) end
    return ch:rep(pad - pad // 2)..s..ch:rep(pad // 2)
  end)
end)
strcmd("capitalize", {fn=function(s)
  local n = s:find("[\128-\255]") == 1 and utf8.len(s, 1, 1) and utf8.offset(s, 2) or 2
  return recase(s:sub(1, n - 1), true)..s:sub(n) end})
strcmd("reverse", {fn=function(s)
  if not s:find("[\128-\255]") or not utf8.len(s) then return s:reverse() end
  local cs = uchars(s) local o = {} for i = #cs, 1, -1 do o[#o + 1] = cs[i] end return concat(o) end})
strcmd("length", {flags={["grapheme-clusters"]={short="g"}, chars={short="c"}, ["utf-8-bytes"]={short="b"}}, fn=function(s, a, f)
  if f["grapheme-clusters"] then return graphemes(s) end
  if f.chars then return utf8.len(s) or #s end return #s end})
strcmd("contains", {pos={"any"}, flags={["ignore-case"]={short="i"}}, fn=function(s, a, f)
  local t = needstr(a[1]) if f["ignore-case"] then return recase(s, false):find(recase(t, false), 1, true) ~= nil end return s:find(t, 1, true) ~= nil end})
strcmd("starts-with", {pos={"any"}, flags={["ignore-case"]={short="i"}}, fn=function(s, a, f)
  local t = needstr(a[1]) if f["ignore-case"] then s, t = recase(s, false), recase(t, false) end return s:sub(1, #t) == t end})
strcmd("ends-with", {pos={"any"}, flags={["ignore-case"]={short="i"}}, fn=function(s, a, f)
  local t = needstr(a[1]) if f["ignore-case"] then s, t = recase(s, false), recase(t, false) end return t == "" or s:sub(-#t) == t end})
-- -g: indexes count grapheme clusters, not bytes (-b, the default)
strcmd("index-of", {pos={"any"}, flags={["grapheme-clusters"]={short="g"}, ["utf-8-bytes"]={short="b"}}, fn=function(s, a, f)
  local i = s:find(needstr(a[1]), 1, true)
  if not i then return -1 end
  if not f["grapheme-clusters"] then return i - 1 end
  local g = gstarts(s) local k = 0 while g[k + 2] and g[k + 2] <= i do k = k + 1 end
  return k end})
local function bounds(r, n)
  if type(r) == "number" then needint(r) r = {t="range", from=r, to=r} end
  if type(r) ~= "table" or r.t ~= "range" then noconv(r, "range") end
  intrange(r)
  local from, to = r.from or 0, r.to
  if from < 0 then from = n + from end
  if to == nil then to = n - 1 elseif to < 0 then to = n + to end
  if r.excl and r.to ~= nil then to = to - 1 end
  return from, to
end
strcmd("substring", {pos={"any"}, flags={["grapheme-clusters"]={short="g"}, ["utf-8-bytes"]={short="b"}}, fn=function(s, a, f)
  if f["grapheme-clusters"] then
    local g = gstarts(s) local n = #g - 1
    local from, to = bounds(a[1], n)
    if from < 0 then from = 0 end
    if to >= n then to = n - 1 end
    if from > to then return "" end
    return s:sub(g[from + 1], g[to + 2] - 1)
  end
  local from, to = bounds(a[1], #s)
  if from < 0 then from = 0 end
  if to >= #s then to = #s - 1 end
  if from > to then return "" end
  return N.utf8lossy(s:sub(from + 1, to + 1))
end})
local function esc_pat(s) return (s:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")) end
local function reptext(rep, m, caps)
  if type(rep) == "string" then return rep end
  local np = rep.np or 0
  if np > #caps then fail("nu::shell::missing_parameter", "Missing parameter: "..(np == 1 and "x" or "arg")..".", "missing parameter") end
  local r = val(rep.f(m, table.unpack(caps, 1, math.max(np, 0))))
  if type(r) ~= "string" then fail("nu::shell::type_mismatch", "Type mismatch", "expected string, but got "..N.typeof(r)) end
  return r
end
-- the matches of re in s as Rust's find_iter: an empty match right where the previous match ended is skipped, and the
-- search goes on past it by one character (never inside a UTF-8 sequence). each(i, e, caps) (e exclusive) returns true to stop
local function nextch(s, i) local b = s:byte(i) if b and b >= 194 and b <= 244 then return i + 1 + #s:match("^[\128-\191]*", i + 1) end return i + 1 end
local function rematch(re, s, each)
  local init, last = 1, nil
  while init <= #s + 1 do
    local i, e, caps = re:find(s, init)
    if not i then return end
    if e == i and i == last then init = nextch(s, i)
    else
      if each(i, e, caps) then return end
      last = e
      if e > i then init = e else init = nextch(s, i) end
    end
  end
end
N.rematch = rematch
local function replace(s, find, rep, all, regex)
  if not regex and type(rep) ~= "string" then
    local o, p = {}, 1
    if find == "" then throw("unsupported: str replace of an empty string with a closure") end
    while true do
      local i, e = s:find(find, p, true)
      if not i then break end
      o[#o + 1] = s:sub(p, i - 1) o[#o + 1] = reptext(rep, find, {find}) p = e + 1
      if not all then break end
    end
    o[#o + 1] = s:sub(p) return concat(o)
  end
  if not regex then
    local o, p = {}, 1
    if find == "" then
      if not all then return rep..s end
      local t = {rep} for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do t[#t + 1] = ch t[#t + 1] = rep end return concat(t)
    end
    while true do
      local i, e = s:find(find, p, true)
      if not i then break end
      o[#o + 1] = s:sub(p, i - 1) o[#o + 1] = rep p = e + 1
      if not all then break end
    end
    o[#o + 1] = s:sub(p) return concat(o)
  end
  local re = N.reg(find)
  local o, p = {}, 1
  rematch(re, s, function(i, e, caps)
    o[#o + 1] = s:sub(p, i - 1)
    if type(rep) ~= "string" then
      local cs = {}
      for k = 1, re.ncap do cs[k] = caps[k * 2 - 1] and s:sub(caps[k * 2 - 1], caps[k * 2] - 1) or NULL end
      o[#o + 1] = reptext(rep, s:sub(i, e - 1), cs)
    else
      -- Scan once so a literal dollar or captured text stays literal.
      local j = 1
      while true do
        local d = rep:find("$", j, true)
        if not d then o[#o + 1] = rep:sub(j) break end
        o[#o + 1] = rep:sub(j, d - 1)
        local name, after = rep:match("^%{([^}]*)%}()", d + 1)
        if not name then name, after = rep:match("^([%w_]+)()", d + 1) end
        if name then
          local idx = tonumber(name) or re.names[name]
          if idx == 0 then o[#o + 1] = s:sub(i, e - 1)
          elseif idx and caps[idx * 2 - 1] then o[#o + 1] = s:sub(caps[idx * 2 - 1], caps[idx * 2] - 1) end
          j = after
        else
          o[#o + 1] = "$"
          j = d + (rep:sub(d + 1, d + 1) == "$" and 2 or 1)
        end
      end
    end
    p = e
    return not all
  end)
  o[#o + 1] = s:sub(p) return concat(o)
end
strcmd("replace", {pos={"any", "any"}, flags={all={short="a"}, regex={short="r"}}, fn=function(s, a, f)
  local rep = a[2]
  if type(rep) ~= "string" and not isclosure(rep) then fail("nu::shell::type_mismatch", "Type mismatch.", "unsupported replacement value type") end
  return replace(s, needstr(a[1]), rep, f.all, f.regex) end})
def("str join", {ins="list", pos={"any"}, out="value"}, function(S, inp, a)
  local l = N.collect(val(inp)) local sep = a[1] == nil and "" or needstr(a[1])
  if type(l) == "string" then return N.bstr(l, true) end
  if not islist(l) then throw("Command does not support "..N.describe(l).." input.") end
  local o = {} for i = 1, #l do o[i] = N.to_str(l[i]) end return N.bstr(concat(o, sep), true)
end)

-- splitting / parsing -----------------------------------------------------------------------------------------------
local function splitplain(s, sep, max)
  local o, p = list(), 1
  if sep == "" then
    if max == 1 then return list{s} end
    o[1] = ""
    while p <= #s and (not max or #o < max - 1) do
      local q = nextch(s, p)
      o[#o + 1], p = s:sub(p, q - 1), q
    end
    o[#o + 1] = s:sub(p)
    return o
  end
  while true do
    if max and #o >= max - 1 then break end
    local i, e = s:find(sep, p, true)
    if not i then break end
    o[#o + 1] = s:sub(p, i - 1) p = e + 1
  end
  o[#o + 1] = s:sub(p) return o
end
local function splitre(s, pat, max)
  local re = N.reg(pat) local o, p = list(), 1
  if max and max <= 1 then o[1] = s return o end
  rematch(re, s, function(i, e)
    o[#o + 1] = s:sub(p, i - 1) p = e
    return max and #o >= max - 1
  end)
  o[#o + 1] = s:sub(p) return o
end
-- A string can yield zero or more fields or matches. Buffer only the current string's results.
local function batches(inp, one)
  local nx, close = N.iter(inp)
  local batch, i = {}, 0
  return N.stream(function()
    while i == #batch do
      local s = nx() if s == nil then return nil end
      batch, i = one(s), 0
    end
    i = i + 1
    return batch[i]
  end, close)
end
def("split row", {ins="stream", pos={"any"}, flags={regex={short="r"}, number={short="n", val="any"}}, out="list"}, function(S, inp, a, f)
  needstr(a[1])
  local max
  if not N.isnull(f.number) then max = needpos(needint(f.number)) end
  if max == 0 then N.close(inp) return list() end
  local function one(s) if type(s) ~= "string" then throw("split row: expected a string") end
    if f.regex then return splitre(s, a[1], max) end return splitplain(s, a[1], max) end
  if isstream(inp) then return batches(inp, one) end
  local v = val(inp)
  if islist(v) then local o = list() for i = 1, #v do local r = one(v[i]) for j = 1, #r do o[#o + 1] = r[j] end end return o end
  return one(v)
end)
local function splitwords(s)
  if type(s) ~= "string" then throw("split words: expected a string") end
  local o = list()
  if not s:find("[\128-\255]") then for w in s:gmatch("[%w']+") do o[#o + 1] = w end return o end
  local r, p = N.WORDRE or assert(require("pcre").compile("[\\p{L}\\p{N}']+", "u")), 1
  N.WORDRE = r
  while true do local i, e = r:find(s, p) if not i then break end o[#o + 1] = s:sub(i, e) p = e + 1 end
  return o
end
def("split words", {ins="stream", out="list"}, function(S, inp) return mapover(inp, splitwords) end)
local function splitchars(s)
  if type(s) ~= "string" then throw("split chars: expected a string") end
  local o = list() for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do o[#o + 1] = ch end return o
end
def("split chars", {ins="stream", out="list"}, function(S, inp) return mapover(inp, splitchars) end)
def("split column", {ins="stream", pos={"any"}, rest="any", flags={regex={short="r"}}, out="list"}, function(S, inp, a, f)
  local seen = {}
  for i = 1, #a do
    local name = needstr(a[i])
    if i > 1 then if seen[name] then twice(name) end seen[name] = true end
  end
  local function one(s)
    if type(s) ~= "string" then badinput(s, "string or list<string>") end
    local parts = f.regex and splitre(s, a[1]) or splitplain(s, a[1])
    local r = rec()
    for i = 1, (#a > 1 and math.min(#parts, #a - 1) or #parts) do
      local name = a[i + 1] or ("column"..(i - 1))
      if r.v[name] ~= nil then twice(name) end
      rset(r, name, parts[i])
    end
    return r
  end
  if isstream(inp) then return N.map(inp, one) end
  local v = val(inp)
  local o = list()
  if islist(v) then for i = 1, #v do o[#o + 1] = one(v[i]) end else o[1] = one(v) end
  return o
end)
local function lines_iter(inp, skipempty)
  -- Byte chunks can split a line. Each string item ends its own last line.
  local buf, done = "", false
  local bytes = type(inp) == "table" and inp.t == "bytes"
  local get
  if bytes then get = function() return N.bytes_read(inp) end
  elseif isstream(inp) or islist(inp) or type(inp) == "string" then get = N.iter(inp)
  else badinput(inp, "string or byte stream") end
  -- pos: the start of the unread part of buf, so a line costs its own length, not the rest of the input's
  local pos = 1
  local function nextline()
    while true do
      local e = buf:find("\n", pos, true)
      if e then local l = buf:sub(pos, e - 1) pos = e + 1 if l:sub(-1) == "\r" then l = l:sub(1, -2) end return l end
      if (done or not bytes) and pos <= #buf then local l = buf:sub(pos) buf, pos = "", 1 return l end
      if done then return nil end
      local d = get()
      if d == nil then done = true
      elseif bytes then buf, pos = buf:sub(pos)..d, 1
      else buf, pos = N.to_str(d), 1 end
    end
  end
  return N.stream(function()
    while true do local l = nextline() if l == nil then return nil end if not (skipempty and l == "") then return l end end
  end, function() N.close(inp) end)
end
def("lines", {ins="any", flags={["skip-empty"]={short="s"}}, out="stream"}, function(S, inp, a, f) return lines_iter(inp, f["skip-empty"]) end)
local function pattern_re(pat)
  local names, o = {}, {"^"}
  local p = 1
  while true do
    local i, e, nm = pat:find("{([%w_]*)}", p)
    if not i then o[#o + 1] = (pat:sub(p):gsub("[%^%$%(%)%.%[%]%*%+%?{}|\\]", "\\%0")) break end
    o[#o + 1] = (pat:sub(p, i - 1):gsub("[%^%$%(%)%.%[%]%*%+%?{}|\\]", "\\%0"))
    names[#names + 1] = nm
    o[#o + 1] = "(.*?)" p = e + 1
  end
  o[#o + 1] = "$"
  return concat(o), names
end
def("parse", {ins="any", pos={"any"}, flags={regex={short="r"}}, out="list"}, function(S, inp, a, f)
  local pat = needstr(a[1]) local re, names
  if f.regex then re = N.reg(pat) else local p, n = pattern_re(pat) re = N.reg(p) names = n end
  local function cols(i)
    local c = {}
    if names then for j, n in ipairs(names) do c[j] = n ~= "" and n or ("capture"..(j - 1)) end
    else
      local byidx = {} for n, idx in pairs(re.names) do byidx[idx] = n end
      for j = 1, re.ncap do c[j] = byidx[j] or ("capture"..(j - 1)) end
    end
    return c
  end
  local c = cols()
  local function one(s, o)
    if type(s) ~= "string" then throw("parse: expected string input") end
    rematch(re, s, function(i, e, caps)
      local r = rec()
      for j = 1, #c do rset(r, c[j], caps[j * 2 - 1] and s:sub(caps[j * 2 - 1], caps[j * 2] - 1) or (f.regex and NULL or "")) end
      o[#o + 1] = r
    end)
    return o
  end
  if isstream(inp) then return batches(inp, function(s) return one(s, list()) end) end
  local v, o = val(inp), list()
  if islist(v) then for i = 1, #v do one(v[i], o) end else one(v, o) end
  return o
end)

-- conversions -----------------------------------------------------------------------------------------------------------
-- Rust's str::parse::<f64>: an optional sign, then inf, infinity or nan in any case, or decimal digits with an optional
-- fraction and exponent; no spaces, underscores or hex
local function rustf64(s)
  local sg, body = s:match("^([+-]?)(.*)$")
  local l = body:lower()
  local v
  if l == "inf" or l == "infinity" then v = math.huge elseif l == "nan" then v = 0 / 0
  elseif (body:match("^%d+%.?%d*$") or body:match("^%.%d+$") or body:match("^%d+%.?%d*[eE][+-]?%d+$") or body:match("^%.%d+[eE][+-]?%d+$")) then
    v = tonumber(body) + 0.0
  else return nil end
  return sg == "-" and -v or v
end
-- i64::from_str_radix: an optional sign and digits of the base; nil, "overflow" past i64; nil on another digit.
-- The value is summed negative, so i64's minimum fits
local function radixint(d, base)
  local sg, body = d:match("^([+-]?)(.*)$")
  if body == "" then return nil end
  local n, lim = 0, math.mininteger
  for i = 1, #body do
    local v = tonumber(body:sub(i, i), 36)
    if not v or v >= base then return nil end
    if n < (lim + v + base - 1) // base then return nil, "overflow" end
    n = n * base - v
  end
  if sg == "-" then return n end
  if n == lim then return nil, "overflow" end
  return -n
end
local PREHELP = {[2] = "digits following \"0b\" can only be 0 or 1", [8] = "octal digits following \"0o\" should be in 0-7", [16] = "hexadecimal digits following \"0x\" should be in 0-9, a-f, or A-F"}
local function toint(x)
  if mtype(x) == "integer" then return x end
  -- a float saturates as Rust's `as i64`: NaN is 0, out of range is the nearest bound
  if mtype(x) == "float" then
    if x ~= x then return 0 elseif x >= 9.2233720368547758e18 then return math.maxinteger elseif x <= -9.2233720368547758e18 then return math.mininteger end
    return x >= 0 and math.floor(x) or -math.floor(-x)
  end
  if type(x) == "boolean" then return x and 1 or 0 end
  if type(x) == "table" and (x.t == "dur" or x.t == "fs") then return x.n end
  if type(x) == "table" and x.t == "date" then return N.dateint(x) end
  if type(x) == "string" then
    -- nu: drop the locale's thousands separator, then a 0b/0x/0o prefix, an i64, or a float cut toward zero
    local raw = x:gsub(",", "")
    local s = raw:match("^%s*(.-)%s*$")
    local pre = s:sub(1, 2)
    local base = pre == "0b" and 2 or pre == "0x" and 16 or pre == "0o" and 8
    if base then
      local n = radixint(s:sub(3), base)
      if not n then noconv(x, "int", PREHELP[base]) end
      return n
    end
    if s:match("^[+-]?%d+$") then
      local n = math.tointeger(tonumber(s))
      if n and tostring(n) == s:gsub("^%+", ""):gsub("^(-?)0+(%d)", "%1%2") then return n end
    end
    -- a float cut toward zero only without a comma ("1.," and "1,000.5" are no int to nu)
    local fl = not x:find(",", 1, true) and rustf64(raw)
    if fl then
      if fl ~= fl then return 0 end
      if fl >= 9.2233720368547758e18 then return math.maxinteger elseif fl <= -9.2233720368547758e18 then return math.mininteger end
      return toint(fl)
    end
  end
  noconv(x, "int", type(x) == "string" and ("string \""..x:gsub(",", "").."\" does not represent a valid integer") or nil)
end
-- binary as nu reads it: at most 8 bytes, little endian unless --endian big, unsigned unless --signed
local function binint(s, endian, signed)
  if #s > 8 then fail("nu::shell::incorrect_value", "Incorrect value.", "binary input is too large to convert to int ("..#s.." bytes)") end
  if endian == "big" then s = s:reverse() end
  local n = 0 for i = #s, 1, -1 do n = (n << 8) | s:byte(i) end
  if signed and #s > 0 and #s < 8 and s:byte(#s) >= 128 then n = n - (1 << (8 * #s)) end
  if not signed and n < 0 then fail("nu::shell::incorrect_value", "Incorrect value.", "unsigned binary input is too large to convert to int") end
  return n
end
local function mapconvert(S, inp, convert)
  -- Defer a list in the block, but finish a list-valued cell inside its row.
  local defer = S.nuignore_errors and S.nuignore_errors ~= S.nupipe and islist(inp)
  if not defer and not isstream(inp) then return mapover(inp, convert) end
  return maprows(S, inp, convert)
end
def("into int", {ins="stream", flags={radix={short="r", val="any"}, endian={short="e", val="any"}, signed={short="s"}}, out="value"}, function(S, inp, a, f)
  if f.radix ~= nil and (mtype(f.radix) ~= "integer" or f.radix < 2 or f.radix > 36) then fail("nu::shell::type_mismatch", "Type mismatch.", "Radix must lie in the range [2, 36]") end
  local endian = f.endian
  if endian ~= nil and endian ~= "native" and endian ~= "little" and endian ~= "big" then fail("nu::shell::type_mismatch", "Type mismatch.", "Endian must be one of native, little, big") end
  return mapconvert(S, inp, function(x)
    if type(x) == "table" and x.t == "bin" then return binint(x.s, endian, f.signed) end
    -- nu: radix 10 and a 0x/0b/0o text read as without --radix; else i64::from_str_radix with its messages
    local s = type(x) == "string" and x:match("^%s*(.-)%s*$")
    if f.radix and f.radix ~= 10 and s and not s:find("^0[xbo]") then
      local n, why = radixint(s, f.radix)
      if not n then noconv(x, "int", why and "number too large to fit in target type" or s == "" and "cannot parse integer from empty string" or "invalid digit found in string") end
      return n
    end
    return toint(x) end)
end)
def("into float", {ins="stream", out="value"}, function(S, inp)
  return mapconvert(S, inp, function(x)
    if type(x) == "number" then return x + 0.0 end
    if type(x) == "boolean" then return x and 1.0 or 0.0 end
    if type(x) == "string" then
      local s = x:match("^%s*(.-)%s*$")
      if s:find(",", 1, true) and s:find(".", 1, true) then throw("Ambiguity in conversion", {{"help", "input contains both `,` and `.`"}}) end
      local n = rustf64((s:gsub(",", ".")))
      if n then return n end
    end
    if N.isnull(x) then throw("Command does not support nothing input.") end
    noconv(x, "float", type(x) == "string" and "invalid float literal" or nil) end)
end)
def("into string", {ins="stream", flags={decimals={short="d", val="any"}}, out="value"}, function(S, inp, a, f)
  if N.isnull(inp) then throw("Command does not support nothing input.") end
  local d = f.decimals
  if d ~= nil and (mtype(d) ~= "integer" or d < 0) then fail("nu::shell::cant_convert", "Can't convert to non-negative integer.", "can't convert "..N.describe(d).." to non-negative integer") end
  if d and d > 65535 then fail("nu::shell::incorrect_value", "Incorrect value.", "Cannot accept more than 65535 decimal digits for the decimals argument") end
  if type(inp) == "table" and inp.t == "bytes" then
    if inp.chunks then return inp end
    if inp.exact then return N.bstr(inp.val, true) end
  end
  if type(inp) == "table" and inp.t == "range" then inp = N.stream(N.iter(inp)) end
  return mapover(inp, function(x)
    if type(x) == "table" and (x.t == "rec" or x.t == "list" or x.t == "bin") then noconv(x, "string") end
    if d and type(x) == "number" then
      if mtype(x) == "integer" then
        return d == 0 and tostring(x) or tostring(x).."."..string.rep("0", d)
      end
      -- Lua accepts only two precision digits. Integral floats need no scaling or rounding.
      if d > 99 or x == math.floor(x) then return (vp.cfmt("%."..d.."f", x)) end
      local r = x * 10.0 ^ d
      r = r < 0 and -math.floor(-r + 0.5) or math.floor(r + 0.5)
      return string.format("%."..d.."f", r / 10.0 ^ d)
    end
    if type(x) == "table" and x.t == "date" then return N.fmtdatewith(x, "%a %b %e %H:%M:%S %Y") end
    if mtype(x) == "float" then return N.fmtfloat_plain(x) end
    return N.to_str(x) end)
end)
-- into cell-path: an int, or a list of ints, strings and {value, optional} records
def("into cell-path", {ins="any", out="value"}, function(S, inp)
  local v = val(inp)
  if type(v) == "table" and v.t == "cpv" then return v end
  if mtype(v) == "integer" then return {t="cpv", path={{k=v}}} end
  if type(v) == "table" and (v.t == "range" or v.t == "stream") then v = N.collect(v) end
  if not islist(v) then badinput(v, "int, list") end
  local p = {}
  for i = 1, #v do
    local x, opt = v[i], false
    if isrec(x) then
      if x.v.insensitive == true then throw("unsupported: a case-insensitive cell path member") end
      opt = x.v.optional == true x = x.v.value
    end
    if type(x) ~= "string" and mtype(x) ~= "integer" then noconv(x, "int or string") end
    p[i] = {k=x, opt=opt or nil}
  end
  return {t="cpv", path=p}
end)
-- url parse: the WHATWG parts as nu shows them (the Rust url crate): special schemes lowercase the host, drop the
-- default port and have at least the path "/"; params are the query's pairs, decoded
local URLPORT = {http="80", https="443", ws="80", wss="443", ftp="21"}
-- RFC 3492 encoding for a lowercased domain label. Bound the scans by the DNS label size.
local function url_label(label)
  if not label:find("[\128-\255]") then return label end
  if (utf8.len(label) or 64) > 63 then throw("url parse: invalid domain label") end
  local chars, out = {}, {}
  for _, cp in utf8.codes(label) do
    chars[#chars + 1] = cp
    if cp < 128 then out[#out + 1] = string.char(cp) end
  end
  local basic = #out
  if basic > 0 then out[basic + 1] = "-" end
  local function digit(d) out[#out + 1] = string.char(d < 26 and 97 + d or 22 + d) end
  local n, delta, bias, done = 128, 0, 72, basic
  while done < #chars do
    local nextcp = math.huge
    for _, cp in ipairs(chars) do if cp >= n and cp < nextcp then nextcp = cp end end
    delta, n = delta + (nextcp - n) * (done + 1), nextcp
    for _, cp in ipairs(chars) do
      if cp < n then delta = delta + 1
      elseif cp == n then
        local q, k = delta, 36
        while true do
          local t = math.max(1, math.min(26, k - bias))
          if q < t then break end
          digit(t + (q - t) % (36 - t))
          q, k = (q - t) // (36 - t), k + 36
        end
        digit(q)
        local d = delta // (done == basic and 700 or 2)
        d, bias = d + d // (done + 1), 0
        while d > 455 do d, bias = d // 35, bias + 36 end
        bias = bias + (36 * d) // (d + 38)
        delta, done = 0, done + 1
      end
    end
    delta, n = delta + 1, n + 1
  end
  if #out > 59 then throw("url parse: domain label too long") end
  return "xn--"..concat(out)
end
local function url_path(path)
  local parts = {}
  for part, pos in path:gmatch("/([^/]*)()") do
    local dots = part:gsub("%%2[eE]", ".")
    if dots == "." or dots == ".." then
      if dots == ".." and #parts > 0 then parts[#parts] = nil end
      if pos > #path then parts[#parts + 1] = "" end
    else parts[#parts + 1] = part end
  end
  return "/"..concat(parts, "/"):gsub('[%z\1-\32"<>\127-\255]', function(c) return string.format("%%%02X", c:byte()) end)
end
local function urldec(s)
  local bytes = s:gsub("+", " "):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
  return N.utf8lossy(bytes)
end
def("url parse", {ins="value", out="value"}, function(S, inp)
  return mapover(inp, function(x)
    local function bad() fail("nu::shell::unsupported_input", "Unsupported input", "Incomplete or incorrect URL. Expected a full URL, e.g., https://www.example.com") end
    if type(x) ~= "string" then bad() end
    local scheme, rest = x:match("^%s*(%a[%w+.-]*):(.-)%s*$")
    if not scheme then bad() end
    scheme = scheme:lower()
    local frag = rest:match("#(.*)$") or "" rest = rest:gsub("#.*$", "")
    local query = rest:match("%?(.*)$") or "" rest = rest:gsub("%?.*$", "")
    local user, pw, host, port, path = "", "", "", "", rest
    local special = URLPORT[scheme] or scheme == "file"
    local auth, p = rest:match("^//([^/]*)(.*)$")
    if not auth and special and scheme ~= "file" then auth, p = rest:match("^/*([^/]*)(.*)$") end
    if auth then
      path = p
      local ui, hp = auth:match("^(.*)@(.-)$")
      if ui then user, pw = ui:match("^([^:]*):?(.*)$") else hp = auth end
      host, port = hp:match("^(%b[]):?(%d*)$")
      if not host then host, port = hp:match("^([^:]*):?(%d*)$") end
      if not host or (host == "" and special and scheme ~= "file") then bad() end
      if special then host = lower(host):gsub("[^.]+", url_label) end
      if port == URLPORT[scheme] then port = "" end
    end
    if special and (path == "" or path:sub(1, 1) == "/") then path = url_path(path)
    else path = path:gsub(" ", "%%20") end
    local ps = list()
    for kv in query:gmatch("[^&]+") do
      local k, v = kv:match("^([^=]*)=?(.*)$")
      ps[#ps + 1] = N.recof{{"key", urldec(k)}, {"value", urldec(v)}}
    end
    return N.recof{{"scheme", scheme}, {"username", user}, {"password", pw}, {"host", host}, {"port", port}, {"path", path},
      {"query", query}, {"fragment", frag}, {"params", ps}}
  end)
end)
-- format number: Rust's Debug, Display, {:b} {:e} {:E} {:x} {:X} {:o} of the number (a float's bits for the radixes)
def("format number", {ins="value", flags={["no-prefix"]={short="n"}}, out="value"}, function(S, inp, a, f)
  return mapover(inp, function(x)
    if type(x) ~= "number" then badinput(x, "number") end
    local fl = mtype(x) == "float"
    local bits = fl and string.unpack("<i8", string.pack("<d", x)) or x
    local function e(E)
      if x == 0 then return (fl and 1 / x < 0 and "-" or "").."0"..E.."0" end
      local d, ex
      if fl then d, ex = N.digits(math.abs(x)) else d = tostring(x):gsub("^-", "") ex = #d - 1 d = d:gsub("0+$", "") end
      return (x < 0 and "-" or "")..d:sub(1, 1)..(#d > 1 and "."..d:sub(2) or "")..E..ex
    end
    local b = {} local u = bits
    repeat b[#b + 1] = tostring(u & 1) u = u >> 1 until u == 0
    local p = f["no-prefix"] and {"", "", ""} or {"0b", "0x", "0o"}
    local dbg = N.to_str(x)
    if fl then
      local ax = math.abs(x)
      dbg = (ax ~= 0 and ax == ax and ax ~= math.huge and (ax < 1e-4 or ax >= 1e16)) and e("e") or N.fmtfloat(x)
    end
    return N.recof{{"debug", dbg}, {"display", fl and N.fmtfloat_plain(x) or tostring(x)}, {"binary", p[1]..string.reverse(table.concat(b))},
      {"lowerexp", e("e")}, {"upperexp", e("E")}, {"lowerhex", p[2]..string.format("%x", bits)},
      {"upperhex", p[2]..string.format("%X", bits)}, {"octal", p[3]..string.format("%o", bits)}}
  end)
end)
def("into bool", {ins="stream", out="value"}, function(S, inp)
  return mapconvert(S, inp, function(x)
    if type(x) == "boolean" then return x end
    if mtype(x) == "float" then return x ~= x or x > 0 end
    if type(x) == "number" then return x ~= 0 end
    if type(x) == "string" then
      local l = x:match("^%s*(.-)%s*$"):lower()
      if l == "true" then return true elseif l == "false" then return false end
      local n = rustf64(l)
      if n then return n ~= 0 end
      noconv(x, "boolean", 'the strings "true" and "false" can be converted into a bool')
    end
    badinput(x, "bool, int, float or string") end)
end)
-- a float as an int, toward zero and saturating (Rust's `as i64`)
local function trunc(x)
  if x ~= x then return 0 elseif x >= 2^63 then return math.maxinteger elseif x <= -2^63 then return math.mininteger end
  return math.tointeger(x < 0 and math.ceil(x) or math.floor(x))
end
-- num (text) times an integer factor as an int toward zero, or nil past the i64 range
local function scaled(num, k)
  local n = num:match("^[+-]?%d+$") and math.tointeger(tonumber(num))
  if n then
    if n ~= 0 and (n == math.mininteger or math.abs(n) > math.maxinteger // k) then return nil end
    return n * k
  end
  local v = tonumber(num) * k
  if v ~= v or v >= 2^63 or v < -2^63 then return nil end
  return trunc(v)
end
local function durlarge() fail("nu::shell::error", "duration too large", "duration too large") end
local MICRO = {["\194\181s"]="us", ["\206\188s"]="us"}
-- one duration term, 1.5sec or 1e3ms (no blank): nu's units are case-sensitive, µs and μs are us
-- (a number text is split at its digits and dots and each part matched alone: no backtracking, linear in its length)
local function durterm(term)
  local m, rest = term:match("^([+-]?[%d.]*)(.*)$")
  local ex, unit = rest:match("^([eE][+-]?%d+)(%a%S*)$")
  local num = ex and not m:find("%..*%.") and m .. ex or nil
  if not num then num, unit = term:match("^([+-]?[%d.]+)(%S+)$") end
  if not num or not tonumber(num) then return nil end
  local k = R.pure("units").UNITS[MICRO[unit] or unit]
  if not k then return nil end
  return scaled(num, k) or durlarge()
end
-- a duration text: a number alone (nanoseconds, float syntax, no blanks), or terms like 1sec separated by blanks, summed
local function durtext(x)
  local m, ex = x:match("^([+-]?[%d.]*)(.*)$")
  if m:find("%d") and not m:find("%..*%.") and (ex == "" or ex:find("^[eE][+-]?%d+$")) then
    local n = tonumber(x) if n then return N.dur(trunc(n + 0.0)) end
  end
  local t = x:match("^%s*(.-)%s*$")
  if t == "" then return nil end
  local sum = 0
  for term in t:gmatch("%S+") do
    local d = durterm(term) if not d then return nil end
    if (d > 0 and sum > math.maxinteger - d) or (d < 0 and sum < math.mininteger - d) then fail("nu::shell::operator_overflow", "Operator overflow.", "operator overflow") end
    sum = sum + d
  end
  return N.dur(sum)
end
-- a duration as a record of its units (nu's `into record`): the nonzero ones, largest first, and the sign
local DURPARTS = {{"week", 604800000000000}, {"day", 86400000000000}, {"hour", 3600000000000}, {"minute", 60000000000},
  {"second", 1000000000}, {"millisecond", 1000000}, {"microsecond", 1000}, {"nanosecond", 1}}
local function durrecord(n)
  local r = rec()
  for _, p in ipairs(DURPARTS) do
    local q = n // p[2]
    if n < 0 and q * p[2] ~= n then q = q + 1 end
    if q ~= 0 then rset(r, p[1], q < 0 and -q or q) end
    n = n - q * p[2]
  end
  if #r.k == 0 then rset(r, "second", 0) end
  return r
end
local DURKEYS = {}
for _, p in ipairs(DURPARTS) do DURKEYS[p[1]] = p[2] end
-- a record of units (and a sign) as a duration
local function recdur(x)
  local sum, sign = 0, 1
  for _, k in ipairs(x.k) do
    local v = x.v[k]
    if k == "sign" then
      if v == "-" then sign = -1 elseif v ~= "+" then fail("nu::shell::incorrect_value", "Incorrect value.", "sign must be '+' or '-'") end
    elseif not DURKEYS[k] then fail("nu::shell::unsupported_input", "Unsupported input", "unsupported field `"..k.."`")
    else
      if mtype(v) ~= "integer" then fail("nu::shell::only_supports_this_input_type", "Input type not supported.", "only int input data is supported") end
      if v < 0 then fail("nu::shell::incorrect_value", "Incorrect value.", "number should be positive") end
      local d = scaled(tostring(v), DURKEYS[k]) or durlarge()
      if sum > math.maxinteger - d then durlarge() end
      sum = sum + d
    end
  end
  return N.dur(sign * sum)
end
local function unitof(u)
  u = N.to_str(u)
  local k = R.pure("units").UNITS[MICRO[u] or u]
  if not k then fail("nu::shell::invalid_unit", "Invalid unit", "encountered here", "Supported units are: ns, us, µs, ms, sec, min, hr, day, wk") end
  return k
end
-- --unit scales a number (an int, a float, or the text of one); a text with its own unit keeps it
def("into duration", {ins="stream", flags={unit={short="u", val="any"}}, out="value"}, function(S, inp, a, f)
  local k = f.unit ~= nil and unitof(f.unit) or 1
  return mapover(inp, function(x)
    if mtype(x) == "integer" then return N.dur(scaled(tostring(x), k) or durlarge()) end
    if mtype(x) == "float" then return N.dur(trunc(x * k)) end
    if type(x) == "table" and x.t == "dur" then
      if f.unit ~= nil then fail("nu::shell::incompatible_parameters", "Incompatible parameters.", "--unit is not supported for a duration input") end
      return x end
    if isrec(x) then return recdur(x) end
    if type(x) == "string" then
      local t = x:match("^%s*(.-)%s*$")
      if f.unit ~= nil and t:match("^[+-]?[%d.]+$") and tonumber(t) then return N.dur(scaled(t, k) or durlarge()) end
      local d = durtext(x) if d then return d end
      fail("nu::shell::invalid_unit", "Invalid unit", "encountered here", "Supported units are: ns, us, µs, ms, sec, min, hr, day, wk") end
    noconv(x, "duration") end)
end)
def("into filesize", {ins="stream", out="value"}, function(S, inp)
  return mapover(inp, function(x)
    if mtype(x) == "integer" then return N.fs(x) end
    if mtype(x) == "float" then return N.fs(trunc(x)) end
    if type(x) == "table" and x.t == "fs" then return x end
    if type(x) == "string" then
      local n = x:match("^%s*([+-]?%d+)%s*$") n = n and math.tointeger(tonumber(n))
      if n then return N.fs(n) end
      local num, unit = x:match("^%s*([+-]?[%d.]+)%s*(%a+)%s*$")
      local k = num and tonumber(num) and R.pure("units").SIZES[unit:lower()]
      local b = k and scaled(num, math.tointeger(k))
      if b then return N.fs(b) end
    end
    noconv(x, "filesize") end)
end)
-- ints, filesizes and durations as 8 bytes little-endian, a bool as 0 or 1 in 8 bytes, a float as its IEEE bytes
def("into binary", {ins="stream", out="value"}, function(S, inp)
  return mapover(inp, function(x)
    if type(x) == "table" and x.t == "bin" then return x end
    if mtype(x) == "integer" then return N.bin(string.pack("<i8", x)) end
    if mtype(x) == "float" then return N.bin(string.pack("<d", x)) end
    if type(x) == "boolean" then return N.bin(string.pack("<i8", x and 1 or 0)) end
    if type(x) == "table" and (x.t == "fs" or x.t == "dur") then
      local n = x.n
      if mtype(n) == "float" and n == n and n < 2^63 and n >= -2^63 then n = trunc(n) end
      if mtype(n) ~= "integer" then noconv(x, "binary") end
      return N.bin(string.pack("<i8", n)) end
    if type(x) == "string" then return N.bin(x) end
    noconv(x, "binary") end)
end)

-- formats ----------------------------------------------------------------------------------------------------------------------
local function csvq(s, sep)
  if s:find('[\n\r"]') or s:find(sep, 1, true) then return '"'..s:gsub('"', '""')..'"' end
  return s
end
local function csvheader(ks, sep)
  local h = {}
  for j, k in ipairs(ks) do h[j] = csvq(k, sep) end
  return #ks == 0 and '""' or concat(h, sep)
end
local function csvrow(row, ks, sep)
  local c = {}
  for j, k in ipairs(ks) do
    local x = row.v[k]
    -- nu refuses a nested list or record cell
    if type(x) == "table" and (x.t == "list" or x.t == "rec" or x.t == "stream") then throw("Can't convert to string.", {{"help", "the cell '"..k.."' holds a "..N.typeof(x)}}) end
    c[j] = x == nil and "" or csvq(N.to_str(x), sep)
  end
  -- One empty field is quoted so the row survives a round trip.
  return (#ks <= 1 and (c[1] or "") == "") and '""' or concat(c, sep)
end
local function tocsv(v, sep, noheaders)
  v = N.collect(val(v))
  if isrec(v) then v = list{v} end
  if not islist(v) or (#v > 0 and not isrec(v[1])) then throw("Command does not support "..N.describe(v).." input.") end
  local o = {}
  local ks = {} local seen = {}
  for i = 1, #v do
    if not isrec(v[i]) then badinput(v[i], "record or table") end
    for _, k in ipairs(v[i].k) do if not seen[k] then seen[k] = true ks[#ks + 1] = k end end
  end
  if not noheaders then o[1] = csvheader(ks, sep) end
  for i = 1, #v do o[#o + 1] = csvrow(v[i], ks, sep) end
  return concat(o, "\n")..(#o > 0 and "\n" or "")
end
local function tocsv2(inp, sep, noheaders)
  if not isstream(inp) then
    return N.bstr(VT_ and VT_.stored(inp) and VT_.tocsv(inp, sep, noheaders, csvq) or tocsv(inp, sep, noheaders))
  end
  -- Use the declared columns when available. Otherwise the first row fixes the header.
  local nx, close = N.iter(inp)
  local ks, seen, pending = inp.ts and inp.ts.schema.cols
  return N.bstream(N.stream(function()
    if not ks then
      pending = nx()
      if pending == nil then return nil end
      if not isrec(pending) then badinput(pending, "record or table") end
      ks, seen = pending.k, {}
      for _, k in ipairs(ks) do seen[k] = true end
    end
    if not noheaders then noheaders = true return csvheader(ks, sep).."\n" end
    local row = pending or nx()
    pending = nil
    if row == nil then return nil end
    if not isrec(row) then badinput(row, "record or table") end
    if seen then
      for _, k in ipairs(row.k) do
        if not seen[k] then throw("Streamed CSV schema changed: new column '"..k.."' appeared after output started.", {{"help", "Use collect before formatting rows with different columns."}}) end
      end
    end
    return csvrow(row, ks, sep).."\n"
  end, close))
end
local function csvsep(v, decode)
  if N.isnull(v) then return "," end
  local sep = needstr(v)
  if decode and sep:match("^%x%x%x%x$") then sep = utf8.char(tonumber(sep, 16)) end
  if #sep ~= 1 then fail("nu::shell::type_mismatch", "Type mismatch.", "use a single-byte CSV separator") end
  return sep
end
def("to csv", {ins="stream", flags={noheaders={short="n"}, separator={short="s", val="any"}}, out="value"}, function(S, inp, a, f) return tocsv2(inp, csvsep(f.separator), f.noheaders) end)
def("to tsv", {ins="stream", flags={noheaders={short="n"}}, out="value"}, function(S, inp, a, f) return tocsv2(inp, "\t", f.noheaders) end)
local function infer(s)
  local n = s:match("^-?%d+$") and math.tointeger(tonumber(s)) if n then return n end
  local ip, fr, ex = s:match("^(-?%d+)(%.?%d*)(.*)$")
  if ip and ((ex == "" and #fr > 1) or (ex:find("^[eE][+-]?%d+$"))) then return tonumber(s) + 0.0 end
  if s:match("^[-+]?%d+$") then return tonumber(s) + 0.0 end
  local l = s:lower():gsub("^%+", "")
  if l == "nan" or l == "-nan" then return 0.0 / 0.0 elseif l == "inf" or l == "infinity" then return math.huge elseif l == "-inf" or l == "-infinity" then return -math.huge end
  return s
end
local CSVCOLS, CSVLINE = 2000, 1 << 26
local function fromcsv(s, sep, noheaders, noinfer)
  local rows_, row, field, i, n = {}, {}, {}, 1, #s
  local inq, any = false, false
  -- untrusted: the store's caps (spec/16 §15), so a header quirk does not pass them
  local cap, start = vp.untrusted(), 1
  local function endrow(e)
    -- Blank physical lines have no fields. An explicitly quoted empty field still counts.
    if e == start or e == start + 1 and s:byte(start) == 13 then row = {} start = e + 1 return end
    if cap then
      if e - start > CSVLINE then throw("line " .. (#rows_ + 1) .. " is longer than " .. CSVLINE .. " bytes") end
      if #row > CSVCOLS then throw("a table has at most " .. CSVCOLS .. " columns, not " .. #row) end
    end
    rows_[#rows_ + 1] = row row = {} start = e + 1
  end
  local function endfield() row[#row + 1] = concat(field) field = {} end
  while i <= n do
    local c = s:sub(i, i)
    if inq then
      if c == '"' then if s:sub(i + 1, i + 1) == '"' then field[#field + 1] = '"' i = i + 1 else inq = false end else field[#field + 1] = c end
    elseif c == '"' and #field == 0 then inq = true
    elseif c == sep then endfield()
    elseif c == "\n" then endfield() endrow(i)
    elseif c == "\r" and s:sub(i + 1, i + 1) == "\n" then
    else field[#field + 1] = c end
    i = i + 1
    if cap and i - start > CSVLINE + 1 then throw("line " .. (#rows_ + 1) .. " is longer than " .. CSVLINE .. " bytes") end
  end
  if start <= n then endfield() endrow(n + 1) end
  local o = list()
  if #rows_ == 0 then return o end
  local hdr
  if noheaders then hdr = {} for j = 1, #rows_[1] do hdr[j] = "column"..(j - 1) end else hdr = rows_[1] end
  for r = noheaders and 1 or 2, #rows_ do
    if #rows_[r] ~= #hdr then
      fail("nu::shell::delimiter_error", "Delimiter error", "CSV record "..r.." has "..#rows_[r].." fields, expected "..#hdr)
    end
    local rr = rec()
    for j, h in ipairs(hdr) do local x = rows_[r][j] rset(rr, h, noinfer and x or infer(x)) end
    o[#o + 1] = rr
  end
  return o
end
-- nu's reader (the csv crate) also ends a record at a lone CR: outside quotes it becomes LF here
local function lonecr(s)
  if not utf8.len(s) then fail("nu::shell::delimiter_error", "Delimiter error", "invalid UTF-8 in delimited text") end
  if not s:find("\r[^\n]") and s:sub(-1) ~= "\r" then return s end
  local o, i, n, inq = {}, 1, #s, false
  while i <= n do
    local j = s:find('[\r"]', i)
    if not j then o[#o + 1] = s:sub(i) break end
    o[#o + 1] = s:sub(i, j - 1)
    local c = s:sub(j, j)
    if c == '"' then inq = not inq o[#o + 1] = c
    elseif inq or s:sub(j + 1, j + 1) == "\n" then o[#o + 1] = c
    else o[#o + 1] = "\n" end
    i = j + 1
  end
  return concat(o)
end
def("from csv", {ins="value", flags={noheaders={short="n"}, separator={short="s", val="any"}, ["no-infer"]={}}, out="list"}, function(S, inp, a, f)
  local s = val(inp) if type(s) == "table" and s.t == "bin" then s = s.s end
  if type(s) ~= "string" then throw("from csv: expected a string") end
  s = lonecr(s)
  local sep = csvsep(f.separator, true)
  return VT().fromcsv(s, sep, f.noheaders, f["no-infer"]) or fromcsv(s, sep, f.noheaders, f["no-infer"])
end)
def("from tsv", {ins="value", flags={noheaders={short="n"}, ["no-infer"]={}}, out="list"}, function(S, inp, a, f)
  local s = val(inp) if type(s) ~= "string" then throw("from tsv: expected a string") end s = lonecr(s)
  return VT().fromcsv(s, "\t", f.noheaders, f["no-infer"]) or fromcsv(s, "\t", f.noheaders, f["no-infer"])
end)
-- JSON parser. strict (from json --strict) takes RFC 8259 JSON only, with serde's EOF messages.
-- Otherwise it also takes nu's relaxed forms: #, // and /* */ comments, trailing commas,
-- a newline instead of a comma, unquoted keys, and one bare top-level line as a string.
local JSONESC = {n="\n", t="\t", r="\r", b="\b", f="\f", ['"']='"', ["\\"]="\\", ["/"]="/"}
local function fromjson(s, strict)
  local _, at = utf8.len(s)
  if at then
    fail("nu::parser::non_utf8_custom", "Non-UTF8 string", "invalid utf-8 sequence of 1 bytes from index "..(at - 1), "see `decode` for handling character sets other than UTF-8")
  end
  if s:sub(1, 3) == "\u{FEFF}" then s = s:sub(4) end
  local i, n = 1, #s
  local function bad() throw("Error while parsing JSON text") end
  local function eof(what)
    if not strict then bad() end
    local line, col = 1, n
    for p in s:gmatch("()\n") do line = line + 1 col = n - p end
    throw("Can't convert to structured json data (EOF while parsing "..what.." at line "..line.." column "..col..").")
  end
  local function ws()
    while true do
      i = s:find("[^ \t\r\n]", i) or n + 1
      if strict then return end
      local c2 = s:sub(i, i + 1)
      if c2:sub(1, 1) == "#" or c2 == "//" then i = (s:find("\n", i, true) or n) + 1
      elseif c2 == "/*" then
        local e = s:find("*/", i + 2, true) if not e then bad() end
        i = e + 2
      else return end
    end
  end
  local function hex4(p) local h = s:sub(p, p + 3) return h:match("^%x%x%x%x$") and tonumber(h, 16) end
  local stop = strict and '[\0-\31"\\]' or '["\\]'
  local function str()
    i = i + 1 local o = {}
    while true do
      local e = s:find(stop, i)
      if not e then eof("a string") end
      if e > i then o[#o + 1] = s:sub(i, e - 1) end
      i = e
      local c = s:sub(i, i)
      if c == '"' then i = i + 1 break end
      if c ~= "\\" then bad() end
      local d = s:sub(i + 1, i + 1)
      if JSONESC[d] then o[#o + 1] = JSONESC[d] i = i + 2
      elseif d == "u" then
        local cp = hex4(i + 2) if not cp then bad() end
        i = i + 6
        if cp >= 0xD800 and cp < 0xDC00 then
          local lo = s:sub(i, i + 1) == "\\u" and hex4(i + 2)
          if not lo or lo < 0xDC00 or lo > 0xDFFF then bad() end
          cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00) i = i + 6
        elseif cp >= 0xDC00 and cp < 0xE000 then bad() end
        o[#o + 1] = utf8.char(cp)
      elseif d == "" then eof("a string")
      else bad() end
    end
    return concat(o)
  end
  local function digits()
    if not s:sub(i, i):match("^%d") then if i > n then eof("a value") end bad() end
    i = s:find("%D", i) or n + 1
  end
  local function num()
    local j = i
    if s:sub(i, i) == "-" then i = i + 1 end
    if s:sub(i, i) == "0" then i = i + 1 else digits() end
    local fl = false
    if s:sub(i, i) == "." then fl = true i = i + 1 digits() end
    local e = s:sub(i, i)
    if e == "e" or e == "E" then
      fl = true i = i + 1
      if s:sub(i, i) == "+" or s:sub(i, i) == "-" then i = i + 1 end
      digits()
    end
    local t = s:sub(j, i - 1)
    if not fl then
      if t == "-0" and strict then return -0.0 end
      return math.tointeger(tonumber(t)) or tonumber(t) + 0.0
    end
    local v = tonumber(t) + 0.0
    if strict and (v == math.huge or v == -math.huge) then bad() end
    return v
  end
  local function lit(w, v)
    if s:sub(i, i + #w - 1) == w then i = i + #w return v end
    if i + #w - 1 > n and w:sub(1, n - i + 1) == s:sub(i) then eof("a value") end
    bad()
  end
  local function key()
    local c = s:sub(i, i)
    if c == '"' then return str() end
    if c == "" then eof("an object") end
    if strict then bad() end
    local k = s:match('^[^%s:,{}%[%]"]+', i) if not k then bad() end
    i = i + #k return k
  end
  -- after an item: true when the container closes here
  local function sep(close, what)
    local j = i ws()
    local d = s:sub(i, i)
    if d == "" then eof(what) end
    if d == close then i = i + 1 return true end
    if d == "," then
      i = i + 1 ws()
      if not strict and s:sub(i, i) == close then i = i + 1 return true end
      return false
    end
    local nl = s:find("\n", j, true)
    if not strict and nl and nl < i then return false end
    bad()
  end
  local value
  function value()
    ws()
    local c = s:sub(i, i)
    if c == "{" then
      i = i + 1 local r = rec() ws()
      if s:sub(i, i) == "}" then i = i + 1 return r end
      repeat
        ws() local k = key() ws()
        local d = s:sub(i, i)
        if d == "" then eof("an object") elseif d ~= ":" then bad() end
        i = i + 1
        rset(r, k, value())
      until sep("}", "an object")
      return r
    elseif c == "[" then
      i = i + 1 local l = list() ws()
      if s:sub(i, i) == "]" then i = i + 1 return l end
      repeat l[#l + 1] = value() until sep("]", "a list")
      return l
    elseif c == '"' then return str()
    elseif c == "t" then return lit("true", true)
    elseif c == "f" then return lit("false", false)
    elseif c == "n" then return lit("null", NULL)
    elseif c == "-" or c:match("^%d") then return num()
    elseif c == "" then eof("a value") end
    bad()
  end
  local function whole() i = 1 local v = value() ws() if i <= n then bad() end return v end
  if s == "" then return NULL end
  if strict then return whole() end
  local first = s:match("^[ \t\r\n]*(.?.?.?)")
  if first == "'''" then throw("unsupported: from json: ''' multiline strings") end
  local c = first:sub(1, 1)
  if c == "{" or c == "[" or c == '"' then return whole() end
  local ok, v = pcall(whole)
  if ok then return v end
  if type(v) ~= "table" or v.k ~= "err" or v.unsup then error(v, 0) end
  -- a bare scalar that is not JSON is a string; with a comment or more lines we cannot tell
  local t = s:match("^[ \t\r\n]*(.-)[ \t\r\n]*$")
  if t == "" then throw("Error while parsing JSON text") end
  if not t:find("[\n#]") and not t:find("/[/*]") then return t end
  throw("unsupported: from json: a bare value that is not JSON")
end
N.fromjson = fromjson
def("from json", {ins="value", flags={strict={short="s"}, objects={short="o"}}, out="value"}, function(S, inp, a, f)
  local s = val(inp)
  if type(s) == "table" and s.t == "bin" then s = s.s end
  if type(s) ~= "string" then throw("from json: expected a string") end
  if s:sub(1, 3) == "\239\187\191" then s = s:sub(4) end
  if f.objects then
    -- --objects: JSON lines, one value a line, blank lines skipped; a list
    local o = list()
    for l in s:gmatch("[^\n]+") do if l:find("%S") then o[#o + 1] = fromjson(l, f.strict) end end
    return o
  end
  return fromjson(s, f.strict)
end)
-- NUON parser (the subset that to nuon produces plus plain literals)
-- the escapes of a double-quoted nu string (nu/lex.lua ESC); \u{...} and \uXXXX are read apart
local NUONESC = {['"']='"', ["'"]="'", ["\\"]="\\", ["/"]="/", ["("]="(", [")"]=")", ["{"]="{", ["}"]="}", ["$"]="$",
  ["^"]="^", ["#"]="#", ["|"]="|", ["~"]="~", [" "]=" ", a="\a", b="\b", e="\27", f="\f", n="\n", r="\r", t="\t", ["0"]="\0"}
local function fromnuon(s)
  local P = R.pure("units")
  local i, n = 1, #s
  local function ws() i = s:find("[^ \t\r\n]", i) or n + 1 end
  local function bad(m) throw("nuon: "..(m or "parse error").." at "..i) end
  local value
  local function qstr()
    local q = s:sub(i, i) i = i + 1 local o = {}
    while true do
      local c = s:sub(i, i)
      if c == "" then bad("unterminated string") end
      if c == q then i = i + 1 break end
      if c == "\\" and q == '"' then
        local d = s:sub(i + 1, i + 1)
        if d == "u" then
          local hx, e = s:match("^{(%x+)}()", i + 2)
          if not hx then hx, e = s:match("^(%x%x%x%x)()", i + 2) end
          local cp = hx and #hx <= 6 and tonumber(hx, 16)
          if not cp or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then bad("invalid unicode escape") end
          o[#o + 1] = utf8.char(cp) i = e
        else
          local m = NUONESC[d] if not m then bad("invalid escape \\"..d) end
          o[#o + 1] = m i = i + 2
        end
      else o[#o + 1] = c i = i + 1 end
    end
    return concat(o)
  end
  local function bare() local t = s:match("^[^%s,:%[%]{}]+", i) if not t then bad() end i = i + #t return t end
  -- an int as nu writes one: a sign, 0x/0o/0b, underscores anywhere; past i64 it is an error
  local function int(t)
    local sg, body = t:match("^([+-]?)([%w_]+)$")
    if not sg or not body:find("^[_%d]") then return nil end
    local radix, d = 10, body
    local p = body:match("^_*0([xob])") if p then radix, d = ({x=16, o=8, b=2})[p], body:gsub("^_*0[xob]", "") end
    d = d:gsub("_", "")
    if d == "" or not d:find(({[2]="^[01]+$", [8]="^[0-7]+$", [10]="^%d+$", [16]="^%x+$"})[radix]) then return nil end
    local v, lim = 0, sg == "-" and math.mininteger or math.maxinteger
    for k = 1, #d do
      local x = tonumber(d:sub(k, k), 16)
      if sg == "-" then if v < (lim + x) // radix then bad("integer too large") end v = v * radix - x
      else if v > (lim - x) // radix then bad("integer too large") end v = v * radix + x end
    end
    return v
  end
  local function scalar(t)
    if t == "true" then return true elseif t == "false" then return false elseif t == "null" then return NULL end
    local iv = int(t) if iv then return iv end
    local ft = t:find("^[+-]?_*%d") and t:gsub("_", "")
    if ft and (ft:match("^[+-]?%d+%.%d*$") or ft:match("^[+-]?%d+%.?%d*[eE][+-]?%d+$")) then return tonumber(ft) + 0.0 end
    -- unit literals as nu writes them (10mb, 1.5gib, 5min)
    local num, unit = t:match("^(-?%d+%.?%d*)([%aµ]+)$")
    if num then
      local d, z = P.UNITS[unit == "µs" and "us" or unit], P.SIZES[unit:lower()]
      local m = d or z
      if m then local x = tonumber(num) * m x = math.tointeger(x) or math.floor(x) return (d and N.dur or N.fs)(x) end
    end
    -- date literals (2000-01-01, 2000-01-01T01:02:03.5, with Z or an offset): UTC when they have no offset
    if t:match("^%d%d%d%d%-%d%d%-%d%d$") or t:match("^%d%d%d%d%-%d%d%-%d%d[Tt]%d%d:%d%d:%d%d%.?%d*$")
      or t:match("^%d%d%d%d%-%d%d%-%d%d[Tt]%d%d:%d%d:%d%d%.?%d*[Zz]$") or t:match("^%d%d%d%d%-%d%d%-%d%d[Tt]%d%d:%d%d:%d%d%.?%d*[+-]%d%d:%d%d$") then
      local y, mo, d, h, mi, sc = t:match("^(%d+)%-(%d+)%-(%d+)[Tt]?(%d*):?(%d*):?(%d*)")
      y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
      local dim = ({31, (y % 4 == 0 and y % 100 ~= 0 or y % 400 == 0) and 29 or 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31})[mo]
      if not dim or d < 1 or d > dim or (tonumber(h) or 0) > 23 or (tonumber(mi) or 0) > 59 or (tonumber(sc) or 0) > 60 then bad("invalid date") end
      local ok, dt = pcall(N.parsedate, t) if ok then return dt end
    end
    local a, b, c = t:match("^(-?%d+)%.%.(<?)(-?%d*)$")
    if a then return {t="range", from=math.tointeger(tonumber(a)), to=c ~= "" and math.tointeger(tonumber(c)) or nil, excl=b == "<"} end
    local a2, nx, b2, c2 = t:match("^(-?%d+)%.%.(-?%d+)%.%.(<?)(-?%d*)$")
    if a2 then return {t="range", from=math.tointeger(tonumber(a2)), step=math.tointeger(tonumber(nx)), to=c2 ~= "" and math.tointeger(tonumber(c2)) or nil, excl=b2 == "<"} end
    return t
  end
  function value()
    ws()
    local c = s:sub(i, i)
    if c == "[" then
      i = i + 1 ws()
      if s:sub(i, i) == "[" then
        -- maybe table
        local save = i
        i = i + 1 local hdr = {} ws()
        local ok = true
        -- a header holds names only; anything else (a nested list) makes it a list
        while s:sub(i, i) ~= "]" do
          ws()
          local ch = s:sub(i, i)
          if ch ~= '"' and ch ~= "'" and not s:find("^[^%s,:%[%]{};]", i) then ok = false break end
          local k = (ch == '"' or ch == "'") and qstr() or bare()
          hdr[#hdr + 1] = k ws() if s:sub(i, i) == "," then i = i + 1 end ws()
          if i > n then bad() end
        end
        if ok then i = i + 1 ws() end
        if ok and s:sub(i, i) == ";" then
          local seen = {} for _, k in ipairs(hdr) do if seen[k] then bad("column defined twice: "..k) end seen[k] = true end
          i = i + 1 local l = list() ws()
          while s:sub(i, i) ~= "]" do
            if s:sub(i, i) ~= "[" then bad() end
            i = i + 1 local r = rec() local j = 0
            ws()
            while s:sub(i, i) ~= "]" do j = j + 1 rset(r, hdr[j] or bad("too many cells"), value()) ws() if s:sub(i, i) == "," then i = i + 1 end ws() end
            if j < #hdr then bad("missing columns") end
            i = i + 1 l[#l + 1] = r ws() if s:sub(i, i) == "," then i = i + 1 end ws()
          end
          if #l == 0 then bad("a table needs a row") end
          i = i + 1 return l
        end
        i = save
      end
      local l = list()
      ws()
      while s:sub(i, i) ~= "]" do
        if i > n then bad() end
        l[#l + 1] = value() ws() if s:sub(i, i) == "," then i = i + 1 end ws()
      end
      i = i + 1 return l
    elseif c == "{" then
      i = i + 1 local r = rec() ws()
      while s:sub(i, i) ~= "}" do
        if i > n then bad() end
        local k = (s:sub(i, i) == '"' or s:sub(i, i) == "'") and qstr() or bare()
        ws() if s:sub(i, i) ~= ":" then bad("expected :") end i = i + 1
        if r.v[k] ~= nil then bad("column defined twice: "..k) end
        rset(r, k, value()) ws() if s:sub(i, i) == "," then i = i + 1 end ws()
      end
      i = i + 1 return r
    elseif c == '"' or c == "'" then return qstr()
    elseif s:find("^0[xob]%[", i) then
      -- binary: digits (blanks and commas between), padded with zeros on the left to whole bytes
      local radix, per = ({x=16, o=8, b=2})[s:sub(i + 1, i + 1)], ({x=2, o=3, b=8})[s:sub(i + 1, i + 1)]
      local e = s:find("]", i, true) if not e then bad() end
      local d = s:sub(i + 3, e - 1):gsub("[%s,]", "")
      if d ~= "" and not d:find(({[2]="^[01]+$", [8]="^[0-7]+$", [16]="^%x+$"})[radix]) then bad("invalid binary literal") end
      d = ("0"):rep((per - #d % per) % per)..d
      local o = {}
      for k = 1, #d, per do local v = tonumber(d:sub(k, k + per - 1), radix) if v > 255 then bad("invalid binary literal") end o[#o + 1] = string.char(v) end
      i = e + 1
      return N.bin(concat(o))
    else
      local t = s:match("^%d%d%d%d%-%d%d%-%d%d[Tt]%d%d:%d%d:%d%d[^%s,%[%]{}]*", i)
      if t then i = i + #t return scalar(t) end
      return scalar(bare()) end
  end
  ws()
  if i > n then return NULL end
  local q0 = s:sub(i, i)
  local v = value() ws()
  if i <= n then bad("trailing characters") end
  -- a bare word is a string inside a list or record only
  if type(v) == "string" and q0 ~= '"' and q0 ~= "'" then bad("bare word") end
  return v
end
N.fromnuon = fromnuon
def("from toml", {ins="value", out="value"}, function(S, inp)
  local s = val(inp) if type(s) ~= "string" then throw("from toml: expected a string, got "..N.typeof(s)) end
  return R.need("toml").parse(s, S)
end)
def("to toml", {ins="value", out="value"}, function(S, inp) return R.need("toml").write(val(inp)) end)
def("from yaml", {ins="value", out="value"}, function(S, inp)
  local s = val(inp) if type(s) ~= "string" then throw("from yaml: expected a string, got "..N.typeof(s)) end
  return R.need("yaml").parse(s)
end)
def("to yaml", {ins="any", out="value"}, function(S, inp) return R.need("yaml").write(val(inp)) end)
def("from nuon", {ins="value", out="value"}, function(S, inp)
  local s = val(inp) if type(s) ~= "string" then throw("from nuon: expected a string") end return fromnuon(s)
end)
def("to json", {ins="any", flags={raw={short="r"}, indent={short="i", val="any"}, tabs={short="t", val="any"}}, out="value"}, function(S, inp, a, f)
  if f.tabs then throw("unsupported: to json --tabs") end
  local indent
  if not N.isnull(f.indent) then indent = needpos(needint(f.indent)) end
  return N.to_json(val(inp), f.raw, indent)
end)
def("to nuon", {ins="any", flags={raw={short="r"}, indent={short="i", val="any"}, tabs={short="t", val="any"}}, out="value"}, function(S, inp, a, f)
  if f.indent or f.tabs then throw("unsupported: to nuon --indent/--tabs") end
  local v = val(inp)
  if type(v) == "string" then return '"'..v:gsub('[\\"]', "\\%0"):gsub("\0", "\\0")..'"' end
  return f.raw and N.to_nuon_raw(v) or N.to_nuon(v)
end)
def("to text", {ins="any", out="value"}, function(S, inp)
  if type(inp) == "table" and inp.t == "range" then
    inp = inp.to == nil and N.stream(N.iter(inp)) or N.collect(inp)
  end
  if isstream(inp) then
    return N.bstream(N.map(inp, function(x) return (isrec(x) and N.to_nuon(x) or N.to_str(x)).."\n" end))
  end
  local v = val(inp)
  local function item(x)
    if isrec(x) then local o = {} for i, k in ipairs(x.k) do o[i] = k..": "..N.to_str(x.v[k]) end return concat(o, ", ") end
    return N.to_str(x)
  end
  if islist(v) then local o = {} for i = 1, #v do o[i] = item(v[i]) end return concat(o, "\n").."\n" end
  if isrec(v) then local o = {} for i, k in ipairs(v.k) do o[i] = k..": "..N.to_str(v.v[k]) end return concat(o, "\n").."\n" end
  return N.to_str(v)
end)

-- files / paths --------------------------------------------------------------------------------------------------------------
local MAXREAD = 1 << 26
local function openerror(path, e)
  if e == true then throw("denied by policy: "..path) end
  if tostring(e):find("Permission denied", 1, true) then fail("nu::shell::io::permission_denied", "I/O error", "Permission denied", "The error occurred at '"..path.."'") end
  if tostring(e):find("Is a directory", 1, true) then fail("nu::shell::io::is_a_directory", "I/O error", "Is a directory", "The error occurred at '"..path.."'") end
  fail("nu::shell::io::file_not_found", "File not found", "File not found", "'"..path.."' does not exist")
end
-- sniff(first bytes) -> true: the file is not read on; readfile returns nil
local function readfile(path, sniff)
  local fd, e = R.open(R.cur, path, "r")
  if not fd then openerror(path, e) end
  local st = require("dfs").fstat(fd)
  local t, n, cap = {}, 0, vp.untrusted()
  while true do
    local d, re = vp.read(fd)
    if not d then vp.close(fd) fail("nu::shell::io::io_error", "I/O error", tostring(re), "Reading '"..path.."' failed") end
    if d == "" then break end
    if sniff and #t == 0 and sniff(d) then vp.close(fd) return nil, st end
    n = n + #d
    if cap and n > MAXREAD then vp.close(fd) throw("open: " .. path .. " is larger than " .. MAXREAD .. " bytes (the cap of a value read when untrusted)") end
    t[#t + 1] = d
  end
  vp.close(fd) return concat(t), st
end
local function ext_of(p) return (p:match("%.([%w]+)$") or ""):lower() end
local OPENNOT = {xml="xml", ods="ods", xlsx="xlsx", ssv="ssv", md="md", kdl="kdl", msgpack="msgpack", msgpackz="msgpackz", url="url"}
-- Simple dotenv text. Refuse quoting, escapes and interpolation rather than guessing their values.
local function dotenv(s)
  if not utf8.len(s) then throw("open: expected UTF-8 dotenv text. Use open --raw for binary data.") end
  local r = rec()
  for line in (s.."\n"):gmatch("([^\n]*)\n") do
    if not line:match("^%s*$") and not line:match("^%s*#") then
      local k, v = line:match("^%s*([%a_][%w_]*)%s*=%s*(.-)%s*$")
      if not k or v:find([=[["'\$#]]=]) then
        throw("unsupported: open of dotenv syntax beyond simple KEY=value lines. Use open --raw.")
      end
      rset(r, k, v)
    end
  end
  return r
end
local function openfile(S, p, f)
  -- a SQLite database (by its first bytes, whatever its name): the database value (rt/vsrc.lua)
  local s, st = readfile(p, not f.raw and N.issqlite)
  local files = N.inputfile(S, p, st)
  local e = ext_of(p)
  local name = p:match("[^/]+$") or p
  if name:match("^%.env%.") or e == "env" then e = "dotenv" end
  local converter = f["\0from"] and f["\0from"][e]
  if s and not f.raw and not converter and (e == "json" or e == "toml" or e == "yaml" or e == "yml") then
    local v
    if e == "json" then v = fromjson(s)
    elseif e == "toml" then v = R.need("toml").parse(s, S)
    else v = R.need("yaml").parse(s) end
    if files then files.decoded = isrec(v) and "rec" or e == "json" and islist(v) and "list" end
    return v
  end
  if s == nil then return N.opendb(S, p) end
  if not f.raw then
    if converter then return N.calluser(S, converter, utf8.len(s) and s or N.bin(s), {}, {}) end
    if e == "dotenv" then return dotenv(s) end
    if e == "csv" or e == "tsv" then return C["from "..e].fn(S, s, {}, {})
    elseif e == "nuon" then return fromnuon(s)
    -- nu parses these by their extension (from ssv, from md, …), which this nu lacks: refused, not text in their place
    -- (an .ini file nu has no reader for: its text)
    elseif OPENNOT[e] then throw("unsupported: open of ."..e.." files (nu parses them with from "..OPENNOT[e].."); open --raw reads the text") end
  end
  -- the whole file is read: a string or bytes result is complete, so a rewrite of it is safe
  if files then files.decoded = "text" end
  if s:find("[%z\128-\255]") and not utf8.len(s) then return N.bin(s) end
  local b = N.bstr(s) b.rawfile = true return b
end
def("open", {ins="manual", rest="glob", flags={raw={short="r"}}, out="value"}, function(S, inp, a, f)
  if #a == 0 then a = {val(N.input(S, inp))} end
  local paths = {}
  for _, p in ipairs(a) do
    if type(p) == "table" and p.t == "glob" then
      local pat = p.p
      if pat:sub(1, 2) == "~/" then pat = (S.vars.HOME and S.vars.HOME.v or vp.homedir() or "~")..pat:sub(2) end
      local hits = C.glob.fn(S, NULL, {pat}, {})
      if #hits == 0 then fail("nu::shell::io::file_not_found", "File not found", pat) end
      table.sort(hits)
      for _, path in ipairs(hits) do paths[#paths+1] = path end
    elseif type(p) == "string" then paths[#paths+1] = p
    else badinput(p, "string path") end
  end
  if #paths == 0 then badinput(NULL, "string path") end
  if #paths == 1 then return openfile(S, paths[1], f) end
  -- Check every path before yielding the first row. Keep reading and decoding lazy.
  for _, path in ipairs(paths) do
    if R.eventmode("look") ~= "allow" then
      local real = vp.lexreal(path)
      if real == false or R.fileask(S, {kind="look", op="stat", path=path, real=real}) then throw("denied by policy: "..path) end
    end
    local st, err = vp.stat(path)
    if not st then openerror(path, err) end
    if st.type == "d" then openerror(path, "Is a directory") end
    if not vp.access(path, "r") then openerror(path, "Permission denied") end
    N.inputfile(S, path, st)
  end
  local i, nx, close = 0
  return N.stream(function()
    while true do
      if nx then
        local row = nx()
        if row ~= nil then return row end
        if close then close() end
        nx, close = nil, nil
      end
      i = i + 1
      if not paths[i] then return nil end
      local v = openfile(S, paths[i], f)
      nx, close = N.iter(v)
    end
  end, function() if close then close() end end)
end)
def("save", {ins="any", pos={"any"}, flags={force={short="f"}, append={short="a"}, raw={short="r"}}, out="none"}, function(S, inp, a, f)
  local p = N.to_str(a[1])
  local v = inp
  local text
  if type(v) == "table" and v.t == "bytes" then text = N.bytes_all(v)
  else
    v = val(v)
    if type(v) == "string" then text = v elseif type(v) == "table" and v.t == "bin" then text = v.s
    else
      local e = ext_of(p)
      if f.raw then text = N.to_str(v)
      elseif e == "json" then text = N.to_json(v, false)
      elseif e == "nuon" then text = N.to_nuon(v)
      elseif e == "csv" then text = tocsv(v, ",") elseif e == "tsv" then text = tocsv(v, "\t")
      elseif e == "yaml" or e == "yml" then text = R.need("yaml").write(v)
      elseif e == "toml" then text = R.need("toml").write(v)
      elseif e == "txt" or e == "" or e == "md" then if islist(v) or isrec(v) then throw("unsupported: save of structured data to ."..e) end text = N.to_str(v)
      else throw("unsupported: save as ."..e) end
    end
  end
  if not f.append and not f.force and vp.stat(p) then N.fail("nu::shell::error", "Destination file already exists", "Destination file '"..p.."' already exists", "you can use -f, --force to force overwriting the destination") end
  -- save is a library file writer: untrusted, its bytes count against R.limits.write. They are checked
  -- before the file is opened (and truncated) and charged once it is open, so a denied or failed open costs nothing;
  -- a redirection (o> f) is a command's output and stays outside the budget
  local charge
  if vp.untrusted() and #text > 0 then
    local dfs, lim = require("dfs"), R.writelimit()
    local function over(used) throw("save: " .. #text .. " bytes would pass the library write budget of " .. lim .. " bytes (" .. used .. " written so far; R.limits.write in the policy)") end
    local _, used = dfs.budget(0, lim)
    if lim >= 0 and used + #text > lim then over(used) end
    charge = function() local ok, u = dfs.budget(#text, lim) if not ok then over(u) end end
  end
  local parent = p:match("^(.+)/[^/]+$")
  if f.force and parent and not vp.stat(parent) then N.call(S, C.mkdir, NULL, {parent}, {}) end
  N.redir_write(S, p, text, f.append, charge, inp)
  return NULL
end)
-- ls, ps and the SQLite commands: rt/vsrc.lua
local function pathcmd(name, fn, o)
  o = o or {}
  def("path "..name, {ins="stream", pos=o.pos, flags=o.flags, out="value"}, function(S, inp, a, f)
    return mapover(inp, function(x) if type(x) ~= "string" then throw("path "..name..": expected a string, got "..N.typeof(x)) end return fn(S, x, a, f) end)
  end)
end
-- a path's components as Rust's Path::components: root, then the names; empty and "." components are dropped
-- except a leading "." of a relative path. Each is {name, last byte in p}
local function pcomps(p)
  local root, o = p:sub(1, 1) == "/", {}
  for s, c, e in p:gmatch("()([^/]+)()") do
    if c ~= "." or (#o == 0 and not root and s == 1) then o[#o + 1] = {c, e - 1} end
  end
  return root, o
end
-- Rust's Path::parent (nil for "/" and ""), the text of p up to the component before the last
local function parent(p)
  local root, o = pcomps(p)
  if #o == 0 then return nil end
  if #o == 1 then return root and "/" or "" end
  return p:sub(1, o[#o - 1][2])
end
-- Rust's Path::file_name: the last component unless it is ".." or "."
local function filename(p)
  local _, o = pcomps(p)
  local c = o[#o] and o[#o][1]
  if c == nil or c == ".." or c == "." then return nil end
  return c
end
local function pjoin(a, b) if a == "" or b:sub(1, 1) == "/" then return b elseif a:sub(-1) == "/" then return a..b end return a.."/"..b end
pathcmd("basename", function(S, p, a, f)
  if f.replace then return pjoin(parent(p) or p, N.to_str(f.replace)) end
  return filename(p) or "" end, {flags={replace={short="r", val="any"}}})
pathcmd("dirname", function(S, p, a, f)
  local n = f["num-levels"] or 1
  local d, tail = p, {}
  for _ = 1, needint(n, "path dirname") do
    local up = parent(d)
    if not up then break end
    local b = filename(d) if b then table.insert(tail, 1, b) end
    d = up
  end
  if f.replace then d = N.to_str(f.replace) for _, b in ipairs(tail) do d = pjoin(d, b) end end
  return d end, {flags={replace={short="r", val="any"}, ["num-levels"]={short="n", val="any"}}})
-- Rust's Path::strip_prefix by components ("." and repeated slashes dropped, ... as ../..); an absolute path against a relative
-- one, either way, cannot be expressed
pathcmd("relative-to", function(S, p, a)
  local function comps(x)
    local root, cs = pcomps(x)
    local o = {}
    for _, c in ipairs(cs) do
      if c[1]:match("^%.%.%.+$") then for _ = 2, #c[1] do o[#o + 1] = ".." end elseif c[1] ~= "." then o[#o + 1] = c[1] end
    end
    return root, o
  end
  local broot, b = comps(N.to_str(a[1]))
  local qroot, q = comps(p)
  if broot ~= qroot then throw("Cannot express the input path relative to the argument path.") end
  for i = 1, #b do if q[i] ~= b[i] then throw("The argument path is not a parent of the input path.") end end
  return concat(q, "/", #b + 1)
end, {pos={"any"}})
pathcmd("exists", function(S, p) return vp.access(p, "f") end)
local FTYPE = {f="file", d="dir", l="symlink", p="pipe", c="char device", b="block device", s="socket"}
pathcmd("type", function(S, p) if p == "" then return NULL end local s = vp.stat(p, true) if not s then return NULL end return FTYPE[s.type] or "unknown" end)
-- absolute, with ~ expanded; then the real path (symlinks resolved) when it exists, else "." and ".." taken away by
-- text, a trailing slash kept (nu's fallback) unless the last component is "."; -n: always by text. A component of
-- n > 2 dots is nu's n-1 levels up (... is ../..). -s: a path that does not exist is an error
pathcmd("expand", function(S, p, a, f)
  if p == "~" or p:sub(1, 2) == "~/" then local h = S.vars.HOME and S.vars.HOME.v or vp.homedir() or "" p = h..p:sub(2) end
  if p:sub(1, 1) ~= "/" then p = (S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd()).."/"..p end
  local o, last, up = {}, nil, {}
  for c in p:gmatch("[^/]+") do
    last = c
    if c:match("^%.%.%.+$") then for _ = 2, #c do o[#o] = nil up[#up + 1] = ".." end
    elseif c == ".." then o[#o] = nil up[#up + 1] = ".." else up[#up + 1] = c if c ~= "." then o[#o + 1] = c end end
  end
  local r = "/"..concat(o, "/")
  local full = "/"..concat(up, "/")..(p:sub(-1) == "/" and #up > 0 and "/" or "")
  if f.strict and type(vp.realpath(full)) ~= "string" then
    fail("nu::shell::error", "Could not expand path", "could not be expanded (path might not exist, non-final component is not a directory, or other cause)") end
  if not f["no-symlink"] then local rp = vp.realpath(full) if type(rp) == "string" then return rp end end
  if r ~= "/" and p:sub(-1) == "/" and last ~= "." then r = r.."/" end
  return r end, {flags={["no-symlink"]={short="n"}, strict={short="s"}}})
-- -e EXT: the extension is EXT when the name ends in .EXT (".bashrc" -e bashrc is all extension), else none
pathcmd("parse", function(S, p, a, f)
  local r = rec()
  local parent = parent(p) or ""
  local file = filename(p) or ""
  local stem, ext
  if f.extension ~= nil then
    local e = N.to_str(f.extension)
    if e ~= "" and #file > #e and file:sub(-#e - 1) == "."..e then stem, ext = file:sub(1, -#e - 2), e else stem, ext = file, "" end
  else
    stem, ext = file:match("^(.*)%.([^.]*)$")
    if not stem or stem == "" then stem, ext = file, "" end
  end
  rset(r, "parent", parent) rset(r, "stem", stem) rset(r, "extension", ext) return r end, {flags={extension={short="e", val="any"}}})
def("path join", {ins="any", rest="any", out="value"}, function(S, inp, a)
  local v = val(inp)
  local parts = {}
  -- a table (rows from `path parse`): each row joined
  if islist(v) and #v > 0 and isrec(v[1]) then checkrows(v) local o = list() for i = 1, #v do o[i] = C["path join"].fn(S, v[i], a) end return o end
  -- a record from `path parse`
  if isrec(v) then
    -- only parse's fields (prefix is Windows'); a parent alone is joined with no name, so no trailing slash
    for _, k in ipairs(v.k) do
      if k ~= "parent" and k ~= "stem" and k ~= "extension" then fail("nu::shell::unsupported_input", "Unsupported input", "unsupported key `"..k.."`") end
    end
    local file = N.to_str(v.v.stem or "")
    if v.v.extension and v.v.extension ~= "" then file = file.."."..N.to_str(v.v.extension) end
    local par = v.v.parent and N.to_str(v.v.parent) or ""
    v = par ~= "" and (file ~= "" and list({par, file}) or par) or file
  end
  if islist(v) then
    for i, part in ipairs(v) do
      if type(part) ~= "string" then badinput(part, "list<string> or table") end
      parts[i] = part
    end
  else parts[1] = N.to_str(v) end
  for i = 1, #a do parts[#parts + 1] = N.to_str(a[i]) end
  -- Rust's PathBuf::push: an absolute part replaces, an empty base takes the part as it is, else one separator between
  local r = parts[1] or ""
  for i = 2, #parts do
    local p = parts[i]
    if p:sub(1, 1) == "/" or r == "" then r = p elseif r:sub(-1) == "/" then r = r..p else r = r.."/"..p end
  end
  return r
end)
def("path split", {ins="stream", out="list"}, function(S, inp)
  local function one(p)
    if type(p) ~= "string" then throw("path split: expected a string, got "..N.typeof(p)) end
    local root, cs = pcomps(p) local o = list()
    if root then o[1] = "/" end
    for _, c in ipairs(cs) do o[#o + 1] = c[1] end return o
  end
  return mapover(inp, one)
end)

-- misc ------------------------------------------------------------------------------------------------------------------------
-- datetimes ------------------------------------------------------------------------------------------------------------------
-- offset (seconds east) of a zone at time t: the script's TZ for "local", else a zone name or a fixed "+hh:mm"
function zoneoff(S, t, zone)
  local fixed = zone and zone:match("^[+-]%d%d:?%d%d$")
  if fixed then local sg, h, m = zone:match("^([+-])(%d%d):?(%d%d)$") return (sg == "-" and -1 or 1) * (tonumber(h) * 3600 + tonumber(m) * 60) end
  if zone == "UTC" or zone == "utc" or zone == "Z" then return 0 end
  if zone == nil or zone == "local" then zone = S.vars.TZ and S.vars.TZ.x and S.vars.TZ.v or nil end
  local z = vp.strftime("%z", math.floor(t), zone)
  local sg, h, m = (z or ""):match("^([+-])(%d%d)(%d%d)$")
  if not sg then return 0 end
  return (sg == "-" and -1 or 1) * (tonumber(h) * 3600 + tonumber(m) * 60)
end
-- days since the epoch of a civil date (proleptic Gregorian)
local function days(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = y // 400
  local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  return era * 146097 + yoe * 365 + yoe // 4 - yoe // 100 + doy - 719468
end
-- wall-clock fields in a zone (nil: local) -> date
local function mkdate(S, y, mo, d, h, mi, sec, zone, ns)
  local wall = days(y, mo, d) * 86400 + h * 3600 + mi * 60 + sec
  if zone then local off = zoneoff(S, wall, zone) return N.mkdate(wall - off, ns, off) end
  -- Try the previous offset first. This selects the earlier instant in a fold.
  -- In a gap neither offset fits, so advance by the size of the gap.
  local before = zoneoff(S, wall - 86400)
  local t = wall - before
  local off = zoneoff(S, t)
  if off ~= before and zoneoff(S, wall - off) == off then t = wall - off end
  return N.mkdate(t, ns, off)
end
-- a fraction of a second ("123" of ".123") as nanoseconds; digits past the ninth are dropped
local function fracns(f)
  f = f:gsub("^%.", "")
  if f == "" then return 0 end
  return math.tointeger(tonumber((f.."00000000"):sub(1, 9)))
end
local MON = {jan=1, feb=2, mar=3, apr=4, may=5, jun=6, jul=7, aug=8, sep=9, oct=10, nov=11, dec=12}
-- a real calendar date and wall time (nu refuses 2023-02-29, month 13, hour 25: no normalising); maxsec 60 lets a
-- leap second through (a format's %S), 59 does not (ISO and RFC 2822 texts)
local function realdate(y, mo, d, h, mi, sec, maxsec)
  if not (mo and mo >= 1 and mo <= 12 and d and d >= 1) then return false end
  local dim = ({31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31})[mo]
  if mo == 2 and y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0) then dim = 29 end
  return d <= dim and (h or 0) >= 0 and (h or 0) <= 23 and (mi or 0) >= 0 and (mi or 0) <= 59 and (sec or 0) >= 0 and (sec or 0) <= (maxsec or 60) end
-- a fixed offset +hh:mm or +hhmm with hours below 24 and minutes below 60
local function fixedoff(z)
  local h, m = z:match("^[+-](%d%d):?(%d%d)$")
  return h ~= nil and tonumber(h) < 24 and tonumber(m) < 60
end
-- a zone nu knows: an offset, UTC, local, or a tzdata name (not Z, not tzdata's posix/ and right/ copies)
local function knownzone(z)
  if z:match("^[+-]%d%d:?%d%d$") then return fixedoff(z) end
  local lz = z:lower() if lz == "utc" or lz == "local" then return true end
  local h = z:match("^[%w_+%-][%w_+%-/]*$") and not z:find("..", 1, true) and not z:match("^posix/") and not z:match("^right/")
    and io.open("/usr/share/zoneinfo/"..z)
  if h then h:close() return true end return false end
-- deflt: the zone of a date without an offset (nil: the local zone; a literal in nu source is UTC)
local function parsedate(S, str, deflt)
  local s = str:match("^%s*(.-)%s*$")
  local y, mo, d, rest = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)(.*)$")
  if y then
    y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
    local h0, mi0, s0 = rest:match("^[Tt ](%d%d):(%d%d):?(%d*)")
    if not realdate(y, mo, d, tonumber(h0), tonumber(mi0), tonumber(s0), 59) then y = nil end
  end
  if y then
    if rest == "" then return mkdate(S, y, mo, d, 0, 0, 0, deflt) end
    local h, mi, sec, frac, zone = rest:match("^[Tt ](%d%d):(%d%d):?(%d*)(%.?%d*)%s*(.-)$")
    if h then
      sec = math.tointeger(tonumber(sec ~= "" and sec or "0"))
      local ns = fracns(frac)
      if zone == "" then return mkdate(S, y, mo, d, tonumber(h), tonumber(mi), sec, deflt, ns) end
      if zone == "Z" or zone == "z" or zone == "UTC" or fixedoff(zone) then return mkdate(S, y, mo, d, tonumber(h), tonumber(mi), sec, zone, ns) end
    end
  end
  -- RFC 2822: Tue, 2 Jan 2024 00:00:00 +0100
  local dd, mon, yy, h, mi, sec, zone = s:match("^%a+, (%d%d?) (%a%a%a) (%d%d%d%d) (%d%d):(%d%d):(%d%d) ([+-]%d%d%d%d)$")
  if dd and MON[mon:lower()] and fixedoff(zone) then
    local v = {tonumber(yy), MON[mon:lower()], tonumber(dd), tonumber(h), tonumber(mi), tonumber(sec)}
    if realdate(v[1], v[2], v[3], v[4], v[5], v[6], 59) then return mkdate(S, v[1], v[2], v[3], v[4], v[5], v[6], zone) end
  end
  fail("nu::shell::datetime_parse_error", "Unable to parse datetime: ["..str.."].", "datetime parsing failed")
end
N.parsedate = function(str, S) return parsedate(S, str, "UTC") end
-- the last second chrono holds (the end of year 262142)
local MAXSECS = days(262142, 12, 31) * 86400 + 86399
local function fmterr(fmt, why)
  fail("nu::shell::cant_convert", "Can't convert to could not parse as datetime using format '"..fmt.."'.", "can't convert "..why.." to could not parse as datetime using format '"..fmt.."'")
end
-- a string read with a strftime-style format (the common conversions). As chrono: a full date (a year, a month, a day)
-- with an hour and minute, or the date alone (at midnight, an hour without minutes dropped), or the time alone (today)
local function strpdate(S, str, ofmt, zone0)
  local fmt = ofmt
  local function badfmt(why) fmterr(ofmt, why) end
  if fmt == "%s" then
    local n = str:match("^%s*(%d+)$") n = n and math.tointeger(tonumber(n))
    if not n or n > MAXSECS then badfmt("input is out of range") end
    return N.mkdate(n, 0, 0)
  end
  -- %+: RFC 3339 with chrono's leniency (a blank for the T, an optional fraction)
  local rfc = fmt == "%+"
  if rfc then fmt = "%Y-%m-%dT%H:%M:%S%.f%:z" end
  fmt = fmt:gsub("%%r", "%%I:%%M:%%S %%p")
  local F = {Y="(%d%d%d%d)", m="(%d%d?)", d="(%d%d?)", e="%s*(%d%d?)", H="(%d%d?)", I="(%d%d?)", M="(%d%d)", S="(%d%d)", y="(%d%d)",
    b="(%a%a%a)", B="(%a+)", p="(%a%a)", z="([+-]%d%d:?%d%d)", T="(%d%d):(%d%d):(%d%d)", F="(%d%d%d%d)%-(%d%d)%-(%d%d)"}
  local keys, pat = {}, {"^"}
  local i = 1
  while i <= #fmt do
    local c = fmt:sub(i, i)
    if fmt:sub(i, i + 2) == "%.f" then pat[#pat + 1] = "(%.?%d*)" keys[#keys + 1] = "f" i = i + 3
    elseif fmt:sub(i, i + 2) == "%:z" then pat[#pat + 1] = "([Zz]?[+-]?%d?%d?:?%d?%d?)" keys[#keys + 1] = "Z" i = i + 3
    elseif c == "%" then
      local k = fmt:sub(i + 1, i + 1)
      if k == "%" then pat[#pat + 1] = "%%"
      elseif k == "T" then pat[#pat + 1] = F.T keys[#keys + 1] = "H" keys[#keys + 1] = "M" keys[#keys + 1] = "S"
      elseif k == "F" then pat[#pat + 1] = F.F keys[#keys + 1] = "Y" keys[#keys + 1] = "m" keys[#keys + 1] = "d"
      elseif F[k] then pat[#pat + 1] = F[k] keys[#keys + 1] = k
      else throw("unsupported: into datetime format %"..k) end
      i = i + 2
    elseif rfc and c == "T" then pat[#pat + 1] = "[Tt ]" i = i + 1
    else pat[#pat + 1] = c:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0") i = i + 1 end
  end
  local caps = {str:match(table.concat(pat).."$")}
  if #caps == 0 then badfmt("input contains invalid characters") end
  local v, has = {Y=1970, m=1, d=1, H=0, M=0, S=0}, {}
  local zone, ns, pm
  for j, k in ipairs(keys) do
    local x = caps[j]
    has[k] = true
    if k == "y" then local n = tonumber(x) v.Y = n < 70 and 2000 + n or 1900 + n
    elseif k == "b" or k == "B" then v.m = MON[x:sub(1, 3):lower()] or badfmt("input contains invalid characters")
    elseif k == "e" then v.d = tonumber(x)
    elseif k == "z" then zone = x if not fixedoff(x) then badfmt("input is out of range") end
    elseif k == "Z" then
      if x == "Z" or x == "z" then zone = "UTC" elseif x:match("^[+-]%d%d:%d%d$") and fixedoff(x) then zone = x else badfmt("input contains invalid characters") end
    elseif k == "f" then if x ~= "" and not x:match("^%.%d+$") then badfmt("input contains invalid characters") end ns = fracns(x)
    elseif k == "p" then local l = x:lower() if l ~= "am" and l ~= "pm" then badfmt("input contains invalid characters") end pm = l == "pm"
    elseif k == "I" then v.I = tonumber(x)
    else v[k] = tonumber(x) end
  end
  if has.I then
    if not has.p or v.I < 1 or v.I > 12 then badfmt("input is out of range") end
    v.H = v.I % 12 + (pm and 12 or 0) has.H = true
  end
  local hasdate = (has.Y or has.y) and (has.m or has.b or has.B) and (has.d or has.e)
  local hastime = has.H and has.M
  if not hasdate and not hastime then badfmt("input is not enough") end
  local z = zone or zone0 or "local"
  if not hastime then v.H, v.M, v.S = 0, 0, 0
  elseif not hasdate then
    local now = vp.wall()
    now = math.tointeger(now) or math.floor(now)
    local t = os.date("!*t", now + zoneoff(S, now, z ~= "local" and z or nil))
    v.Y, v.m, v.d = t.year, t.month, t.day
  end
  if not realdate(v.Y, v.m, v.d, v.H, v.M, v.S) then badfmt("input is out of range") end
  if z == "local" then return mkdate(S, v.Y, v.m, v.d, v.H, v.M, v.S, nil, ns) end
  return mkdate(S, v.Y, v.m, v.d, v.H, v.M, v.S, z, ns)
end
local function needdate(x, who) if type(x) ~= "table" or x.t ~= "date" then throw(who..": expected a datetime, got "..N.typeof(x)) end return x end
-- chrono-style format: the offset, epoch and fraction conversions here, the rest through strftime on the wall clock
-- the locale formats behind %x, %X, %r and %c: nu reads LC_ALL, LC_TIME, then LANG and defaults to en_US
local LOCFMT = {
  en_US={x="%m/%d/%Y", X="%I:%M:%S %p", r="%I:%M:%S %p", c="%a %d %b %Y %I:%M:%S %p %Z"},
  POSIX={x="%m/%d/%y", X="%H:%M:%S", r="%I:%M:%S %p", c="%a %b %e %H:%M:%S %Y"},
}
-- "C" is no locale to nu, so it falls back to en_US; other locales have their own names and formats
LOCFMT.C = LOCFMT.en_US
local function timelocale(S)
  local name
  if S then for _, v in ipairs{"LC_ALL", "LC_TIME", "LANG"} do local x = S.vars[v] if x and x.v ~= "" then name = x.v break end end end
  name = (name or "en_US"):match("^[^.@]*")
  return LOCFMT[name] or name
end
-- chrono's conversions (the rest are an error in nu), and those that take a padding flag
local CHRONO, CHRONOPAD = {}, {}
for c in ("YCymbBhdeaAwuUWGgVjDFHkIlPpMSRTZzstnq"):gmatch(".") do CHRONO[c] = true end
for c in ("YCymdeGgVjHkIlMSUWwu"):gmatch(".") do CHRONOPAD[c] = true end
local function fmtdate(d, fmt, S)
  local secs, frac = d.s, d.ns or 0
  local loc
  fmt = fmt:gsub("%%([%%+vxXrcEO])", function(k)
    if k == "%" then return "%%" elseif k == "+" then return "%Y-%m-%dT%H:%M:%S%.f%:z" elseif k == "v" then return "%e-%b-%Y"
    elseif k == "E" or k == "O" then return "%" end
    loc = loc or timelocale(S)
    if type(loc) == "string" then throw("unsupported: format date %"..k.." in the locale "..loc) end
    return loc[k]
  end)
  if fmt:find("%%[%-_0]?[aAbBhpP]") then
    loc = loc or timelocale(S)
    if type(loc) == "string" then throw("unsupported: format date with names in the locale "..loc) end
  end
  local o, i = {}, 1
  while i <= #fmt do
    local c = fmt:sub(i, i)
    if c ~= "%" then o[#o + 1] = c i = i + 1
    else
      local spec = fmt:match("^%%[%-_0]?%a", i) or fmt:match("^%%%.?[369]?f", i) or fmt:match("^%%[369]f", i)
        or fmt:match("^%%:+z", i) or fmt:match("^%%%%", i)
      local k = spec and spec:sub(-1)
      if not spec or (k ~= "f" and k ~= "z" and ((#spec == 3 and not CHRONOPAD[k]) or (#spec == 2 and not CHRONO[k]))) or #spec > 5 then
        throw("Type mismatch.", {{"help", "invalid format: "..(spec or fmt:sub(i, i + 1))}})
      end
      if spec == "%%" then o[#o + 1] = "%%"
      elseif spec == "%z" then o[#o + 1] = N.fmtoff(d.off)
      elseif spec == "%:z" or spec == "%Z" then o[#o + 1] = N.fmtoff(d.off, true)
      elseif spec == "%::z" then o[#o + 1] = N.fmtoff(d.off, true)..":"..string.format("%02d", math.abs(d.off or 0) % 60)
      elseif spec == "%:::z" then o[#o + 1] = N.fmtoff(d.off):sub(1, 3)
      elseif spec == "%q" then o[#o + 1] = tostring((tonumber(os.date("!%m", secs + (d.off or 0))) - 1) // 3 + 1)
      elseif spec == "%s" then o[#o + 1] = tostring(secs)
      elseif spec == "%.f" then o[#o + 1] = N.fracstr(frac)
      elseif k == "f" then
        local n = tonumber(spec:match("(%d)f$") or "9")
        local digits = string.format("%09d", frac):sub(1, n)
        if spec:find(".", 1, true) then o[#o + 1] = "."..digits else o[#o + 1] = digits end
      else o[#o + 1] = spec end
      i = i + #spec
    end
  end
  local r = vp.strftime(table.concat(o), secs + (d.off or 0), "")
  return r
end
N.fmtdatewith = fmtdate
def("date now", {ins="none", out="value"}, function(S)
  local sec, _, us = vp.wall()
  return N.mkdate(math.tointeger(sec) or math.floor(sec), us * 1000, zoneoff(S, sec))
end)
def("format date", {ins="value", pos={"any"}, out="value"}, function(S, inp, a)
  local fmt = a[1] ~= nil and N.to_str(a[1]) or "%a, %-d %b %Y %H:%M:%S %z"
  return mapover(inp, function(x)
    if type(x) == "string" then x = x:find("^%d%d:%d%d:%d%d%.?%d*$") and strpdate(S, x, "%T%.f") or parsedate(S, x) end
    return fmtdate(needdate(x, "format date"), fmt, S)
  end)
end)
def("date to-timezone", {ins="value", pos={"any"}, out="value"}, function(S, inp, a)
  local zone = N.to_str(a[1])
  if not knownzone(zone) then fail("nu::shell::type_mismatch", "Type mismatch.", "Invalid timezone or offset") end
  return mapover(inp, function(x)
    if type(x) == "string" then x = parsedate(S, x) end
    needdate(x, "date to-timezone")
    return N.mkdate(x.s, x.ns, zoneoff(S, x.s, zone))
  end)
end)
def("into datetime", {ins="stream", flags={format={short="f", val="any"}, timezone={short="z", val="any"}}, out="value"}, function(S, inp, a, f)
  -- --timezone: u/utc, l/local or a zone name (tzdata); it places an epoch int in that zone and reads a --format text there
  local zone = f.timezone
  if zone ~= nil then
    local z = needstr(zone) local lz = z:lower()
    if lz == "u" or lz == "utc" then zone = "UTC" elseif lz == "l" or lz == "local" then zone = "local"
    else
      local h = z:match("^[%w_+%-][%w_+%-/]*$") and not z:find("..", 1, true) and io.open("/usr/share/zoneinfo/"..z)
      if not h then fail("nu::shell::type_mismatch", "Type mismatch.", "Invalid timezone or offset") end
      h:close()
    end
  end
  local function epoch(s, ns) return N.mkdate(s, ns, zone and zoneoff(S, s, zone) or 0) end
  return mapconvert(S, inp, function(x)
    if type(x) == "table" and x.t == "date" then return x end
    if mtype(x) == "integer" then return epoch(x // 1000000000, x % 1000000000) end
    if type(x) == "string" and not f.format and x:find("^%d%d:%d%d:%d%d%.?%d*$") then return strpdate(S, x, "%T%.f", zone) end
    if type(x) ~= "string" then throw("Can't convert "..N.typeof(x).." to datetime.") end
    if f.format then return strpdate(S, x, N.to_str(f.format), zone) end
    -- the text of an int is nanoseconds since the epoch, @N is seconds (in UTC, whatever the zone)
    local n = x:match("^[+-]?%d+$") and math.tointeger(tonumber(x))
    if n then return epoch(n // 1000000000, n % 1000000000) end
    n = x:match("^@%-?%d+$") and math.tointeger(tonumber(x:sub(2)))
    if n and math.abs(n) <= 9223372036 then return N.mkdate(n, 0, 0) end
    return parsedate(S, x)
  end)
end)
N.dateint = N.datens
def("into record", {ins="value", out="value"}, function(S, inp)
  local x = val(inp)
  if isrec(x) then return x end
  if type(x) == "table" and x.t == "date" then
    local t = os.date("!*t", x.s + (x.off or 0))
    local ns = x.ns or 0
    local r = rec()
    for _, p in ipairs{{"year", t.year}, {"month", t.month}, {"day", t.day}, {"hour", t.hour}, {"minute", t.min}, {"second", t.sec},
      {"millisecond", ns // 1000000}, {"microsecond", ns // 1000 % 1000}, {"nanosecond", ns % 1000}, {"timezone", N.fmtoff(x.off, true)}} do rset(r, p[1], p[2]) end
    return r
  end
  if type(x) == "table" and x.t == "dur" then local r = durrecord(x.n) rset(r, "sign", x.n < 0 and "-" or "+") return r end
  if islist(x) then
    local r, mode = rec(), nil
    for i = 1, #x do
      local row = x[i]
      if row ~= NULL then
        local kind = isrec(row) and "record" or islist(row) and "pair" or nil
        if not kind or mode and mode ~= kind then
          fail("nu::shell::type_mismatch", "Type mismatch.", "expected "..(mode == "record" and "record" or mode == "pair" and "list with two elements" or "record or list with two elements")..", found "..N.describe(row).." (while building record from list)")
        end
        mode = kind
        if kind == "record" then
          for _, k in ipairs(row.k) do rset(r, k, row.v[k]) end
        else
          if #row ~= 2 then fail("nu::shell::incorrect_value", "Incorrect value.", "expected inner list with two elements, but found "..#row.." element(s)") end
          rset(r, N.coerce_string(row[1]), row[2])
        end
      end
    end
    return r
  end
  throw("unsupported: into record of "..N.typeof(x))
end)
def("par-each", {ins="list", pos={"closure"}, flags={threads={short="t", val="any"}, ["keep-order"]={short="k"}}, out="list"}, function(S, inp, a, f)
  local cl = needclosure(a[1], "par-each")
  return N.par_each(S, N.collect(val(inp)), cl, f)
end)
-- char's names (nu 0.117's char -l): name, code points, aliases; char -l shows a control character as ""
local CHARS = {
  {"nul", {0}, "null_byte zero_byte"}, {"newline", {10}, "enter nl line_feed lf"}, {"carriage_return", {13}, "cr"},
  {"crlf", {13, 10}, ""}, {"tab", {9}, ""}, {"sp", {32}, "space"}, {"pipe", {0x7c}, ""},
  {"left_brace", {0x7b}, "lbrace"}, {"right_brace", {0x7d}, "rbrace"}, {"left_paren", {0x28}, "lp lparen"},
  {"right_paren", {0x29}, "rparen rp"}, {"left_bracket", {0x5b}, "lbracket"}, {"right_bracket", {0x5d}, "rbracket"},
  {"single_quote", {0x27}, "squote sq"}, {"double_quote", {0x22}, "dquote dq"}, {"forward_slash", {0x2f}, "slash fslash"},
  {"back_slash", {0x5c}, "bslash"}, {"path_sep", {0x2f}, "psep separator"}, {"eol", {10}, "lsep line_sep"},
  {"esep", {0x3a}, "env_sep"}, {"tilde", {0x7e}, "twiddle squiggly home"}, {"hash", {0x23}, "hashtag pound_sign sharp root"},
  {"nf_branch", {0xe0a0}, ""}, {"nf_segment", {0xe0b0}, "nf_left_segment"}, {"nf_left_segment_thin", {0xe0b1}, ""},
  {"nf_right_segment", {0xe0b2}, ""}, {"nf_right_segment_thin", {0xe0b3}, ""}, {"nf_git", {0xf1d3}, ""},
  {"nf_git_branch", {0xe709, 0xe0a0}, ""}, {"nf_folder1", {0xf07c}, ""}, {"nf_folder2", {0xf115}, ""},
  {"nf_house1", {0xf015}, ""}, {"nf_house2", {0xf7db}, ""}, {"identical_to", {0x2261}, "hamburger"},
  {"not_identical_to", {0x2262}, "branch_untracked"}, {"strictly_equivalent_to", {0x2263}, "branch_identical"},
  {"upwards_arrow", {0x2191}, "branch_ahead"}, {"downwards_arrow", {0x2193}, "branch_behind"},
  {"up_down_arrow", {0x2195}, "branch_ahead_behind"}, {"black_right_pointing_triangle", {0x25b6}, "prompt"},
  {"vector_or_cross_product", {0x2a2f}, "failed"}, {"high_voltage_sign", {0x26a1}, "elevated"},
  {"sun", {0x2600, 0xfe0f}, "sunny sunrise"}, {"moon", {0x1f31b}, ""}, {"cloudy", {0x2601, 0xfe0f}, "cloud clouds"},
  {"rainy", {0x1f326, 0xfe0f}, "rain"}, {"foggy", {0x1f32b, 0xfe0f}, "fog"}, {"mist", {0x2591}, "haze"},
  {"snowy", {0x2744, 0xfe0f}, "snow"}, {"thunderstorm", {0x1f329, 0xfe0f}, "thunder"}, {"bel", {7}, ""},
  {"backspace", {8}, ""}, {"file_separator", {0x1c}, "file_sep fs"}, {"group_separator", {0x1d}, "group_sep gs"},
  {"record_separator", {0x1e}, "record_sep rs"}, {"unit_separator", {0x1f}, "unit_sep us"}}
local CHARBY
def("char", {ins="none", pos={"any"}, rest="any", flags={list={short="l"}, unicode={short="u"}, integer={short="i"}}, out="value"}, function(S, inp, a, f)
  if f.list then
    local o = list()
    for _, c in ipairs(CHARS) do
      local r = rec() local hx, al = {}, list()
      for i, cp in ipairs(c[2]) do hx[i] = ("%x"):format(cp) end
      for w in c[3]:gmatch("%S+") do al[#al + 1] = w end
      rset(r, "name", c[1]) rset(r, "character", c[2][1] < 32 and "" or utf8.char(table.unpack(c[2]))) rset(r, "unicode", concat(hx, " ")) rset(r, "aliases", al)
      o[#o + 1] = r
    end
    return o
  end
  if #a == 0 then fail("nu::shell::missing_parameter", "Missing parameter: missing name of the character.", "missing name of the character") end
  local function bad(label) fail("nu::shell::type_mismatch", "Type mismatch.", label) end
  if f.integer or f.unicode then
    local o = {}
    for i, x in ipairs(a) do
      local cp
      if f.integer then
        if mtype(x) ~= "integer" then noconv(x, "int") end cp = x
        if cp < 0 or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then bad("not a valid Unicode codepoint") end
      else
        if type(x) ~= "string" then noconv(x, "string") end
        cp = x:match("^%x+$") and #x <= 8 and tonumber(x, 16)
        if not cp or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then bad("error decoding Unicode character") end
      end
      o[i] = utf8.char(cp)
    end
    return concat(o)
  end
  if not CHARBY then CHARBY = {} for _, c in ipairs(CHARS) do local v = utf8.char(table.unpack(c[2])) CHARBY[c[1]] = v for w in c[3]:gmatch("%S+") do CHARBY[w] = v end end end
  local v = type(a[1]) == "string" and CHARBY[a[1]]
  if not v then bad("error finding named character") end
  return v
end)
def("encode utf8", {ins="value", out="value"}, function(S, inp)
  local s = val(inp)
  if type(s) ~= "string" then badinput(s, "string") end
  return N.bin(s)
end)
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function bytesof(v, who)
  v = val(v)
  if type(v) == "table" and v.t == "bin" then return v.s end
  if type(v) ~= "string" then throw(who..": expected a string or binary, got "..N.typeof(v)) end
  return v
end
def("encode base64", {ins="value", out="value"}, function(S, inp)
  local s = bytesof(inp, "encode base64")
  return (s:gsub("..?.?", function(c)
    local b1, b2, b3 = c:byte(1, 3)
    local n = b1 * 65536 + (b2 or 0) * 256 + (b3 or 0)
    local o = {}
    for k = 3, 0, -1 do o[#o + 1] = B64:sub((n >> (6 * k)) % 64 + 1, (n >> (6 * k)) % 64 + 1) end
    if not b2 then o[3], o[4] = "=", "=" elseif not b3 then o[4] = "=" end
    return table.concat(o)
  end))
end)
-- strict, as nu's (the data_encoding crate): blocks of four characters, padding only at the end of a block (none
-- with --nopad, the last block then two or three characters), no whitespace, the bits past the last byte zero
def("decode base64", {ins="value", flags={url={}, nopad={}}, out="value"}, function(S, inp, a, f)
  local s = bytesof(inp, "decode base64")
  local function bad(why) fail("nu::shell::incorrect_value", "Incorrect value.", why) end
  local alpha = f.url and B64:sub(1, 62).."-_" or B64
  local o, i, n = {}, 1, #s
  if f.nopad and n % 4 == 1 then bad("invalid length at "..(n - 1)) end
  if not f.nopad and n % 4 ~= 0 then bad("invalid length at "..(n - n % 4)) end
  while i <= n do
    local blk = s:sub(i, i + 3)
    local data = blk:match("^([^=]*)=*$")
    if not data or #data < 2 or (#blk < 4 and #blk ~= #data) or (not f.nopad and #blk ~= 4) or (f.nopad and #data ~= #blk) then bad("invalid padding at "..(i - 1)) end
    local bits = 0
    for k = 1, #data do
      local d = alpha:find(data:sub(k, k), 1, true) if not d then bad("invalid symbol at "..(i + k - 2)) end
      bits = (bits << 6) | (d - 1)
    end
    local nbytes = #data * 6 // 8
    local extra = #data * 6 - nbytes * 8
    if bits & ((1 << extra) - 1) ~= 0 then bad("trailing bits at "..(i + #data - 2)) end
    bits = bits >> extra
    for k = nbytes - 1, 0, -1 do o[#o + 1] = string.char((bits >> (8 * k)) & 255) end
    i = i + 4
  end
  return N.bin(table.concat(o))
end)
def("decode", {ins="value", pos={"any"}, out="value"}, function(S, inp, a)
  local enc = a[1] and N.to_str(a[1]):lower() or "utf-8"
  if enc ~= "utf-8" and enc ~= "utf8" then throw("unsupported: decode "..enc) end
  return N.utf8lossy(bytesof(inp, "decode"))
end)
def("hash sha256", {ins="value", flags={binary={short="b"}}, out="value"}, function(S, inp, a, f)
  local h = vp.sha256(bytesof(inp, "hash sha256"))
  if f.binary then return N.bin((h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end))) end
  return h
end)
-- which: the user's commands and aliases visible where it is called (the parser's "\0scope", rt/vhelp.lua), nu's
-- keywords and built-ins, then the executables on PATH; a user's command hides the built-in of its name. -a lists
-- every match, else the first. ^name is the externals only; a name with a slash is a file from the current directory
def("which", {ins="none", rest="any", flags={all={short="a"}}, out="list"}, function(S, inp, a, f)
  local o = list()
  local users = f["\0scope"] or {}
  local sig = R.need("../nu/sigdata").cmds
  for _, x in ipairs(a) do
    local name = N.to_str(x)
    local function row(p, ty, def)
      local r = rec() rset(r, "command", name) rset(r, "path", p) rset(r, "type", ty)
      if def then rset(r, "definition", def) end
      o[#o + 1] = r
    end
    local ext, before = name:sub(1, 1) == "^", #o
    if ext then name = name:sub(2) end
    if not ext then
      for i = #users, 1, -1 do
        local u = users[i]
        if u.name == name then
          if u.kind == "alias" then row("source", "alias", u.exp)
          else row("source", u.kind == "extern" and "external" or "custom") end
          break
        end
      end
      if #o == before then
        local s = sig[name]
        if s and s.k == "k" then row("", "keyword")
        elseif s or (C[name] and name ~= "sh") then row("", "built-in") end
      end
    end
    if name == "" or (#o > before and not f.all) then
    elseif name:find("/") then
      local p = name:sub(1, 1) == "/" and name or (S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd()).."/"..name:gsub("^%./", "")
      local st = vp.stat(p)
      if st and st.type == "f" and vp.access(p, "x") then row(p, "external") end
    else
      local path = N.envget(S, "PATH", true)
      local dirs = {}
      if type(path) == "table" and path.t == "list" then for j = 1, #path do dirs[j] = N.to_str(path[j]) end
      elseif type(path) == "string" then for d in path:gmatch("[^:]+") do dirs[#dirs + 1] = d end end
      for _, d in ipairs(dirs) do
        local p = d.."/"..name
        local st = vp.stat(p)
        if st and st.type == "f" and vp.access(p, "x") then row(p, "external") if not f.all then break end end
      end
    end
  end
  return o
end)
-- $nu: the fields a script uses; the config paths of an interactive nu are left out
local function readline1(p) local fh = io.open(p) if not fh then return nil end local l = fh:read("l") fh:close() return l end
function N.nuvar(S)
  local r = rec()
  local home = N.envget(S, "HOME", true)
  rset(r, "home-dir", home ~= NULL and home or vp.homedir() or "")
  local tmp = N.envget(S, "TMPDIR", true)
  rset(r, "temp-dir", tmp ~= NULL and tmp or "/tmp")
  rset(r, "pid", S.pid or vp.self())
  local os_ = rec()
  rset(os_, "name", "linux") rset(os_, "arch", readline1("/proc/sys/kernel/arch") or "x86_64") rset(os_, "family", "unix")
  rset(os_, "kernel_version", readline1("/proc/sys/kernel/osrelease") or "")
  rset(r, "os-info", os_)
  rset(r, "is-interactive", false) rset(r, "is-login", false)
  -- the binary under a name that runs nu (its own when it was started as one): a script re-runs it as `^$nu.current-exe`
  local exe = vp.realpath("/proc/self/exe") or ""
  local nuexe = exe:gsub("[^/]*$", "dialectsh-nu")
  if not exe:match("/dialectsh%-nu$") and not exe:match("/nu$") and vp.stat(nuexe) then exe = nuexe end
  rset(r, "current-exe", exe)
  return r
end
-- glob: nu's (wax's) patterns: * ? [..] {a,b} **, dotfiles included. The literal leading components are the root;
-- the rest is matched against the paths below it, walked in directory order (pre-order, links not followed)
-- as nu does. Paths are absolute: the root joined with the relative path.
local function braces(p)
  local a, b = p:find("%b{}")
  if not a then return {p} end
  local o = {}
  for alt in (p:sub(a + 1, b - 1)..","):gmatch("([^,]*),") do for _, x in ipairs(braces(p:sub(1, a - 1)..alt..p:sub(b + 1))) do o[#o + 1] = x end end
  return o
end
local function globerr(label) fail("nu::shell::error", "error with glob pattern", label) end
-- a pattern's components: "." ones are dropped; also whether it ends in "/"
local function globsegs(pat)
  if pat:find("(?", 1, true) or pat:find("<", 1, true) or pat:find("\\", 1, true) then throw("unsupported: glob pattern "..pat.." (wax flags, repetitions or escapes)") end
  local body = pat:gsub("^/", "")
  if body:find("//", 1, true) then globerr("malformed glob expression: adjacent component boundaries `/` or `**`") end
  local trail = body ~= "" and body:sub(-1) == "/"
  local segs = {}
  for sg in body:gmatch("[^/]+") do
    if sg ~= "." then
      if sg ~= "**" and sg:find("**", 1, true) then throw("unsupported: glob pattern "..pat.." (** inside a component)") end
      if sg == "**" and segs[#segs] == "**" then globerr("failed to parse glob expression") end
      segs[#segs + 1] = sg
    end
  end
  return segs, trail
end
local function segmatch(segs, si, comps, ci)
  if si > #segs then return ci > #comps end
  local sg = segs[si]
  if sg == "**" then
    for c = ci, #comps + 1 do if segmatch(segs, si + 1, comps, c) then return true end end
    return false
  end
  if ci > #comps then return false end
  return vp.fnmatch(sg, comps[ci]) and segmatch(segs, si + 1, comps, ci + 1)
end
-- the walk root itself (no components): every part must match nothing (wax's * may be empty)
local function rootmatch(segs)
  for _, sg in ipairs(segs) do if sg ~= "**" and not vp.fnmatch(sg, "") then return false end end
  return true
end
local function globjoin(a, b) return a:sub(-1) == "/" and a..b or a.."/"..b end
def("glob", {ins="none", pos={"any"}, flags={depth={short="d", val="any"}, ["no-dir"]={short="D"}, ["no-file"]={short="F"}, ["no-symlink"]={short="S"}, exclude={short="e", val="any"}}, out="list"}, function(S, inp, a, f)
  local cwd = S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd()
  -- a policy that declares look is asked once, about the pattern as written, before any directory is read (spec/16
  -- §3.2, as the dsh prelude's glob); a denial refuses the whole glob
  local pat0 = N.to_str(a[1])
  local why = R.fileask(S, {kind = "look", op = "glob", path = pat0})
  if why then throw("glob: " .. pat0 .. ": " .. why) end
  local segs, trail = globsegs(pat0)
  local np = 0
  while np < #segs and not segs[np + 1]:find("[%*%?%[{]") do np = np + 1 end
  local base = pat0:sub(1, 1) == "/" and "/" or cwd
  for k = 1, np do base = globjoin(base, segs[k]) end
  local o = list()
  local function keep(st)
    return not ((f["no-dir"] and st.type == "d") or (f["no-file"] and st.type == "f") or (f["no-symlink"] and st.type == "l"))
  end
  if np == #segs then
    -- no wildcard: the path itself when it exists
    if trail then base = globjoin(base, "") end
    local st = vp.stat(base, true)
    if st and vp.stat(base) and keep(st) then o[1] = base end
    return o
  end
  if trail and segs[#segs] ~= "**" then throw("unsupported: glob pattern "..pat0.." (a trailing / after a wildcard)") end
  local rest = {} for k = np + 1, #segs do rest[#rest + 1] = segs[k] end
  local alts, maxd = {}, 0
  for _, p in ipairs(braces(table.concat(rest, "/"))) do
    local s = globsegs(p)
    for _, sg in ipairs(s) do if sg == "**" then maxd = math.huge end end
    if #s > maxd then maxd = #s end
    alts[#alts + 1] = s
  end
  if f.depth ~= nil and f.depth ~= NULL then
    local d = val(f.depth)
    if math.type(d) ~= "integer" then throw("glob: --depth expects an int") end
    if d < maxd then maxd = d end
  end
  local excl = {}
  if f.exclude ~= nil and f.exclude ~= NULL then
    local ex = val(f.exclude)
    if type(ex) ~= "table" or ex.t ~= "list" then throw("glob: --exclude expects a list of strings") end
    for j = 1, #ex do for _, p in ipairs(braces(N.to_str(ex[j]))) do excl[#excl + 1] = (globsegs(p)) end end
  end
  local function hits(s, comps) if #comps == 0 then return rootmatch(s) end return segmatch(s, 1, comps, 1) end
  -- adds the path when it matches; false when the walk must not enter it
  local function visit(p, st, comps)
    for _, s in ipairs(excl) do
      -- an exclusion that ends in ** also keeps the walk out (wax's exhaustive patterns)
      if hits(s, comps) then return s[#s] ~= "**" end
    end
    local hit = false
    for _, s in ipairs(alts) do
      if #comps == 0 then hit = hit or (s[1] == "**" and rootmatch(s)) else hit = hit or segmatch(s, 1, comps, 1) end
    end
    if hit and keep(st) then o[#o + 1] = p end
    return true
  end
  -- the root is a candidate too, even when it is not a directory
  local rst = vp.stat(base)
  if not rst then return o end
  if not visit(np == 0 and globjoin(base, "") or base, vp.stat(base, true) or rst, {}) or rst.type ~= "d" then return o end
  local function walk(dir, comps)
    if #comps >= maxd then return end
    for _, e in ipairs(vp.readdir(dir) or {}) do
      if e ~= "." and e ~= ".." then
        local p = globjoin(dir, e)
        local st = vp.stat(p, true)
        if st then
          local c = table.move(comps, 1, #comps, 1, {})
          c[#c + 1] = e
          if visit(p, st, c) and st.type == "d" then walk(p, c) end
        end
      end
    end
  end
  walk(base, {})
  return o
end)
def("move", {ins="any", rest="cellpath", flags={after={val="cellpath"}, before={val="cellpath"}, first={}, last={}}, out="any"}, function(S, inp, a, f)
  local v = val(inp)
  local cols = {} for _, p in ipairs(a) do local pp = topath(p) cols[#cols + 1] = tostring(pp[1].k) end
  local function mv(r)
    if not isrec(r) then throw("move: expected a record or table") end
    local moving, rest = {}, {}
    for _, c in ipairs(cols) do moving[c] = true if r.v[c] == nil then fail("nu::shell::error", "Cannot move columns", "column does not exist") end end
    for _, k in ipairs(r.k) do if not moving[k] then rest[#rest + 1] = k end end
    local order = {}
    if f.first then for _, c in ipairs(cols) do order[#order + 1] = c end for _, k in ipairs(rest) do order[#order + 1] = k end
    elseif f.last then for _, k in ipairs(rest) do order[#order + 1] = k end for _, c in ipairs(cols) do order[#order + 1] = c end
    else
      local anchor = f.after or f.before
      if anchor == nil then throw("move: needs --after, --before, --first or --last") end
      anchor = tostring(topath(anchor)[1].k)
      local found = false
      for _, k in ipairs(rest) do
        if k == anchor then found = true
          if f.before then for _, c in ipairs(cols) do order[#order + 1] = c end end
          order[#order + 1] = k
          if f.after then for _, c in ipairs(cols) do order[#order + 1] = c end end
        else order[#order + 1] = k end
      end
      if not found then fail("nu::shell::error", "Cannot move columns", "column does not exist") end
    end
    local o = rec() for _, k in ipairs(order) do rset(o, k, r.v[k]) end return o
  end
  if islist(v) then local o = list() for i = 1, #v do o[i] = mv(v[i]) end return o end
  return mv(v)
end)
-- ansi: the named SGR colours and attributes, and a few terminal controls
local ANSI_COL = {black=30, red=31, green=32, yellow=33, blue=34, purple=35, magenta=35, cyan=36, white=37, default=39, dark_gray=90, light_gray=97}
local ANSI_MOD = {bold=1, dimmed=2, italic=3, underline=4, reverse=7}
local ANSI_ATTR = {attr_normal=0, attr_bold=1, attr_dimmed=2, attr_italic=3, attr_underline=4, attr_blink=5, attr_blink_fast=6, attr_reverse=7,
  attr_hidden=8, attr_strike=9, attr_double_underline=21, reset=0, reset_bold=22, reset_dimmed=22, reset_italic=23, reset_underline=24,
  reset_blink=25, reset_reverse=27, reset_hidden=28, reset_strike=29}
local ANSI_SHORT = {g="green", gb="green_bold", r="red", rb="red_bold", u="blue", ub="blue_bold", y="yellow", yb="yellow_bold", c="cyan", cb="cyan_bold",
  p="purple", pb="purple_bold", w="white", wb="white_bold", k="black", rst="reset", bo="attr_bold", n="attr_normal"}
local ANSI_CTL = {clear_screen="\27[J", clear_entire_screen="\27[2J", cls="\27[2J", erase_line="\27[K", erase_entire_line="\27[2K",
  cursor_off="\27[?25l", cursor_on="\27[?25h", cursor_home="\27[H", home="\27[H", escape="\27", esc="\27", csi="\27[", escape_left="\27[", osc="\27]", escape_right="\27]"}
local function ansicode(name)
  name = ANSI_SHORT[name] or name
  if ANSI_ATTR[name] then return "\27["..ANSI_ATTR[name].."m" end
  if ANSI_CTL[name] then return ANSI_CTL[name] end
  local bg = name:match("^bg_(.*)$")
  local base, mod = (bg or name), nil
  if not bg then local b, m = name:match("^(.-)_(%a+)$") if b and ANSI_MOD[m] then base, mod = b, m end end
  local code = ANSI_COL[base]
  if not code then
    local l = base:match("^light_(%a+)$")
    if l and ANSI_COL[l] and ANSI_COL[l] < 38 then code = ANSI_COL[l] + 60 end
  end
  if not code then return nil end
  if bg then return "\27["..(code + 10).."m" end
  if mod then return "\27["..ANSI_MOD[mod]..";"..code.."m" end
  return "\27["..code.."m"
end
def("ansi", {ins="none", pos={"any"}, flags={escape={short="e"}, osc={short="o"}}, out="value"}, function(S, inp, a, f)
  local x = a[1]
  if f.escape then return "\27["..N.to_str(x) end
  if f.osc then return "\27]"..N.to_str(x) end
  if isrec(x) then throw("unsupported: ansi with a record") end
  local name = N.to_str(x)
  local c = ansicode(name)
  if not c then throw("unsupported: ansi "..name) end
  return c
end)
-- the escapes ansi strip takes out: OSC (ended by BEL or ESC \\, or the text's end), DCS/SOS/PM/APC (ended by ESC \\),
-- CSI (parameters, intermediates, a final byte) and ESC with intermediates and a final byte (ESC ( B, ESC 7)
local function stripansi(x)
  if not x:find("\27", 1, true) then return x end
  local o, i, n = {}, 1, #x
  while i <= n do
    local e = x:find("\27", i, true)
    if not e then o[#o + 1] = x:sub(i) break end
    o[#o + 1] = x:sub(i, e - 1)
    local c = x:sub(e + 1, e + 1)
    if c == "]" or c == "P" or c == "X" or c == "^" or c == "_" then
      local j = e + 2
      while j <= n do local b = x:byte(j) if b == 7 and c == "]" then j = j + 1 break end
        if b == 27 and x:sub(j + 1, j + 1) == "\\" then j = j + 2 break end j = j + 1 end
      i = j
    elseif c == "[" then
      local _, z = x:find("^[0-?]*[ -/]*[@-~]", e + 2) i = z and z + 1 or n + 1
    else
      local _, z = x:find("^[ -/]*[0-~]", e + 1) i = z and z + 1 or e + 1
    end
  end
  return concat(o)
end
def("ansi strip", {ins="stream", out="value"}, function(S, inp)
  return mapover(inp, function(x) if type(x) ~= "string" then return x end return stripansi(x) end)
end)
def("format pattern", {ins="value", pos={"any"}, out="value"}, function(S, inp, a)
  local pat = N.to_str(a[1])
  return mapover(inp, function(r)
    if not isrec(r) then throw("format pattern: expected a record or table, got "..N.typeof(r)) end
    -- {{ and }} are braces; {path} is a column (a.b goes in); a brace left alone is nu's delimiter_error
    local o, i, n = {}, 1, #pat
    while i <= n do
      local j = pat:find("[{}]", i)
      if not j then o[#o + 1] = pat:sub(i) break end
      o[#o + 1] = pat:sub(i, j - 1)
      local c = pat:sub(j, j)
      if pat:sub(j + 1, j + 1) == c then o[#o + 1] = c i = j + 2
      elseif c == "}" then fail("nu::shell::delimiter_error", "Delimiter error", "there are unmatched curly braces")
      else
        local e = pat:find("}", j + 1, true)
        if not e then fail("nu::shell::delimiter_error", "Delimiter error", "there are unmatched curly braces") end
        local k = pat:sub(j + 1, e - 1)
        local p = {} for part in (k.."."):gmatch("([^.]*)%.") do p[#p + 1] = {k=part:match("^%d+$") and math.tointeger(tonumber(part)) or part} end
        o[#o + 1] = N.to_str(N.getp(r, p)) i = e + 1
      end
    end
    return concat(o)
  end)
end)
def("hide-env", {ins="none", rest="any", flags={["ignore-errors"]={short="i"}}, out="none"}, function(S, inp, a, f)
  for _, x in ipairs(a) do
    local k = N.to_str(x)
    if S.vars[k] and (S.vars[k].x or S.vars[k].e) then N.envdel(S, k) elseif not f["ignore-errors"] then fail("nu::shell::env_variable_not_found", "Environment variable '"..k.."' not found", "environment variable not found") end
  end
  return NULL
end)
def("decode utf8", {ins="value", out="value"}, function(S, inp) local v = val(inp) if type(v) == "table" and v.t == "bin" then return N.utf8lossy(v.s) end return v end)
for name, c in pairs(C) do
  if (name:match("^into ") and name ~= "into record") or (name:match("^str ") and #c.pos == 0 and not c.rest) then
    local orig = c.fn
    c.rest = "cellpath"
    c.cellupdate = true
    c.fn = function(S, inp, a, f, o)
      if #a == 0 then return orig(S, inp, a, f, o) end
      local function update(r)
        for _, p in ipairs(a) do r = N.setp(r, topath(p), "update", function(old) return orig(S, old, {}, f, o) end) end
        return r
      end
      return mapconvert(S, inp, update)
    end
  end
end
def("describe-type", {ins="any", out="value"}, function(S, inp) return N.describe(val(inp)) end)
C["describe-type"] = nil
-- to md: a table (a list of records, or one record) as a Markdown table, a list or a scalar as list items.
-- Cells escape \ and | and turn newlines into <br>; --pretty pads each column to its widest cell in bytes (at least 3).
def("to md", {ins="any", flags={pretty={short="p"}, list={short="l", val="any"}, ["per-element"]={short="e"}, center={short="c", val="any"}, ["escape-md"]={short="m"}, ["escape-html"]={short="t"}, ["escape-all"]={short="a"}}, out="value"}, function(S, inp, a, f)
  for _, k in ipairs{"per-element", "center", "escape-md", "escape-html", "escape-all"} do if f[k] then throw("unsupported: to md --"..k) end end
  local v = val(inp)
  if type(v) == "table" and v.t == "range" then v = N.collect(v) end
  local function cell(x)
    if x == nil or N.isnull(x) then return "" end
    if N.typeof(x) == "datetime" then throw("unsupported: to md of a date (nu writes it humanized)") end
    return (N.to_str(x):gsub("[\\|]", "\\%0"):gsub("\n", "<br>"))
  end
  if N.isnull(v) then return "" end
  if not islist(v) then v = {v} end
  if #v == 0 then return "" end
  local nrec = 0
  for i = 1, #v do
    if isrec(v[i]) then nrec = nrec + 1
    elseif islist(v[i]) then throw("unsupported: to md of nested lists") end
  end
  if nrec == 0 then
    local style = f.list ~= nil and f.list ~= NULL and N.to_str(val(f.list)) or "unordered"
    local o = {}
    for i = 1, #v do
      if N.typeof(v[i]) == "datetime" then throw("unsupported: to md of a date (nu writes it humanized)") end
      local s = N.to_str(v[i])
      if style == "ordered" then o[i] = i..". "..s
      elseif style == "unordered" then o[i] = "* "..s
      elseif style == "none" then o[i] = s
      else throw("unsupported: to md --list "..style) end
    end
    return concat(o, "\n")
  end
  if nrec < #v then throw("unsupported: to md of a list mixing records and other values") end
  local cols, seen = {}, {}
  for i = 1, #v do for _, k in ipairs(v[i].k) do if not seen[k] then seen[k] = true cols[#cols + 1] = k end end end
  if #cols == 0 then return "" end
  local rows = {{}}
  for j, k in ipairs(cols) do rows[1][j] = cell(k) end
  for i = 1, #v do local r = {} for j, k in ipairs(cols) do r[j] = cell(v[i].v[k]) end rows[i + 1] = r end
  local w = {}
  for j = 1, #cols do
    w[j] = 3
    if f.pretty then for i = 1, #rows do if #rows[i][j] > w[j] then w[j] = #rows[i][j] end end end
  end
  local function line(r)
    local o = {}
    for j = 1, #cols do o[j] = f.pretty and r[j]..(" "):rep(w[j] - #r[j]) or r[j] end
    return "| "..concat(o, " | ").." |"
  end
  local o = {line(rows[1])}
  local d = {} for j = 1, #cols do d[j] = ("-"):rep(w[j]) end
  o[2] = "| "..concat(d, " | ").." |"
  for i = 2, #rows do o[#o + 1] = line(rows[i]) end
  return concat(o, "\n")
end)

for _, n in ipairs{"length", "reverse", "sort", "uniq", "drop", "skip", "any", "all", "window", "chunks", "flatten", "str join", "compact", "sort-by", "group-by", "skip while", "take while", "skip until", "take until", "uniq-by"} do
  if C[n] then C[n].norange = true end
end
-- the nu built-ins that are classic tools: wrappers over the embedded utilities
R.need("vtools")
-- ls, ps and SQLite over the table sources
R.need("vsrc")
-- help and scope (nu help texts, the commands in scope)
R.need("vhelp")
return C
