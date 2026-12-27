-- SPDX-License-Identifier: MIT
-- jq [OPTIONS] FILTER [FILES...]: the jq 1.8 command line over the engine in lib/rt/jq.lua (spec/14-jq.md).
-- Originally written by Jan Kotek for Appubox; it follows jq's main.c and util.c (options, the input reader, exit
-- statuses). Runs in-process; unsupported options fail loudly (exit 2), unsupported programs with exit 3.
local R = ...
-- --version: as `jq`, jq's own form (scripts parse "jq-1.x"); as `dialectsh-jq`, dialectsh's name first
local JQVERSION, OWNVERSION = "jq-1.8.2", R.version("jq")
local DIE_TAIL = "Use jq --help for help with command-line options,\nor see the jq manpage, or online docs at https://jqlang.org\n"
local HELP = [[
Usage:	jq [options] <jq filter> [file...]
	jq [options] --args <jq filter> [strings...]
	jq [options] --jsonargs <jq filter> [JSON_TEXTS...]

jq is a tool for processing JSON inputs, applying the given filter to
its JSON text inputs and producing the filter's results as JSON on
standard output. This is dialectsh's in-process jq (target: jq 1.8).

Command options:
  -n, --null-input          use `null` as the single input value;
  -R, --raw-input           read each line as string instead of JSON;
  -s, --slurp               read all inputs into an array and use it as
                            the single input value;
  -c, --compact-output      compact instead of pretty-printed output;
  -r, --raw-output          output strings without escapes and quotes;
      --raw-output0         implies -r and output NUL after each output;
  -j, --join-output         implies -r and output without newline after
                            each output;
  -a, --ascii-output        output strings by only ASCII characters
                            using escape sequences;
  -S, --sort-keys           sort keys of each object on output;
  -C, --color-output        colorize JSON output;
  -M, --monochrome-output   disable colored output;
      --tab                 use tabs for indentation;
      --indent n            use n spaces for indentation (max 7 spaces);
      --unbuffered          flush output stream after each output;
      --stream              emit stream events for each input value,
                            once the whole value is read;
      --stream-errors       enable streaming; error events are refused;
      --seq                 parse input/output as application/json-seq;
  -f, --from-file           load the filter from a file;
      --arg name value      set $name to the string value;
      --argjson name value  set $name to the JSON value;
      --slurpfile name file set $name to an array of JSON values read
                            from the file;
      --rawfile name file   set $name to string contents of file;
      --args                consume remaining arguments as positional
                            string values;
      --jsonargs            consume remaining arguments as positional
                            JSON values;
  -e, --exit-status         set exit status code based on the output;
  -V, --version             show the version;
  -h, --help                show the help;
  --                        terminates argument processing;

  -L directory              search directory for modules;
]]

-- exit by throwing, as the runtime's utilities do (lib/rt/resolve.lua R.luacmd)
local function exit(n) R.throw("exit", n) end
local function errw(...) vp.write(2, table.concat({ ... })) end
local function syserr(e) return (tostring(e or "unknown error"):gsub("^[^:]*: ", "")) end

-- a whole file through vp: -> text | nil, message
local function readfile(path)
  local fd, e = vp.open(path, "r")
  if not fd then return nil, "Could not open " .. path .. ": " .. syserr(e) end
  local t = {}
  while true do
    local d, re = vp.read(fd, 1 << 20)
    if not d then
      vp.close(fd)
      if tostring(re):find("directory") then return nil, "Could not open " .. path .. ": It's a directory" end
      return nil, "Error reading from " .. path
    end
    if d == "" then break end
    t[#t + 1] = d
  end
  vp.close(fd)
  return table.concat(t)
end

local function run(S, args)
  local VERSION = (args[1] or ""):match("dialectsh%-jq$") and OWNVERSION or JQVERSION
  local jq = R.need("jq")
  local o = { named = {}, positional = {}, paths = {}, readfile = readfile }
  local function usage_die(msg) errw("jq: ", msg, "\n", DIE_TAIL); exit(2) end
  local function die(code, msg) errw(msg, "\n"); exit(code) end
  local function unsupported_opt(a) die(2, "jq: " .. R.need("hints").text("jq", a, nil, S)) end
  local function unsupported(what) die(3, "jq: error: " .. R.need("hints").text("jq", what, nil, S)) end
  -- jv_load_file: the whole file (raw) or the array of its JSON values
  local function load_file(path, raw)
    local s, e = readfile(path)
    if not s then return nil, e end
    if raw then return jq.sanitize_utf8(s) end
    local arr = setmetatable({}, jq.ARR)
    local ok, err = pcall(function() for v in jq.parse_json_stream(s) do arr[#arr + 1] = v end end)
    if not ok then return nil, type(err) == "table" and err.parse or tostring(err) end
    return arr
  end
  local function json_arg(text)
    local ok, v = pcall(jq.parse_json, text)
    if ok then return v end
  end

  -- options (main.c: isoptish/isoption; short options may be stacked, -f is a flag: the program is the first
  -- operand, read from that file)
  local seen_named = {}
  local indent, tab, zeroindent = 2, false, false
  local program, files = nil, {}
  local further = nil
  local args_done = false
  local function isoptish(a) return a:sub(1, 1) == "-" and (a:sub(2, 2) == "-" or a:sub(2, 2):match("^%a$") ~= nil) end
  local function add_named(name, get)
    if seen_named[name] then return end
    seen_named[name] = true
    o.named[#o.named + 1] = { name, get() }
  end
  local i = 2
  while i <= #args do
    local a = args[i]
    if args_done or not isoptish(a) then
      if not program then program = a
      elseif further == "strings" then o.positional[#o.positional + 1] = jq.sanitize_utf8(a)
      elseif further == "json" then
        local v = json_arg(a)
        if v == nil then usage_die("invalid JSON text passed to --jsonargs") end
        o.positional[#o.positional + 1] = v
      else files[#files + 1] = a end
    elseif a == "--" then args_done = true
    elseif a:sub(2, 2) == "L" or a == "--library-path" then
      if a == "-L" or a == "--library-path" then
        if i >= #args then errw("-L takes a parameter: (e.g. -L /search/path or -L/search/path)\n", DIE_TAIL); exit(2) end
        i = i + 1
        o.paths[#o.paths + 1] = args[i]
      else
        o.paths[#o.paths + 1] = a:sub(3)
      end
    elseif a:sub(2, 2) == "-" then
      local l = a:sub(3)
      if l == "slurp" then o.slurp = true
      elseif l == "raw-output" then o.raw = true
      elseif l == "raw-output0" then o.raw, o.nolf, o.raw0 = true, true, true
      elseif l == "join-output" then o.raw, o.nolf = true, true
      elseif l == "compact-output" then indent, tab, zeroindent = 0, false, false
      elseif l == "monochrome-output" then o.mono = true
      elseif l == "color-output" then o.color = true
      elseif l == "ascii-output" then o.ascii = true
      elseif l == "unbuffered" then o.unbuffered = true
      elseif l == "sort-keys" then o.sort = true
      elseif l == "raw-input" then o.raw_input = true
      elseif l == "null-input" then o.null_input = true
      elseif l == "from-file" then o.from_file = true
      elseif l == "binary" then
      elseif l == "seq" then o.seq = true
      elseif l == "stream" then o.stream = true
      elseif l == "stream-errors" then o.stream, o.stream_errors = true, true
      elseif l == "tab" then tab = true
      elseif l == "indent" then
        if i >= #args then usage_die("--indent takes one parameter") end
        local n = tonumber(args[i + 1]:match("^([-+]?%d+)$") or "")
        if not n or n < -1 or n > 7 then usage_die("--indent takes a number between -1 and 7") end
        if n == -1 then indent, tab = 2, true else indent, tab = n, false end
        zeroindent = n == 0
        i = i + 1
      elseif l == "exit-status" then o.exit_status = true
      elseif l == "args" then further = "strings"
      elseif l == "jsonargs" then further = "json"
      elseif l == "arg" then
        if i >= #args - 1 then usage_die("--arg takes two parameters (e.g. --arg varname value)") end
        local value = jq.sanitize_utf8(args[i + 2])
        add_named(args[i + 1], function() return value end); i = i + 2
      elseif l == "argjson" then
        if i >= #args - 1 then usage_die("--argjson takes two parameters (e.g. --argjson varname text)") end
        local text = args[i + 2]
        add_named(args[i + 1], function()
          local v = json_arg(text)
          if v == nil then usage_die("invalid JSON text passed to --argjson") end
          return v
        end); i = i + 2
      elseif l == "rawfile" or l == "slurpfile" then
        if i >= #args - 1 then usage_die("--" .. l .. " takes two parameters (e.g. --" .. l .. " varname filename)") end
        local name, path = args[i + 1], args[i + 2]
        add_named(name, function()
          local v, e = load_file(path, l == "rawfile")
          if v == nil then die(2, "jq: Bad JSON in --" .. l .. " " .. name .. " " .. path .. ": " .. e) end
          return v
        end); i = i + 2
      elseif l == "help" then o.help = true; break
      elseif l == "version" then vp.write(1, VERSION .. "\n"); return 0
      elseif l == "debug-dump-disasm" or l == "debug-trace" or l == "debug-trace=all" or l == "build-configuration"
          or l == "run-tests" then
        unsupported_opt(a)
      else usage_die("Unknown option " .. a) end
    else
      -- a stack of short options: each known letter counts once (strchr), anything else makes it unknown
      local count = 0
      local function has(c) if a:find(c, 2, true) then count = count + 1; return true end end
      if has("s") then o.slurp = true end
      if has("r") then o.raw = true end
      if has("j") then o.raw, o.nolf = true, true end
      if has("c") then indent, tab, zeroindent = 0, false, false end
      if has("C") then o.color = true end
      if has("M") then o.mono = true end
      if has("a") then o.ascii = true end
      if has("S") then o.sort = true end
      if has("R") then o.raw_input = true end
      if has("n") then o.null_input = true end
      if has("f") then o.from_file = true end
      if has("b") then end
      if has("e") then o.exit_status = true end
      if has("h") then o.help = true; break end
      if has("V") then vp.write(1, VERSION .. "\n"); return 0 end
      -- (a letter may repeat: -cc is -c)
      local bad = a:sub(2):match("[^srjcCMaSRnfbehV]")
      if bad then usage_die("Unknown option -" .. bad) end
    end
    i = i + 1
  end
  if o.help then vp.write(1, HELP); return 0 end
  -- (-M wins over -C in either order)
  if o.mono then o.color = false end
  if not program then
    if vp.isatty(1) and vp.isatty(0) then
      errw("Usage:\tjq [options] <jq filter> [file...]\n", DIE_TAIL); return 2
    end
    program = "."
  end
  local src = program
  if o.from_file then
    local text, e = load_file(program, true)
    if not text then die(2, "jq: error: " .. e) end
    if text:find("\0", 1, true) then die(2, "jq: program file contains NUL bytes") end
    src = text
  end

  -- compile: every name resolved first, so a compile error leaves no output
  o.origin = o.from_file and program:match("^(.*)/") or "."
  local home = R.get(S, "HOME")
  if #o.paths == 0 and home then o.paths[1] = home .. "/.jq" end
  local ok, prog = pcall(jq.compile, src, o)
  if not ok then
    local e = prog
    if type(e) == "table" and e.k then error(e, 0) end
    if type(e) == "table" and e.compile_errors then
      for _, m in ipairs(e.compile_errors) do errw(m, "\n") end
      local n = #e.compile_errors
      die(3, "jq: " .. n .. " compile " .. (n > 1 and "errors" or "error"))
    end
    if type(e) == "table" and e.unsupported then unsupported(e.unsupported) end
    if type(e) == "table" and e.compile then die(3, "jq: error: " .. e.compile .. "\njq: 1 compile error") end
    die(3, "jq: error: " .. tostring(type(e) == "table" and (e.jqerr or e.parse) or e) .. "\njq: 1 compile error")
  end

  ---------------------------------------------------------------------------------------------------------------
  -- the input reader (util.c jq_util_input_*): the files in turn, read like fgets into a 4096-byte buffer (one
  -- line, or 4095 bytes of a longer one); the line count and file name of an error position are the reader's
  ---------------------------------------------------------------------------------------------------------------
  if #files == 0 then files[1] = "-" end
  local In = { idx = 0, fd = nil, eof = false, fname = nil, line = 0, failures = 0, buf = "", bpos = 1, rdeof = false }
  local parser = (not o.raw_input) and jq.new_parser({ seq = o.seq }) or nil
  local slurped = o.slurp and (o.raw_input and {} or setmetatable({}, jq.ARR)) or nil
  -- the next piece of the current file: a line with its newline, or 4095 bytes; nil at its end
  local function next_piece()
    while true do
      local b, p = In.buf, In.bpos
      local nl = b:find("\n", p, true)
      if nl and nl - p < 4095 then In.bpos = nl + 1; return b:sub(p, nl) end
      if #b - p + 1 >= 4095 then In.bpos = p + 4095; return b:sub(p, p + 4094) end
      if In.rdeof then
        if p > #b then return nil end
        In.bpos = #b + 1; return b:sub(p)
      end
      local d, e = vp.read(In.fd, 65536)
      if not d then
        -- told when what came before it is used up; a value or a line that it cut off is not one
        In.unread, In.rdeof = syserr(e), true
        In.buf, In.bpos = parser and b:sub(p):match("^.*%s") or "", 1
      elseif d == "" then In.rdeof = true
      else In.buf, In.bpos = b:sub(p) .. d, 1 end
    end
  end
  local function tell_unread()
    if not In.unread then return end
    errw("jq: error: ", In.unread, "\n"); In.failures = In.failures + 1
    In.unread = nil
  end
  local function more_pending() return In.bpos <= #In.buf end
  -- -> buffer, is_last
  local function read_more()
    if not In.fd or In.eof then
      if In.fd then
        if In.fd ~= 0 then vp.close(In.fd) end
        In.fd = nil
        tell_unread()
        -- (after the last file its name and line stay: jq's error positions name them)
        if In.idx < #files then In.fname = nil; In.line = 0 end
      end
      while In.idx < #files and not In.fd do
        In.idx = In.idx + 1
        local f = files[In.idx]
        In.fname = nil; In.line = 0; In.eof = false; In.buf, In.bpos, In.rdeof = "", 1, false
        if f == "-" then In.fd = 0; In.fname = "<stdin>"
        else
          local fd, e = vp.open(f, "r")
          In.fname = f
          if fd then
            In.fd = fd
          else
            errw("jq: error: Could not open file ", f, ": ", syserr(e), "\n")
            In.failures = In.failures + 1
          end
        end
      end
    end
    local buf = ""
    if In.fd then
      local piece = next_piece()
      if piece == nil then In.eof = true
      else
        if piece:sub(-1) == "\n" then In.line = In.line + 1
        else
          if not more_pending() and In.rdeof then In.eof = true end
        end
        buf = piece
      end
    end
    return buf, (In.idx == #files and (not In.fd or In.eof))
  end
  local function filename() return In.fname and jq.sanitize_utf8(In.fname) or jq.null end
  -- one input value | nil at the end; raises {parse = msg}
  local function next_input()
    -- (-R: the pieces of a line, joined and made valid UTF-8 once: a character may straddle two pieces)
    local parts, np = nil, 0
    local is_last, has_more = false, false
    repeat
      if not parser then
        local buf; buf, is_last = read_more()
        if In.unread then parts, np = nil, 0 end
        if #buf > 0 then
          if slurped then slurped[#slurped + 1] = buf
          elseif buf:byte(-1) == 10 then
            if np == 0 then return jq.sanitize_utf8(buf:sub(1, -2)) end
            parts[np + 1] = buf:sub(1, -2)
            return jq.sanitize_utf8(table.concat(parts, "", 1, np + 1))
          else
            parts = parts or {}
            np = np + 1; parts[np] = buf
          end
        end
      else
        if parser:remaining() == 0 then
          local buf; buf, is_last = read_more()
          parser:set_buf(buf, not is_last)
        end
        local v = parser:next()
        if slurped then
          has_more = parser:remaining() > 0
          -- (--stream --slurp: an array of the events)
          if v ~= nil and o.stream then for _, e in ipairs(jq.tostream_list(v)) do slurped[#slurped + 1] = e end
          elseif v ~= nil then slurped[#slurped + 1] = v end
        elseif v ~= nil then return v end
      end
    until is_last and not has_more
    if slurped then
      local r = slurped
      slurped = nil
      if not parser then return jq.sanitize_utf8(table.concat(r)) end
      return r
    end
    if np > 0 then return jq.sanitize_utf8(table.concat(parts, "", 1, np)) end
    return nil
  end
  -- --stream: each value read becomes its stream events ([path, leaf] and closing [path]), handed out in turn
  local events, ev_i = nil, 0
  local get_input = next_input
  -- (refuse_stream_error is set below, once the output can be flushed)
  local refuse_stream_error
  if o.stream and not o.slurp then
    get_input = function()
      while true do
        if events and ev_i < #events then ev_i = ev_i + 1; return events[ev_i] end
        local okv, v = pcall(next_input)
        if not okv then
          if o.stream_errors and type(v) == "table" and v.parse and not v.seqwarn then refuse_stream_error(v.parse) end
          error(v, 0)
        end
        if v == nil then return nil end
        events, ev_i = jq.tostream_list(v), 0
      end
    end
  end
  local function position()
    if not In.fname then return "<unknown>" end
    return In.fname .. ":" .. In.line
  end

  ---------------------------------------------------------------------------------------------------------------
  -- output and the run loop (main.c process(): the status of each run; -e looks at the last output)
  ---------------------------------------------------------------------------------------------------------------
  local ob, on = {}, 0
  local werr
  local function flush()
    if on == 0 then return end
    local s = table.concat(ob, "", 1, on)
    ob, on = {}, 0
    local okw, e = vp.write(1, s)
    if not okw and not werr then werr = syserr(e) end
  end
  local outsize = 0
  local function put(s)
    on = on + 1; ob[on] = s; outsize = outsize + #s
    if outsize > 65536 then flush(); outsize = 0 end
  end
  if o.color == nil then local nc = R.get(S, "NO_COLOR") o.color = vp.isatty(1) and (nc == nil or nc == "") end
  local colors, cwarn
  if o.color then colors, cwarn = jq.colors(R.get(S, "JQ_COLORS")) end
  if cwarn then vp.write(2, cwarn) end
  local dumpopts = { indent = indent, pretty = zeroindent, tab = tab, sort = o.sort, ascii = o.ascii, color = colors }
  local ctx = { next_input = get_input, filename = filename, line = function() return In.line end, debug_opts = { indent = 0, sort = o.sort, ascii = o.ascii },
    err = function(s) flush(); vp.write(2, s) end,
    environ = function()
      local list, k = R.environ(S), 0
      -- (the shell keeps no environ order: sorted by name, the same in every run)
      table.sort(list, function(a, b) return a:match("^[^=]*") < b:match("^[^=]*") end)
      return function()
        k = k + 1
        local e = list[k]
        if e then return e:match("^([^=]*)=(.*)$") end
      end
    end }
  local JQ_OK, JQ_OK_NULL_KIND, JQ_ERROR_SYSTEM, JQ_OK_NO_OUTPUT, JQ_ERROR_UNKNOWN = 0, -1, 2, -4, 5
  local halted = false

  local function process(v)
    local ret = JQ_OK_NO_OUTPUT
    local okr, e = pcall(jq.exec, prog, v, function(r)
      if o.raw and type(r) == "string" then
        if o.ascii then put(jq.dump(r, { indent = 0, ascii = true }))
        elseif o.raw0 and r:find("\0", 1, true) then
          error({ jqerr = "Cannot dump a string containing NUL with --raw-output0 option" }, 0)
        else put(r) end
        ret = JQ_OK
      else
        ret = (r == false or r == jq.null) and JQ_OK_NULL_KIND or JQ_OK
        if o.seq then put("\30") end
        put(jq.dump(r, dumpopts))
      end
      if not o.nolf then put("\n") end
      if o.raw0 then put("\0") end
      if o.unbuffered then flush() end
    end, ctx)
    if okr then return ret end
    if type(e) == "table" and e.k then error(e, 0) end
    if type(e) == "table" and e.halt then
      halted = true
      local m = e.jqerr
      ret = e.halt
      flush()
      if type(m) == "string" then vp.write(2, m)
      elseif m ~= jq.null and m ~= nil then vp.write(2, jq.dump(m, { indent = 0 }) .. "\n") end
      return ret
    end
    if type(e) == "table" and e.unsupported then
      flush()
      unsupported(e.unsupported)
    end
    if type(e) == "table" and e.compile then flush(); die(3, "jq: error: " .. e.compile .. "\njq: 1 compile error") end
    if type(e) == "table" and e.jqerr ~= nil then
      flush()
      local m = e.jqerr
      if type(m) == "string" then errw("jq: error (at ", position(), "): ", m, "\n")
      else errw("jq: error (at ", position(), ") (not a string): ", jq.dump(m, { indent = 0 }), "\n") end
      return JQ_ERROR_UNKNOWN
    end
    flush()
    if e == "not enough memory" then e = vp.memwhy() or e end
    die(5, "jq: internal error: " .. tostring(type(e) == "table" and (e.parse or e.jqerr) or e))
  end

  -- (jq's error event names the path where its streaming parser stopped, in that parser's own words, and parsing
  -- goes on after it; this parser reads whole values: refused rather than a different event)
  refuse_stream_error = function(msg)
    flush()
    errw("jq: parse error: ", msg, "\n")
    unsupported("--stream-errors error events")
  end
  local ret = JQ_OK_NO_OUTPUT
  local last_result = -1
  -- (die() exits by an error: the input file is closed on that path too)
  local okm, em = pcall(function()
  if o.null_input then
    ret = process(jq.null)
  else
    while In.failures == 0 do
      local okn, v = pcall(get_input)
      if not okn then
        if type(v) ~= "table" or not v.parse then error(v, 0) end
        if v.seqwarn then
          flush()
          errw("jq: ignoring parse error: ", v.parse, "\n")
          goto continue
        end
        ret = JQ_ERROR_UNKNOWN
        flush()
        errw("jq: parse error: ", v.parse, "\n")
        break
      end
      if v == nil then break end
      ret = process(v)
      if ret <= 0 and ret ~= JQ_OK_NO_OUTPUT then last_result = (ret ~= JQ_OK_NULL_KIND) and 1 or 0 end
      if halted then break end
      ::continue::
    end
  end
  end)
  if In.fd and In.fd ~= 0 then vp.close(In.fd) end
  In.fd = nil
  if not okm then error(em, 0) end
  tell_unread()
  if In.failures ~= 0 then ret = JQ_ERROR_SYSTEM end
  flush()
  if werr then errw("jq: error: writing output failed: ", werr, "\n"); ret = JQ_ERROR_SYSTEM end
  if o.exit_status then
    if ret ~= JQ_OK_NO_OUTPUT then return math.abs(ret) & 0xff end
    if last_result == -1 then return 4 elseif last_result == 0 then return 1 end
    return 0
  end
  return ret > 0 and (ret & 0xff) or 0
end

return { run = run }
