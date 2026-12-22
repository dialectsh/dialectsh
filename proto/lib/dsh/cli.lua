-- SPDX-License-Identifier: MIT
-- dsh sublanguage `cli(args) { … }`: the option parser of spec/16 §6.5, checked when the script compiles. MIT
-- One declaration per line: `usage "…"`, `about "…"`, `version "…"`, an option (`-j, --jobs N: int = 4 "help"`) or a
-- positional argument (`SRC...: file "help"`, `DEST`, `NAME?`). The block becomes a table the runtime reads
-- (lib/pure/dcli.lua, through __d.cli); its value is a record of the fields. `cli` is a soft block name (spec/16 L7):
-- a script that declares `cli` keeps it as a name. Without arguments (`cli { }`) it reads the script's args.
local sub, find, match = string.sub, string.find, string.match
local M = {}
local TYPES = {int = true, number = true, string = true, file = true, choice = true, count = true, list = true, bool = true}
-- the field of a long option or a positional: --dry-run -> dryRun, SRC_DIR -> srcDir
-- an integer literal in dsh's integers (-2^63 to 2^63 - 1; Lua reads one past them as a Double), or nil
local function int64(v) local n = find(v, "^%-?%d+$") and tonumber(v) if math.type(n) == "integer" then return n end end
local function camel(s) s = s:lower() return (s:gsub("[-_](%w)", function(c) return c:upper() end)) end
M.camel = camel
-- the text of a "…" literal: \" \\ \n \t; no templates
local function dstr(raw)
  return (raw:gsub("\\(.)", function(c) return c == "n" and "\n" or c == "t" and "\t" or c end)) end
M.block = {args = true, soft = true, what = "option parser",
  parse = function(C, b)
    local src, fail, span = C.src, C.fail, C.span or function() end
    local p = b.open + 1
    local spec = {opts = {}, pos = {}, line = C.lineof(b.open)}
    local fields, names = {}, {}
    local function ws() p = match(src, "^[ \t]*()", p) end
    -- a "…" literal; p at its opening quote
    local function str()
      local a, e = p, p + 1
      while true do local c = sub(src, e, e)
        if c == "" or c == "\n" then fail(a, "C1", "unfinished string", c == "") end
        if c == "\\" then e = e + 2 elseif c == '"' then break else e = e + 1 end end
      span("dq", a, e) p = e + 1 return dstr(sub(src, a + 1, e - 1)) end
    local function eol(what) ws() local c = sub(src, p, p)
      if sub(src, p, p + 1) == "//" then p = find(src, "\n", p, true) or #src + 1 return end
      if c ~= "\n" and c ~= "}" and c ~= "" and c ~= "\r" then
        fail(p, "C2", "cli: " .. what .. " ends here; one declaration per line (unexpected '" .. c .. "')")
      end
    end
    local function field(f, at)
      if fields[f] then
        fail(at, "C3", "cli: two declarations give the field '" .. f .. "' (line " .. fields[f] .. ")")
      end fields[f] = C.lineof(at)
    end
    while true do
      p = match(src, "^[ \t\r\n;]*()", p)
      local c = sub(src, p, p)
      if c == "" then fail(b.open, "C1", "unfinished cli block", true) end
      if c == "}" then break end
      if sub(src, p, p + 1) == "//" then p = find(src, "\n", p, true) or #src + 1 goto continue end
      local at = p
      local w = match(src, "^[%a_][%w_]*", p)
      if w and (w == "usage" or w == "about" or w == "version") and find(src, '^[ \t]+"', p + #w) then
        span("keyword", p, p + #w - 1) p = p + #w ws()
        if spec[w] then fail(at, "C3", "cli: " .. w .. " is given twice") end
        spec[w] = str() eol(w)
        goto continue end
      do
        local d = {at = at, line = C.lineof(at)}
        if c == "-" then
          -- option names: -v, --verbose, --[no-]color, separated by ','
          while true do
            local neg = match(src, "^%-%-%[no%-%]([%w][%w-]*)", p)
            local long = neg or match(src, "^%-%-([%w][%w-]*)", p)
            local short = not long and match(src, "^%-(%w)%f[^%w-]", p)
            if neg then if d.l then fail(p, "C2", "cli: two long names") end d.l, d.neg = neg, true span("keyword", p, p + #neg + 6) p = p + #neg + 7
          elseif long then
            if d.l then
              fail(p, "C2", "cli: two long names for one option; one long name, and a short one: -v, --verbose")
            end d.l = long span("keyword", p, p + #long + 1) p = p + #long + 2
            elseif short then if d.s then fail(p, "C2", "cli: two short names for one option") end d.s = short span("keyword", p, p + 1) p = p + 2
            else fail(p, "C2", "cli: an option name expected (-x, --name or --[no-]name)") end
            ws() if sub(src, p, p) ~= "," then break end p = p + 1 ws() end
          if d.l == "help" or d.l == "version" then
            fail(at, "C3", "cli: " .. (d.l == "version" and "--version comes with version \"1.2\""
                or "--help is built in: it shows the help (and -h, unless an option takes it)"))
          end
          -- every spelling the parser takes, --no-color of --[no-]color too, belongs to one option
          for _, n in ipairs{d.s and "-" .. d.s or false, d.l and "--" .. d.l or false, d.neg and "--no-" .. d.l or false} do if n then
            local o = names[n]
            if o then
              fail(at, "C3", "cli: " .. n .. " is declared twice (line " .. o.line .. (o.neg and ", as --[no-]" .. o.l or "") .. ")")
            end
            names[n] = {line = C.lineof(at), neg = d.neg and n == "--no-" .. d.l, l = d.l} end end
          d.f = d.l and camel(d.l) or d.s
          local meta = match(src, "^%u[%u%d_]*", p)
          if meta then d.meta = meta p = p + #meta ws() end
        else
          local meta = match(src, "^%u[%u%d_]*", p)
          if not meta then
            fail(p, "C2", "cli: a declaration is usage, about, version, an option (-x, --name) or a positional argument in capitals (FILE, SRC..., NAME?)")
          end
          d.meta, d.posl = meta, true p = p + #meta
          if sub(src, p, p + 2) == "..." then d.many = true p = p + 3 elseif sub(src, p, p) == "?" then d.opt = true p = p + 1 end
          d.f = camel(meta) ws() end
        field(d.f, at)
        -- : type
        if sub(src, p, p) == ":" then p = p + 1 ws()
          local t = match(src, "^%a+", p)
          if not t or not TYPES[t] then
            fail(p, "C4", "cli: a type is int, int(a..b), number, string, file, choice(a|b), count, list or bool")
          end
          span("type", p, p + #t - 1) p = p + #t d.t = t
          if sub(src, p, p) == "(" then
            local inner = match(src, "^%(([^)\n]*)%)", p) if not inner then fail(p, "C4", "cli: an unfinished '('") end
            if t == "int" then local lo, hi = match(inner, "^%s*(%-?%d+)%s*%.%.%s*(%-?%d+)%s*$")
              if not lo then fail(p, "C4", "cli: int(a..b) takes a range of integers: int(1..19)") end
              d.lo, d.hi = int64(lo), int64(hi)
              if not d.lo or not d.hi then
                fail(p, "C4", "cli: int(" .. inner .. ") is past dialectsh's integers (64 bits, -9223372036854775808 to 9223372036854775807)")
              end
              if d.lo > d.hi then fail(p, "C4", "cli: int(" .. inner .. ") is an empty range") end
          elseif t == "choice" then
            d.ch = {}
            for x in (inner .. "|"):gmatch("([^|]*)|") do
              x = x:match("^%s*(.-)%s*$")
              if not find(x, "^[%w][%w._-]*$") then
                fail(p, "C4", "cli: a choice is a word: choice(tar|zip)")
              end d.ch[#d.ch + 1] = x
            end
              if #d.ch < 2 then fail(p, "C4", "cli: choice(a|b) needs two or more words") end
            else fail(p, "C4", "cli: " .. t .. " takes nothing in ( )") end
            p = p + #inner + 2
          elseif t == "choice" then fail(p, "C4", "cli: choice needs its words: choice(tar|zip)") end
          ws() end
        local t = d.t
        if d.posl then
          if not t then
            d.t = "string"
          elseif t == "count" or t == "bool" or t == "list" then
            fail(at, "C4", "cli: a positional argument is not a " .. t .. (t == "list" and "; NAME... takes several" or ""))
          end
        else
          if not t then d.t = d.meta and "string" or "bool"
          elseif (t == "count" or t == "bool") and d.meta then fail(at, "C4", "cli: a " .. t .. " option takes no value, so it has no " .. d.meta)
          elseif t ~= "count" and t ~= "bool" and not d.meta then d.meta = t == "list" and "VALUE" or t == "int" and "N" or t:upper() end
          if d.neg and d.t ~= "bool" then fail(at, "C4", "cli: --[no-]" .. d.l .. " is a bool") end end
        -- = default
        if sub(src, p, p) == "=" then p = p + 1 ws()
          if d.posl and not d.opt then fail(at, "C4", "cli: a default is for an optional argument (NAME?)") end
          if d.t == "count" or d.t == "list" then fail(at, "C4", "cli: a " .. d.t .. " starts empty; it has no default") end
          if sub(src, p, p + 1) == "${" then local fr, e = C.expr(p + 1) d.dexpr = fr p = e
          -- a quoted default is literal text: one with ${…} or $name in it would keep them silently, so it is refused
          elseif sub(src, p, p) == '"' then
            local start = p
            d.dlit = str()
            if find(sub(src, start, p - 1), "%$[%a_{]") then
              fail(start, "C4", "cli: a quoted default is literal text, so its $ would stay as written; for a computed one write = ${ \"…${env.X}…\" }")
            end
        else
          local v = match(src, d.t == "choice" and "^[%w][%w._-]*" or "^%-?[%w._]+", p)
          if not v then
            fail(p, "C4", "cli: a default is a number, a word, \"text\", true, false or ${ expression }")
          end
            span(find(v, "^%-?%d") and "num" or "word", p, p + #v - 1) p = p + #v d.dlit = v end
          -- a literal default must fit the type
          local v = d.dlit
          if v ~= nil then
            if d.t == "file" and v == "" then
              fail(at, "C4", 'cli: a file default cannot be empty; use "." for the current directory')
            elseif d.t == "bool" then if v ~= "true" and v ~= "false" then fail(at, "C4", "cli: a bool's default is true or false") end d.dlit = v == "true"
          elseif d.t == "int" then
            local n = int64(v)
            if not n then
              fail(at, "C4", "cli: the default '" .. v .. "' is not an integer"
                  .. (find(v, "^%-?%d+$") and " in dialectsh's 64 bits (-9223372036854775808 to 9223372036854775807)" or ""))
            end
              if d.lo and (n < d.lo or n > d.hi) then fail(at, "C4", "cli: the default " .. v .. " is outside " .. d.lo .. ".." .. d.hi) end d.dlit = n
            elseif d.t == "number" then if not find(v, "^%-?%d+%.?%d*$") then fail(at, "C4", "cli: the default '" .. v .. "' is not a number") end d.dnum = v
          elseif d.t == "choice" then
            local ok = false
            for _, x in ipairs(d.ch) do
              if x == v then
                ok = true
              end
            end
            if not ok then
              fail(at, "C4", "cli: the default '" .. v .. "' is not one of " .. table.concat(d.ch, ", "))
            end
          end
        end
          ws() end
        if sub(src, p, p) == '"' then d.help = str() end
        eol(d.posl and "the argument " .. d.meta or "the option")
        if d.posl then spec.pos[#spec.pos + 1] = d else spec.opts[#spec.opts + 1] = d end
      end
      ::continue::
    end
    local many = 0
    for _, d in ipairs(spec.pos) do
      if d.many then
        many = many + 1
        if many > 1 then
          fail(d.at, "C3", "cli: one argument may take several (NAME...), not two")
        end
      end
    end
    if C.span then C.span("cli", b.open + 1, p - 1) end
    return spec, p + 1 end,
  lower = function(C, b, spec)
    local q, F, J = C.q, C.F, C.J
    -- (-2^63 has no Lua literal of its own)
    local function lit(v)
      if v == nil then
        return "nil"
      end
      if type(v) == "string" then
        return q(v)
      end
      if v == math.mininteger then
        return "(-9223372036854775807 - 1)"
      end
      return tostring(v)
    end
    local function item(d)
      local o = F(0, "{f = " .. q(d.f) .. ", t = " .. q(d.t) .. ", s = " .. lit(d.s) .. ", l = " .. lit(d.l) .. ", meta = " .. lit(d.meta)
          .. ", help = " .. lit(d.help) ..
        ", neg = " .. lit(d.neg) .. ", many = " .. lit(d.many) .. ", opt = " .. lit(d.opt) .. ", lo = " .. lit(d.lo) .. ", hi = " .. lit(d.hi) ..
        (d.ch and ", ch = {" .. table.concat((function()
          local t = {} for i, x in ipairs(d.ch) do
            t[i] = q(x)
          end return t
        end)(), ", ") .. "}" or "") .. ", def = ")
      -- a computed default is a thunk: it runs only when the default is used, and its value is checked then
      if d.dexpr then
        o = J(o, "function() return ", d.dexpr, " end, lazy = true")
      elseif d.dnum then
        o = J(o, "__d.jn(" .. q(d.dnum) .. ")")
      else
        o = J(o, lit(d.dlit))
      end
      if d.dexpr or d.t == "file" then o = J(o, ", line = " .. d.line) end
      return J(o, ", hasdef = " .. tostring(d.dexpr ~= nil or d.dlit ~= nil or d.dnum ~= nil) .. "}") end
    local o = F(b.line, "__d.cli({line = " .. spec.line .. (C.tasks and ", tasks = true" or "") .. ", usage = " .. lit(spec.usage) .. ", about = "
        .. lit(spec.about) .. ", version = " .. lit(spec.version) .. ", opts = {")
    for i, d in ipairs(spec.opts) do if i > 1 then o = J(o, ", ") end o = J(o, item(d)) end
    o = J(o, "}, pos = {")
    for i, d in ipairs(spec.pos) do if i > 1 then o = J(o, ", ") end o = J(o, item(d)) end
    o = J(o, "}}, ")
    local args = b.args or {}
    if #args > 1 then C.fail(b.open, "C5", "cli(args) takes one list of arguments") end
    if args[1] then o = J(o, args[1]) else o = J(o, "__d.args") end
    o = J(o, ", __d.print, __d.eprintln, __d.exit, __d)")
    o.call = true return o end}
return M
