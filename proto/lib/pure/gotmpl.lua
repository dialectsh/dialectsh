-- SPDX-License-Identifier: MIT
-- Go's text/template, the common subset (for the Taskfile frontend, spec/15-task.md). Our own code. Pure Lua. MIT
-- parse(src, funcs) -> tree; raises {k = "tmpl", msg}. exec(tree, dot, funcs, opts) -> text; raises {k = "tmpl", msg}.
-- Values: Lua strings, numbers and booleans; nil (Go's nil); lists {t = "list", ...}; maps {t = "rec", k = {keys}, v = {map}}
-- (the YAML reader's own forms, lib/rt/yaml.lua); {t = "null"} reads as nil. A function is f(args...) -> value, or
-- raises {k = "tmpl", msg}. Actions: text, {{pipeline}}, {{- -}} trimming, comments, if / else if / else, range (with
-- $i, $e :=), with, break, continue, variables ($x := …, $x = …), parenthesised pipelines and field chains. define,
-- template and block fail as unsupported.
local M = {}
local sub, find, match, byte, char, concat, fmt = string.sub, string.find, string.match, string.byte, string.char, table.concat, string.format

local function err(m) error({k = "tmpl", msg = m}, 0) end
M.err = err
local function unsup(m) error({k = "tmpl", msg = "unsupported: " .. m, unsupported = true}, 0) end
M.unsup = unsup

local function isnil(v) return v == nil or (type(v) == "table" and v.t == "null") end
local function islist(v) return type(v) == "table" and v.t == "list" end
local function ismap(v) return type(v) == "table" and v.t == "rec" end
M.isnil, M.islist, M.ismap = isnil, islist, ismap
function M.list(t) t = t or {} t.t = "list" return t end
function M.map() return {t = "rec", k = {}, v = {}} end
function M.put(m, k, v) if m.v[k] == nil then m.k[#m.k + 1] = k end m.v[k] = v end
local function sortedkeys(m) local ks = {} for i, k in ipairs(m.k) do ks[i] = k end table.sort(ks) return ks end
M.sortedkeys = sortedkeys

-- Go's %v of a float64 (strconv 'g', shortest; exponent when exp < -4 or exp >= 21)
local function gofloat(x)
  if x ~= x then return "NaN" end
  if x == math.huge then return "+Inf" elseif x == -math.huge then return "-Inf" end
  if x == math.floor(x) and math.abs(x) < 1e21 then return fmt("%.0f", x) end
  local s
  for p = 1, 17 do s = fmt("%." .. p .. "g", x) if tonumber(s) == x then break end end
  local m, e = match(s, "^(.-)e([-+]%d+)$")
  if m then local n = tonumber(e)
    if n >= -4 and n < 21 then s = fmt("%." .. math.max(0, 16) .. "f", x):gsub("0+$", ""):gsub("%.$", "")
      for p = 0, 20 do local t = fmt("%." .. p .. "f", x) if tonumber(t) == x then s = t break end end
    else s = m .. "e" .. (n < 0 and "-" or "+") .. fmt("%02d", math.abs(n)) end end
  return s end

-- fmt's %v
local function show(v)
  if isnil(v) then return "<no value>" end
  local ty = type(v)
  if ty == "string" then return v end
  if ty == "boolean" then return v and "true" or "false" end
  if ty == "number" then if math.type(v) == "integer" then return tostring(v) end return gofloat(v) end
  if islist(v) then local o = {} for i = 1, #v do o[i] = isnil(v[i]) and "<nil>" or show(v[i]) end return "[" .. concat(o, " ") .. "]" end
  if ismap(v) then
    local o = {}
    for _, k in ipairs(sortedkeys(v)) do
      local x = v.v[k] o[#o + 1] = k .. ":" .. (isnil(x) and "<nil>" or show(x))
    end
    return "map[" .. concat(o, " ") .. "]"
  end
  if ty == "table" and v.t == "time" then return v.text or tostring(v.s) end
  return tostring(v) end
M.show = show

-- Go's truth
local function truth(v)
  if isnil(v) then return false end
  local ty = type(v)
  if ty == "boolean" then return v end
  if ty == "number" then return v ~= 0 end
  if ty == "string" then return v ~= "" end
  if islist(v) then return #v > 0 end
  if ismap(v) then return #v.k > 0 end
  return true end
M.truth = truth

-- ------------------------------------------------------------------------------------------ lexing an action
local KEYWORDS = {["if"] = true, ["else"] = true, ["end"] = true, range = true, with = true, define = true, template = true, block = true,
    ["break"] = true, ["continue"] = true}
local ESC = {n = "\n", t = "\t", r = "\r", ["\\"] = "\\", ['"'] = '"', ["'"] = "'", a = "\a", b = "\b", f = "\f", v = "\v", ["0"] = "\0"}

-- tokens of one action's text: {k = kind, v = value}; kinds: str num bool nil dot field var ident ( ) | , := =
local function lexaction(s, line)
  local toks, p, n = {}, 1, #s
  local function bad(m) err("template: :" .. line .. ": " .. m) end
  while true do
    local p0 = p
    p = match(s, "^%s*()", p)
    if p > n then break end
    local c = sub(s, p, p)
    local first, blank = #toks + 1, p > p0
    if c == '"' then
      local o, q = {}, p + 1
      while true do
        local d = sub(s, q, q)
        if d == "" or d == "\n" then bad("unterminated quoted string") end
        if d == '"' then q = q + 1 break end
        if d == "\\" then local e = sub(s, q + 1, q + 1)
          if ESC[e] and e ~= "'" then o[#o + 1] = ESC[e] q = q + 2
          elseif e == "x" then o[#o + 1] = char(tonumber(sub(s, q + 2, q + 3), 16)) q = q + 4
          elseif e == "u" then o[#o + 1] = utf8.char(tonumber(sub(s, q + 2, q + 5), 16)) q = q + 6
          elseif e == "U" then o[#o + 1] = utf8.char(tonumber(sub(s, q + 2, q + 9), 16)) q = q + 10
          else bad("invalid syntax") end
        else o[#o + 1] = d q = q + 1 end end
      toks[#toks + 1] = {k = "str", v = concat(o)} p = q
    elseif c == "`" then
      local e = find(s, "`", p + 1, true) if not e then bad("unterminated raw quoted string") end
      toks[#toks + 1] = {k = "str", v = sub(s, p + 1, e - 1)} p = e + 1
    elseif c == "'" then
      local e = find(s, "'", p + 2, true) if not e then bad("unterminated character constant") end
      local body = sub(s, p + 1, e - 1)
      local v = body:sub(1, 1) == "\\" and (ESC[body:sub(2)] or bad("invalid syntax")) or body
      toks[#toks + 1] = {k = "num", v = utf8.codepoint(v)} p = e + 1
    elseif find(c, "[%d]") or ((c == "-" or c == "+") and find(sub(s, p + 1, p + 1), "%d")) then
      local t = match(s, "^[-+]?0[xX]%x+", p) or match(s, "^[-+]?%d[%d_]*%.?%d*[eE][-+]?%d+", p) or match(s, "^[-+]?%d[%d_]*%.%d*", p) or match(s,
          "^[-+]?%d[%d_]*", p)
      local v = math.tointeger(tonumber((t:gsub("_", "")))) or tonumber((t:gsub("_", "")))
      if v == nil then bad("bad number syntax: \"" .. t .. "\"") end
      toks[#toks + 1] = {k = "num", v = v} p = p + #t
    elseif c == "." then
      local name = match(s, "^%.([%a_][%w_]*)", p)
      if name then toks[#toks + 1] = {k = "field", v = name} p = p + 1 + #name
      else toks[#toks + 1] = {k = "dot"} p = p + 1 end
    elseif c == "$" then
      local name = match(s, "^%$([%w_]*)", p)
      toks[#toks + 1] = {k = "var", v = "$" .. name} p = p + 1 + #name
    elseif find(c, "[%a_]") then
      local name = match(s, "^[%w_]+", p)
      if name == "true" or name == "false" then toks[#toks + 1] = {k = "bool", v = name == "true"}
      elseif name == "nil" then toks[#toks + 1] = {k = "nil"}
      else toks[#toks + 1] = {k = "ident", v = name} end
      p = p + #name
    elseif sub(s, p, p + 1) == ":=" then toks[#toks + 1] = {k = ":="} p = p + 2
    elseif c == "(" or c == ")" or c == "|" or c == "," or c == "=" then toks[#toks + 1] = {k = c} p = p + 1
    else bad("unexpected \"" .. c .. "\" in command") end
    if toks[first] then toks[first].sp = blank end
  end
  return toks end

-- ------------------------------------------------------------------------------------------ parsing
-- nodes: {t = "text", s} {t = "action", pipe} {t = "if"|"with"|"range", pipe, list, alt} {t = "break"} {t = "continue"}
-- pipe {decl = {names}, assign = bool, cmds = {{args}}}; operands: {t = "lit", v} {t = "dot"} {t = "field", chain}
-- {t = "var", name, chain} {t = "fn", name} {t = "sub", pipe, chain}
function M.parse(src, funcs)
  -- split into text and actions, with trim markers
  local items, p, line = {}, 1, 1
  while true do
    local a = find(src, "{{", p, true)
    if not a then items[#items + 1] = {t = "text", s = sub(src, p)} break end
    local text = sub(src, p, a - 1)
    local q = a + 2
    local ltrim = sub(src, q, q) == "-" and find(sub(src, q + 1, q + 1), "^[ \t\r\n]$")
    if ltrim then q = q + 2 text = text:gsub("[ \t\r\n]+$", "") end
    items[#items + 1] = {t = "text", s = text}
    for _ in sub(src, p, a - 1):gmatch("\n") do line = line + 1 end
    local body, z, rtrim
    -- a comment: {{/* … */}}
    local cs = match(src, "^%s*()/%*", q)
    if cs then local ce = find(src, "*/", cs + 2, true) if not ce then err("template: :" .. line .. ": unclosed comment") end
      z = ce + 2 body = nil
      local tail = match(src, "^%s*%-}}()", z)
      if tail then
        rtrim = true z = tail
      else
        tail = match(src, "^}}()", z)
        if not tail then
          err("template: :" .. line .. ": comment ends before closing delimiter")
        end z = tail
      end
      items[#items + 1] = {t = "comment", line = line}
    else
      -- find the closing }} outside quotes
      local k, quote = q, nil
      while true do
        local c = sub(src, k, k)
        if c == "" then err("template: :" .. line .. ": unclosed action") end
        if quote then
          if c == "\\" and quote ~= "`" then k = k + 1 elseif c == quote then quote = nil end
        elseif c == '"' or c == "`" or c == "'" then quote = c
        elseif sub(src, k, k + 1) == "}}" then break end
        k = k + 1 end
      body = sub(src, q, k - 1)
      if find(body, "[ \t\r\n]%-$") then rtrim = true body = body:gsub("[ \t\r\n]%-$", "") end
      z = k + 2
      items[#items + 1] = {t = "act", toks = lexaction(body, line), line = line}
      for _ in body:gmatch("\n") do line = line + 1 end
    end
    if rtrim then local w = match(src, "^[ \t\r\n]*()", z) for _ in sub(src, z, w - 1):gmatch("\n") do line = line + 1 end z = w end
    p = z
  end

  local ix = 1
  local function parsepipe(toks, line, ctx)
    local i = 1
    local function bad(m) err("template: :" .. line .. ": " .. m) end
    local function peek() return toks[i] end
    local pipe = {cmds = {}}
    -- declarations: $x := / $x, $y := / $x =
    if toks[1] and toks[1].k == "var" then
      if toks[2] and (toks[2].k == ":=" or toks[2].k == "=") then pipe.decl = {toks[1].v} pipe.assign = toks[2].k == "=" i = 3
      elseif toks[2] and toks[2].k == "," and toks[3] and toks[3].k == "var" and toks[4] and toks[4].k == ":=" then
        if ctx ~= "range" then bad("too many declarations in " .. (ctx or "command")) end
        pipe.decl = {toks[1].v, toks[3].v} i = 5 end end
    local operand
    local function chainof()
      local ch = {}
      while toks[i] and toks[i].k == "field" and toks[i].adj do ch[#ch + 1] = toks[i].v i = i + 1 end
      return ch end
    local function term()
      local t = toks[i]
      if not t then bad("missing value for command") end
      i = i + 1
      if t.k == "str" or t.k == "num" or t.k == "bool" then return {t = "lit", v = t.v} end
      if t.k == "nil" then return {t = "nil"} end
      if t.k == "dot" then return {t = "dot"} end
      if t.k == "field" then
        local ch = {t.v}
        while toks[i] and toks[i].k == "field" and toks[i].adj do
          ch[#ch + 1] = toks[i].v i = i + 1
        end
        return {t = "field", chain = ch}
      end
      if t.k == "var" then return {t = "var", name = t.v, chain = chainof()} end
      if t.k == "ident" then
        if KEYWORDS[t.v] then bad("unexpected <" .. t.v .. "> in command") end
        if not funcs[t.v] then
          if M.KNOWN[t.v] then unsup("the template function " .. t.v) end
          bad("function \"" .. t.v .. "\" not defined") end
        return {t = "fn", name = t.v} end
      if t.k == "(" then
        -- a parenthesised pipeline: up to the matching )
        local depth, j = 1, i
        while toks[j] do
          if toks[j].k == "(" then
            depth = depth + 1
          elseif toks[j].k == ")" then
            depth = depth - 1
            if depth == 0 then
              break
            end
          end j = j + 1
        end
        if not toks[j] then bad("unclosed left paren") end
        local inner = table.move(toks, i, j - 1, 1, {})
        i = j + 1
        return {t = "sub", pipe = parsepipe(inner, line), chain = chainof()} end
      bad("unexpected " .. t.k .. " in operand") end
    operand = term
    local cmd = {args = {}}
    while toks[i] do
      local t = toks[i]
      if t.k == "|" then if #cmd.args == 0 then bad("missing command") end pipe.cmds[#pipe.cmds + 1] = cmd cmd = {args = {}} i = i + 1
      elseif t.k == ")" then bad("unexpected right paren")
      elseif t.k == "," or t.k == ":=" or t.k == "=" then bad("unexpected \"" .. t.k .. "\" in operand")
      else cmd.args[#cmd.args + 1] = operand() end end
    if #cmd.args == 0 then
      if #pipe.cmds > 0 then
        bad("missing command")
      end
      if not pipe.decl then
        bad("missing value for " .. (ctx or "command"))
      end bad("missing value for command")
    end
    pipe.cmds[#pipe.cmds + 1] = cmd
    return pipe end

  -- a field token right after ")", a variable or another field, with no blank between, is a link of that chain
  local function markchains(toks)
    for k = 2, #toks do local a, b = toks[k - 1], toks[k]
      if b.k == "field" and not b.sp and (a.k == ")" or a.k == "var" or a.k == "field") then b.adj = true end end end

  local function parselist(stop)
    local list = {}
    while true do
      local it = items[ix]
      if not it then if stop then err("template: :" .. line .. ": unexpected EOF") end return list end
      ix = ix + 1
      if it.t == "text" then if it.s ~= "" then list[#list + 1] = it end
      elseif it.t == "comment" then
      else
        local toks = it.toks
        local k1 = toks[1] and toks[1].k == "ident" and toks[1].v
        local function rest(from) local r = table.move(toks, from, #toks, 1, {}) markchains(r) return r end
        if k1 == "end" then if not stop then err("template: :" .. it.line .. ": unexpected {{end}}") end return list, "end"
        elseif k1 == "else" then if not stop then err("template: :" .. it.line .. ": unexpected {{else}}") end return list, "else", rest(2), it.line
        elseif k1 == "if" or k1 == "with" or k1 == "range" then
          local node = {t = k1, pipe = parsepipe(rest(2), it.line, k1)}
          local body, how, etoks, eline = parselist(true)
          node.list = body
          local cur = node
          while how == "else" do
            if #etoks > 0 then
              local k2 = etoks[1].k == "ident" and etoks[1].v
              if k2 ~= "if" and k2 ~= "with" then err("template: :" .. eline .. ": unexpected " .. (etoks[1].v or etoks[1].k) .. " in else") end
              -- else if / else with: a nested node that ends at the same {{end}}
              local n2 = {t = k2, pipe = parsepipe(table.move(etoks, 2, #etoks, 1, {}), eline, k2)}
              local b2 b2, how, etoks, eline = parselist(true)
              n2.list = b2 cur.alt = {n2} cur = n2
            else
              local b3 b3, how = parselist(true)
              if how == "else" then err("template: :" .. it.line .. ": expected end; found {{else}}") end
              cur.alt = b3 end end
          list[#list + 1] = node
        elseif k1 == "break" or k1 == "continue" then list[#list + 1] = {t = k1}
        elseif k1 == "define" or k1 == "template" or k1 == "block" then unsup("{{" .. k1 .. "}} in templates")
        else markchains(toks) list[#list + 1] = {t = "action", pipe = parsepipe(toks, it.line)} end
      end
    end end
  local root = parselist(false)
  return root end

-- ------------------------------------------------------------------------------------------ executing
local BREAK, CONTINUE = {}, {}
function M.exec(tree, dot, funcs)
  local out = {}
  local vars = {{"$", dot}}
  local function lookup(name)
    for k = #vars, 1, -1 do if vars[k][1] == name then return vars[k][2] end end
    err("template: undefined variable: " .. name) end
  local function setvar(name, v)
    for k = #vars, 1, -1 do if vars[k][1] == name then vars[k][2] = v return end end
    err("template: undefined variable: " .. name) end
  local function field(v, name, full)
    if ismap(v) then return v.v[name] end
    if isnil(v) then err("template: nil pointer evaluating interface {}." .. name) end
    err("template: can't evaluate field " .. name .. " in type " .. M.typename(v)) end
  local function chain(v, ch) for _, f in ipairs(ch) do v = field(v, f) end return v end
  local pipeline
  local function value(node, d)
    local t = node.t
    if t == "lit" then return node.v
    elseif t == "nil" then return nil
    elseif t == "dot" then return d
    elseif t == "field" then return chain(d, node.chain)
    elseif t == "var" then return chain(lookup(node.name), node.chain)
    elseif t == "sub" then return chain(pipeline(node.pipe, d, true), node.chain)
    elseif t == "fn" then return funcs[node.name]() end
    err("template: bad node " .. tostring(t)) end
  local function command(cmd, d, final, hasfinal)
    local a1 = cmd.args[1]
    if a1.t == "fn" then
      local name = a1.name
      -- and / or: Go evaluates their arguments lazily
      if name == "and" or name == "or" then
        local args = {}
        for k = 2, #cmd.args do args[#args + 1] = cmd.args[k] end
        if #args + (hasfinal and 1 or 0) == 0 then err("template: wrong number of args for " .. name .. ": want at least 1 got 0") end
        local v
        for _, n in ipairs(args) do v = value(n, d) if truth(v) == (name == "or") then return v end end
        if hasfinal then v = final end
        return v end
      local args = {}
      for k = 2, #cmd.args do args[k - 1] = value(cmd.args[k], d) end
      local n = #cmd.args - 1
      if hasfinal then n = n + 1 args[n] = final end
      return funcs[name](table.unpack(args, 1, n)) end
    if #cmd.args > 1 or hasfinal then
      if a1.t == "lit" or a1.t == "nil" then err("template: can't give argument to non-function " .. show(a1.v)) end
      if a1.t == "field" or a1.t == "var" then err("template: can't evaluate field or method with arguments: " .. (a1.chain[1] or a1.name)) end
      err("template: can't give argument to non-function") end
    if a1.t == "nil" then err("template: nil is not a command") end
    return value(a1, d) end
  function pipeline(pipe, d, keepvars)
    local v, hasv = nil, false
    for _, c in ipairs(pipe.cmds) do v = command(c, d, v, hasv) hasv = true end
    if pipe.decl then
      if pipe.assign then setvar(pipe.decl[1], v) else vars[#vars + 1] = {pipe.decl[1], v} end end
    return v end
  local walk
  local function scoped(list, d)
    local mark = #vars
    local r = walk(list, d)
    for k = #vars, mark + 1, -1 do vars[k] = nil end
    return r end
  function walk(list, d)
    for _, node in ipairs(list) do
      local t = node.t
      if t == "text" then out[#out + 1] = node.s
      elseif t == "action" then
        local v = pipeline(node.pipe, d)
        if not node.pipe.decl then out[#out + 1] = show(v) end
      elseif t == "if" or t == "with" then
        local mark = #vars
        local v = pipeline(node.pipe, d)
        local r
        if truth(v) then r = scoped(node.list, t == "with" and v or d)
        elseif node.alt then r = scoped(node.alt, d) end
        for k = #vars, mark + 1, -1 do vars[k] = nil end
        if r then return r end
      elseif t == "range" then
        local mark = #vars
        local decl = node.pipe.decl
        node.pipe.decl = nil
        local v = pipeline(node.pipe, d)
        node.pipe.decl = decl
        local function each(key, x)
          if decl then
            if #decl == 1 then vars[#vars + 1] = {decl[1], x}
            else vars[#vars + 1] = {decl[1], key} vars[#vars + 1] = {decl[2], x} end end
          local r = scoped(node.list, x)
          for k = #vars, mark + 1, -1 do vars[k] = nil end
          return r end
        local any = false
        local stop
        if islist(v) then
          for k = 1, #v do
            any = true
            local r = each(k - 1, v[k])
            if r == BREAK then
              break
            elseif r and r ~= CONTINUE then
              stop = r
              break
            end
          end
      elseif ismap(v) then
        for _, k in ipairs(sortedkeys(v)) do
          any = true
          local r = each(k, v.v[k])
          if r == BREAK then
            break
          elseif r and r ~= CONTINUE then
            stop = r
            break
          end
        end
      elseif math.type(v) == "integer" then
        for k = 0, v - 1 do
          any = true
          local r = each(k, k)
          if r == BREAK then
            break
          elseif r and r ~= CONTINUE then
            stop = r
            break
          end
        end
        elseif not isnil(v) then err("template: range can't iterate over " .. show(v)) end
        if not any and node.alt then scoped(node.alt, d) end
        for k = #vars, mark + 1, -1 do vars[k] = nil end
        if stop then return stop end
      elseif t == "break" then return BREAK
      elseif t == "continue" then return CONTINUE end
    end end
  walk(tree, dot)
  return concat(out) end

function M.typename(v)
  if isnil(v) then return "<nil>" end
  local ty = type(v)
  if ty == "string" then return "string" elseif ty == "boolean" then return "bool"
  elseif ty == "number" then return math.type(v) == "integer" and "int" or "float64"
  elseif islist(v) then return "[]interface {}" elseif ismap(v) then return "map[string]interface {}" end
  return ty end

-- sprig and Go functions this subset does not have: they fail as unsupported, not as unknown
M.KNOWN = {}
for w in ([[html js urlquery call slice abbrev abbrevboth adler32sum ago append atoi b32dec b32enc bcrypt biggest buildCustomCert
  camelcase chunk compact concat date dateInZone dateModify date_in_zone date_modify decryptAES deepCopy deepEqual derivePassword
  dig div duration durationRound encryptAES env expandenv fail float64 floor ceil round genCA genPrivateKey genSelfSignedCert
  genSignedCert get getHostByName hasKey htmlDate htmlDateInZone htpasswd initial initials int int64 isAbs kebabcase kindIs kindOf
  max maxf merge mergeOverwrite min minf mod mul mustAppend mustChunk mustCompact mustDateModify mustDeepCopy mustFirst
  mustFromJson mustHas mustInitial mustLast mustMerge mustMergeOverwrite mustPrepend mustPush mustRegexFind
  mustRegexFindAll mustRegexMatch mustRegexReplaceAll mustRegexReplaceAllLiteral mustRegexSplit mustRest mustReverse
  mustSlice mustToDate mustToJson mustToPrettyJson mustToRawJson mustUniq mustWithout nospace now omit pick pluck plural
  prepend push randAlpha randAlphaNum randAscii randBytes randInt randNumeric regexFind regexFindAll regexQuoteMeta
  regexReplaceAllLiteral regexSplit reverse rest semver semverCompare seq set sha1sum sha256sum sha512sum shuffle
  snakecase sortAlpha splitn substr swapcase toDate toDecimal toRawJson toString toStrings trimall unixEpoch unset until
  untilStep untitle urlJoin urlParse uuidv4 values without wrap wrapWith addf add1f subf mulf divf uuid osBase osClean
  osDir osExt osIsAbs spew fromYaml toYaml mustFromYaml mustToYaml b64dec b64enc biggest cat dict list keys uniq
  first last has repeat trunc title indent nindent ternary empty coalesce]]):gmatch("%S+") do M.KNOWN[w] = true end

return M
