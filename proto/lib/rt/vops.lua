-- SPDX-License-Identifier: MIT
-- rt/vops.lua: helpers called by generated code (command dispatch with hooks, emit, patterns, try, loops control). MIT
local N = R.need("value")
local C = R.need("vcmds")
local trim = R.need("trim").both
local NULL, throw, fail, list, rec, rset = N.NULL, N.throw, N.fail, N.list, N.rec, N.rset
local mtype = math.type
local BRK, CONT = {k="break"}, {k="cont"}
function N.brk() error(BRK, 0) end
function N.cont() error(CONT, 0) end
function N.ret(v) error({k="ret", v=v}, 0) end
function N.retctl(e) if type(e) == "table" and e.k == "ret" then return e.v end error(e, 0) end
function N.loopctl(e)
  if type(e) == "table" then if e.k == "break" then return "b" elseif e.k == "cont" then return "c" end end
  error(e, 0)
end
function N.orf(a) if type(a) ~= "boolean" then N.opunsupported("or", a) end return a end
function N.pipeval(i, v) N.drain(i) return v end

-- spread / argv ---------------------------------------------------------------------------------
function N.SPREAD(v) return {t="spread", v=N.collect(N.val(v))} end
function N.GLOB(p) return {t="glob", p=p} end
-- `cmd ...$record`: the record's fields as flags (spec: nu's long name -> {rt = the flag's key, switch}); a switch
-- is set by true and left as it is by false or null, a flag with a value is given unless the value is null
function N.fspread(flags, spec, vals, cmd)
  for _, v in ipairs(vals) do
    v = N.val(v)
    if type(v) == "table" and v.t == "list" then fail("nu::shell::error", "Cannot spread a list into this command", "cannot spread a list here") end
    if type(v) ~= "table" or v.t ~= "rec" then fail("nu::shell::error", "Cannot spread "..N.typeof(v).." into this command", "expected a record of flags") end
    for _, k in ipairs(v.k) do
      local f, x = spec[k], v.v[k]
      if not f then fail("nu::shell::error", "Unknown flag `"..k.."` in spread record", "unknown flag") end
      if f.unsup then throw("unsupported: flag --"..k.." for '"..tostring(cmd).."'") end
      if f.switch then
        if x == true then flags[f.rt] = true
        elseif x ~= false and x ~= NULL then fail("nu::shell::cant_convert", "Can't convert to bool.", "can't convert "..N.typeof(x).." to bool") end
      elseif x ~= NULL then flags[f.rt] = x end
    end
  end
  return flags
end
local function expand(t, f)
  local o = {} local n = 0
  for i = 1, #t do
    local x = t[i]
    if type(x) == "table" and x.t == "spread" then
      if type(x.v) ~= "table" or x.v.t ~= "list" then
        fail("nu::shell::cannot_spread_as_list", "Not a list", "cannot spread value",
            "Only lists can be spread inside lists and command calls. Try converting the value to a list before spreading.")
      end
      for j = 1, #x.v do n = n + 1 o[n] = f and f(x.v[j]) or x.v[j] end
    else n = n + 1 o[n] = f and f(x) or x end
  end
  return o
end
function N.spread(t) return expand(t) end
function N.listsp(t) return N.list(expand(t)) end
function N.argstr(v)
  v = N.val(v)
  if type(v) == "table" and v.t == "list" then
    fail("nu::shell::cannot_pass_list_to_external", "Lists are not automatically spread when calling external commands",
        "Spread operator (...) is necessary to spread lists",
      "Either convert the list to a string or use the spread operator, like so: ...$list")
  end
  if type(v) == "table" and (v.t == "rec" or v.t == "closure") then
    fail("nu::shell::cant_convert", "Can't convert to string.", "can't convert "..N.describe(v).." to string")
  end
  return N.to_str(v)
end
function N.argv(t)
  local o, n = {}, 0
  for i = 1, #t do
    local x = t[i]
    if type(x) == "table" and x.t == "spread" then for j = 1, #x.v do n = n + 1 o[n] = N.argstr(x.v[j]) end
    elseif type(x) == "table" and x.t == "glob" then
      local g = vp.glob(x.p)
      if #g == 0 then n = n + 1 o[n] = x.p else for _, p in ipairs(g) do n = n + 1 o[n] = p end end
    else n = n + 1 o[n] = x end
  end
  return o
end

-- constructors ---------------------------------------------------------------------------------------
function N.recmk(pairs_)
  local r = rec()
  for _, p in ipairs(pairs_) do
    if r.v[p[1]] ~= nil then
      fail("nu::shell::column_defined_twice", "Record field or table column used twice: "..p[1], "field redefined here",
          "A record literal can't contain the same key twice, including keys from spread records.")
    end
    rset(r, p[1], p[2])
  end
  return r
end
function N.tablemk(cols, rows)
  local o = list()
  for i, row in ipairs(rows) do
    if #row ~= #cols then throw("Table row "..i.." has "..#row.." values, expected "..#cols) end
    local r = rec() for j, c in ipairs(cols) do rset(r, c, row[j]) end o[i] = r
  end
  return o
end
function N.range(from, step, to, excl)
  for _, x in ipairs({from or 0, step or 0, to or 0}) do
    if type(x) ~= "number" then
      fail("nu::shell::cant_convert", "Can't convert to int.", "can't convert "..N.typeof(x).." to int")
    end
  end
  -- `a..next..end`: a step of zero, or one that moves away from the end, has no values (nu refuses it when it is made)
  if step ~= nil then
    local inc = step - (from or 0)
    if inc == 0 or (to ~= nil and ((inc > 0 and to < (from or 0)) or (inc < 0 and to > (from or 0)))) then
      fail("nu::shell::range_to_countable", "Can't convert range to countable values", "can't convert to countable values")
    end
  end
  if mtype(from) == "float" or mtype(step) == "float" or mtype(to) == "float" then return N.frange(from, step, to, excl) end
  return {t="range", from=from, step=step, to=to, excl=excl}
end

-- dispatch --------------------------------------------------------------------------------------------
local function takesvalue(c, k)
  if c.sig then
    for _, p in ipairs(c.sig) do if p.flag and p.name == k then return not p.switch end end
  end
  return c.flags and c.flags[k] and c.flags[k].val
end
local function hooked(S, c, a, f, kind)
  if #R.hooks == 0 then return end
  local name = c.name
  local argv = {name}
  for i = 1, #a do
    local x = a[i] argv[#argv + 1] = type(x) == "table" and (x.t == "closure" and "{closure}" or x.t == "glob" and x.p or N.to_nuon(x)) or N.to_str(x)
  end
  -- a hidden flag ("\0scope", "\0par") is the parser's own data for the command, not an argument the policy sees
  if type(f) == "table" then
    for k, x in pairs(f) do
      if type(k) ~= "string" or k:sub(1, 1) ~= "\0" then
        local switch = type(x) == "boolean" and not takesvalue(c, k)
        if not switch or x then argv[#argv + 1] = "--"..tostring(k) end
        if not switch then argv[#argv + 1] = type(x) == "table" and (x.t == "closure" and "{closure}" or N.to_nuon(x)) or N.to_str(x) end
      end
    end
  end
  local d = R.hook(S, {kind="exec", argv=argv, cmd=kind or "nu"})
  if d then
    if d.argv and not d.deny then throw(name..": denied by policy: a value command cannot be rewritten") end
    if d.deny then throw(name..": denied by policy"..(d.why and (": "..d.why) or "")) end
    if d.status then return true end
  end
end
-- an external's output (a byte stream) into a command over items: nu 0.117 takes its whole text, the final newline
-- kept, as one string item; sort, window and chunk-by refuse it, flatten takes the text without that newline
local ONEITEM, NOBYTES = {}, {sort = true, window = true, ["chunk-by"] = true}
for _, n in ipairs{"each", "where", "filter", "reduce", "enumerate", "reverse", "append", "prepend", "zip", "par-each", "slice",
  "sort-by", "uniq", "group-by", "take while", "skip while", "take until", "skip until", "str join"} do ONEITEM[n] = true end
local function bytesin(c, inp)
  local n = c.name
  if NOBYTES[n] or (inp.asstring and n == "chunks") then
    N.drain(inp)
    fail("nu::shell::only_supports_this_input_type", "Input type not supported.", "only record or list input data is supported", nil, {{"input_type",
        "string"}})
  end
  if n == "flatten" then local v = N.val(inp) if type(v) == "string" then return list({v}) end return v end
  -- Byte consumers need the entire payload, including a final LF or CRLF.
  if n == "chunks" or n == "into binary" or n == "encode base64" or n == "hash md5" or n == "hash sha256" then
    return N.bin(inp.exact and inp.val or N.bytes_all(inp))
  end
  if not ONEITEM[n] then return inp end
  local s = inp.exact and inp.val or N.bytes_all(inp)
  if inp.exact or utf8.len(s) then return list({s}) end
  return N.bin(s)
end
-- Reads belong to a pipeline, including the calls made while pulling its lazy input.
-- A returned pipeline contributes its inputs to its caller. Bindings and discarded
-- statements finish separately. Unwinding an error always restores the enclosing scope.
local function addfiles(pipe, files, key)
  if not files then return end
  key = key or "files"
  if not pipe[key] then pipe[key] = files return end
  for k in pairs(files) do pipe[key][k] = true end
  -- The materialized rewrite exception is for one decoded file only.
  pipe[key].decoded = nil
end
-- A completed read permits a rewrite unless do -i loses the whole result.
function N.collectfiles(pipe)
  if not pipe or not pipe.files or pipe.files.failed then return end
  addfiles(pipe, pipe.files, "collected")
  pipe.files = nil
end
function N.failedfiles(pipe)
  if not pipe then return end
  addfiles(pipe, pipe.collected)
  if pipe.files then pipe.files.failed = true end
end
local pipeline_mt = {__close=function(scope, err)
  local S = scope.S
  local pipe = S.nupipe
  S.nupipe = pipe.parent
  if pipe.parent and (err or scope.forward) then addfiles(pipe.parent, pipe.collected, "collected") end
  -- An error keeps both new and borrowed reads protected, even if caught.
  -- Only a successful binding or collect completes a borrowed read.
  if not pipe.parent or not pipe.files then return end
  -- A statement block holds bindings and borrowed input. A local pipeline
  -- ends before the next statement or the catch that handles its error.
  if pipe.parent.block and not scope.binding and not pipe.borrowed then return end
  if err then pipe.files.failed = true end
  if err or scope.forward or (scope.binding and pipe.files.failed) then
    addfiles(pipe.parent, pipe.files)
  elseif pipe.borrowed and not scope.binding then
    -- A discarded probe leaves the original input available to bind again.
    -- Keep it protected until then, even against a decoded fallback value.
    if pipe.files.failed then pipe.files.failed, pipe.files.decoded = nil, nil end
    addfiles(pipe.parent, pipe.files)
  end
end}
-- Only whole-input calls pass a pipeline owner. A row callback can
-- receive an equal value without owning the source of the rows.
-- A block can leave a stream unused. Give all its statements a chance to
-- take it, then close it once when the call that wrapped it returns.
local block_mt = {__close=function(input)
  if input.unused then N.close(input.value) end
end}
function N.doinput(S, inp)
  if type(inp) == "table" and inp.t == "blockinput" then return inp end
  local input = {t="blockinput", value=inp == nil and NULL or inp, owner=S.nupipe}
  if type(inp) == "table" and inp.cl then
    input.unused = true
    return input, setmetatable(input, block_mt)
  end
  return input
end
function N.inval(inp)
  if type(inp) ~= "table" or inp.t ~= "blockinput" then return N.val(inp) end
  if not inp.taken then inp.value = N.val(inp.value) end
  return inp
end
function N.pipeline(S, forward)
  S.nupipe = {parent=S.nupipe, block=forward == "block"}
  return setmetatable({S=S, forward=forward == true, binding=forward == "bind"}, pipeline_mt)
end
-- Borrow at the use of the block input, including through parentheses.
function N.input(S, inp)
  if type(inp) ~= "table" or inp.t ~= "blockinput" then return inp end
  -- Only the first consumer can take a row stream and borrow its files.
  -- An explicit $in materialized at block entry remains reusable.
  if inp.taken then return NULL end
  if type(inp.value) == "table" and inp.value.t == "stream" then inp.taken = true end
  local pipe, owner = S.nupipe, inp.owner
  inp.unused = nil
  inp = inp.value
  if not owner or pipe == owner then return inp end
  local p = pipe
  -- A previous use may have returned the reads to an intermediate caller.
  while p ~= owner and p.borrowed ~= owner do
    p.borrowed = owner
    p = p.parent
  end
  -- A failed result held by the caller cannot be completed by borrowing $in.
  if p ~= pipe and not (p.files and p.files.failed) then
    addfiles(pipe, p.files)
    p.files = nil
  end
  return inp
end
local function identity(st) return st.dev..":"..st.ino end
function N.inputfile(S, path, st)
  if not S.nupipe then return end
  local files = {}
  if st then files[identity(st)] = true end
  local real = vp.realpath(path)
  if real then files[real] = true end
  addfiles(S.nupipe, files)
  -- Only the sole input may acquire a decoded kind after parsing succeeds.
  if S.nupipe.files == files then return files end
end
function N.checkoutput(S, path, inp, out)
  local pipe = S.nupipe
  local real, id
  -- Only save can supply a completed value of the decoded kind.
  local materialized = type(inp) == "table" and inp.t
  if type(inp) == "string" then materialized = "text" end
  while pipe do
    local files = pipe.files
    if files and not (files.decoded and not files.failed and pipe == S.nupipe and files.decoded == materialized) then
      if not real then
        local st = out and out.st or vp.stat(path)
        id = st and identity(st)
        real = out and out.real or vp.realpath(path) or vp.lexreal(path) or path
      end
      if files[id] or files[real] then
        local hint = files.failed and "fix the input error before writing." or "insert a `collect` command in the pipeline before writing."
        fail("nu::shell::error", "pipeline input and output are the same file", "can't save output to '"..real.."' while it's being read", hint)
      end
    end
    pipe = pipe.parent
  end
end
function N.call(S, c, inp, a, f, o)
  if hooked(S, c, a, f) then return NULL end
  if c.ins ~= "none" and c.ins ~= "manual" then inp = N.input(S, inp) end
  local columns = c.cellupdate and #a > 0
  local ins = columns and "stream" or c.ins
  if columns and type(inp) == "table" and inp.t == "list" then inp = N.stream(N.iter(inp)) end
  if type(inp) == "table" and inp.t == "bytes" then
    -- compact gives the text back (nu 0.117)
    if c.name == "compact" then return N.val(inp) end
    inp = bytesin(c, inp)
  end
  if c.norange and type(inp) == "table" and inp.t == "range" then
    fail("nu::shell::only_supports_this_input_type", "Input type not supported.", "input type: range")
  end
  if ins == "list" then inp = N.collect(N.val(inp)) elseif ins == "value" then inp = N.val(inp) end
  return c.fn(S, inp, a, f, o)
end
function N.calluser(S, d, inp, args, flags)
  if hooked(S, d, args, flags, "nu-def") then return NULL end
  local dp = (S.nudepth or 0) + 1
  S.nudepth = dp
  if dp > 50 then S.nudepth = 0 fail("nu::shell::recursion_limit_reached", "Recursion limit (50) reached", "This called itself too many times") end
  local ok, r = pcall(d.f, inp, args, flags)
  S.nudepth = dp - 1
  if not ok then error(r, 0) end
  return r
end

-- a script's `def main`: the script's arguments (strings) bound like a command line, with nu's conversions
local function argval(ty, s, name)
  local base = ty and ty:match("^[%w%-]+")
  if base == nil or base == "any" then
    if s == "true" or s == "false" then return s == "true" end
    local n = s:match("^[+-]?%d+$") and math.tointeger(tonumber(s))
    if n then return n end
    if s:match("^[+-]?%d+%.%d*$") or s:match("^[+-]?%d+%f[%D]%.?%d*[eE][+-]?%d+$") then return tonumber(s) + 0.0 end
    return s
  end
  if base == "int" then local n = s:match("^[+-]?%d+$") and math.tointeger(tonumber(s)) if n then return n end
  elseif base == "float" or base == "number" then local n = tonumber(s) if n and s:match("^[+-]?[%d.]") then return base == "float" and n + 0.0 or n end
  elseif base == "string" or base == "path" or base == "glob" then return s
  elseif base == "bool" then if s == "true" then return true elseif s == "false" then return false end
  else throw("unsupported: a script argument of type "..ty) end
  fail("nu::parser::parse_mismatch", "Parse mismatch: expected "..ty..".", "expected "..ty.." for "..name..", got '"..s.."'")
end
function N.runmain(S, D, helps)
  local argv, i, name = S.pos or {}, 1, "main"
  -- subcommands (`def "main sub"`) are reached only when main itself exists
  if not D.main then return NULL end
  while argv[i] and D[name.." "..argv[i]] do name = name.." "..argv[i] i = i + 1 end
  local d = D[name]
  if not d then return NULL end
  -- --help (or -h) among the arguments: the command's help, main named as the script (nu)
  for k = i, #argv do if argv[k] == "--" then break end if (argv[k] == "--help" or argv[k] == "-h") and helps then
    local me = ((S.file or S.arg0 or "main"):match("[^/]+$") or "main")
    local users, info = {}, nil
    for _, h in ipairs(helps) do local u = setmetatable({name = me..h.name:sub(5)}, {__index = h}) users[#users + 1] = u if h.name == name then info = u end end
    if info then vp.write(1, N.helpof(S, info, users).."\n") return NULL end end end
  local byflag, posp, rest = {}, {}, nil
  for _, p in ipairs(d.sig) do
    if p.flag then byflag[p.name] = p if p.short then byflag[p.short] = p end
    elseif p.rest then rest = p else posp[#posp + 1] = p end
  end
  local pos, flags, plain = {}, {}, false
  while i <= #argv do
    local a = argv[i]
    local fl, v
    if not plain then fl, v = a:match("^%-%-?([%a_][%w_%-]*)=(.*)$") fl = fl or a:match("^%-%-?([%a_][%w_%-]*)$") end
    -- (the first --: the end of the flags, itself no argument, nu)
    if a == "--" and not plain then plain = true
    elseif fl then
      local p = byflag[fl]
      if not p then fail("nu::parser::unknown_flag", "The `"..name.."` command doesn't have flag `"..fl.."`.", "unknown flag") end
      if p.switch then flags[p.name] = true
      else
        if v == nil then i = i + 1 v = argv[i] end
        if v == nil then fail("nu::parser::missing_flag_param", "Missing flag argument.", "flag missing "..(p.ty or "any").." argument (--"..p.name..")") end
        flags[p.name] = argval(p.ty, v, "--"..p.name)
      end
    else
      local p = posp[#pos + 1] or rest
      if not p then fail("nu::parser::extra_positional", "Extra positional argument.", "extra positional argument") end
      pos[#pos + 1] = argval(p.ty, a, p.name)
    end
    i = i + 1
  end
  -- a required positional missing from the command line: nu's parse error on its call of main, with main's usage
  local miss = posp[#pos + 1]
  if miss and not miss.opt then
    local u = {name}
    if next(byflag) then u[#u + 1] = "{flags}" end
    for _, p in ipairs(posp) do u[#u + 1] = p.opt and "("..p.name..")" or "<"..p.name..">" end
    if rest then u[#u + 1] = "...("..rest.name..")" end
    fail("nu::parser::missing_positional", "Missing required positional argument.", "missing "..miss.name, "Usage: "..table.concat(u,
        " ").." . Use `--help` for more information.")
  end
  return N.calluser(S, d, NULL, pos, flags)
end

-- output -----------------------------------------------------------------------------------------------
-- noeol: a value's text without its final newline (a script's last value before its main runs)
function N.emit(S, v, noeol)
  if type(v) == "table" then
    local t = v.t
    -- an error value ($e.raw) as a script's output raises it again
    if t == "error" then error(v.e, 0) end
    if t == "bytes" then
      while true do local d = N.bytes_read(v) if d == nil then break end N.write(1, d) end
      return
    end
    if t == "stream" or t == "range" then v = N.collect(v) end
  end
  if v == nil or v == NULL then return end
  N.write(1, N.display(v)..(noeol and "" or "\n"))
end
-- the text `o>` writes for a value, as nu's string coercion: a scalar without a newline, each item of a list
-- followed by a newline (an empty list is one newline), each item of a stream followed by a newline; anything
-- else (null, records, durations, ...) is nu's cant_convert error
local function coerce(v)
  local ty = type(v)
  if ty == "string" then return v elseif ty == "boolean" then return tostring(v) end
  if ty == "number" then if mtype(v) == "integer" then return tostring(v) end return N.fmtfloat_plain(v) end
  if ty == "table" and v.t == "bin" then return v.s end
  if ty == "table" and v.t == "date" then
    local off = v.off or 0
    return os.date("!%Y-%m-%dT%H:%M:%S", v.s + off)..string.format(".%03d", (v.ns or 0) // 1000000)..(off == 0 and "Z" or N.fmtoff(off, true))
  end
  fail("nu::shell::cant_convert", "Can't convert to string.", "can't convert "..N.describe(v).." to string")
end
-- Record keys require UTF-8 text; byte redirections above also accept raw binary.
function N.coerce_string(v)
  local s = coerce(v)
  if not utf8.len(s) then fail("nu::shell::cant_convert", "Can't convert to string.", "can't convert "..N.describe(v).." to string") end
  return s
end
-- the column names of a table literal with computed names: strings as nu coerces them, each used once
function N.colnames(t)
  local seen = {}
  for i = 1, #t do
    local c = coerce(N.val(t[i]))
    if seen[c] then fail("nu::shell::column_defined_twice", "Record field or table column used twice: "..c, "field redefined here") end
    seen[c] = true t[i] = c
  end
  return t
end
local function listtext(l)
  local o = {} for i = 1, #l do o[i] = coerce(l[i]) end
  return table.concat(o, "\n").."\n"
end
local function totext(v)
  if type(v) == "table" then
    if v.t == "bytes" then return v.val or N.bytes_all(v) end
    if v.t == "list" then return listtext(v) end
    if v.t == "stream" then
      local o = {}
      v = N.collect(v)
      for i = 1, #v do local x = v[i] o[i] = (type(x) == "table" and x.t == "list" and listtext(x) or coerce(x)).."\n" end
      return table.concat(o)
    end
  end
  return coerce(v)
end
-- a stream of the streams of an external stage `v` (with its own stderr in pipe `r`):
-- "e" (`e>|`) gives stderr, and stdout goes to `other` (a descriptor, or kept for
-- complete when false); "oe" gives both
local function rdstream(S, v, r, mode, other, staged)
  local P = v.p
  local W = {id=true, errcap=(mode == "e" and other == false)}
  local function side(d) if other then N.write(other, d) else W.errbuf = (W.errbuf or "")..d end end
  function W.read()
    while true do
      -- The process reader also pumps stdin. Let it poll the extra pipe
      -- alongside stdout until the pipe is ready or the process IO ends.
      local d = P.read(r)
      if d then
        if mode == "e" then side(d) else return d end
      elseif r then
        d = vp.read(r)
        if not d or d == "" then vp.close(r) r = nil
        else return d end
      else return nil end
    end
  end
  function W.finish(natural)
    if r then vp.close(r) r = nil end
    if other and other ~= 1 and not staged then vp.close(other) other = nil end
    W.id = nil
    return P.finish(natural)
  end
  if staged then N.flushoutputs(S, staged, W) end
  return {t="bytes", p=W, chk=v.chk, cl=function() if W.id then W.finish(false) end end}
end
-- Resolve a relative capture directory before the script can change directory.
local capturedir = os.getenv("TMPDIR") or "/tmp"
if capturedir:sub(1, 1) ~= "/" then
  local cwd = vp.getcwd()
  if cwd then capturedir = cwd.."/"..capturedir end
end
-- run fn (an internal command, an expression, an external with `e>|`) with its redirections rd ({mode, path}),
-- the streams `pipe` ("e", "oe") sends on, and stderr captured for a `complete` after it (cmpl)
function N.rdcall(S, fn, rd, pipe, cmpl, job)
  -- Bind the output mode for this call only. Other blocks still need the
  -- wrapper to include earlier commands and explicit redirections.
  if type(job) == "table" and job.direct then
    return fn(N.closure(job.direct(pipe == "oe" and "oe" or "cap"), job.np, job.req))
  end
  local efile, ofile
  for _, x in ipairs(rd) do
    local m = x[1]:gsub("a$", "")
    local spec = {path=x[2], app=x[1]:find("a$") ~= nil}
    if m == "e" or m == "oe" then efile = spec end
    if m == "o" or m == "oe" then ofile = spec end
  end
  if pipe == "" then pipe = nil end
  if efile and not pipe then cmpl = false end
  local r, w
  local list
  local outputs <close> = efile and N.outputs()
  local capture <close> = cmpl and not pipe and N.outputs()
  -- With e>| the process reader writes stdout while pulling lazy input.
  local stdout <close> = pipe == "e" and ofile and N.outputs()
  if stdout then
    N.checkoutput(S, ofile.path)
    N.stageoutput(S, stdout, 1, ofile.path, ofile.app)
  end
  if efile then
    -- fn also evaluates the upstream commands, including for a combined redirect.
    N.checkoutput(S, efile.path)
    list = {N.stageoutput(S, outputs, 2, efile.path, efile.app) or {2, efile.app and ">>" or ">", efile.path}}
  elseif capture then
    -- Earlier statements can finish before complete has a process to read.
    local writer, reader = R.tmpfds(capturedir)
    if not writer then throw("Could not buffer stderr: "..tostring(reader)) end
    capture[1] = {w=writer, r=reader}
    list = {{2, ">&", tostring(writer)}}
  elseif pipe then r, w = vp.pipe() if not r then error("pipe: " .. tostring(w), 0) end list = {{2, ">&", tostring(w)}} end
  if not list then
    local v = fn()
    if ofile then N.redir_write(S, ofile.path, totext(v), ofile.app) return NULL end
    return v
  end
  -- print -e is not redirected (nu): it writes to the stderr from before
  local keep, saved = S.nuerr, S.nuerr or vp.save(2)
  S.nuerr = saved
  local v, out
  local ok, e = pcall(R.with, S, list, function()
    v = fn(job)
    if ofile and ofile == efile then N.write(2, totext(v)) out = true end
  end)
  S.nuerr = keep
  if not keep and saved then vp.close(saved) end
  if w then vp.close(w) end
  if ok and outputs and #outputs > 0 then
    if not out and type(v) == "table" and (v.t == "stream" or v.chunks) then v = N.streamoutputs(S, outputs, v)
    else N.flushoutputs(S, outputs, type(v) == "table" and v.p) end
  end
  if not ok then if r then vp.close(r) end error(e, 0) end
  if ofile and not out and pipe ~= "e" then N.redir_write(S, ofile.path, totext(v), ofile.app) out = true end
  if capture then r = capture[1].r end
  if not r then if out then return NULL end return v end
  local isproc = type(v) == "table" and v.t == "bytes" and v.p and v.p.id and not v.pre
  if not isproc then
    -- Forward diagnostics when no external process was returned.
    while true do local d = vp.read(r) if not d or d == "" then break end N.write(2, d) end
    if not capture then vp.close(r) end
    if pipe then fail("nu::shell::error", "Can't redirect stderr of internal command output", "piping stderr only works on external commands") end
    if out then return NULL end
    return v
  end
  if pipe == "oe" then return rdstream(S, v, r, "oe") end
  if pipe == "e" then
    local other = 1
    if ofile then
      if stdout[1] then return rdstream(S, v, r, "e", stdout[1].w, stdout) end
      N.checkoutput(S, ofile.path)
      local fd, er = R.open(S, ofile.path, ofile.app and "a" or "w")
      if not fd then vp.close(r) throw("Could not open "..ofile.path..": "..tostring(er)) end
      other = fd
    elseif cmpl then other = false end
    return rdstream(S, v, r, "e", other)
  end
  capture.pending = true
  v.capture = capture
  return v
end

-- match patterns ------------------------------------------------------------------------------------------
local function inrange(r, x)
  if type(x) ~= "number" then return false end
  if r.fl then return N.fcontains(r, x) end
  local from, to = r.from or 0, r.to
  local inc = r.step and (r.step - from) or ((to and to < from) and -1 or 1)
  if inc > 0 then if x < from then return false end if to and (x > to or (r.excl and x == to)) then return false end
  else if x > from then return false end if to and (x < to or (r.excl and x == to)) then return false end end
  if r.step then local d = (x - from) % math.abs(inc) if d ~= 0 then return false end end
  return true
end
local function pm(p, v, b)
  local k = p.k
  if k == "any" then return true
  elseif k == "var" then b[p.n] = v return true
  elseif k == "lit" then
    local l = p.v
    if type(l) == "table" and l.t == "range" then return inrange(l, v) end
    return N.eq(l, v)
  elseif k == "list" then
    if type(v) ~= "table" or v.t ~= "list" then return false end
    local n = #p
    local ri for i = 1, n do if p[i].k == "rest" then ri = i end end
    if ri then
      if #v < n - 1 then return false end
      for i = 1, ri - 1 do if not pm(p[i], v[i], b) then return false end end
      local tail = n - ri
      for j = 1, tail do if not pm(p[ri + j], v[#v - tail + j], b) then return false end end
      if p[ri].n then local r = list() for i = ri, #v - tail do r[#r + 1] = v[i] end b[p[ri].n] = r end
      return true
    end
    if #v ~= n then return false end
    for i = 1, n do if not pm(p[i], v[i], b) then return false end end
    return true
  elseif k == "rec" then
    if type(v) ~= "table" or v.t ~= "rec" then return false end
    for _, f in ipairs(p) do local x = v.v[f[1]] if x == nil or not pm(f[2], x, b) then return false end end
    return true
  elseif k == "or" then
    for _, a in ipairs(p) do local nb = {} if pm(a, v, nb) then for kk, vv in pairs(nb) do b[kk] = vv end return true end end
    return false
  end
  return false
end
N.pm = pm

-- try/catch ---------------------------------------------------------------------------------------------------
local function errval(e)
  if e.value then return e.value end
  local r = rec() rset(r, "msg", e.msg or "error") return r
end
local function str(x) return type(x) == "string" and x or NULL end
-- nu's error record: msg, debug, raw, rendered, details {msg, labels, code, url, help, inner}, and exit_code for a
-- failed external. Without spans: labels is empty and rendered has no source excerpt; debug is not Rust's Debug text
local function errrec(r)
  local src = errval(r)
  local msg = src.v.msg or "error"
  if type(msg) ~= "string" then msg = N.to_str(msg) end
  local code = r.code or str(src.v.code)
  local help = r.help or str(src.v.help)
  local ev = rec()
  rset(ev, "msg", msg)
  rset(ev, "debug", "Error { code: "..(type(code) == "string" and ("\""..code.."\"") or "None")..", msg: \""..msg.."\" }")
  rset(ev, "raw", {t="error", e=r})
  local o = {"Error: "..(type(code) == "string" and code or "nu::shell::error"), "", "  x "..msg}
  if type(help) == "string" then o[#o + 1] = "  help: "..help end
  rset(ev, "rendered", table.concat(o, "\n").."\n")
  local d = rec()
  rset(d, "msg", msg) rset(d, "labels", list()) rset(d, "code", code) rset(d, "url", str(src.v.url)) rset(d, "help", help)
  local inner = list()
  if type(src.v.inner) == "table" and src.v.inner.t == "list" then for i = 1, #src.v.inner do inner[i] = src.v.inner[i] end end
  rset(d, "inner", inner)
  rset(ev, "details", d)
  if src.v.exit_code ~= nil then rset(ev, "exit_code", src.v.exit_code) end
  return ev
end
N.errrec = errrec
-- an error as nu's: a value nested so deep that a function over it (to json, ==, sort) ran out of stack is an error of
-- the script, which try catches. (The recursion of a def ends at 50 calls.)
function N.scripterr(e)
  if type(e) ~= "string" or not e:find("stack overflow$") then return e end
  local _, r = pcall(fail, "nu::shell::error", "A value or a call is nested too deep", "no stack is left for it")
  return r
end
function N.try(IN, f, catch, pipe)
  local ok, r = pcall(function() return N.val(f()) end)
  if ok then return r end
  r = N.scripterr(r)
  if type(r) == "table" and r.k == "err" and not r.unsup then
    -- A discarded or bound try may have pulled only part of the borrowed stream.
    -- Keep its files protected. An explicit later $in already has a list.
    if pipe and pipe.borrowed and type(IN) == "table" and IN.taken and pipe.borrowed == IN.owner
        and type(IN.value) == "table" and IN.value.t == "stream" then
      if pipe.files then
        pipe.files.failed = true
        addfiles(pipe.parent, pipe.files)
        pipe.files = nil
      end
      N.close(IN.value)
      IN.value = NULL
    end
    if catch == nil then return NULL end
    if type(catch) ~= "table" or catch.t ~= "closure" then
      fail("nu::shell::cant_convert", "Can't convert to Closure.", "can't convert "..N.typeof(catch).." to Closure")
    end
    local ev = errrec(r)
    local v = N.val(catch.f(ev, ev))
    -- the catch block returned the error itself ($e.raw): raised again
    if type(v) == "table" and v.t == "error" then error(v.e, 0) end
    return v
  end
  error(r, 0) -- exit, sig, limit, cancel, break/continue/return tags and internal errors are not ours to catch
end

-- type checks (loose) ------------------------------------------------------------------------------------------
local TY = {
  any=function() return true end,
  int=function(v) return mtype(v) == "integer" end,
  float=function(v) return type(v) == "number" end,
  number=function(v) return type(v) == "number" end,
  string=function(v) return type(v) == "string" end,
  bool=function(v) return type(v) == "boolean" end,
  list=function(v) return type(v) == "table" and v.t == "list" end,
  table=function(v) return type(v) == "table" and v.t == "list" end,
  record=function(v) return type(v) == "table" and v.t == "rec" end,
  closure=function(v) return type(v) == "table" and v.t == "closure" end,
  block=function(v) return type(v) == "table" and v.t == "closure" end,
  duration=function(v) return type(v) == "table" and v.t == "dur" end,
  filesize=function(v) return type(v) == "table" and v.t == "fs" end,
  range=function(v) return type(v) == "table" and v.t == "range" end,
  nothing=function(v) return v == NULL end,
  binary=function(v) return type(v) == "table" and v.t == "bin" end,
  path=function(v) return type(v) == "string" end,
  glob=function(v) return type(v) == "string" end,
  ["cell-path"]=function(v) return type(v) == "string" or mtype(v) == "integer" or (type(v) == "table" and v.t == "cpv") end,
  cellpath=function(v) return type(v) == "string" or mtype(v) == "integer" or (type(v) == "table" and v.t == "cpv") end,
  datetime=function(v) return type(v) == "table" and v.t == "date" end,
  external_arg=function(v) return type(v) == "string" end,
}
-- does v fit the annotation ty
local fits
-- the alternatives of oneof<a, b<c, d>>: split at the commas outside brackets
local function alts(inner)
  local o, depth, st = {}, 0, 1
  for i = 1, #inner do
    local c = inner:sub(i, i)
    if c == "<" then depth = depth + 1 elseif c == ">" then depth = depth - 1
    elseif c == "," and depth == 0 then o[#o + 1] = trim(inner:sub(st, i - 1)) st = i + 1 end
  end
  o[#o + 1] = trim(inner:sub(st))
  return o
end
function fits(ty, v)
  local base = ty:match("^([%w%-_]+)")
  if base == "oneof" then
    for _, a in ipairs(alts(ty:match("^oneof<(.*)>$") or "")) do if fits(a, v) then return true end end
    return false
  end
  local f = TY[base]
  if not f then throw("unsupported: type annotation '"..ty.."'") end
  if base == "float" and mtype(v) == "integer" then return true end
  if v == nil then return true end
  if not f(v) then return false end
  if (base == "list") and ty:find("<") then
    local inner = ty:match("^list<(.*)>$")
    if inner and TY[inner] then for i = 1, #v do if not TY[inner](v[i]) and not (inner == "float" and mtype(v[i]) == "integer") then return false end end end
  end
  return true
end
-- an annotated variable (let x: T = v)
function N.chk(ty, v, name)
  if not fits(ty, v) then fail("nu::shell::type_mismatch", "Type mismatch.", "expected "..ty..", got "..N.describe(v)) end
  return v
end
-- a parameter of a def or closure: checked, and an int given for a float becomes a float (in lists too)
function N.argconv(ty, v, name)
  if not fits(ty, v) then fail("nu::shell::cant_convert", "Can't convert to "..ty..".", "can't convert "..N.describe(v).." to "..ty) end
  if ty == "float" and mtype(v) == "integer" then return v + 0.0 end
  if ty == "list<float>" and type(v) == "table" and v.t == "list" then
    local o = list() for i = 1, #v do o[i] = mtype(v[i]) == "integer" and v[i] + 0.0 or v[i] end return o
  end
  return v
end
function N.cpv(path) return {t="cpv", path=path} end

-- par-each: the compiler supplies an upvalue-free worker; captures and items are copied in, results copied out
function N.par_worker(S, items, f)
  local scope <close> = N.pipeline(S)
  local o = N.list()
  for i = 1, #items do
    local ok, r = pcall(function() local x = items[i] return N.val(f(x, x)) end)
    if ok then o[#o + 1] = r == nil and NULL or r
    elseif type(r) == "table" and r.k == "err" and not r.unsup then return {err=tostring(r.msg)} else error(r, 0) end
  end
  o.files = S.nupipe.files
  return o
end
local function plain(v, d)
  if type(v) ~= "table" then return type(v) ~= "function" end
  if d > 25 or v.t == "closure" or v.t == "stream" or v.t == "bytes" then return false end
  for _, x in pairs(v) do if not plain(x, d + 1) then return false end end
  return true
end
-- run body (upvalue-free code) over chunks in parallel strands; results in order. The first failure seen cancels the
-- rest;
-- its message is kept. Which of several failures is seen first is not defined.
local PAR = [[local S,a=... local f,e=load(a.code,"=parallel","t",R.genv) if not f then return {err=e} end local ok,r=pcall(f,S,a.args) if ok then return {ok=r} end
  if type(r)=="table" and (r.k=="sig" or r.k=="exit") then error(r,0) end return {err=type(r)=="table" and tostring(r.msg or r.m or r.k) or tostring(r)}]]
function N.parallel(S, code, argslist)
  local ids, pos, o, err = {}, {}, {}, nil
  local function stop()
    for i = 1, #ids do vp.kill(ids[i], R.endsig(S)) end
  end
  local ok, e = pcall(function()
    for i = 1, #argslist do
      ids[i] = R.strand(S, R.worker(PAR), nil, false, {code = code, args = argslist[i]})
      pos[i] = i
    end
    while #ids > 0 do
      local k = vp.waitany(ids)
      if not k then
        R.checksig(S)
      else
        local id, at = table.remove(ids, k), table.remove(pos, k)
        local st, r = R.waitfor(S, id)
        local f
        if type(r) == "table" then f = r.__xerr or r.err or (type(r.ok) == "table" and r.ok.err) end
        if not f and st ~= 0 then f = "worker exited with status " .. st end
        if not f and type(r) ~= "table" then f = "the worker's result is lost" end
        if f then
          if not err then
            err = f
            stop()
          end
        else
          o[at] = r.ok
        end
      end
    end
  end)
  if not ok then
    stop()
    for i = 1, #ids do R.waitfor(S, ids[i]) end
    error(e, 0)
  end
  return o, err
end
function N.par_each(S, items, cl, f)
  if f["\0first"] and N.isnull(items) then return NULL end
  if type(items) ~= "table" or items.t ~= "list" then return cl.f(items, items) end
  local par, n, o = f["\0par"], #items, list()
  if not par or n < 2 or os.getenv("NU_PAR") == "seq" or not plain(par.caps, 0) or not plain(items, 0) then
    for i = 1, n do local r = N.val(cl.f(items[i], items[i])) if r ~= NULL and r ~= nil then o[#o + 1] = r end end
    return o
  end
  local nth = math.min(n, mtype(f.threads) == "integer" and f.threads > 0 and f.threads or 4)
  local per, args = (n + nth - 1) // nth, {}
  for lo = 1, n, per do args[#args + 1] = {caps=par.caps, items=table.move(items, lo, math.min(n, lo + per - 1), 1, list())} end
  local res, err = N.parallel(S, par.code, args)
  if err then throw(err) end
  for i = 1, #args do
    if res[i] then addfiles(S.nupipe, res[i].files) end
    for _, v in ipairs(res[i] or {}) do if v ~= NULL then o[#o + 1] = v end end
  end
  return o
end
-- what a compiler may know about the command library: signatures without functions
local sigs
function N.signatures()
  if not sigs then sigs = {} for k, c in pairs(C) do local m = {} for f, v in pairs(c) do if type(v) ~= "function" then m[f] = v end end sigs[k] = m end end
  return sigs
end

return N
