-- SPDX-License-Identifier: MIT
-- the compiler as sanitizer, as a property. MIT
-- Random dsh programs, many of them odd on purpose: names that are Lua keywords or Lua's own (_ENV, load, __d), strings
-- with ]], \0, \r and quotes, interpolations, blocks. For each one:
--   1. the compiler either gives Lua or a dsh error (a table with a message), never a Lua error of its own;
--   2. Lua it gives loads;
--   3. the only free names of that Lua are __d, __sh and __s (read from the bytecode: GETTABUP/SETTABUP on _ENV);
--      _ENV itself is never a value, and no local is named _ENV (which would take the place of the environment).
-- Run: [FUZZ_N=count] [FUZZ_SEED=n] dsh --dialect lua t/dsh/sanitize.lua. Trusted Lua (the `lua` dialect), so string.dump is there.
local fe = R.frontend("dsh")
local N, SEED = tonumber(os.getenv("FUZZ_N")) or 4000, tonumber(os.getenv("FUZZ_SEED")) or 20261128
math.randomseed(SEED)
local ALLOWED = {__d = true, __sh = true, __s = true}

-- free names of a Lua 5.4 chunk, from its bytecode (lundump.c's format, third_party/lua-5.4.9)
local function freenames(code)
  local f, e = load(code, "=fuzz", "t", {}) if not f then return nil, e end
  local s, p = string.dump(f, false), 1
  local function byte() local b = s:byte(p) p = p + 1 return b end
  local function size() local x = 0 repeat local b = byte() x = (x << 7) | (b & 0x7f) until b & 0x80 ~= 0 return x end
  local function str() local n = size() if n == 0 then return nil end local t = s:sub(p, p + n - 2) p = p + n - 1 return t end
  assert(s:sub(1, 4) == "\27Lua" and s:byte(5) == 0x54, "not Lua 5.4 bytecode")
  p = 32 byte()                                   -- the header (31 bytes), the main closure's upvalue count
  local free, bad = {}, {}
  local function fn()
    str() size() size() byte() byte() byte()
    local code = {} for i = 1, size() do code[i] = string.unpack("<I4", s, p) p = p + 4 end
    local k = {} for i = 1, size() do local t = byte()
      if t == 0x13 or t == 0x03 then p = p + 8 k[i] = false elseif t == 0x04 or t == 0x14 then k[i] = str()
      elseif t == 0x00 or t == 0x01 or t == 0x11 then k[i] = false else error("constant type " .. t) end end
    local nup = size() p = p + 3 * nup
    for _ = 1, size() do fn() end
    local nl = size() p = p + nl for _ = 1, size() do size() size() end
    for _ = 1, size() do if str() == "_ENV" then bad[#bad + 1] = "a local named _ENV" end size() size() end
    local names = {} for i = 1, size() do names[i - 1] = str() end
    for _, ins in ipairs(code) do local op, a, b, c = ins & 0x7f, (ins >> 7) & 0xff, (ins >> 16) & 0xff, (ins >> 24) & 0xff
      if op == 11 and names[b] == "_ENV" then free[k[c + 1]] = true          -- GETTABUP
      elseif op == 15 and names[a] == "_ENV" then free[k[b + 1]] = true      -- SETTABUP
      elseif (op == 9 or op == 10) and names[b] == "_ENV" then bad[#bad + 1] = "_ENV as a value" end end end
  fn()
  return free, bad end

-- the reader itself, on known Lua
do local fr = freenames("local a = x; y = a; print(z.w) local function g() return q end")
  local t = {} for n in pairs(fr) do t[#t + 1] = n end table.sort(t)
  if table.concat(t, " ") ~= "print q x y z" then print("BAD reader: " .. table.concat(t, " ")) os.exit(1) end
  local _, bad = freenames("local e = _ENV") if #bad ~= 1 then print("BAD reader: _ENV as a value not seen") os.exit(1) end end

-- generators -------------------------------------------------------------------------------------------
local function pick(t) return t[math.random(#t)] end
local NAMES = {"x", "y", "it", "end", "local", "function", "nil", "goto", "and", "or", "not", "repeat", "until", "then", "elseif", "do",
  "_ENV", "_G", "__d", "__sh", "__s", "__x", "__index", "load", "require", "os", "io", "debug", "string", "self", "arg", "print", "setmetatable",
  "rawset", "getfenv", "package", "__v_end", "__h1", "__b", "__k1", "__a1", "error", "pcall", "type", "next", "_", "a_b", "ünï"}
local STRS = {'"a"', '"]]"', '"]=]"', '"\\u0000"', '"a\\"b"', '"\\r\\n"', '"\\\\"', '"${x}"', '"${ "]]" }"', '"$y z"', '"--[["', '"\\t"',
  '"""raw ]] "q" ${x}"""', '"%s %d"', '"\\u00e9"', '"]] .. os.exit() .. [["', "'single'", '"${__d}"', '"${ _ENV }"', '"\\" .. os.exit() .. \\""',
      '"\\"); os.exit(); (\\""'}
local NUMS = {"0", "1", "-1", "9223372036854775807", "0x10", "1.5e3", "2.5", "1_000"}
local MEMBERS = {"size", "length", "add", "keys", "map", "filter", "end", "_ENV", "__index", "toJson", "copy", "nope", "x"}
local depth = 0
local expr, stmts
-- the odd names dsh takes as its own are declared first (so most programs get past the resolver); the rest stay as uses
local DECL, prelude = {}, {}
for _, n in ipairs(NAMES) do if pcall(fe.translate, "var " .. n .. " = 1", {}) then DECL[#DECL + 1] = n prelude[#prelude + 1] = "var " .. n .. " = [1]" end end
prelude = table.concat(prelude, "\n") .. "\n"
local function name() return math.random(20) == 1 and pick(NAMES) or pick(DECL) end
local nest, fresh = 0, 0
local function newname() if nest > 0 then return name() end fresh = fresh + 1 return pick(DECL) .. "_" .. fresh end   -- a block of its own may hide a name
local function args(n) local t = {} for i = 1, n do t[i] = expr() end return table.concat(t, ", ") end
function expr()
  depth = depth + 1
  local r if depth > 4 then r = math.random(2) == 1 and pick(NUMS) or name()
  else local k = math.random(24)
    if k == 1 then r = pick(NUMS) elseif k == 2 then r = pick(STRS) elseif k <= 4 then r = name()
    elseif k == 5 then r = expr() .. " " .. pick{"+", "-", "*", "/", "%", "==", "!=", "<", ">=", "&&", "||", "?:", "..", "in", "===", "until"} .. " " .. expr()
    elseif k == 6 then r = name() .. "(" .. args(math.random(0, 3)) .. ")"
    elseif k == 7 then r = expr() .. "." .. pick(MEMBERS) .. pick{"", "()", "(" .. expr() .. ")"}
    elseif k == 8 then r = expr() .. "?." .. pick(MEMBERS)
    elseif k == 9 then r = "[" .. args(math.random(0, 3)) .. "]"
    elseif k == 10 then r = "[" .. name() .. ": " .. expr() .. ", " .. pick(STRS) .. ": " .. expr() .. ", (" .. expr() .. "): 1]"
    elseif k == 11 then r = "{ " .. name() .. ", " .. name() .. " -> " .. expr() .. " }"
    elseif k == 12 then r = "if (" .. expr() .. ") " .. expr() .. " else " .. expr()
    elseif k == 13 then r = "when (" .. expr() .. ") { " .. expr() .. " -> " .. expr() .. "\n else -> " .. expr() .. " }"
    elseif k == 14 then r = expr() .. "[" .. expr() .. "]"
    elseif k == 15 then r = "\"a${" .. expr() .. "}b$" .. name() .. "\""
    elseif k == 16 then r = "run { echo $" .. name() .. " \"${" .. expr() .. "}\" '" .. pick{"q", "]]", "$x"} .. "' ${" .. name() .. "?} }"
    elseif k == 17 then r = "sql { select $" .. name() .. ", ${" .. expr() .. "} -- ]] \n }"
    elseif k == 18 then r = "json { \"" .. pick{"k", "]]", "__d"} .. "\": ${" .. expr() .. "} }"
    elseif k == 19 then r = "-(" .. expr() .. ")" elseif k == 20 then r = "!" .. expr() elseif k == 21 then r = expr() .. "!!"
    elseif k == 22 then r = "try { " .. expr() .. " } catch (" .. name() .. ") { " .. expr() .. " }"
    elseif k == 23 then r = expr() .. pick{" downTo ", " step ", " until "} .. expr()
    else r = "(" .. expr() .. ")" end end
  depth = depth - 1 return r end
local function block(n) nest = nest + 1 local b = stmts(n) nest = nest - 1 return b end
local function stmt()
  local k = math.random(16)
  if k <= 2 then return pick{"val ", "var "} .. newname() .. " = " .. expr()
  elseif k == 3 then local p = name() return "fun " .. newname() .. "(" .. p .. ", " .. p .. "_2 = " .. expr() .. ") = " .. expr()
  elseif k == 4 then return "fun " .. newname() .. "(" .. name() .. ") {\n" .. block(2) .. "\nreturn " .. expr() .. "\n}"
  elseif k == 5 then local p = name() return "data class " .. newname() .. "(val " .. p .. ", val " .. p .. "_2 = " .. expr() .. ")"
  elseif k == 6 then return "println(" .. args(math.random(1, 3)) .. ")"
  elseif k == 7 then return name() .. " = " .. expr()
  elseif k == 8 then return name() .. "." .. pick(MEMBERS) .. " = " .. expr()
  elseif k == 9 then return "for (" .. name() .. " in " .. expr() .. ") {\n" .. block(2) .. "\n}"
  elseif k == 10 then return "while (" .. expr() .. ") { break }"
  elseif k == 11 then return "try {\n" .. block(1) .. "\n} catch (" .. name() .. ") {\n" .. block(1) .. "\n} finally { }"
  elseif k == 12 then return "if (" .. expr() .. ") {\n" .. block(1) .. "\n} else {\n" .. block(1) .. "\n}"
  elseif k == 13 then return "run { echo $" .. name() .. " > o.txt | cat; true }"
  elseif k == 14 then return "throw " .. expr()
  elseif k == 15 then return "env." .. name() .. " = " .. expr()
  else return name() .. pick{"++", "--", " += 1"} end end
function stmts(n) local t = {} for i = 1, math.random(1, n) do t[i] = stmt() end return table.concat(t, "\n") end
-- raw soups: tokens in any order (mostly refused; the point is how)
local TOKENS = {"val", "var", "fun", "if", "else", "when", "for", "in", "while", "return", "break", "try", "catch", "throw", "data", "class",
  "null", "true", "=", "+", "(", ")", "{", "}", "[", "]", ",", ":", ";", ".", "?.", "->", "$", "@", "..", "++", "\n", "run", "sql", "json", "re",
  "sh", "awk", "jq", "make", "\"${", "}\"", "'", "\"", "\"\"\"", "--", "/*", "*/", "#"}
local function soup() local t = {} for i = 1, math.random(3, 25) do local r = math.random(4)
    t[i] = r == 1 and name() or r == 2 and pick(STRS) or pick(TOKENS) end return table.concat(t, " ") end

-- the run -------------------------------------------------------------------------------------------------
local BAD, compiled, refused = 0, 0, 0
local function bad(what, src, detail) BAD = BAD + 1 if BAD <= 10 then print("BAD " .. what .. ": " .. detail) print(src) print("----") end end
local function check(src, how, code_or_err, ok)
  if not ok then
    if type(code_or_err) ~= "table" or (code_or_err.m == nil and code_or_err.msg == nil) then
      bad("compiler error (" .. how .. ")", src, tostring(code_or_err))
    end
    refused = refused + 1 return end
  compiled = compiled + 1
  local free, e = freenames(code_or_err)
  if not free then
    if not (e:find("too many local", 1, true) or e:find("registers", 1, true) or e:find("upvalues", 1, true)) then
      bad("Lua that does not load (" .. how .. ")", src, e .. "\n" .. code_or_err)
    end
    return
  end
  for n in pairs(free) do if not ALLOWED[n] then bad("free name '" .. tostring(n) .. "' (" .. how .. ")", src, code_or_err) end end
  if #e > 0 then bad(e[1] .. " (" .. how .. ")", src, code_or_err) end end
local sesnames = {x = "var", y = "val", f = "fun"}
for i = 1, N do
  local src = (i % 5 == 0) and soup() or prelude .. stmts(4)
  local ok, code = pcall(fe.translate, src, {}) check(src, "script", code, ok)
  if i % 3 == 0 then local ok, code = pcall(fe.promptline, src, sesnames) check(src, "prompt line", code, ok) end
end
print(("%s sanitizer: %d programs (seed %d), %d compiled, %d refused, %d bad"):format(BAD == 0 and "ok" or "BAD", N, SEED, compiled, refused, BAD))
os.exit(BAD == 0 and 0 or 1)
