-- SPDX-License-Identifier: MIT
-- rt/vflow.lua: nu control flow and iteration. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, NULL, throw, fail, list, rec = H.N, H.NULL, H.throw, H.fail, H.list, H.rec
local rset, concat, C, def, VT, isclosure = H.rset, H.concat, H.C, H.def, H.VT, H.isclosure
local needclosure, needint, needstr, isrec, islist, call = H.needclosure, H.needint, H.needstr, H.isrec, H.islist, H.call
local val, maprows = H.val, H.maprows

-- control / misc -------------------------------------------------------------------------------
def("echo", {ins="none", rest="any", out="value"}, function(S, inp, a)
  if #a == 0 then
    return ""
  elseif #a == 1 then
    return a[1]
  end
  local o = list()
  for i = 1, #a do
    o[i] = a[i]
  end
  return o
end)
def("print", {ins="manual", rest="any", flags={noeol={short="n"}, stderr={short="e"}}, out="none"}, function(S, inp, a, f)
  if #a > 0 then
    if type(inp) ~= "table" or inp.t ~= "blockinput" then
      N.close(inp)
    end
  else
    inp = N.input(S, inp)
  end
  local parts = {}
  -- a byte stream piped in (an external's output, open --raw, str join) goes out as it is, no newline added (nu 0.117)
  if #a == 0 and type(inp) == "table" and inp.t == "bytes" then
    local fd = f.stderr and (S.nuerr or 2) or 1
    while true do
      local d = N.bytes_read(inp)
      if d == nil then
        break
      end
      if d ~= "" then
        N.write(fd, d)
      end
    end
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
      if f.noeol and type(v) == "table" and v.t == "bin" then
        s = s.."\n"
      end
      parts[#parts + 1] = s
    end
  end
  if #parts == 0 then
    return NULL
  end
  N.write(f.stderr and (S.nuerr or 2) or 1, concat(parts, eol and "\n" or "")..(eol and "\n" or ""))
  return NULL
end)
-- an external's exit status is dropped with its output (nu)
def("ignore", {ins="any", out="none"}, function(S, inp)
  if type(inp) == "table" and inp.t == "bytes" then
    inp.chk = false
  end
  N.drain(inp)
  return NULL
end)
def("describe", {ins="any", flags={}}, function(S, inp)
  if type(inp) == "table" and inp.t == "bytes" then
    N.close(inp)
  end
  if type(inp) == "table" and inp.asstring then
    return "string (stream)"
  end
  if type(inp) == "table" and inp.t == "bytes" then
    return inp.rawfile and "byte stream" or (inp.exact and "string" or "byte stream")
  end
  local st = type(inp) == "table" and inp.t == "stream"
  return N.describe(val(inp))..(st and " (stream)" or "")
end)
def("do", {ins="manual", pos={"closure"}, rest="any", flags={ignore_errors={short="i"}, capture_errors={short="c"}}, out="any"}, function(S, inp, a, f)
  local cl = needclosure(a[1], "do")
  local input, guard <close> =
  N.doinput(S, inp)
  local args = {table.unpack(a, 2)}
  local miss = cl.req and cl.req[#args + 1]
  local function need()
    if miss then
      fail("nu::shell::missing_parameter", "Missing parameter: "..miss..".", "missing parameter: "..miss)
    end
  end
  if f.ignore_errors then
    -- Only ignore row errors while pulling the result back in this pipeline.
    local previous = S.nuignore_errors
    S.nuignore_errors = S.nupipe
    local ok, r = pcall(function()
      need()
      local r = cl.f(input, table.unpack(args))
      -- an external's output stays a stream (for `complete`); its exit status is no longer an error
      if type(r) == "table" and r.t == "bytes" and r.p then
        r.chk = false
        return r
      end
      return val(r)
    end)
    S.nuignore_errors = previous
    if ok then
      return r
    end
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
    while true do
      local d = p.read()
      if d == nil then
        break
      end
      out[#out + 1] = d
    end
    local st = p.finish(true)
    if st ~= 0 then
      fail("nu::shell::non_zero_exit_code", "External command had a non-zero exit code", "exited with code "..st, nil, {{"exit_code", st}}, true)
    end
    local i = 0
    r.p = {id=true, held=true, errcap=p.errcap, errbuf=p.errbuf, read=function()
      i = i + 1
      return out[i]
    end, finish=function()
      return st
    end}
  end
  return r
end)
def("with-env", {ins="manual", pos={"any", "closure"}, out="any"}, function(S, inp, a)
  local e, cl = a[1], needclosure(a[2], "with-env")
  local sc <close> =
  N.scope(S)
  if isrec(e) then
    for _, k in ipairs(e.k) do
      N.envset(S, k, e.v[k])
    end
  elseif islist(e) and #e % 2 == 0 then
    for i = 1, #e, 2 do
      N.envset(S, e[i], e[i + 1])
    end
  else
    throw("with-env: expected a record")
  end
  local input, guard <close> =
  N.doinput(S, inp)
  local r = cl.f(input)
  -- an external's output stays a byte stream (started inside the scope, so it saw the variables)
  if type(r) == "table" and r.t == "bytes" then
    return r
  end
  return val(r)
end)
def("load-env", {ins="manual", pos={"any"}, out="none"}, function(S, inp, a)
  local e = a[1]
  if e == nil then
    e = val(N.input(S, inp))
  end
  if not isrec(e) then
    throw("load-env: expected a record")
  end
  for _, k in ipairs(e.k) do
    N.envset(S, k, e.v[k])
  end
  return NULL
end)
def("cd", {ins="none", pos={"any"}, out="none"}, function(S, inp, a)
  N.cd(S, a[1] ~= nil and N.to_str(a[1]) or nil)
  return NULL
end)
def("pwd", {ins="none", out="value"}, function(S)
  local d = S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd()
  if not d or d == "" or not vp.stat(d) then
    fail("nu::shell::error", "$env.PWD points to a non-existent directory", "$env.PWD = "..tostring(d or ""), "Use `cd` to reset $env.PWD into a good state")
  end
  return d
end)
def("sleep", {ins="none", pos={"any"}, out="none"}, function(S, inp, a)
  local d = a[1]
  if not (type(d) == "table" and d.t == "dur") then
    throw("sleep: expected a duration")
  end
  vp.sleep(d.n / 1e9)
  return NULL
end)
def("error make", {ins="none", pos={"any"}, flags={unspanned={short="u"}}, out="none"}, function(S, inp, a)
  local r = a[1]
  if type(r) == "string" then
    local v = N.rec()
    N.rset(v, "msg", r)
    error({k="err", msg=r, value=v, status=1}, 0)
  end
  if not isrec(r) then
    fail("nu::shell::cant_convert", "Can't convert to record.", "can't convert "..N.describe(r).." to record")
  end
  local m = r.v.msg
  if m == nil then
    N.colerr("msg")
  end
  if type(m) ~= "string" then
    fail("nu::shell::cant_convert", "Can't convert to string.", "can't convert "..N.typeof(m).." to string")
  end
  local function opt(k)
    local x = r.v[k]
    if x == nil or x == NULL then
      return nil
    end
    if type(x) ~= "string" then
      fail("nu::shell::cant_convert", "Can't convert to string.", "can't convert "..N.typeof(x).." to string")
    end
    return x
  end
  local code, help = opt("code"), opt("help")
  local lab = r.v.label
  if isrec(lab) and type(lab.v.text) == "string" then
    lab = lab.v.text
  else
    lab = nil
  end
  local v = N.copyrec(r)
  error({k="err", msg=m, value=v, status=1, code=code, help=help, label=lab}, 0)
end)
def("complete", {ins="any", out="value"}, function(S, inp)
  return N.complete(S, inp)
end)
def("sh", {ins="any", pos={"string"}, out="bytes", lang="sh"}, function(S, inp, a, f, o)
  return N.sh(S, needstr(a[1], "sh"), inp, o)
end)
def("run-external", {ins="any", rest="any", out="bytes"}, function(S, inp, a, f, o)
  local argv = {}
  for i = 1, #a do
    argv[i] = N.to_str(a[i])
  end
  return N.ext(S, argv, inp, o)
end)
def("exit", {ins="none", pos={"any"}, out="none"}, function(S, inp, a)
  N.exitcode(N.isnull(a[1]) and 0 or needint(a[1]))
  return NULL
end)
function N.exitcode(n)
  error({k="exit", n=(n or 0) & 255}, 0)
end

-- iteration ----------------------------------------------------------------------------------------
def("each", {ins="stream", pos={"closure"}, flags={["keep-empty"]={short="k"}, flatten={short="f"}}, out="stream"}, function(S, inp, a, f)
  local cl = needclosure(a[1], "each")
  local keep = f["keep-empty"]
  if inp == NULL or inp == nil then
    return NULL
  end
  if type(inp) ~= "table" or not (inp.t == "list" or inp.t == "stream" or inp.t == "range") then
    -- a single value: closure runs once, result is not wrapped in a list
    local r = call(cl, inp)
    if f.flatten and keep and type(r) == "table" and r.t == "stream" then
      return r
    end
    if f.flatten and not keep and type(r) == "table" and (r.t == "list" or r.t == "stream") then
      local nx, c = N.iter(r)
      return N.stream(function()
        while true do
          local v = nx()
          if v == nil or v ~= NULL then
            return v
          end
        end
      end, c)
    end
    r = val(r)
    if r == nil then
      r = NULL
    end
    return r
  end
  if f.flatten then
    local nx, cl_ = N.iter(inp)
    local inner, closeinner
    return N.stream(function()
      while true do
        if inner then
          local v = inner()
          if v ~= nil then
            if v ~= NULL or keep then
              return v
            end
          else
            if closeinner then
              closeinner()
            end
            inner, closeinner = nil, nil
          end
        end
        if not inner then
          local v = nx()
          if v == nil then
            return nil
          end
          local r = call(cl, v)
          if type(r) == "table" and r.t == "bytes" then
            local s = r.exact and r.val or N.bytes_all(r)
            r = s == "" and NULL or utf8.len(s) and s or N.bin(s)
          end
          inner, closeinner = N.iter(r)
        end
      end
    end, function()
      if closeinner then
        closeinner()
      end
      if cl_ then
        cl_()
      end
    end)
  end
  return maprows(S, inp, function(v)
    local r = val(call(cl, v))
    if r == nil then
      r = NULL
    end
    if r ~= NULL or keep then
      return r
    end
  end)
end)
def("items", {ins="any", pos={"closure"}, out="stream"}, function(S, inp, a)
  local r = val(inp)
  local cl = needclosure(a[1], "items")
  if not isrec(r) then
    throw("items: expected a record")
  end
  local i = 0
  return N.stream(function()
    i = i + 1
    local k = r.k[i]
    if not k then
      return nil
    end
    local x = val(cl.f(NULL, k, r.v[k]))
    return x == nil and NULL or x
  end)
end)
def("where", {ins="stream", pos={"rowcond"}, out="stream"}, function(S, inp, a)
  local cl = needclosure(a[1], "where")
  if type(inp) == "table" and inp.t == "stream" and inp.ts then
    return VT().where(S, inp, cl, call)
  end
  return maprows(S, inp, function(v)
    local r = val(call(cl, v))
    if type(r) ~= "boolean" then
      throw("where: the condition must be a boolean, got "..N.typeof(r))
    end
    if r then
      return v
    end
  end)
end)
def("reduce", {ins="stream", pos={"closure"}, flags={fold={short="f", val="any"}}, out="value"}, function(S, inp, a, f)
  local cl = needclosure(a[1], "reduce")
  local nx, c = N.iter(inp)
  local acc = f.fold
  if acc == nil then
    acc = nx()
    if acc == nil then
      if c then
        c()
      end
      throw("reduce: empty input without --fold")
    end
  end
  while true do
    local v = nx()
    if v == nil then
      break
    end
    acc = val(cl.f(acc, v, acc))
  end
  if c then
    c()
  end
  return acc
end)
def("any", {ins="stream", pos={"closure"}, out="value"}, function(S, inp, a)
  local cl = needclosure(a[1], "any")
  local nx, c = N.iter(inp)
  while true do
    local v = nx()
    if v == nil then
      break
    end
    if val(call(cl, v)) == true then
      if c then
        c()
      end
      return true
    end
  end
  return false
end)
def("all", {ins="stream", pos={"closure"}, out="value"}, function(S, inp, a)
  local cl = needclosure(a[1], "all")
  local nx, c = N.iter(inp)
  while true do
    local v = nx()
    if v == nil then
      break
    end
    if val(call(cl, v)) ~= true then
      if c then
        c()
      end
      return false
    end
  end
  return true
end)
def("enumerate", {ins="stream", out="stream"}, function(S, inp)
  local nx, c = N.iter(inp)
  local i = -1
  return N.stream(function()
    local v = nx()
    if v == nil then
      return nil
    end
    i = i + 1
    local r = rec()
    rset(r, "index", i)
    rset(r, "item", v)
    return r
  end, c)
end)
def("zip", {ins="stream", pos={"any"}, out="stream"}, function(S, inp, a)
  local nx, c = N.iter(inp)
  local o = a[1]
  if isclosure(o) then
    o = o.f(NULL)
  end
  local ny, c2 = N.iter(o)
  return N.stream(function()
    local x = nx()
    if x == nil then
      return nil
    end
    local y = ny()
    if y == nil then
      return nil
    end
    return list{x, y}
  end,
    function()
    if c then
      c()
    end
    if c2 then
      c2()
    end
  end)
end)


return C
