-- SPDX-License-Identifier: MIT
-- arguments of a known command, shared by the input modes: which options, subcommands, kinds of value. Knows words, no syntax. MIT
-- h = {facts, where(path), home(), commands() -> items, variables() -> items}
local C, fs = R.need("../edit/complete"), require("dfs")
local A = {}
local WRAP = {sudo = true, env = true, nohup = true, time = true, nice = true, command = true, exec = true, xargs = true, doas = true, builtin = true}
local luacmds
local function ours()
  if not luacmds then
    luacmds = {}
    for _, e in ipairs(vp.liblist(DSH_LIB .. "/cmd") or {}) do
      local n = e:match("^([^_].*)%.lua$")
      if n then
        luacmds[n] = true
      end
    end
  end
  return luacmds
end
A.ours = ours
local function options(cmd, spec, sub) local o, seen = {}, {}
  local function add(list)
    for _, x in ipairs(list or {}) do
      for i = 1, #x do
        if not seen[x[i]] then
          seen[x[i]] = true o[#o + 1] = {text = x[i], desc = x.text, arg = x.arg}
        end
      end
    end
  end
  if sub then add(sub.opts) end if spec then add(spec.opts) end
  if #o == 0 then
    local tb = vp.tbopts(cmd)
    if tb then
      for l in tb:gmatch("%(([%w-]+)%)") do
        o[#o + 1] = {text = "--" .. l}
      end
      for c in tb:gsub("%b()", ""):gsub("%b[]", ""):gmatch("%a") do
        if not seen[c] then
          seen[c] = true o[#o + 1] = {text = "-" .. c}
        end
      end
    end
  end
  return o end
local function optarg(spec, sub, word)
  for _, l in ipairs{sub and sub.opts or {}, spec and spec.opts or {}} do
    for _, x in ipairs(l) do
      for i = 1, #x do
        if x[i] == word then
          return x.arg
        end
      end
    end
  end
end

-- -> items, text to match, more
function A.arguments(h, words, prefix)
  local items, want, more = nil, prefix, nil
  local F = h.facts
  local function files(kind) local p = F:need("paths", h.where(prefix), prefix, kind, h.home()) items = p.list want = p.base more = p.more end
  local function ofkind(k, pre) return F:need("kind", h.where(pre), k, pre, h.home(), vp.getcwd() or "/") or nil end
    local i = 1
    while WRAP[words[i]] and (words[i + 1] ~= nil or true) do
      local j = i + 1
      while words[j] and tostring(words[j]):find("^%-") or (words[j] and words[i] == "env" and tostring(words[j]):find("=")) do
        j = j + 1
      end
      if words[j] == nil then
        break
      end i = j
    end
    local cmd = words[i] or nil
    if cmd then cmd = cmd:match("[^/]*$") end
    local onlywrap = cmd and WRAP[cmd] and C.spec(cmd) and not words[i + 1]
    local spec, sub = cmd and C.spec(cmd), nil local pos, prev, nooptions = 0, nil, false
    local skip = false
    for k = i + 1, #words do local w = words[k] or ""
      if skip then skip = false elseif w == "--" then nooptions = true
      elseif not nooptions and w:find("^%-") and w ~= "-" then local a = optarg(spec, sub, w) if a then skip = a end
    elseif spec and spec.sub and not sub then
      for _, x in ipairs(spec.sub) do
        if x[1] == w then
          sub = {opts = x.opts, args = x.args, name = w}
        end
      end sub = sub or {}
      else pos = pos + 1 end end
    if skip then items = ofkind(skip, prefix) if skip == "command" then items = h.commands() end
    elseif not nooptions and prefix:find("^%-") then
      local o, v = prefix:match("^(%-%-[%w-]+)=(.*)$")
      if o then
        local a = optarg(spec, sub, o)
        if a then
          local got = ofkind(a, v) items = {}
          for i, it in ipairs(got or {}) do
            local c = {}
            for k, x in pairs(it) do
              c[k] = x
            end items[i] = c
          end want = v:match("[^/]*$") prefix = v
          for _, it in ipairs(items or {}) do
            it.text = o .. "=" .. it.text
          end
        end
      else items = options(cmd, spec, sub) end
    elseif spec and spec.sub and not sub then items = {} for k, x in ipairs(spec.sub) do items[k] = {text = x[1], desc = x[2]} end
    else local a = (sub and sub.args) or (spec and not spec.sub and spec.args)
      local k = a and (a[pos + 1] or a[#a])
      if k == "command" then
        items = h.commands()
      elseif k == "variable" then
        items = h.variables()
      elseif k then
        items = ofkind(k, prefix)
        if k == "dir" or k:find("^file") or k:find("^git%.[rc]") then
          want = prefix:match("[^/]*$")
          if k == "git.ref" then
            want = prefix
          end
        end
      end
      if a and a[1] == "pid" and cmd == "kill" then want = prefix end
      if not items or (#items == 0 and not (k == "dir")) then files("file") end
      if k == "pid" then for _, it in ipairs(items) do it.keep = true end end end
  return items, want, more end
return A
