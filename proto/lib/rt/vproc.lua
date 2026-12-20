-- SPDX-License-Identifier: MIT
-- rt/vproc.lua: values <-> processes, on R.proc. Byte streams are values {t="bytes"}. MIT
local N = R.need("value")
local NULL, throw, fail = N.NULL, N.throw, N.fail
local concat = table.concat

local function toline(v)
  if type(v) == "string" then return v.."\n" end
  if type(v) == "table" and (v.t == "rec" or v.t == "list") then return N.to_json(v, true).."\n" end
  if type(v) == "table" and v.t == "bin" then return v.s end
  return N.to_str(v).."\n"
end
local function decode(s)
  if s:find("[%z\128-\255]") and not utf8.len(s) then return N.bin(s) end
  return s
end
local function strip_nl(s) if s:sub(-1) == "\n" then s = s:sub(1, -2) if s:sub(-1) == "\r" then s = s:sub(1, -2) end end return s end
-- a table, list, record or range as nu 0.117 sends it to an external (spec/05, D2): its bordered text, a list's with
-- a newline after it. A stream goes a page of PAGE items at a time, the index running on. Other scalars send nothing
local PAGE = 1000
local function tablesource(inp, name)
  local VT0 = R.need("vtable")
  -- a refusal of the layout names the external whose input it was
  local VT = {render = function(x, opts)
    local ok, r = pcall(VT0.render, x, opts)
    if ok then return r end
    if type(r) == "table" and r.k == "err" and type(r.msg) == "string" and r.msg:find("^unsupported:") and name then
      throw(r.msg.."; it arose laying out the value piped into external '"..name.."' as nu's table text")
    end
    error(r, 0)
  end}
  local t = inp.t
  if t == "rec" or t == "list" or t == "range" then
    local text = VT.render(inp)
    if t ~= "rec" then text = text.."\n" end
    return function() local d = text text = nil return d end
  end
  local nx, cl = N.iter(inp)
  local base, done = 0, false
  return function()
    if done then return nil end
    local page = N.list()
    while #page < PAGE do local v = nx() if v == nil then done = true break end page[#page + 1] = v end
    if #page == 0 and base > 0 then return nil end
    local text = VT.render(page, {base = base}).."\n"
    base = base + #page
    return text
  end, cl
end
-- any value as a lazy chunk source (S: an external; nil for the sh bridge)
local function source(inp, S, name)
  if inp == nil or inp == NULL then return nil end
  if type(inp) == "table" and inp.t == "bytes" then return function(side) return N.bytes_read(inp, side) end, function() N.close(inp) end end
  if type(inp) == "string" or (type(inp) == "table" and inp.t == "bin") then
    local s = type(inp) == "string" and inp or inp.s
    return function() local d = s s = nil return d ~= "" and d or nil end
  end
  if S and R.need("vconfig").external(S) == "table" then
    local t = type(inp) == "table" and inp.t
    if t == "rec" or t == "list" or t == "range" or t == "stream" then return tablesource(inp, name) end
    -- any other scalar: an empty input
    return function() return nil end
  end
  local it, c = N.iter(inp)
  return function() local v = it() if v == nil then return nil end return toline(v) end, c
end
-- $env.LAST_EXIT_CODE: the status of the last external that ended a statement, or failed one (nu; not one read by
-- complete or by a command after it). Set as the external sets it: no scope takes it back
local function lastexit(S, st) if S and math.type(st) == "integer" then S.vars.LAST_EXIT_CODE = {v=tostring(st), x=true, e=true, nv=st} end end
local function check(st, o, S)
  if o.tty or (o.chk and st ~= 0) then lastexit(S, st) end
  if o.chk and st ~= 0 then
    fail("nu::shell::non_zero_exit_code", "External command had a non-zero exit code", "exited with code "..st, nil, {{"exit_code", st}}, true)
  end
end
local function outputfd(path, fd, e)
  if e == true then fail("nu::shell::io::permission_denied", "Permission denied", "denied by policy", "'"..path.."': the policy denies writing it") end
  if not fd then
    local dir = path:match("^(.*)/[^/]*$")
    if dir and dir ~= "" and not vp.stat(dir) then
      fail("nu::shell::io::directory_not_found", "Directory not found", "Directory not found", "'"..dir.."' does not exist")
    end
    if tostring(e):find("Permission denied", 1, true) then
      fail("nu::shell::io::permission_denied", "Permission denied", "Permission denied", "'"..path.."': permission denied")
    end
    fail("nu::shell::error", "Could not open "..path, tostring(e), "'"..path.."': "..tostring(e))
  end
  return fd
end
-- Some redirects are installed before lazy input is pulled. Spool writes to existing
-- regular files until all the inputs are known. Pipes and devices stay live.
local function closeoutputs(outputs)
  outputs.pending = false
  for _, out in ipairs(outputs) do
    if out.held then vp.close(out.held) out.held = nil end
    if out.w then vp.close(out.w) vp.close(out.r) out.w = nil end
  end
end
local output_mt = {__gc=closeoutputs, __close=function(outputs, err)
  if err or not outputs.pending then closeoutputs(outputs) end
end}
function N.outputs() return setmetatable({}, output_mt) end
function N.stageoutput(S, outputs, fd, path, append)
  local st = vp.stat(path)
  if not st or st.type ~= "f" then return nil end
  local w, r = R.tmpfds(os.getenv("TMPDIR") or "/tmp")
  if not w then throw("Could not buffer output: "..tostring(r)) end
  local out = {w=w, r=r, path=path, append=append}
  outputs[#outputs + 1] = out
  -- Authorize the requested operation now. Hold the file without truncating
  -- it so a change of directory or a rename cannot retarget the commit.
  out.held = outputfd(path, R.open(S, path, "a", append and ">>" or ">"))
  out.st = require("dfs").fstat(out.held)
  out.real = vp.realpath(path)
  if not out.st or not out.real then throw("Could not resolve output: "..path) end
  return {fd, ">&", tostring(w)}
end
-- A returned process can still be writing stderr. Its finish owns the descriptors.
function N.flushoutputs(S, outputs, p)
  if not p or not p.id then
    for _, out in ipairs(outputs) do N.redir_write(S, out.path, out.r, out.append, nil, nil, out) end
    return
  end
  local finish = p.finish
  function p.finish(natural)
    if not p.id then return finish(natural) end
    local files <close> = outputs
    files.pending = false
    local status = finish(natural)
    N.flushoutputs(S, files)
    return status
  end
  outputs.pending = true
end
-- Lazy commands can discover more inputs on every pull. Commit staged stderr
-- on EOF or early close, and discard it if a pull fails.
function N.streamoutputs(S, outputs, v)
  if v.chunks then return N.bstream(N.streamoutputs(S, outputs, v.chunks)) end
  local nx, cl = N.iter(v)
  local function finish()
    if not outputs.pending then return end
    local files <close> = outputs
    files.pending = false
    if cl then cl() end
    N.flushoutputs(S, files)
  end
  outputs.pending = true
  return N.stream(function()
    if not outputs.pending then return nil end
    local files <close> = outputs
    local row = nx()
    if row == nil then finish() end
    return row
  end, finish)
end
local function launch(S, sp, inp)
  if not sp.rd or type(inp) ~= "table" or not (inp.t == "stream" or inp.p or inp.chunks) then return R.proc(S, sp) end
  local outputs <close> = N.outputs()
  local dup, rest = {}, {}
  for _, rd in ipairs(sp.rd) do
    local redirect
    if rd[2] == ">" or rd[2] == ">>" then redirect = N.stageoutput(S, outputs, rd[1], rd[3], rd[2] == ">>") end
    if redirect then dup[#dup + 1] = redirect else rest[#rest + 1] = rd end
  end
  if #dup == 0 then return R.proc(S, sp) end
  local p
  sp.rd = rest
  R.with(S, dup, function() p = R.proc(S, sp) end)
  if not p then throw("Could not redirect output") end
  N.flushoutputs(S, outputs, p)
  return p
end
local function start(S, sp, inp, o)
  -- an external gets nu's table text (D2); the sh bridge keeps lines and JSON lines
  sp.input, sp.inclose = source(inp, sp.argv and S, sp.argv and sp.argv[1])
  sp.out, sp.err, sp.rd, sp.pipeerr = not o.tty and not o.noout, o.err, o.rd, o.pipeerr
  local p = launch(S, sp, inp)
  if o.tty then while p.read() do end check(p.finish(true), o, S) return NULL end
  return {t="bytes", p=p, S=S, name=sp.argv and sp.argv[1], chk=o.chk, noout=o.noout, cl=function() if p.id then p.finish(false) end end}
end

-- a string that travels as bytes (str join, to csv, open): printed without a trailing newline
function N.bstr(s, asstring) return {t="bytes", pre=s, val=s, exact=true, asstring=asstring} end
-- Text produced on demand keeps its final newline and owns the upstream close.
function N.bstream(chunks)
  return {t="bytes", chunks=chunks, asstring=true, cl=function() N.close(chunks) end}
end
function N.bytes_read(x, side)
  if x.pre then local d = x.pre x.pre = nil return d end
  if x.chunks then
    if not x.cl then return nil end
    local d = x.chunks.nx()
    if d == nil then N.close(x) end
    return d
  end
  if not x.p or not x.p.id then return nil end
  local d, ready = x.p.read(side)
  if ready then return nil, true end
  if d == nil then local st = x.p.finish(true) if not x.checked then x.checked = true check(st, x, x.S) end end
  return d
end
-- the whole byte stream as one string; untrusted, an external's output is capped as nu open caps a file (64 MiB)
local MAXREAD = 1 << 26
function N.bytes_all(x)
  local t, n, cap = {}, 0, x.p and vp.untrusted()
  while true do
    local d = N.bytes_read(x)
    if d == nil then break end
    n = n + #d
    if cap and n > MAXREAD then
      if x.cl then x.cl() end
      throw((x.name or "external") .. ": its output is larger than " .. MAXREAD .. " bytes (the cap of a value read when untrusted)")
    end
    t[#t + 1] = d
  end
  return concat(t)
end
function N.bytes_val(x)
  if x.val == nil then x.val = x.chunks and N.bytes_all(x) or decode(strip_nl(N.bytes_all(x))) end
  return x.val
end

-- run any resolvable command with optional input; o: {tty, chk, err, rd}
-- fails when the command does not exist (nu looks it up before converting the arguments to strings)
function N.extchk(S, argv)
  -- (a path that is no executable file is not found either, nu)
  local a1 = argv[1] local st = a1:find("/", 1, true) and vp.stat(a1)
  if a1:find("\0", 1, true) or not R.resolve(S, a1, true) or (st and (st.type ~= "f" or not vp.access(a1, "x"))) then
    R.hook(S, {kind="exec", argv=argv, cmd=nil})
    local near = R.pure("suggest").near(argv[1], N.signatures and N.signatures() or N.C)
    fail("nu::shell::external_command", "External command failed", "Command `"..argv[1].."` not found",
        near and "Did you mean `"..near.."`?" or "`"..argv[1].."` is neither a Nushell built-in or a known external command")
  end
end
function N.ext(S, argv, inp, o)
  o = o or {}
  N.extchk(S, argv)
  for i = 2, #argv do if type(argv[i]) == "string" and argv[i]:find("\0", 1, true) then
    fail("nu::shell::io::invalid_input", "I/O error", "Invalid input parameter",
        "Could not start the external command: argument "..(i - 1).." holds a NUL byte")
  end
end
  for _, rd in ipairs(o.rd or {}) do
    if rd[2] == ">" or rd[2] == ">>" then N.checkoutput(S, rd[3]) end
  end
  if o.tty and (inp == nil or inp == NULL) then -- last stage, no input: inline in this strand
    local st
    if o.rd then R.with(S, o.rd, function(S2) st = R.exec(S2, argv, nil, true) end) st = st or 1
    else st = R.exec(S, argv, nil, true) end
    check(st, o, S)
    return NULL
  end
  return start(S, {argv=argv}, inp, o)
end
-- another dialect as a byte stage, with a fresh state holding the exported variables
function N.sh(S, src, inp, o)
  local S2 = R.newstate()
  for k, v in pairs(S.vars) do if v.x then S2.vars[k] = {v=v.v, x=true} end end
  S2.vars.IFS, S2.vars.OPTIND = {v=" \t\n"}, {v="1"}
  S2.cwd, S2.pid, S2.arg0 = S.cwd, S.pid, "sh"
  return start(S, {src=src, dialect="sh", state=S2}, inp, o or {})
end
function N.complete(S, inp)
  if type(inp) ~= "table" or inp.t ~= "bytes" or not inp.p then throw("Complete only works with external commands") end
  local capture <close> = inp.capture
  if capture then capture.pending = false end
  local p, out = inp.p, {}
  local r = N.rec()
  while true do local d = p.read() if d == nil then break end out[#out + 1] = d end
  local st = p.finish(true) local sig = p.sig
  -- The last command may still write diagnostics after closing stdout.
  if capture then
    local chunks, n = {}, 0
    while true do
      local d, e = vp.read(capture[1].r, 65536)
      if not d then throw("Could not read stderr: "..tostring(e)) end
      if d == "" then break end
      n = n + #d
      if n > MAXREAD then throw("complete: stderr is larger than "..MAXREAD.." bytes") end
      chunks[#chunks + 1] = d
    end
    p.errcap, p.errbuf = true, concat(chunks)
  end
  -- (a death by a signal: its negated number (nu))
  if sig and sig > 0 and st == 128 + sig then st = -sig end
  if not inp.noout then N.rset(r, "stdout", decode(concat(out))) end
  if inp.p.errcap then N.rset(r, "stderr", decode(p.errbuf or "")) end
  N.rset(r, "exit_code", st)
  return r
end
-- text is a string or the read descriptor of a buffered redirect.
-- charge(): called once the file is open, before a byte is written (save's write budget); an error closes the file
function N.redir_write(S, path, text, append, charge, inp, out)
  N.checkoutput(S, path, inp, out)
  local mode, fd = append and "a" or "w"
  if out then fd = outputfd(path, vp.openheld(out.held, mode))
  else fd = outputfd(path, R.open(S, path, mode)) end
  if charge then local ok, ce = pcall(charge) if not ok then vp.close(fd) error(ce, 0) end end
  -- (a failed write is the command's error, as nu's: a full disk is no_storage_space, not a quiet partial file)
  local ok, we, wno = true
  if type(text) == "number" then ok, we, wno = require("dfs").copy(text, fd)
  elseif text ~= "" then ok, we, wno = vp.write(fd, text) end
  local cok, ce, cno = vp.close(fd)
  if ok and not cok then ok, we, wno = false, ce, cno end
  if not ok then
    if wno == 28 or wno == 122 then fail("nu::shell::io::no_storage_space", "I/O error", "No storage space", "The error occurred at '"..path.."'") end
    fail("nu::shell::error", "Could not write "..path, tostring(we), "'"..path.."': "..tostring(we))
  end
end
-- a write that fails: a closed pipe ends the script as SIGPIPE would (141), a closed descriptor drops the text (as
-- nu), a full device or another error is an I/O error
function N.write(fd, s)
  if s == "" then return true end
  local ok, e, no = vp.write(fd, s)
  if ok then return true end
  if no == 32 then error({k="exit", n=141}, 0) end
  if no == 9 then return true end
  local what = fd == 1 and "stdout" or fd == 2 and "stderr" or "the output"
  if no == 28 then fail("nu::shell::io::no_storage_space", "I/O error", "No storage space", "Writing to "..what.." failed") end
  fail("nu::shell::io::io_error", "I/O error", tostring(e), "Writing to "..what.." failed")
end
return N
