-- SPDX-License-Identifier: MIT
-- rt/vhelp.lua: nu's help (`help NAME`, `NAME --help`) and `scope commands` / `scope aliases`. MIT
-- The parser tells these commands of the user's commands and aliases visible where they are called (nu/gen
-- declinfo, the hidden flag "\0scope"): {kind="custom"|"extern", id, name, d, x, cat, terms, params={{n, k, ty, opt,
-- short, d, def}}, io={{in, out}}, ex={{d, x, r}}} or {kind="alias", id, name, exp, target=<info or builtin name>}.
-- nu's own commands come from nu/sigdata.lua (signatures) and nu/helpdata.lua (texts), loaded on first use.
local N = R.need("value")
local C = N.C
local NULL, throw, fail, list, rec, rset = N.NULL, N.throw, N.fail, N.list, N.rec, N.rset
local concat = table.concat

local function def(name, o, fn) o.name = name o.fn = fn o.ins = o.ins or "any" o.pos = o.pos or {} C[name] = o end

local SIG, HELP, IDS
local function sigdata() if not SIG then SIG = R.need("../nu/sigdata").cmds end return SIG end
local function helpdata() if not HELP then HELP = R.need("../nu/helpdata").cmds end return HELP end
-- a built-in's decl id: its place among nu's commands by name (user commands come after them)
local function builtin_ids()
  if not IDS then
    IDS = {}
    local names = {}
    for k in pairs(sigdata()) do names[#names + 1] = k end
    table.sort(names)
    for i, k in ipairs(names) do IDS[k] = i - 1 end
    IDS[0] = #names
  end
  return IDS
end
local function userid(info) return builtin_ids()[0] + info.id end

-- a built-in as an info like the parser's, from the generated data
local KIND = {b="built-in", k="keyword", c="custom"}
-- The parser accepts nu's full signatures. For these commands show only the implemented options,
-- excluding options accepted as no-ops or recognized only to give a diagnostic.
local partial = {
  ansi={}, cd={}, pwd={}, cp={progress=true}, mv={}, rm={}, mkdir={}, mktemp={}, glob={}, ls={threads=true},
  ["path relative-to"]={}, first={}, last={}, lines={}, ignore={}, collect={}, ["load-env"]={}, ["with-env"]={},
  print={}, help={}, ["nu-check"]={["as-module"]=true}, exit={},
  ["from csv"]={}, ["from tsv"]={}, ["to csv"]={}, ["to tsv"]={}, ["to json"]={tabs=true},
  ["to nuon"]={tabs=true, indent=true}, ["to md"]={["per-element"]=true, center=true,
    ["escape-md"]=true, ["escape-html"]=true, ["escape-all"]=true},
  get={["ignore-case"]=true}, select={}, reject={}, uniq={}, transpose={["ignore-titles"]=true},
  find={}, save={}, ["str length"]={}, rename={}, ["split words"]={}, ["split column"]={}, ["split row"]={},
  ["split chars"]={}, ["str index-of"]={}, ["str replace"]={}, parse={}, ["into bool"]={}, ["into string"]={},
  ["into binary"]={}, ["into datetime"]={}, ["format date"]={}, ["encode base64"]={}, ["path exists"]={},
  describe={}, ["to text"]={}, ["to toml"]={}, ["to yaml"]={}, ["from yaml"]={}, ["url parse"]={},
  ["table"]={width=true, ["expand-deep"]=true, flatten=true, ["flatten-separator"]=true, collapse=true,
    abbreviated=true, list=true, icons=true}
}
-- Narrow the generated signatures for display only. The parser still needs the full catalog.
local omit_input = {
  ["split chars"]={["list<string>"]=true}, ["split words"]={["list<string>"]=true},
  ["math log"]={range=true}, ["into binary"]={datetime=true}, ["into string"]={binary=true},
  ["url parse"]={record=true, table=true}, fill={filesize=true, ["list<filesize>"]=true},
  ["into bool"]={nothing=true}, ["sort-by"]={record=true},
  ["into datetime"]={any=true, nothing=true}, ["format date"]={any=true, nothing=true}
}
local description = {
  cp="Copy files.", mkdir="Create directories and any missing parent directories.", mv="Move files or directories.",
  mktemp="Create a temporary file or directory.", whoami="Get the current username.", uname="Return system information.",
  first="Return the first rows or bytes of the input.", last="Return the last rows or bytes of the input.",
  take="Take the first n elements or bytes.", skip="Skip the first n elements or bytes.",
  drop="Remove rows or bytes from the end of the input.", chunks="Divide a list, table or binary input into chunks of `chunk_size`.",
  ignore="Discard the output of the previous command.", help="Show help for a command or alias.",
  which="Find a program file, alias or custom command by name. Supply command names; no arguments yields no rows.",
  append="Append one value or the contents of one list to the input list or table."
}
local function builtin(name)
  local r = sigdata()[name]
  if not r then return nil end
  local h = helpdata()[name] or {}
  local pd = h.p or {}
  local ps = {}
  -- The runtime has a dedicated encode utf8 command, no generic encoding argument.
  local pos, flags = r.p, r.f
  if name == "encode" then pos, flags = nil, nil end
  for _, p in ipairs(pos or {}) do
    local ty = p[2]
    if C[name] and ty == "oneof<int, filesize>" then ty = "int" end
    ps[#ps + 1] = {n=p[1], k="positional", ty=ty, opt=p[3] == 1, d=pd[p[1]]}
  end
  local no_paths = r.r and r.r[2] == "cell-path" and C[name] and not C[name].rest
  if r.r and not no_paths and name ~= "append" and name ~= "sleep" then
    local desc = name == "help" and "The command or alias name." or pd[r.r[1]]
    ps[#ps + 1] = {n=r.r[1], k="rest", ty=r.r[2], d=desc}
  end
  local omit, supported = partial[name], C[name] and C[name].flags
  for _, f in ipairs(flags or {}) do
    if name == "print" and f[1] == "no-newline" then
      ps[#ps + 1] = {n="", k="switch", short="n", d=pd["--no-newline"]}
    elseif not omit or (supported and supported[f[1]] and not omit[f[1]]) then
      local desc, ty, choices = pd["--"..f[1]], f[3] or nil
      if name == "touch" and f[1] == "date" then
        desc = "Use YYYY-MM-DD, YYYY-MM-DD HH:MM, YYYY-MM-DDTHH:MM[:SS] or @seconds (nonnegative integer). The :SS field can take one suffix such as .123, Z or +01:00."
      end
      if name == "to nuon" and f[1] == "raw" then desc = "Remove whitespace between values." end
      if name == "error make" and f[1] == "unspanned" then desc = "Accepted without effect; source labels are still shown." end
      if name == "into duration" and f[1] == "unit" then desc = "Unit to scale integer or float input, or numeric text without a unit." end
      if name == "into datetime" and f[1] == "format" then desc = "Parse text with the given format string." end
      if name == "into datetime" and f[1] == "timezone" then
        desc = "Use UTC (u), local (l) or a zone name such as Europe/Prague for timestamps and formatted input."
      end
      if name == "table" and f[1] == "theme" then choices, desc = "rounded", "Use the rounded theme." end
      if name == "table" and f[1] == "index" then choices, ty, desc = "<true|false>", "bool", "Show or hide the index column." end
      ps[#ps + 1] = {n=f[1], k=f[3] and "named" or "switch", ty=ty, choices=choices, short=f[2] ~= "" and f[2] or nil, req=f[4] == 1, d=desc}
    end
  end
  local io = {}
  for _, t in ipairs(r.io or {}) do
    local input, output = t[1], t[2]
    if name == "into cell-path" and input:match("^table<") then input = "table<value: any, optional: bool>" end
    if name == "mv" then output = "nothing" end
    if (name == "first" or name == "last") and input == "binary" then output = "int | binary | nothing" end
    if name == "into bool" and input == "list<any>" then output = "list<bool>" end
    if name == "into string" and input == "range" then output = "list<string>" end
    -- math log maps a whole record without a cell path.
    local needs_path = no_paths and name ~= "math log" and (input == "record" or input == "table")
    if not needs_path and not (omit_input[name] and omit_input[name][input]) then io[#io + 1] = {input, output} end
  end
  local extra, terms = h.x or "", h.s
  if name == "first" or name == "last" then
    extra = "With a count, binary input returns binary. Without a count, it returns one byte as an integer or nothing for empty input."
  elseif name == "touch" then
    extra = "Use at most one of --reference, --timestamp and --date."
  elseif name == "help" then
    extra = "A definition named `help` handles explicit calls to `help`. Built-in commands still use their own help for --help."
  elseif name == "reject" then
    extra = "Use `skip` or `drop` to remove rows from the start or end. Use `select` to keep specific columns."
  elseif name == "path relative-to" then
    extra = "The argument must be a prefix of the input path by components. Both paths must be absolute or both relative."
  elseif name == "load-env" or name == "with-env" then
    extra = "Values are set as given, without applying $env.ENV_CONVERSIONS. Pass PATH as a list and convert text explicitly. Prefix environment assignments also keep text values unchanged. A config record updates the configuration."
  elseif name == "error make" then
    extra = "Pass a string message or a record with a required string `msg` and optional string `code` and `help` fields. A `label` record may supply `text`. Piped caught errors are ignored; errors are not automatically chained. The --unspanned switch is accepted without effect and source labels are still shown."
  elseif name == "into string" then
    extra = "A range produces a stream of strings. Binary values are rejected. Use `decode` (for example `decode utf-8`) to turn binary data into a string."
  elseif name == "open" then
    extra = "A visible def named `from xyz` can read .xyz files. Dotenv files such as .env.local accept simple KEY=value lines and whole-line comments. Use --raw for other syntax."
  elseif name == "into datetime" then
    extra = "Without --format, use YYYY-MM-DD, optionally followed by T or a space and HH:MM[:SS]. A time can end in Z, UTC or a numeric offset such as +01:00. An integer or a string of digits gives nanoseconds since 1970-01-01 UTC."
  elseif name == "date to-timezone" then
    extra, terms = "Use UTC, local, a numeric offset or a zone name such as Europe/Prague.", "tz, transform, convert, UTC"
  elseif name == "into cell-path" then
    extra = "Use a list of strings, integers or records. A record needs a string or integer value and may set optional to true. Case-insensitive members are unsupported."
  elseif name == "encode" then
    extra = "Use `encode utf8` for UTF-8 bytes or `encode base64` for Base64 text."
  elseif name == "decode" then
    extra = "The encoding defaults to utf-8. Both utf-8 and utf8 are accepted."
  elseif name == "encode base64" then
    extra = "Use the standard Base64 alphabet with padding."
  end
  return {kind=KIND[r.k], builtin=true, name=name, d=description[name] or h.d or "", x=extra, cat=r.c, terms=terms, params=ps, io=io, ex={},
    const=r.x or false}
end

-- a small table in nu's rounded style: header row centred, cells padded by one space
local function width(s) return utf8.len(s) or #s end
local function boxtable(head, rows, index)
  local cols = {}
  if index then cols[1] = "#" end
  for _, h in ipairs(head) do cols[#cols + 1] = h end
  if #head == 0 and rows[1] then for _ = 1, #rows[1] do cols[#cols + 1] = "" end end
  local cells = {}
  for i, r in ipairs(rows) do
    local c = {}
    if index then c[1] = tostring(i - 1) end
    for _, x in ipairs(r) do c[#c + 1] = x end
    cells[i] = c
  end
  local w = {}
  for j, h in ipairs(cols) do
    w[j] = width(h)
    for _, c in ipairs(cells) do if width(c[j]) > w[j] then w[j] = width(c[j]) end end
  end
  local function rule(l, m, r)
    local o = {}
    for j = 1, #cols do o[j] = string.rep("─", w[j] + 2) end
    return l..concat(o, m)..r
  end
  local function row(c, centre)
    local o = {}
    for j = 1, #cols do
      local x = c[j] or ""
      local pad = w[j] - width(x)
      if centre then o[j] = " "..string.rep(" ", pad // 2)..x..string.rep(" ", pad - pad // 2).." "
      else o[j] = " "..x..string.rep(" ", pad).." " end
    end
    return "│"..concat(o, "│").."│"
  end
  local o = {rule("╭", "┬", "╮")}
  if #head > 0 then o[#o + 1] = row(cols, true) o[#o + 1] = rule("├", "┼", "┤") end
  for _, c in ipairs(cells) do o[#o + 1] = row(c) end
  o[#o + 1] = rule("╰", "┴", "╯")
  return o
end

-- a value as nu shows it in a help example: scalars as text, a list or record as a table
local function cell(v)
  if type(v) == "table" and v.t == "list" then return "[list "..#v.." item"..(#v == 1 and "" or "s").."]" end
  if type(v) == "table" and v.t == "rec" then return "{record "..#v.k.." field"..(#v.k == 1 and "" or "s").."}" end
  return N.to_str(v)
end
local function showvalue(v)
  if type(v) == "table" and v.t == "list" then
    local cols, istable = {}, #v > 0
    for _, r in ipairs(v) do if type(r) ~= "table" or r.t ~= "rec" then istable = false break end end
    if istable then
      local seen = {}
      for _, r in ipairs(v) do for _, k in ipairs(r.k) do if not seen[k] then seen[k] = true cols[#cols + 1] = k end end end
      local rows = {}
      for i, r in ipairs(v) do local c = {} for j, k in ipairs(cols) do c[j] = r.v[k] == nil and "" or cell(r.v[k]) end rows[i] = c end
      return boxtable(cols, rows, true)
    end
    local rows = {}
    for i, x in ipairs(v) do rows[i] = {cell(x)} end
    return boxtable({}, rows, true)
  end
  if type(v) == "table" and v.t == "rec" then
    local rows = {}
    for i, k in ipairs(v.k) do rows[i] = {k, cell(v.v[k])} end
    return boxtable({}, rows, false)
  end
  local o = {}
  for line in (N.to_str(v).."\n"):gmatch("(.-)\n") do o[#o + 1] = line end
  return o
end

local function defaulttext(v)
  if type(v) == "string" then return "'"..v.."'" end
  return N.to_nuon(v)
end
local function usage(info)
  if info.builtin and info.name == "encode" then return "encode utf8 " end
  local o = {info.name}
  for _, p in ipairs(info.params) do if p.k == "switch" or p.k == "named" then o[#o + 1] = "{flags}" break end end
  for _, p in ipairs(info.params) do
    if p.k == "positional" then
      local kw, rest = (p.ty or ""):match('^"([^"]+)" (.*)$')
      if kw then o[#o + 1] = p.opt and "("..kw.." <"..p.n..">)" or kw.." <"..p.n..">"
      else o[#o + 1] = p.opt and "("..p.n..")" or "<"..p.n..">" end
    end
  end
  for _, p in ipairs(info.params) do if p.k == "rest" then o[#o + 1] = "...("..p.n..")" end end
  return concat(o, " ").." "
end

-- the help text of a command (an info), and the subcommands visible (infos of user commands)
local function helptext(info, users)
  local o = {}
  local function add(s) o[#o + 1] = s end
  if info.kind == "alias" then
    add("Alias for `"..info.exp.."`\n\nAlias: "..info.name.."\n\nExpansion:\n  "..info.exp.."\n\n")
    local tg = info.target
    if type(tg) == "string" then tg = builtin(tg) end
    if tg then add(helptext(tg, users)) end
    return concat(o)
  end
  if info.d ~= "" then add(info.d.."\n\n") end
  if info.x ~= "" then add(info.x.."\n\n") end
  local terms = info.terms
  if type(terms) == "table" then terms = #terms > 0 and concat(terms, ", ") or nil end
  if terms and terms ~= "" then add("Search terms: "..terms.."\n\n") end
  add("Usage:\n  > "..usage(info).."\n\n")
  -- subcommands: nu's own, and the user's (marked custom)
  local subs, pre = {}, info.name.." "
  for k in pairs(sigdata()) do
    if k:sub(1, #pre) == pre and (C[k] or info.kind == "keyword") then
      subs[#subs + 1] = {k, description[k] or (helpdata()[k] or {}).d or ""}
    end
  end
  for _, u in ipairs(users or {}) do
    if u.kind ~= "alias" and u.name:sub(1, #pre) == pre then subs[#subs + 1] = {u.name.." (custom)", u.d, u.name} end
  end
  if #subs > 0 then
    table.sort(subs, function(a, b) return (a[3] or a[1]) < (b[3] or b[1]) end)
    add("Subcommands:\n")
    for _, s in ipairs(subs) do add("  "..s[1].." - "..s[2].."\n") end
    add("\n")
  end
  local hint = info.builtin and info.name == "into datetime" and "Show date formats and options" or "Display the help message for this command"
  add("Flags:\n  -h, --help: "..hint.."\n")
  for _, p in ipairs(info.params) do
    if p.k == "switch" or p.k == "named" then
      local l = "  "
      if p.short then
        l = l.."-"..p.short..(p.choices and " "..p.choices or "")
        if p.n ~= "" then l = l..", " end
      end
      if p.n ~= "" then l = l.."--"..p.n end
      if p.req then l = l.." (required parameter)" end
      if p.k == "named" then l = l.." "..(p.choices or "<"..(p.ty or "any")..">") end
      if p.d and p.d ~= "" then l = l..": "..p.d end
      if p.def ~= nil then l = l.." (default: "..defaulttext(p.def)..")" end
      add(l.."\n")
    end
  end
  add("\nCommand Type:\n  > "..(info.kind == "extern" and "external" or info.kind).."\n\n")
  local ps = {}
  for _, p in ipairs(info.params) do
    if p.k == "positional" then
      local kw, sh = (p.ty or ""):match('^"([^"]+)" (.*)$')
      local l = kw and ('  "'..kw..'" + <'..sh..">") or ("  "..p.n.." <"..(p.ty or "any")..">")
      if p.opt then
        l = l..": "..(p.d or "")..(p.def ~= nil and " (optional, default: "..defaulttext(p.def)..")" or " (optional)")
      elseif p.d and p.d ~= "" then l = l..": "..p.d end
      ps[#ps + 1] = l
    end
  end
  for _, p in ipairs(info.params) do
    if p.k == "rest" then ps[#ps + 1] = "  ..."..p.n.." <"..(p.ty or "any")..">"..((p.d and p.d ~= "") and ": "..p.d or "") end
  end
  if #ps > 0 then add("Parameters:\n"..concat(ps, "\n").."\n\n") end
  if info.kind ~= "keyword" then
    local io = info.io
    if #io == 0 then io = {{"any", "any"}} end
    local rows = {}
    local split = info.builtin and (info.name == "split chars" or info.name == "split words")
    for i, t in ipairs(io) do rows[i] = {t[1], split and "list of strings" or t[2]} end
    add("Input/output types:\n  "..concat(boxtable({"input", "output"}, rows, true), "\n  ").."\n\n")
  end
  if #info.ex > 0 then
    add("Examples:\n")
    for _, e in ipairs(info.ex) do
      add("  "..e.d.."\n  > "..e.x.."\n")
      if e.r ~= nil and e.r ~= NULL then add("  "..concat(showvalue(e.r), "\n  ").."\n") end
      add("\n")
    end
  end
  return concat(o)
end

-- `NAME --help`
function N.helpof(S, info, users)
  if type(info) == "string" then
    local b = builtin(info)
    if not b then throw("unsupported: help of '"..info.."'") end
    info = b
  end
  return helptext(info, users)
end

def("help", {ins="none", rest="string"}, function(S, inp, a, f)
  if #a == 0 then throw("unsupported: help without a command name (this nu shows the help of one command)") end
  local name = concat(a, " ")
  local users = f["\0scope"] or {}
  for i = #users, 1, -1 do
    if users[i].name == name then return helptext(users[i], users) end
  end
  local b = builtin(name)
  if not b then fail("nu::shell::error", "Not found.", "did not find anything under this name") end
  return helptext(b, users)
end)

-- `scope commands`: one row per command, nu's columns
local PCOLS = {"parameter_name", "parameter_type", "syntax_shape", "is_optional", "short_flag", "description", "completion", "parameter_default"}
local function prow(name, kind, shape, opt, short, d, default)
  local r = rec()
  local v = {name, kind, shape, opt, short, d, NULL, default}
  for i, c in ipairs(PCOLS) do rset(r, c, v[i] == nil and NULL or v[i]) end
  return r
end
local function signatures(info)
  local sigs = rec()
  local io = info.io
  if #io == 0 then io = {{"any", "any"}} end
  for _, t in ipairs(io) do
    local rows = list()
    rows[#rows + 1] = prow(NULL, "input", t[1], false)
    for _, k in ipairs{"positional", "rest", "flag"} do
      for _, p in ipairs(info.params) do
        local isflag = p.k == "switch" or p.k == "named"
        if (k == "flag" and isflag) or p.k == k then
          if isflag then
            rows[#rows + 1] = prow(p.n ~= "" and p.n or p.short, p.k, p.k == "named" and (p.ty or "any") or NULL, not p.req, p.short, p.d, p.def)
          else
            rows[#rows + 1] = prow(p.n, p.k, p.ty or "any", p.k == "rest" or p.opt or false, NULL, p.d, p.def)
          end
        end
      end
    end
    rows[#rows + 1] = prow(NULL, "output", t[2], false)
    if sigs.v[t[1]] == nil then rset(sigs, t[1], rows) end
  end
  return sigs
end
local function cmdrow(info, id)
  local r = rec()
  local terms = info.terms
  if type(terms) == "table" then terms = concat(terms, ", ") end
  local exs = list()
  for i, e in ipairs(info.ex) do exs[i] = N.recof{{"description", e.d}, {"example", e.x}, {"result", e.r == nil and NULL or e.r}} end
  local cols = {
    {"name", info.name}, {"category", info.cat or "default"}, {"signatures", signatures(info)}, {"description", info.d},
    {"examples", exs}, {"attributes", list()}, {"type", info.builtin and info.kind or (info.kind == "extern" and "external" or "custom")},
    {"is_sub", info.name:find(" ", 1, true) ~= nil}, {"is_const", info.const or false}, {"creates_scope", false},
    {"extra_description", info.x}, {"search_terms", terms or ""}, {"complete", NULL}, {"deprecation_info", list()},
    {"decl_id", id},
  }
  for _, c in ipairs(cols) do rset(r, c[1], c[2]) end
  return r
end
def("scope commands", {ins="none"}, function(S, inp, a, f)
  local users, byname = f["\0scope"] or {}, {}
  for _, u in ipairs(users) do if u.kind ~= "alias" then byname[u.name] = u end end
  local names = {}
  for k in pairs(sigdata()) do if not byname[k] then names[#names + 1] = k end end
  for k in pairs(byname) do names[#names + 1] = k end
  table.sort(names)
  local o = list()
  local ids = builtin_ids()
  for _, k in ipairs(names) do
    local u = byname[k]
    if u then o[#o + 1] = cmdrow(u, userid(u))
    else o[#o + 1] = cmdrow(builtin(k), ids[k]) end
  end
  return o
end)
def("scope aliases", {ins="none"}, function(S, inp, a, f)
  local o = list()
  local ids = builtin_ids()
  for _, u in ipairs(f["\0scope"] or {}) do
    if u.kind == "alias" then
      local tg = u.target
      local tid = type(tg) == "table" and userid(tg) or (type(tg) == "string" and ids[tg]) or NULL
      o[#o + 1] = N.recof{{"name", u.name}, {"expansion", u.exp}, {"description", "Alias for `"..u.exp.."`"}, {"decl_id", userid(u)},
          {"aliased_decl_id", tid or NULL}}
    end
  end
  return o
end)

-- nu-check: whether a file, or the string piped in, parses (fe_nu.check); with --debug a parse error is printed
-- and the command fails. Parsing as a module is not done
def("nu-check", {ins="manual", pos={"any"}, flags={debug={short="d"}, ["as-module"]={short="m"}}, out="value"}, function(S, inp, a, f)
  if f["as-module"] then fail("nu::shell::error", "unsupported: nu-check --as-module") end
  local src, name
  local p = a[1]
  if p ~= nil and p ~= NULL then
    name = N.to_str(p)
    local fd, e = R.open(S, name, "r")
    if e == true then throw("denied by policy: "..name) end
    if not fd then fail("nu::shell::io::file_not_found", "File not found", "File not found", "'"..name.."' does not exist") end
    N.inputfile(S, name, require("dfs").fstat(fd))
    local t = {}
    while true do local d, why = vp.read(fd)
      if not d then vp.close(fd) fail("nu::shell::io::io_error", "I/O error", tostring(why), "Reading '"..name.."' failed") end
      if d == "" then break end t[#t + 1] = d end
    vp.close(fd)
    src = concat(t)
  else
    local v = N.val(N.input(S, inp))
    if type(v) ~= "string" then fail("nu::shell::error", "unsupported: nu-check of a "..N.describe(v)) end
    src, name = v, "source"
  end
  local e, text, unsup = R.frontend("nu").check(src, name, {commands=N.signatures()})
  if unsup then fail("nu::shell::error", unsup.m) end
  if not e then return true end
  if not f.debug then return false end
  N.write(S.nuerr or 2, text.."\n")
  fail("nu::shell::error", "Failed to parse content", "Found : "..tostring(e.m))
end)

return N
