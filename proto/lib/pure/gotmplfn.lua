-- SPDX-License-Identifier: MIT
-- the functions of Go's text/template and the common sprig ones, for lib/pure/gotmpl.lua. Our own code. Pure Lua. MIT
-- funcs(T) -> {name = function}, helpers {str, clean, fromjson}: strings, lists, maps, defaults, JSON, integer arithmetic, slash paths. The caller adds
-- what needs the system (env, OS, ARCH, regex, hashes): lib/rt/task.lua.
local F0 = {}
local sub, find, match, byte, concat, fmt = string.sub, string.find, string.match, string.byte, table.concat, string.format

function F0.funcs(T)
  local err, unsup, isnil, islist, ismap, show, truth = T.err, T.unsup, T.isnil, T.islist, T.ismap, T.show, T.truth
  local sortedkeys = T.sortedkeys

  -- Go's quoting (strconv.Quote) for %q and quote
  local function goquote(s)
    return '"' .. s:gsub('[%c"\\\127]', function(c)
      local m = {["\n"] = "\\n", ["\t"] = "\\t", ["\r"] = "\\r", ['"'] = '\\"', ["\\"] = "\\\\", ["\a"] = "\\a", ["\b"] = "\\b", ["\f"] = "\\f", ["\v"] = "\\v"}
      return m[c] or fmt("\\x%02x", byte(c)) end) .. '"' end

  -- JSON as Go's encoding/json writes it: map keys sorted, <, > and & escaped
  local function jstr(s)
    return '"' .. s:gsub('[%c"\\<>&]', function(c)
      local m = {['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t"}
      return m[c] or fmt("\\u%04x", byte(c)) end):gsub("\226\128\168", "\\u2028"):gsub("\226\128\169", "\\u2029") .. '"' end
  local function tojson(v, ind, pre)
    if isnil(v) then return "null" end
    local ty = type(v)
    if ty == "string" then return jstr(v) elseif ty == "boolean" then return tostring(v)
    elseif ty == "number" then return show(v) end
    local nl, ind2 = "", ""
    if ind then nl = "\n" ind2 = pre .. ind end
    if islist(v) then
      if #v == 0 then return "[]" end
      local o = {} for i = 1, #v do o[i] = ind2 .. tojson(v[i], ind, ind2) end
      return "[" .. nl .. concat(o, "," .. nl) .. nl .. (ind and pre or "") .. "]" end
    if ismap(v) then
      local ks = sortedkeys(v)
      if #ks == 0 then return "{}" end
      local o = {} for i, k in ipairs(ks) do o[i] = ind2 .. jstr(k) .. (ind and ": " or ":") .. tojson(v.v[k], ind, ind2) end
      return "{" .. nl .. concat(o, "," .. nl) .. nl .. (ind and pre or "") .. "}" end
    err("json: unsupported type: " .. T.typename(v)) end
  local function fromjson(s)
    local p = 1
    local function bad() err("invalid character in JSON at offset " .. p) end
    local function ws() p = match(s, "^[ \t\r\n]*()", p) end
    local val
    function val()
      ws() local c = sub(s, p, p)
      if c == "{" then p = p + 1 local m = T.map() ws()
        if sub(s, p, p) == "}" then p = p + 1 return m end
        while true do ws() if sub(s, p, p) ~= '"' then bad() end local k = val() ws() if sub(s, p, p) ~= ":" then bad() end p = p + 1
          T.put(m, k, val()) ws() local d = sub(s, p, p) p = p + 1 if d == "}" then return m elseif d ~= "," then bad() end end
      elseif c == "[" then p = p + 1 local l = T.list() ws()
        if sub(s, p, p) == "]" then p = p + 1 return l end
        while true do l[#l + 1] = val() ws() local d = sub(s, p, p) p = p + 1 if d == "]" then return l elseif d ~= "," then bad() end end
      elseif c == '"' then local o = {} p = p + 1
        while true do local d = sub(s, p, p)
          if d == "" then bad() elseif d == '"' then p = p + 1 break
          elseif d == "\\" then local e = sub(s, p + 1, p + 1)
            if e == "u" then o[#o + 1] = utf8.char(tonumber(sub(s, p + 2, p + 5), 16)) p = p + 6
            else o[#o + 1] = ({n = "\n", t = "\t", r = "\r", b = "\b", f = "\f", ["/"] = "/", ["\\"] = "\\", ['"'] = '"'})[e] or bad() p = p + 2 end
          else o[#o + 1] = d p = p + 1 end end
        return concat(o)
      elseif sub(s, p, p + 3) == "true" then p = p + 4 return true
      elseif sub(s, p, p + 4) == "false" then p = p + 5 return false
      elseif sub(s, p, p + 3) == "null" then p = p + 4 return nil
      else local t = match(s, "^-?%d+%.?%d*[eE]?[-+]?%d*", p) if not t then bad() end p = p + #t
        -- encoding/json decodes every number into a float64
        return tonumber(t) + 0.0 end end
    local v = val() ws() if p <= #s then bad() end
    return v end

  -- path.Clean
  local function clean(p)
    if p == "" then return "." end
    local abs = sub(p, 1, 1) == "/"
    local out = {}
    for part in p:gmatch("[^/]+") do
      if part == ".." then if #out > 0 and out[#out] ~= ".." then out[#out] = nil elseif not abs then out[#out + 1] = ".." end
      elseif part ~= "." then out[#out + 1] = part end end
    local r = concat(out, "/")
    if abs then return "/" .. r end
    return r == "" and "." or r end

  local function str(v) if type(v) == "string" then return v end if isnil(v) then return "" end return show(v) end
  local function int(v)
    if math.type(v) == "integer" then return v end
    if type(v) == "number" then return math.tointeger(v >= 0 and math.floor(v) or math.ceil(v)) or 0 end
    if type(v) == "string" then return math.tointeger(tonumber(v)) or 0 end
    if type(v) == "boolean" then return v and 1 or 0 end
    return 0 end
  local function tolist(v)
    if islist(v) then return v end
    if isnil(v) then return T.list() end
    err("template: expected a list, got " .. T.typename(v)) end
  local function equal(a, b)
    if isnil(a) or isnil(b) then return isnil(a) and isnil(b) end
    if type(a) == "number" and type(b) == "number" then
      if math.type(a) ~= math.type(b) then err("template: error calling eq: incompatible types for comparison") end
      return a == b end
    if type(a) ~= type(b) then err("template: error calling eq: incompatible types for comparison") end
    if type(a) == "table" then err("template: error calling eq: non-comparable type " .. T.typename(a)) end
    return a == b end
  local function less(a, b)
    if type(a) == "number" and type(b) == "number" and math.type(a) == math.type(b) then return a < b end
    if type(a) == "string" and type(b) == "string" then return a < b end
    err("template: error calling lt: incompatible types for comparison") end

  -- Go's fmt for printf: %v %s %d %q %t %x %X %f %g %e %c %o %b and %%, with flags and widths
  local function gosprintf(f, ...)
    local args, ai = table.pack(...), 0
    local o = f:gsub("%%([-+# 0]*)(%d*)%.?(%d*)([%a%%])", function(flags, w, prec, verb)
      if verb == "%" then return "%" end
      ai = ai + 1
      if ai > args.n then return "%!" .. verb .. "(MISSING)" end
      local v = args[ai]
      local spec = "%" .. flags .. w .. (prec ~= "" and "." .. prec or "")
      -- a missing value is Go's nil interface
      if isnil(v) then return verb == "v" and fmt(spec .. "s", "<nil>") or "%!" .. verb .. "(<nil>)" end
      if verb == "v" or verb == "s" then return fmt(spec .. "s", verb == "s" and str(v) or show(v))
      elseif verb == "d" then if type(v) ~= "number" then return "%!d(" .. T.typename(v) .. "=" .. show(v) .. ")" end return fmt(spec .. "d", int(v))
      elseif verb == "q" then return fmt(spec .. "s", goquote(str(v)))
      elseif verb == "t" then return fmt(spec .. "s", show(v))
    elseif verb == "x" or verb == "X" then
      if type(v) == "string" then
        return (v:gsub(".", function(c)
          return fmt(verb == "x" and "%02x" or "%02X", byte(c))
        end))
      end
      return fmt(spec .. verb, int(v))
    elseif verb == "f" or verb == "g" or verb == "e" then
      if prec == "" and verb ~= "g" then
        spec = spec .. ".6"
      end
      return fmt(spec .. verb, tonumber(v) or 0)
      elseif verb == "c" then return utf8.char(int(v))
      elseif verb == "o" then return fmt(spec .. "o", int(v)) end
      unsup("printf verb %" .. verb) end)
    if ai < args.n then
      local extra = {}
      for k = ai + 1, args.n do
        extra[#extra + 1] = T.typename(args[k]) .. "=" .. show(args[k])
      end o = o .. "%!(EXTRA " .. concat(extra, ", ") .. ")"
    end
    return o end

  -- POSIX quoting as mvdan.cc/sh's syntax.Quote writes it (go-task's shellQuote)
  local function shquote(s)
    if s == "" then return "''" end
    if find(s, "^[%w@%%+=:,./_-]+$") and not find(s, "^[=~]") then return s end
    if not find(s, "'", 1, true) then return "'" .. s .. "'" end
    return "\"" .. s:gsub('[$`"\\]', "\\%0") .. "\"" end
  -- shell words without expansions (go-task's splitArgs)
  local function splitargs(s)
    local l, cur, have, p = T.list(), {}, false, 1
    while p <= #s do local c = sub(s, p, p)
      if find(c, "%s") then if have then l[#l + 1] = concat(cur) cur, have = {}, false end p = p + 1
      elseif c == "'" then local e = find(s, "'", p + 1, true) or err("splitArgs: unclosed quote") cur[#cur + 1] = sub(s, p + 1, e - 1) have = true p = e + 1
      elseif c == '"' then p = p + 1 have = true
        while true do local d = sub(s, p, p)
          if d == "" then err("splitArgs: unclosed quote") end
          if d == '"' then p = p + 1 break end
          if d == "\\" and find(sub(s, p + 1, p + 1), '[$`"\\]') then cur[#cur + 1] = sub(s, p + 1, p + 1) p = p + 2
          elseif d == "$" or d == "`" then unsup("expansions in splitArgs")
          else cur[#cur + 1] = d p = p + 1 end end
      elseif c == "\\" then cur[#cur + 1] = sub(s, p + 1, p + 1) have = true p = p + 2
      elseif c == "$" or c == "`" then unsup("expansions in splitArgs")
      else cur[#cur + 1] = c have = true p = p + 1 end end
    if have then l[#l + 1] = concat(cur) end
    return l end

  local F = {}
  F["not"] = function(v) return not truth(v) end
  -- and / or are evaluated by gotmpl itself (lazily); these entries only make the names known
  F["and"] = function() end
  F["or"] = function() end
  F.len = function(v)
    if type(v) == "string" then
      return #v
    elseif islist(v) then
      return #v
    elseif ismap(v) then
      return #v.k
    end err("template: error calling len: len of type " .. T.typename(v))
  end
  F.index = function(v, ...)
    for _, k in ipairs({...}) do
      if islist(v) then local i = int(k) if i < 0 or i >= #v then err("template: error calling index: index out of range: " .. i) end v = v[i + 1]
      elseif ismap(v) then v = v.v[str(k)]
      elseif isnil(v) then err("template: error calling index: index of untyped nil")
      else err("template: error calling index: can't index item of type " .. T.typename(v)) end end
    return v end
  -- fmt's Sprint: a missing value prints as <nil>
  local function pshow(v) if isnil(v) then return "<nil>" end return show(v) end
  F.print = function(...)
    local o = {}
    local a = table.pack(...)
    for i = 1, a.n do
      local s = pshow(a[i])
      if i > 1 and type(a[i]) ~= "string" and type(a[i - 1]) ~= "string" then
        s = " " .. s
      end o[i] = s
    end
    return concat(o)
  end
  F.println = function(...) local o = {} local a = table.pack(...) for i = 1, a.n do o[i] = pshow(a[i]) end return concat(o, " ") .. "\n" end
  F.printf = function(f, ...) return gosprintf(str(f), ...) end
  F.eq = function(a, ...) if select("#", ...) == 0 then err("template: error calling eq: missing argument for comparison") end
    for _, b in ipairs(table.pack(...)) do if equal(a, b) then return true end end return false end
  F.ne = function(a, b) return not equal(a, b) end
  F.lt = function(a, b) return less(a, b) end
  F.le = function(a, b) return less(a, b) or equal(a, b) end
  F.gt = function(a, b) return less(b, a) end
  F.ge = function(a, b) return less(b, a) or equal(a, b) end
  -- defaults
  F.default = function(d, ...) local v = ... if select("#", ...) == 0 or not truth(v) then return d end return v end
  F.empty = function(v) return not truth(v) end
  F.coalesce = function(...) local a = table.pack(...) for i = 1, a.n do if truth(a[i]) then return a[i] end end return nil end
  F.ternary = function(a, b, c) if truth(c) then return a end return b end
  -- strings
  F.trim = function(s) return (str(s):gsub("^%s+", ""):gsub("%s+$", "")) end
  F.trimAll = function(cut, s) s = str(s) local set = {} for _, c in utf8.codes(str(cut)) do set[utf8.char(c)] = true end
    local cs = {} for _, c in utf8.codes(s) do cs[#cs + 1] = utf8.char(c) end
    local a, b = 1, #cs while a <= b and set[cs[a]] do a = a + 1 end while b >= a and set[cs[b]] do b = b - 1 end
    return concat(cs, "", a, b) end
  F.trimPrefix = function(p, s) p, s = str(p), str(s) if p ~= "" and sub(s, 1, #p) == p then return sub(s, #p + 1) end return s end
  F.trimSuffix = function(x, s) x, s = str(x), str(s) if x ~= "" and sub(s, -#x) == x then return sub(s, 1, #s - #x) end return s end
  F.upper = function(s) return str(s):upper() end
  F.lower = function(s) return str(s):lower() end
  F.title = function(s) return (str(s):gsub("(%a)(%a*)", function(b, c) return b:upper() .. c end)) end
  F.untitle = function(s) return (str(s):gsub("(%a)(%a*)", function(b, c) return b:lower() .. c end)) end
  F["repeat"] = function(n, s) return str(s):rep(int(n)) end
  F.substr = function(a, b, s)
    s = str(s) a, b = int(a), int(b)
    if a < 0 then
      return sub(s, 1, b)
    end
    if b < 0 or b > #s then
      return sub(s, a + 1)
    end
    return sub(s, a + 1, b)
  end
  F.trunc = function(n, s) s = str(s) n = int(n) if n < 0 then if -n >= #s then return s end return sub(s, #s + n + 1) end return sub(s, 1, n) end
  F.contains = function(x, s) return find(str(s), str(x), 1, true) ~= nil end
  F.hasPrefix = function(p, s) p = str(p) return sub(str(s), 1, #p) == p end
  F.hasSuffix = function(x, s) x = str(x) return x == "" or sub(str(s), -#x) == x end
  F.quote = function(...)
    local o = {}
    local a = table.pack(...)
    for i = 1, a.n do
      if not isnil(a[i]) then
        o[#o + 1] = goquote(str(a[i]))
      end
    end
    return concat(o, " ")
  end
  F.squote = function(...)
    local o = {}
    local a = table.pack(...)
    for i = 1, a.n do
      if not isnil(a[i]) then
        o[#o + 1] = "'" .. str(a[i]) .. "'"
      end
    end
    return concat(o, " ")
  end
  F.cat = function(...)
    local o = {}
    local a = table.pack(...)
    for i = 1, a.n do
      if not isnil(a[i]) then
        o[#o + 1] = show(a[i])
      end
    end
    return concat(o, " ")
  end
  F.indent = function(n, s) local pad = (" "):rep(int(n)) return pad .. str(s):gsub("\n", "\n" .. pad) end
  F.nindent = function(n, s) return "\n" .. F.indent(n, s) end
  F.replace = function(old, new, s) s, old, new = str(s), str(old), str(new)
    if old == "" then local o = {new} for _, c in utf8.codes(s) do o[#o + 1] = utf8.char(c) o[#o + 1] = new end return concat(o) end
    local o, p = {}, 1
    while true do local a, b = find(s, old, p, true) if not a then break end o[#o + 1] = sub(s, p, a - 1) o[#o + 1] = new p = b + 1 end
    o[#o + 1] = sub(s, p) return concat(o) end
  F.nospace = function(s) return (str(s):gsub("%s", "")) end
  F.toString = function(v) return str(v) end
  F.atoi = function(s) return math.tointeger(tonumber(str(s))) or 0 end
  F.int = function(v) return int(v) end
  F.int64 = F.int
  F.float64 = function(v) return (tonumber(type(v) == "string" and v or show(v)) or 0) + 0.0 end
  F.splitList = function(sep, s) s, sep = str(s), str(sep) local l = T.list()
    if sep == "" then for _, c in utf8.codes(s) do l[#l + 1] = utf8.char(c) end return l end
    local p = 1 while true do local a, b = find(s, sep, p, true) if not a then break end l[#l + 1] = sub(s, p, a - 1) p = b + 1 end
    l[#l + 1] = sub(s, p) return l end
  F.split = function(sep, s) local l = F.splitList(sep, s) local m = T.map() for i, x in ipairs(l) do T.put(m, "_" .. (i - 1), x) end return m end
  F.join = function(sep, v) if islist(v) then local o = {} for i = 1, #v do o[i] = str(v[i]) end return concat(o, str(sep)) end return str(v) end
  F.catLines = function(s) return (str(s):gsub("\r?\n", " ")) end
  F.splitLines = function(s) local l = T.list() s = str(s) local p = 1
    while true do local a, b = find(s, "\r?\n", p) if not a then break end l[#l + 1] = sub(s, p, a - 1) p = b + 1 end
    l[#l + 1] = sub(s, p) return l end
  F.shellQuote = function(s) return shquote(str(s)) end
  F.q = F.shellQuote
  F.splitArgs = function(s) return splitargs(str(s)) end
  -- lists and maps
  F.list = function(...)
    local a = table.pack(...)
    local l = T.list()
    for i = 1, a.n do
      if a[i] == nil then
        l[i] = {t = "null"}
      else
        l[i] = a[i]
      end
    end
    return l
  end
  F.first = function(l) l = tolist(l) return l[1] end
  F.last = function(l) l = tolist(l) return l[#l] end
  F.rest = function(l) l = tolist(l) return T.list(table.move(l, 2, #l, 1, {})) end
  F.initial = function(l) l = tolist(l) return T.list(table.move(l, 1, #l - 1, 1, {})) end
  F.append = function(l, v) l = tolist(l) local r = T.list(table.move(l, 1, #l, 1, {})) r[#r + 1] = v return r end
  F.push = F.append
  F.prepend = function(l, v) l = tolist(l) local r = T.list({v}) table.move(l, 1, #l, 2, r) return r end
  F.concat = function(...) local r = T.list() for _, l in ipairs({...}) do l = tolist(l) for i = 1, #l do r[#r + 1] = l[i] end end return r end
  F.reverse = function(l) l = tolist(l) local r = T.list() for i = #l, 1, -1 do r[#r + 1] = l[i] end return r end
  F.uniq = function(l)
    l = tolist(l)
    local r, seen = T.list(), {}
    for i = 1, #l do
      local k = T.typename(l[i]) .. show(l[i])
      if not seen[k] then
        seen[k] = true r[#r + 1] = l[i]
      end
    end
    return r
  end
  F.has = function(v, l) l = tolist(l) for i = 1, #l do if type(l[i]) == type(v) and l[i] == v then return true end end return false end
  F.without = function(l, ...) l = tolist(l) local r = T.list() local drop = {...}
    for i = 1, #l do local keep = true for _, d in ipairs(drop) do if l[i] == d then keep = false end end if keep then r[#r + 1] = l[i] end end return r end
  F.compact = function(l) l = tolist(l) local r = T.list() for i = 1, #l do if truth(l[i]) then r[#r + 1] = l[i] end end return r end
  F.sortAlpha = function(l) l = tolist(l) local r = T.list() for i = 1, #l do r[i] = str(l[i]) end table.sort(r) return r end
  F.dict = function(...) local a = table.pack(...) local m = T.map() for i = 1, a.n, 2 do T.put(m, str(a[i]), a[i + 1]) end return m end
  F.keys = function(...) local r = T.list() for _, m in ipairs({...}) do if ismap(m) then for _, k in ipairs(m.k) do r[#r + 1] = k end end end return r end
  F.values = function(m) local r = T.list() if ismap(m) then for _, k in ipairs(m.k) do r[#r + 1] = m.v[k] end end return r end
  F.get = function(m, k) if ismap(m) then local v = m.v[str(k)] if v == nil then return "" end return v end return "" end
  F.hasKey = function(m, k) return ismap(m) and m.v[str(k)] ~= nil end
  -- JSON
  F.toJson = function(v) return tojson(v) end
  F.toPrettyJson = function(v) return tojson(v, "  ", "") end
  F.toRawJson = F.toJson
  F.fromJson = function(s) local ok, v = pcall(fromjson, str(s)) if ok then return v end return T.map() end
  F.mustFromJson = function(s) return fromjson(str(s)) end
  -- arithmetic (integers, as sprig's)
  F.add = function(...) local n = 0 for _, v in ipairs({...}) do n = n + int(v) end return n end
  F.add1 = function(v) return int(v) + 1 end
  F.sub = function(a, b) return int(a) - int(b) end
  F.mul = function(...) local n = 1 for _, v in ipairs({...}) do n = n * int(v) end return n end
  F.div = function(a, b)
    a, b = int(a), int(b)
    if b == 0 then
      err("template: error calling div: runtime error: integer divide by zero")
    end
    local q = a // b
    if q < 0 and a % b ~= 0 then
      q = q + 1
    end
    return q
  end
  F.mod = function(a, b)
    a, b = int(a), int(b)
    if b == 0 then
      err("template: error calling mod: runtime error: integer divide by zero")
    end
    return math.fmod(a, b)
  end
  F.max = function(a, ...) local n = int(a) for _, v in ipairs({...}) do n = math.max(n, int(v)) end return n end
  F.min = function(a, ...) local n = int(a) for _, v in ipairs({...}) do n = math.min(n, int(v)) end return n end
  -- slash paths (path) and, on Linux, file paths (path/filepath) alike
  F.base = function(p) p = str(p) if p == "" then return "." end p = p:gsub("/+$", "") if p == "" then return "/" end return match(p, "[^/]*$") end
  F.dir = function(p) p = str(p) local d = match(p, "^(.*)/[^/]*$") if not d then return "." end return clean(d == "" and "/" or d) end
  F.ext = function(p) p = str(p) local e = match(p, "(%.[^./]*)$") return e or "" end
  F.clean = function(p) return clean(str(p)) end
  F.isAbs = function(p) return sub(str(p), 1, 1) == "/" end
  F.osBase, F.osDir, F.osExt, F.osClean, F.osIsAbs = F.base, F.dir, F.ext, F.clean, F.isAbs
  F.fromSlash = function(p) return str(p) end
  F.toSlash = F.fromSlash
  F.joinPath = function(...)
    local o = {}
    for _, v in ipairs({...}) do
      v = str(v)
      if v ~= "" then
        o[#o + 1] = v
      end
    end
    if #o == 0 then
      return ""
    end
    return clean(concat(o, "/"))
  end
  F.relPath = function(base, targ)
    base, targ = clean(str(base)), clean(str(targ))
    if base == targ then return "." end
    if (sub(base, 1, 1) == "/") ~= (sub(targ, 1, 1) == "/") then err("Rel: can't make " .. targ .. " relative to " .. base) end
    local b, t = {}, {}
    for x in base:gmatch("[^/]+") do if x ~= "." then b[#b + 1] = x end end
    for x in targ:gmatch("[^/]+") do if x ~= "." then t[#t + 1] = x end end
    local i = 1 while b[i] and t[i] and b[i] == t[i] do i = i + 1 end
    local o = {} for _ = i, #b do o[#o + 1] = ".." end for k = i, #t do o[#o + 1] = t[k] end
    return #o == 0 and "." or concat(o, "/") end
  return F, {str = str, clean = clean, fromjson = fromjson} end

return F0
