-- SPDX-License-Identifier: MIT
-- Load zsh functions on demand, under the emulation in which they were marked.
local J = R.need("zsh_opts")
local X, Z, absolute = J.X, J.Z, J.absolute
local restore, snapshot, stickysame, stickyset = J.restore, J.snapshot, J.stickysame, J.stickyset

function Z.findautoload(S, name, file, fallback)
  if type(file) == "table" then file = file.path end
  if not file then return end
  if file ~= true then
    local st = vp.stat(file)
    if st and st.type == "f" then return absolute(S, file) end
    if not fallback then return end
  end
  local fp = Z.get(S, "fpath")
  if type(fp) ~= "table" then fp = {fp} end
  for _, dir in ipairs(fp) do
    local path = (dir == "" and "." or dir) .. "/" .. name
    local st = vp.stat(path)
    if st and st.type == "f" then return absolute(S, path) end
  end
end
-- Comments and blank lines around a sole definition are common in plugin files.
local function onlydefinition(src, name)
  local p = R.frontend("bash").parse.new(src, {zsh = true})
  local found = false
  while true do
    local commands = p.one()
    if not commands then return found end
    for _, node in ipairs(commands) do
      if found or node.t ~= "func" or node.n ~= name then return false end
      found = true
    end
  end
end

-- A ksh-style file runs once in the function frame, then calls the function it defined.
-- Keep it dormant even after autoload +X. R.defun stores only the entry point, without upvalues.
local function initialize(S)
  R.bx.Z.kshinit(S)
end

function Z.kshinit(S)
  local name = S.fstack[#S.fstack].name
  local body = S.zinit[name]
  S.zinit[name], S.funcs[name] = nil, nil
  R.fnload(body)(S)
  if not S.funcs[name] then
    J.say(S, name .. ": function not defined by file")
    return R.status(S, 1)
  end
  return R.fnload(S.funcs[name])(S)
end

local function zload(S, name, file, src, style)
  local ok, def = pcall(onlydefinition, src, name)
  if not ok then R.nomem(def) end
  if ok and def then
    X.eval(S, src, file)
  else
    X.eval(S, name .. "() {\n" .. src .. "\n}", file, 0)
    if S.funcs[name] and (style == "ksh" or not style and J.opt(S, "kshautoload")) then
      S.zinit = S.zinit or {}
      S.zinit[name] = S.funcs[name]
      R.defun(S, name, initialize)
    end
  end
end

-- The autoloadable zmathfunc library registers ordinary functions -M entries.
function Z.aggregate(S)
  local name = S.fstack[#S.fstack].name:match("([^_]+)$")
  local value = name == "sum" and 0 or nil
  for _, arg in ipairs(S.pos) do
    local x = tonumber(arg)
    if not x then
      vp.write(2, "invalid number: " .. arg .. "\n")
      R.status(S, 2)
      return
    end
    if name == "sum" then value = value + x
    elseif not value or name == "min" and x < value or name == "max" and x > value then value = x end
  end
  S.zresult = value or 0
  R.status(S, 0)
end

local function zmathfunc(S)
  for _, name in ipairs({"min", "max", "sum"}) do
    local impl = "zsh_math_func_" .. name
    R.defun(S, impl, function(state) R.bx.Z.aggregate(state) end)
    R.bx.zmathdef(S, {"functions", "-M", name, name == "sum" and "0" or "1", "-1", impl})
  end
  R.status(S, 0)
end

-- colors: zsh's Misc function. It fills color (and colour) with the SGR codes by name and the names by code, and
-- fg, fg_bold, fg_no_bold, bg, bg_bold and bg_no_bold with the escape sequences by colour name
local hues = {"black", "red", "green", "yellow", "blue", "magenta", "cyan", "white"}
function Z.colors(S)
  local flat, seen = {}, {}
  local function put(k, v)
    if seen[k] then return end
    seen[k] = true
    flat[#flat + 1] = k
    flat[#flat + 1] = v
  end
  local codes = {"00", "none", "01", "bold", "02", "faint", "22", "normal", "03", "italic", "23", "no-italic",
    "04", "underline", "24", "no-underline", "05", "blink", "25", "no-blink", "07", "reverse", "27", "no-reverse",
    "08", "conceal", "28", "no-conceal"}
  local names = {}
  for i, hue in ipairs(hues) do names[#names + 1], names[hue] = hue, i - 1 end
  names[#names + 1], names.default = "default", 9
  for _, hue in ipairs(names) do
    local n = names[hue]
    for _, x in ipairs({"3" .. n, hue, "4" .. n, "bg-" .. hue}) do codes[#codes + 1] = x end
  end
  for i = 1, #codes, 2 do put(codes[i], codes[i + 1]) put(codes[i + 1], codes[i]) end
  for _, hue in ipairs(names) do put("fg-" .. hue, "3" .. names[hue]) end
  for _, grey in ipairs({"grey", "gray"}) do
    put(grey, "30") put("fg-" .. grey, "30") put("bg-" .. grey, "40")
    names[#names + 1], names[grey] = grey, 0
  end
  local sets = {fg = {"", "3"}, fg_bold = {"01;", "3"}, fg_no_bold = {"22;", "3"},
    bg = {"", "4"}, bg_bold = {"01;", "4"}, bg_no_bold = {"22;", "4"}}
  local function store(name, list)
    X.BB.typeset(S, {"typeset", "-gA", name})
    X.setarr(S, name, false, function() return list end, "A")
  end
  store("color", flat)
  store("colour", flat)
  for _, set in ipairs({"fg", "fg_bold", "fg_no_bold", "bg", "bg_bold", "bg_no_bold"}) do
    local list, how = {}, sets[set]
    for _, hue in ipairs(names) do
      list[#list + 1] = hue
      list[#list + 1] = "\27[" .. how[1] .. how[2] .. names[hue] .. "m"
    end
    store(set, list)
  end
  X.BB.typeset(S, {"typeset", "-g", "reset_color=\27[00m", "bold_color=\27[01m"})
  return 0
end

-- functions of zsh's library that this runtime has built in: there once autoloaded, as in zsh, and not before
local library = {
  colors = function(S) R.status(S, R.bx.Z.colors(S)) end,
  zmathfunc = zmathfunc,
  ["is-at-least"] = function(S) R.status(S, R.bx.Z.versioncheck(S, S.pos)) end,
  ["add-zsh-hook"] = function(S) R.status(S, R.bx.Z.addhook(S, S.pos)) end
}

function Z.autoload(S, name, requireFile)
  local mark = S.zauto[name]
  local file = Z.findautoload(S, name, mark)
  if not file then
    -- +X probes for a definition file. Bundled implementations are a
    -- fallback for invocation when the function path has no definition.
    if requireFile then return end
    if mark and mark.path == true and library[name] then
      S.zauto[name] = nil
      R.defun(S, name, library[name])
    end
    return
  end
  local src = R.source(S, file)
  if not src then return end
  S.zauto[name] = nil
  local sticky = S.zfemu and S.zfemu[name]
  local previous = S.zsticky
  local saved
  if sticky and not stickysame(sticky, previous) then
    saved = snapshot(S)
    stickyset(S, sticky)
    S.zsticky = sticky
  end
  local aliases = S.zo.aliases
  if mark.noalias then S.zo.aliases = false end
  local previousload = S.zloading
  S.zloading = {name = name, src = src}
  local ok, err = pcall(zload, S, name, file, src, mark.style)
  S.zloading = previousload
  S.zo.aliases = aliases
  if saved then
    S.zsticky = previous
    restore(S, saved)
  end
  if not ok then error(err, 0) end
  if S.funcs[name] then
    if sticky then S.zfemu[name] = sticky end
    S.fsrc[name] = file
  end
end

-- Function bodies are saved in the shared shell deparser's four-space block format.
-- Zsh displays the inside of that block, using tabs unless -x requests spaces.
function Z.functiontext(S, name, indent, parameter)
  local mark = S.zauto and S.zauto[name]
  local unit = indent and string.rep(" ", indent) or "\t"
  if mark and not S.funcs[name] then
    local cmd = "builtin autoload -X" .. (mark.noalias and "U" or "")
    if parameter then return cmd end
    local flag = mark.style == "ksh" and "k" or mark.style == "zsh" and "z" or ""
    return unit .. "# undefined\n" .. unit .. cmd .. flag
  end
  if not S.funcs[name] then return end
  local body = S.ftext and S.ftext[name] or ""
  local traced = not parameter and S.ztrace and S.ztrace[name]
  return Z.formatbody(body, unit, traced)
end

function Z.formatbody(body, unit, traced)
  local inner = body:match("^{ *\n(.*)\n}$")
  if not inner then return body end
  local out = {}
  if traced then out[1] = unit .. "# traced" end
  for line in (inner .. "\n"):gmatch("([^\n]*)\n") do
    local spaces, text = line:match("^( *)(.*)$")
    local prefix = string.rep(unit, #spaces // 4)
    text = text:gsub("{ $", "{")
    if text:match("^if ") or text:match("^elif ") then
      text = text:gsub("; then$", "\n" .. prefix .. "then")
    end
    out[#out + 1] = prefix .. text:gsub("([^\\;]);$", "%1")
  end
  return table.concat(out, "\n")
end

function Z.tracefunctions(S, a)
  S.ztrace = S.ztrace or {}
  local on = a[2]:sub(1, 1) == "-"
  local status = 0
  for i = 3, #a do
    local name = a[i]
    if S.funcs[name] or S.zauto and S.zauto[name] then
      local flags = S.ztrace[name] or {}
      for flag in a[2]:gmatch("[tT]") do flags[flag] = on or nil end
      S.ztrace[name] = next(flags) and flags or nil
    else
      status = 1
    end
  end
  return status
end

function Z.functionname(S, name)
  return R.need("zsh_escape").minimal(name, true, J.opt(S, "rcquotes"), not X.ismb(S))
end

-- A pending autoload participates in function listings before the file runs.
function Z.listfunctions(S, a, i, indent, undefined)
  local namesonly, patterns
  while a[i] do
    local x = a[i]
    if x == "--" then i = i + 1 break
    elseif x == "+" then namesonly = true
    elseif x == "-m" or x == "+m" then patterns = true
    elseif x:match("^[-+]m?fm?$") then
      namesonly = x:sub(1, 1) == "+"
      if x:find("m") then patterns = true end
    elseif x:match("^%-") then J.refuse(S, a[1] .. " " .. x)
    else break end
    i = i + 1
  end
  local status = 0
  local function show(name)
    local body = Z.functiontext(S, name, indent)
    if not body then status = 1
    elseif namesonly then vp.write(1, name .. "\n")
    else vp.write(1, Z.functionname(S, name) .. " () {\n" .. body .. "\n}\n") end
  end
  if a[i] and not patterns then
    for k = i, #a do show(a[k]) end
    return status
  end
  local names = {}
  if not undefined then
    for name in pairs(S.funcs) do names[#names + 1] = name end
  end
  for name in pairs(S.zauto or {}) do
    if not S.funcs[name] then names[#names + 1] = name end
  end
  table.sort(names)
  if not a[i] then
    for _, name in ipairs(names) do show(name) end
  else
    for k = i, #a do
      local pat = J.zp(S, a[k])
      for _, name in ipairs(names) do
        if J.pmatch(S, pat, name) then show(name) end
      end
    end
  end
  return status
end

return J
