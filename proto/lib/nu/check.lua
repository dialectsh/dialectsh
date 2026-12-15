-- SPDX-License-Identifier: MIT
-- nu/check.lua: nu's parse-time type pass (crates nu-parser type_check.rs, nu-protocol ty.rs of 0.117) and its small
-- parse-time evaluator of `const` values. Input: the AST of lib/nu/AST.md; output: a list of errors with nu's codes
-- (nu reports them from its parser, so they are nu::parser::*). Unknown is `any`: a program nu accepts is never
-- refused here; what nu leaves to the runtime stays there. MIT
--
-- nu computes two types per pipeline element. The expression type (`ety` below) flows from element to element
-- while parsing: `$in` takes the type of what flows in, operators are checked on it, `let x = ...` gives it to x.
-- The pipeline check (`flow` below, nu's check_pipeline_type) runs once per block: the first pipeline gets the
-- block's input (`any`; a def's declared input types, one pass each), the later ones `nothing`; a call must accept
-- what flows in (input_type_mismatch) and passes on its declared output. A def's body must give its declared
-- output (output_type_mismatch).
local E = require "errors"
local S = require "sigs"
local C = {}

local PFX = "nu::parser::"
local function T(k) return {k=k} end
local ANY, INT, FLOAT, NUMBER, STRING, BOOL, NOTHING = T"any", T"int", T"float", T"number", T"string", T"bool", T"nothing"
local DUR, FS, DATE, BINARY, RANGE, CLOSURE, BLOCK = T"duration", T"filesize", T"datetime", T"binary", T"range", T"closure", T"block"
local CELLPATH, GLOB, ERROR = T"cell-path", T"glob", T"error"
local function list(of) return {k="list", of=of} end
local RECORD, TABLE = {k="record", cols={}}, {k="table", cols={}}
C.ANY = ANY

-- types ----------------------------------------------------------------------------------------------------------
local PRIM = {any=ANY, int=INT, float=FLOAT, number=NUMBER, string=STRING, bool=BOOL, boolean=BOOL, nothing=NOTHING,
  duration=DUR, filesize=FS, datetime=DATE, date=DATE, binary=BINARY, range=RANGE, closure=CLOSURE, block=BLOCK,
  ["cell-path"]=CELLPATH, glob=GLOB, error=ERROR, path=STRING, directory=STRING, condition=BOOL,
  expression=ANY, external_arg=ANY, variable=ANY, vardecl=ANY, signature=ANY, ["external-signature"]=ANY,
  ["full-cell-path"]=ANY, ["import-pattern"]=ANY, ["match-block"]=ANY, math=ANY, operator=ANY}

-- a syntax shape tree (sigs.shape, or the parser's typeshape) as the type nu gives it (SyntaxShape::to_type)
local function fromshape(sh)
  if not sh then return ANY end
  local k = sh.k
  if k == "list" then return list(fromshape(sh.of)) end
  if k == "record" or k == "table" then
    local cols = {}
    for i, c in ipairs(sh.cols or {}) do cols[i] = {c[1], fromshape(c[2])} end
    return {k=k, cols=cols}
  end
  if k == "oneof" then
    local alts = {}
    for i, a in ipairs(sh.alts) do alts[i] = fromshape(a) end
    return {k="oneof", alts=alts}
  end
  if k == "kw" then return fromshape(sh.of) end
  if k == "closure" then return CLOSURE end
  local p = PRIM[k]
  if p then return p end
  return {k="custom", name=k}
end
C.fromshape = fromshape

-- a type's text (nu's Display for Type)
local function tostr(t)
  local k = t.k
  if k == "list" then return "list<"..tostr(t.of)..">" end
  if k == "record" or k == "table" then
    if #t.cols == 0 then return k end
    local o = {}
    for i, c in ipairs(t.cols) do o[i] = c[1]..": "..tostr(c[2]) end
    return k.."<"..table.concat(o, ", ")..">"
  end
  if k == "oneof" then
    if #t.alts == 0 then return "oneof" end
    local o = {}
    for i, a in ipairs(t.alts) do o[i] = tostr(a) end
    return "oneof<"..table.concat(o, ", ")..">"
  end
  if k == "custom" then return t.name end
  return k
end
C.tostr = tostr

-- a type text (annotations, signatures) as a type; text nu would refuse was refused by the parser: any
local textcache = {}
local function fromtext(s)
  if not s then return ANY end
  local t = textcache[s]
  if t then return t end
  local ok, sh = pcall(S.shape, (s:gsub("^%s+", ""):gsub("%s+$", "")))
  t = ok and fromshape(sh) or ANY
  textcache[s] = t
  return t
end
C.fromtext = fromtext

local function same(a, b)
  if a == b then return true end
  if a.k ~= b.k then return false end
  local k = a.k
  if k == "list" then return same(a.of, b.of) end
  if k == "custom" then return a.name == b.name end
  if k == "record" or k == "table" then
    if #a.cols ~= #b.cols then return false end
    for i, c in ipairs(a.cols) do if c[1] ~= b.cols[i][1] or not same(c[2], b.cols[i][2]) then return false end end
    return true
  end
  if k == "oneof" then
    if #a.alts ~= #b.alts then return false end
    for i, x in ipairs(a.alts) do if not same(x, b.alts[i]) then return false end end
    return true
  end
  return true
end

-- subtyping (nu's CompareTypes): "sub", "eq", "sup" or nil (unrelated)
local REV = {sub="sup", sup="sub", eq="eq"}
local function combine(a, b)
  if b == "eq" then return a end
  if a == "eq" then return b end
  if a == b then return a end
end
local compare
local function getcol(cols, name) for _, c in ipairs(cols) do if c[1] == name then return c[2] end end end
local function colcmp(a, b)
  if #a == 0 and #b == 0 then return "eq" end
  if #a == 0 then return "sup" end
  if #b == 0 then return "sub" end
  local flipped, l, r, acc = false, a, b, "sup"
  if #a == #b then acc = "eq" elseif #a > #b then flipped, l, r = true, b, a end
  for _, c in ipairs(l) do
    local rt = getcol(r, c[1])
    if not rt then return nil end
    local rel = (c[2].k == "any" or rt.k == "any") and "eq" or compare(c[2], rt)
    if not rel then return nil end
    acc = combine(acc, rel)
    if not acc then return nil end
  end
  return flipped and REV[acc] or acc
end
local function sub_or_eq(r) return r == "sub" or r == "eq" end
-- oneof `alts` against a plain type
local function oneof_sub(alts, t)
  for _, a in ipairs(alts) do if not sub_or_eq(compare(a, t)) then return false end end
  return true
end
local function oneof_sup(alts, t)
  for _, a in ipairs(alts) do local r = compare(a, t) if r == "sup" or r == "eq" then return true end end
  return false
end
local function oneof_cmp(alts, t)
  if t.k == "any" then return "sub" end
  if #alts == 0 then return "sub" end
  local sb, sp = oneof_sub(alts, t), oneof_sup(alts, t)
  if sb and sp then return "eq" elseif sb then return "sub" elseif sp then return "sup" end
end
function compare(a, b)
  local ak, bk = a.k, b.k
  if bk == "any" then return "sub" end
  if ak == "any" then return "sup" end
  if ak == "closure" and bk == "block" then return "sup" end
  if ak == "block" and bk == "closure" then return "sub" end
  if (ak == "string" or ak == "int") and bk == "cell-path" then return "sub" end
  if ak == "cell-path" and (bk == "string" or bk == "int") then return "sup" end
  if (ak == "float" or ak == "int") and bk == "number" then return "sub" end
  if ak == "number" and (bk == "float" or bk == "int") then return "sup" end
  if ak == "glob" and bk == "string" then return "sup" end
  if ak == "string" and bk == "glob" then return "sub" end
  if ak == "list" and bk == "list" then return compare(a.of, b.of) end
  if (ak == "record" and bk == "record") or (ak == "table" and bk == "table") then return colcmp(a.cols, b.cols) end
  if ak == "table" and bk == "list" then
    local e = b.of
    if e.k == "any" then return "sub" end
    if e.k == "record" then return colcmp(a.cols, e.cols) end
    return compare({k="record", cols=a.cols}, e)
  end
  if ak == "list" and bk == "table" then
    local e = a.of
    if e.k == "any" then return "sup" end
    if e.k == "record" then return colcmp(e.cols, b.cols) end
    return compare(e, {k="record", cols=b.cols})
  end
  if ak == "oneof" and bk == "oneof" then
    local ea, eb = #a.alts == 0, #b.alts == 0
    if ea and eb then return "eq" elseif ea then return "sub" elseif eb then return "sup" end
    local sb, sp = true, true
    for _, x in ipairs(a.alts) do if not (oneof_cmp(b.alts, x) == "sup" or oneof_cmp(b.alts, x) == "eq") then sb = false break end end
    for _, x in ipairs(b.alts) do if not (oneof_cmp(a.alts, x) == "sup" or oneof_cmp(a.alts, x) == "eq") then sp = false break end end
    if sb and sp then return "eq" elseif sb then return "sub" elseif sp then return "sup" end
    return nil
  end
  if ak == "oneof" then return oneof_cmp(a.alts, b) end
  if bk == "oneof" then local r = oneof_cmp(b.alts, a) return r and REV[r] end
  if same(a, b) then return "eq" end
  return nil
end

-- whether a value of type src may go where dst is expected (nu's is_assignable_to: lax, `any` fits both ways)
local assignable
local function colassign(src, dst)
  if #src == 0 or #dst == 0 then return true end
  for _, c in ipairs(dst) do
    local st = getcol(src, c[1])
    if not st or not assignable(st, c[2]) then return false end
  end
  return true
end
function assignable(src, dst)
  local dk, sk = dst.k, src.k
  if dk == "table" and sk == "list" then
    local e = src.of
    if e.k == "any" then return true end
    if e.k == "record" then return colassign(e.cols, dst.cols) end
    return assignable(e, {k="record", cols=dst.cols})
  end
  if dk == "list" and sk == "table" then
    local e = dst.of
    if e.k == "any" then return true end
    if e.k == "record" then return colassign(src.cols, e.cols) end
    return assignable({k="record", cols=src.cols}, e)
  end
  if dk == "list" and sk == "list" then return assignable(src.of, dst.of) end
  if (dk == "record" and sk == "record") or (dk == "table" and sk == "table") then return colassign(src.cols, dst.cols) end
  if dk == "glob" and sk == "string" then return true end
  if dk == "string" and sk == "glob" then return false end
  if dk == "oneof" and sk == "oneof" then
    if #src.alts == 0 then return true end
    if #dst.alts == 0 then return false end
    for _, s in ipairs(src.alts) do for _, d in ipairs(dst.alts) do if assignable(s, d) then return true end end end
    return false
  end
  if dk == "oneof" then
    for _, d in ipairs(dst.alts) do if assignable(src, d) then return true end end
    return false
  end
  if sk == "oneof" then
    if #src.alts == 0 then return true end
    for _, s in ipairs(src.alts) do if assignable(s, dst) then return true end end
    return false
  end
  if (dk == "list" or dk == "table" or dk == "record") and sk == "custom" then return true end
  if sk == "cell-path" then return sub_or_eq(compare(src, dst)) end
  return compare(src, dst) ~= nil
end
C.assignable = assignable

-- the narrowest common supertype (nu's union: flat_widen, else a oneof)
local union
local function widencols(a, b)
  if #a == 0 or #b == 0 then return {} end
  local small, big = a, b
  if #a > #b then small, big = b, a end
  local o = {}
  for _, c in ipairs(small) do
    local bt = getcol(big, c[1])
    if bt then o[#o + 1] = {c[1], union(c[2], bt)} end
  end
  return o
end
local function widen(a, b)
  local ak, bk = a.k, b.k
  if ak == "any" or bk == "any" then return ANY end
  if (ak == "int" and bk == "float") or (ak == "float" and bk == "int") then return NUMBER end
  if (ak == "glob" and bk == "string") or (ak == "string" and bk == "glob") then return nil end
  if (ak == "string" or ak == "int") and bk == "cell-path" then return nil end
  if ak == "cell-path" and (bk == "string" or bk == "int") then return nil end
  if ak == "record" and bk == "record" then return {k="record", cols=widencols(a.cols, b.cols)} end
  if ak == "table" and bk == "table" then return {k="table", cols=widencols(a.cols, b.cols)} end
  if (ak == "list" and bk == "table") or (ak == "table" and bk == "list") then return nil end
  local rel = compare(a, b)
  if rel == "sub" then return b end
  if rel == "eq" or rel == "sup" then return a end
  return nil
end
local function addty(alts, t)
  if t.k == "oneof" then
    for _, x in ipairs(t.alts) do addty(alts, x) end
    return alts
  end
  for i, x in ipairs(alts) do
    local w = widen(x, t)
    if w then alts[i] = w return alts end
  end
  alts[#alts + 1] = t
  return alts
end
function union(a, b)
  if not a then return b end
  if not b then return a end
  local w = widen(a, b)
  if w then return w end
  local alts = {}
  if a.k == "oneof" then for i, x in ipairs(a.alts) do alts[i] = x end else alts[1] = a end
  addty(alts, b)
  return {k="oneof", alts=alts}
end
C.union = union

-- operators (nu's math_result_type) ----------------------------------------------------------------------------
local function isnum(t) local k = t.k return k == "int" or k == "float" or k == "number" end
local function number_types(l, r)
  local lk, rk = l.k, r.k
  if lk == "int" and rk == "int" then return INT end
  if (lk == "int" or lk == "number") and (rk == "int" or rk == "number") then return NUMBER end
  if lk == "float" and isnum(r) then return FLOAT end
  if (lk == "int" or lk == "number") and rk == "float" then return FLOAT end
end
local function custom(l, r)
  if l.k == "custom" then return l end
end
local function custom_cmp(l)
  if l.k == "custom" then return {k="oneof", alts={BOOL, l}} end
end
-- each operand may be a oneof: every pair is tried, the results joined
local function opcheck(f, on_any, l, r)
  if on_any and (l.k == "any" or r.k == "any") then return on_any end
  if l.k == "oneof" or r.k == "oneof" then
    local ls = l.k == "oneof" and l.alts or {l}
    local rs = r.k == "oneof" and r.alts or {r}
    local acc
    for _, a in ipairs(ls) do for _, b in ipairs(rs) do
      local t = f(a, b)
      if t then acc = union(acc, t) end
    end end
    return acc
  end
  return f(l, r)
end
local function commutative(f) return function(l, r) return f(l, r) or f(r, l) end end
local function k2(l, r) return l.k, r.k end
local add = commutative(function(l, r)
  local n = number_types(l, r) if n then return n end
  local lk, rk = k2(l, r)
  if lk == "string" and rk == "string" then return STRING end
  if lk == "datetime" and rk == "duration" then return DATE end
  if lk == "duration" and rk == "duration" then return DUR end
  if lk == "filesize" and rk == "filesize" then return FS end
  return custom(l, r)
end)
local function subtract(l, r)
  local n = number_types(l, r) if n then return n end
  local lk, rk = k2(l, r)
  if lk == "datetime" and rk == "datetime" then return DUR end
  if lk == "datetime" and rk == "duration" then return DATE end
  if lk == "duration" and rk == "duration" then return DUR end
  if lk == "filesize" and rk == "filesize" then return FS end
  return custom(l, r)
end
local multiply = commutative(function(l, r)
  local n = number_types(l, r) if n then return n end
  local lk = l.k
  if lk == "filesize" and isnum(r) then return FS end
  if lk == "duration" and isnum(r) then return DUR end
  return custom(l, r)
end)
local function divide(l, r)
  if isnum(l) and isnum(r) then return FLOAT end
  local lk, rk = k2(l, r)
  if lk == "filesize" and rk == "filesize" then return FLOAT end
  if lk == "duration" and rk == "duration" then return FLOAT end
  if lk == "filesize" and isnum(r) then return FS end
  if lk == "duration" and isnum(r) then return DUR end
  return custom(l, r)
end
local function floordiv(l, r)
  local n = number_types(l, r) if n then return n end
  local lk, rk = k2(l, r)
  if lk == "filesize" and rk == "filesize" then return INT end
  if lk == "duration" and rk == "duration" then return INT end
  if lk == "filesize" and isnum(r) then return FS end
  if lk == "duration" and isnum(r) then return DUR end
  return custom(l, r)
end
local function modulo(l, r)
  local n = number_types(l, r) if n then return n end
  local lk, rk = k2(l, r)
  if lk == "filesize" and rk == "filesize" then return FS end
  if lk == "duration" and rk == "duration" then return DUR end
  if lk == "filesize" and isnum(r) then return FS end
  if lk == "duration" and isnum(r) then return DUR end
  return custom(l, r)
end
local function pow(l, r) return number_types(l, r) or custom(l, r) end
local concat = commutative(function(l, r)
  local lk, rk = k2(l, r)
  if lk == "list" and rk == "list" then return list(union(l.of, r.of)) end
  if lk == "table" and rk == "table" then return {k="table", cols=widencols(l.cols, r.cols)} end
  if lk == "table" and rk == "list" then return list(union({k="record", cols=l.cols}, r.of)) end
  if lk == "string" and rk == "string" then return STRING end
  if lk == "binary" and rk == "binary" then return BINARY end
  return custom(l, r)
end)
local function ordcmp(l, r)
  if isnum(l) and isnum(r) then return BOOL end
  local lk, rk = k2(l, r)
  if lk == rk and (lk == "string" or lk == "duration" or lk == "datetime" or lk == "filesize" or lk == "bool") then return BOOL end
  if lk == "custom" then return custom_cmp(l) end
  if lk == "nothing" or rk == "nothing" then return NOTHING end
end
local function timecmp(l, r)
  local lk, rk = k2(l, r)
  if lk == "datetime" and (rk == "datetime" or rk == "duration") then return BOOL end
  if lk == "custom" then return custom_cmp(l) end
  if lk == "any" and rk == "custom" then return custom_cmp(r) end
  if lk == "any" and (rk == "datetime" or rk == "duration" or rk == "nothing" or rk == "any") then return BOOL end
  if (lk == "datetime" or lk == "nothing") and rk == "any" then return BOOL end
  if lk == "nothing" or rk == "nothing" then return NOTHING end
end
local function strcmp(l, r)
  local lk, rk = k2(l, r)
  if (lk == "string" or lk == "any") and (rk == "string" or rk == "any") then return BOOL end
  if lk == "custom" then return custom_cmp(l) end
end
local function elemok(t, u)
  if u.k == "oneof" then
    for _, x in ipairs(u.alts) do if elemok(t, x) then return true end end
    return false
  end
  return assignable(u, t) or number_types(t, u) ~= nil
end
local function inop(l, r)
  local lk, rk = k2(l, r)
  if rk == "list" and elemok(l, r.of) then return BOOL end
  if isnum(l) and rk == "range" then return BOOL end
  if lk == "string" and (rk == "string" or rk == "record") then return BOOL end
  if lk == "custom" then return custom_cmp(l) end
end
local function boolop(l, r)
  if l.k == "bool" and r.k == "bool" then return BOOL end
  return custom(l, r)
end
local function bitop(l, r) if l.k == "int" and r.k == "int" then return INT end end

-- per operator: the result function, the result when an operand is any, and the operand types it supports
local function set(...) local o = {} for _, k in ipairs{...} do o[k] = true end return o end
local NUMS = set("int", "float", "number")
local MATH = {
  ["+"] = {add, ANY, set("int", "float", "number", "string", "datetime", "duration", "filesize")},
  ["-"] = {subtract, ANY, set("int", "float", "number", "datetime", "duration", "filesize")},
  ["*"] = {multiply, ANY, set("int", "float", "number", "duration", "filesize")},
  ["/"] = {divide, ANY, set("int", "float", "number", "filesize", "duration")},
  ["//"] = {floordiv, ANY, set("int", "float", "number", "filesize", "duration")},
  mod = {modulo, ANY, set("int", "float", "number", "filesize", "duration")},
  ["**"] = {pow, ANY, NUMS},
  ["++"] = {concat, ANY, set("list", "table", "string", "binary", "any", "custom")},
  ["and"] = {boolop, ANY, set("bool")}, ["or"] = {boolop, ANY, set("bool")}, xor = {boolop, ANY, set("bool")},
  ["<"] = {ordcmp, BOOL, set("int", "float", "number", "string", "filesize", "duration", "datetime", "bool", "nothing")},
  ["=~"] = {strcmp, nil, set("string")},
  ["starts-with"] = {strcmp, nil, set("string")},
  ["older-than"] = {timecmp, nil, set("datetime", "duration")},
  ["bit-and"] = {bitop, ANY, set("int")},
}
for _, o in ipairs{"<=", ">", ">="} do MATH[o] = MATH["<"] end
for _, o in ipairs{"!~", "like", "not-like"} do MATH[o] = MATH["=~"] end
for _, o in ipairs{"not-starts-with", "ends-with", "not-ends-with"} do MATH[o] = MATH["starts-with"] end
MATH["newer-than"] = MATH["older-than"]
for _, o in ipairs{"bit-or", "bit-xor", "bit-shl", "bit-shr"} do MATH[o] = MATH["bit-and"] end
-- nu prints these operators by their canonical name
local OPNAME = {like="=~", ["not-like"]="!~"}
local IN = set("list", "range", "string", "record", "custom", "any")

-- the result type of `l op r`, or nil and the error parts (code, message, which operand: "l", "r" or "both", help)
local function mathtype(op, l, r)
  local name = OPNAME[op] or op
  if op == "==" or op == "!=" then
    if l.k == "custom" then return custom_cmp(l) end
    return BOOL
  end
  if op == "in" or op == "not-in" or op == "has" or op == "not-has" then
    local a, b, side = l, r, "r"
    if op == "has" or op == "not-has" then a, b, side = r, l, "l" end
    local t = opcheck(inop, ANY, a, b)
    if t then return t end
    if IN[b.k] then
      return nil, "operator_incompatible_types", "Types '"..tostr(l).."' and '"..tostr(r).."' are not compatible for the '"..name.."' operator.", "both"
    end
    return nil, "operator_unsupported_type", "The '"..name.."' operator does not work on values of type '"..tostr(b).."'.", side
  end
  local m = MATH[op]
  if not m then return ANY end
  local t = opcheck(m[1], m[2], l, r)
  if t then return t end
  local ok = m[3]
  local function sup(x) return ok[x.k] or x.k == "any" or x.k == "custom" end
  local help
  if op == "++" and (l.k == "list" or l.k == "table" or r.k == "list" or r.k == "table") then
    help = "if you meant to append a value to a list or a record to a table, use the `append` command or wrap the value in a list. For example: `$list ++ $value` should be `$list ++ [$value]` or `$list | append $value`."
  end
  if sup(l) and sup(r) then
    return nil, "operator_incompatible_types", "Types '"..tostr(l).."' and '"..tostr(r).."' are not compatible for the '"..name.."' operator.", "both", help
  elseif sup(l) then
    return nil, "operator_unsupported_type", "The '"..name.."' operator does not work on values of type '"..tostr(r).."'.", "r", help
  end
  return nil, "operator_unsupported_type", "The '"..name.."' operator does not work on values of type '"..tostr(l).."'.", "l", help
end
C.mathtype = mathtype

-- nu's combined_type_string: "a", "a or b", "a, b, or c"
local function typelist(t)
  local items = t.k == "oneof" and t.alts or {t}
  local seen, o = {}, {}
  for _, x in ipairs(items) do
    local s = tostr(x)
    if not seen[s] then seen[s] = true o[#o + 1] = s end
  end
  if #o == 1 then return o[1] end
  if #o == 2 then return o[1].." or "..o[2] end
  local last = table.remove(o)
  return table.concat(o, ", ")..", or "..last
end

-- signatures: input/output pairs as types -------------------------------------------------------------------------
local iocache = setmetatable({}, {__mode="k"})
-- io of a sigs entry ({input=, output=} texts) or of a def node ({in, out} texts)
local function iotypes(io)
  if not io then return nil end
  local c = iocache[io]
  if c then return c end
  c = {}
  for i, p in ipairs(io) do c[i] = {fromtext(p.input or p[1]), fromtext(p.output or p[2])} end
  iocache[io] = c
  return c
end
-- the output a signature gives for an input (nu's get_output_type), nil when no pair accepts it
local function outputfor(io, input)
  if not io or #io == 0 then return ANY end
  local acc
  for _, p in ipairs(io) do
    if assignable(input, p[1]) then acc = union(acc, p[2]) end
  end
  return acc
end

-- the parse-time evaluator of const values ----------------------------------------------------------------------
-- values: Lua numbers (int, float), strings, booleans, NULL, {list=true, ...}, {rec=true, keys={}, vals={}},
-- {dur=ns}, {fs=bytes}, {bin=bytes}, {date=text}, {range=true, from, step, to, excl}; nil is "not evaluated" (a
-- command, a closure, anything this evaluator does not do: the runtime computes it as before)
local NULL = setmetatable({}, {__tostring=function() return "null" end})
C.NULL = NULL
local ConstErr = {}
local function cfail(code, node) error(setmetatable({code=code, node=node}, ConstErr), 0) end
local MAXI, MINI = math.maxinteger, math.mininteger
local function iadd(a, b, n)
  local r = a + b
  if (b > 0 and r < a) or (b < 0 and r > a) then cfail("operator_overflow", n) end
  return r
end
local function imul(a, b, n)
  if a == 0 or b == 0 then return 0 end
  local r = a * b
  if r // b ~= a or (a == -1 and b == MINI) or (b == -1 and a == MINI) then cfail("operator_overflow", n) end
  return r
end
local function vtype(v)
  local tv = type(v)
  if tv == "number" then return math.type(v) == "integer" and INT or FLOAT end
  if tv == "string" then return STRING end
  if tv == "boolean" then return BOOL end
  if v == NULL then return NOTHING end
  if v.dur then return DUR end
  if v.fs then return FS end
  if v.bin then return BINARY end
  if v.date then return DATE end
  if v.range then return RANGE end
  if v.list then
    local acc
    for i = 1, #v do acc = union(acc, vtype(v[i])) end
    return list(acc or ANY)
  end
  if v.rec then
    local cols = {}
    for i, k in ipairs(v.keys) do cols[i] = {k, vtype(v.vals[k])} end
    return {k="record", cols=cols}
  end
  return ANY
end
C.vtype = vtype
local function veq(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  if a == NULL or b == NULL then return a == b end
  if a.list and b.list then
    if #a ~= #b then return false end
    for i = 1, #a do if not veq(a[i], b[i]) then return false end end
    return true
  end
  if a.rec and b.rec then
    if #a.keys ~= #b.keys then return false end
    for _, k in ipairs(a.keys) do if b.vals[k] == nil or not veq(a.vals[k], b.vals[k]) then return false end end
    return true
  end
  if a.dur and b.dur then return a.dur == b.dur end
  if a.fs and b.fs then return a.fs == b.fs end
  if a.bin and b.bin then return a.bin == b.bin end
  return nil
end

-- the const evaluator over VAL (values of const variables by id): the value of an expression node, nil when it cannot tell
local function evaluator(VAL)
  local cev
  local function cpath(v, path, n)
    for _, m in ipairs(path) do
      if v == nil then return nil end
      local k = m.k
      if type(k) == "number" and type(v) == "table" and v.list then
        local x = v[k + 1]
        if x == nil then
          if m.opt then return NULL end
          cfail("access_beyond_end", n)
        end
        v = x
      elseif type(k) == "string" and type(v) == "table" and v.rec then
        local x = v.vals[k]
        if x == nil then
          if m.opt then return NULL end
          cfail("column_not_found", n)
        end
        v = x
      else return nil end
    end
    return v
  end
  local function cbin(op, a, b, n)
    local ta, tb = type(a), type(b)
    local ia, ib = math.type(a) == "integer", math.type(b) == "integer"
    local na, nb = ta == "number", tb == "number"
    if op == "and" or op == "or" or op == "xor" then
      if ta ~= "boolean" or tb ~= "boolean" then return nil end
      if op == "and" then return a and b elseif op == "or" then return a or b end
      return a ~= b
    end
    if op == "==" then return veq(a, b) end
    if op == "!=" then local r = veq(a, b) if r == nil then return nil end return not r end
    if op == "=~" or op == "!~" or op == "like" or op == "not-like" then cfail("not_a_constant", n) end
    if na and nb then
      if op == "+" then if ia and ib then return iadd(a, b, n) end return a + b end
      if op == "-" then if ia and ib then if b == MINI then cfail("operator_overflow", n) end return iadd(a, -b, n) end return a - b end
      if op == "*" then if ia and ib then return imul(a, b, n) end return a * b end
      if op == "/" then if b == 0 then cfail("division_by_zero", n) end return a / b end
      if op == "//" then
        if b == 0 then cfail("division_by_zero", n) end
        if ia and ib then return a // b end
        return math.floor(a / b) + 0.0
      end
      if op == "mod" then
        if b == 0 then cfail("division_by_zero", n) end
        if ia and ib then return a % b end
        return math.fmod(a, b)
      end
      if op == "**" then
        if ia and ib then
          if b < 0 then return nil end
          local r = 1
          for _ = 1, b do
            r = imul(r, a, n)
            if r == 0 or r == 1 then break end
          end
          return r
        end
        return a ^ b
      end
      if op == "<" then return a < b elseif op == "<=" then return a <= b elseif op == ">" then return a > b elseif op == ">=" then return a >= b end
      if ia and ib then
        if op == "bit-and" then return a & b elseif op == "bit-or" then return a | b elseif op == "bit-xor" then return a ~ b end
      end
      return nil
    end
    if ta == "string" and tb == "string" then
      if op == "+" or op == "++" then return a..b end
      if op == "<" then return a < b elseif op == "<=" then return a <= b elseif op == ">" then return a > b elseif op == ">=" then return a >= b end
      if op == "starts-with" then return a:sub(1, #b) == b end
      if op == "ends-with" then return b == "" or a:sub(-#b) == b end
      if op == "in" then return b:find(a, 1, true) ~= nil end
      if op == "not-in" then return b:find(a, 1, true) == nil end
      return nil
    end
    if ta == "table" and tb == "table" then
      if a.list and b.list and op == "++" then
        local o = {list=true}
        for i = 1, #a do o[#o + 1] = a[i] end
        for i = 1, #b do o[#o + 1] = b[i] end
        return o
      end
      if a.dur and b.dur then
        if op == "+" then return {dur=iadd(a.dur, b.dur, n)} elseif op == "-" then return {dur=iadd(a.dur, -b.dur, n)} end
      end
      if a.fs and b.fs then
        if op == "+" then return {fs=iadd(a.fs, b.fs, n)} elseif op == "-" then return {fs=iadd(a.fs, -b.fs, n)} end
      end
      if a.bin and b.bin and op == "++" then return {bin=a.bin..b.bin} end
    end
    if (op == "in" or op == "not-in") and tb == "table" and b.list then
      local found = false
      for i = 1, #b do if veq(a, b[i]) then found = true break end end
      if op == "in" then return found end
      return not found
    end
    return nil
  end
  function cev(n)
    if type(n) ~= "table" then return nil end
    local t = n.t
    if t == "lit" then return n.v
    elseif t == "null" then return NULL
    elseif t == "str" then return n.v
    elseif t == "dur" then return n.ns and {dur=n.ns} or nil
    elseif t == "fs" then return n.b and {fs=n.b} or nil
    elseif t == "binlit" then return {bin=n.v}
    elseif t == "datelit" then return {date=n.v}
    elseif t == "expr" then return cev(n.e)
    elseif t == "var" then
      local v
      if n.builtin or not n.var then return nil end
      v = VAL[n.var]
      if v == nil then return nil end
      if n.path and #n.path > 0 then return cpath(v, n.path, n) end
      return v
    elseif t == "access" then
      local b = cev(n.base)
      if b == nil then return nil end
      return cpath(b, n.path, n)
    elseif t == "list" then
      local o = {list=true}
      for _, it in ipairs(n.items) do
        if it.t == "spread" then
          local v = cev(it.e)
          if type(v) ~= "table" or not v.list then return nil end
          for i = 1, #v do o[#o + 1] = v[i] end
        else
          local v = cev(it)
          if v == nil then return nil end
          o[#o + 1] = v
        end
      end
      return o
    elseif t == "rec" then
      local o = {rec=true, keys={}, vals={}}
      for _, p in ipairs(n.pairs) do
        if p.t == "spread" then return nil end
        local k, v = cev(p[1]), cev(p[2])
        if type(k) ~= "string" or v == nil then return nil end
        if o.vals[k] == nil then o.keys[#o.keys + 1] = k end
        o.vals[k] = v
      end
      return o
    elseif t == "range" then
      local f, s, e = n.from and cev(n.from), n.step and cev(n.step), n.to and cev(n.to)
      if (n.from and f == nil) or (n.step and s == nil) or (n.to and e == nil) then return nil end
      return {range=true, from=f, step=s, to=e, excl=n.excl}
    elseif t == "unop" then
      local v = cev(n.e)
      if v == nil then return nil end
      if n.op == "not" then if type(v) == "boolean" then return not v end return nil end
      if math.type(v) == "integer" then if v == MINI then cfail("operator_overflow", n) end return -v end
      if type(v) == "number" then return -v end
      if type(v) == "table" and v.dur then return {dur=-v.dur} end
      if type(v) == "table" and v.fs then return {fs=-v.fs} end
      return nil
    elseif t == "bin" then
      local a = cev(n.l)
      if a == nil then return nil end
      if n.op == "and" and a == false then return false end
      if n.op == "or" and a == true then return true end
      local b = cev(n.r)
      if b == nil then return nil end
      return cbin(n.op, a, b, n)
    elseif t == "interp" then
      local o = {}
      for _, p in ipairs(n.parts) do
        if type(p) == "string" then o[#o + 1] = p
        else
          local v = (#p == 1 and #p[1].elems == 1) and cev(p[1].elems[1]) or nil
          if type(v) == "string" then o[#o + 1] = v
          elseif math.type(v) == "integer" then o[#o + 1] = tostring(v)
          elseif type(v) == "boolean" then o[#o + 1] = tostring(v)
          else return nil end
        end
      end
      return table.concat(o)
    elseif t == "sub" then
      if #n.body == 1 and #n.body[1].elems == 1 then return cev(n.body[1].elems[1]) end
      return nil
    end
    return nil
  end
  return cev
end
-- the value of a const expression for the parser (`source $p`): VAL gives the values of const variables;
-- nil when it cannot tell (and the error code when evaluating it failed)
function C.eval(n, VAL)
  local ok, v = pcall(evaluator(VAL), n)
  if ok then return v end
  if getmetatable(v) ~= ConstErr then error(v, 0) end
  return nil, v.code
end

-- the check ----------------------------------------------------------------------------------------------------
function C.check(ast)
  local fid = ast.file
  local vars, decls = ast.vars or {}, ast.decls or {}
  local errs = {}
  local VT, VAL, ETY = {}, {}, {}
  local function nend(n) return type(n.e) == "number" and n.e or n.e_ or n.s end
  local function err(code, msg, s, e, label, help)
    errs[#errs + 1] = E.err(PFX..code, msg, s and E.span(fid, s, e or s) or nil, help or false, label)
  end
  local function vty(id) return id and VT[id] or ANY end

  local ety, stmt, block, pipe, flowblock, closure, cmdcall, hasin, firsthas, modstmt
  local STMTS = {cmd=true, let=true, assign=true, ["if"]=true, match=true, ["for"]=true, ["while"]=true, loop=true,
    try=true, ["return"]=true, ["break"]=true, ["continue"]=true, def=true, alias=true, extern=true}

  -- the operand error of a binary operation at node n (l, r: operand nodes; os, oe: the operator's span)
  local function operr(code, msg, side, l, r, os, oe, help, lt, rt)
    local s, e
    if side == "both" then
      s, e = l.s or os, nend(r) or oe
      err(code, msg, s, e, "does not operate between '"..tostr(lt).."' and '"..tostr(rt).."'", help)
    elseif side == "l" then
      s, e = l.s or os, oe
      err(code, msg, s, e, "does not support '"..tostr(lt).."'", help)
    else
      s, e = os, nend(r) or oe
      err(code, msg, s, e, "does not support '"..tostr(rt).."'", help)
    end
  end

  -- whether an expression or statement reads `$in` where nu looks for it (nu's has_in_variable): blocks and
  -- closures count by the first elements of their pipelines
  local HIN = {}
  function firsthas(body)
    for _, p in ipairs(body or {}) do
      local f = p.elems and p.elems[1]
      if f and hasin(f) then return true end
    end
    return false
  end
  local function anyin(...)
    for i = 1, select("#", ...) do if hasin((select(i, ...))) then return true end end
    return false
  end
  local function blk(c) return type(c) == "table" and c.t == "closure" and firsthas(c.body) or (type(c) == "table" and c.t ~= "closure" and hasin(c)) end
  function hasin(n)
    if type(n) ~= "table" then return false end
    local c = HIN[n]
    if c ~= nil then return c end
    HIN[n] = false
    local t, r = n.t, false
    if t == "var" then r = n.builtin == "in"
    elseif t == "closure" or t == "sub" then r = firsthas(n.body)
    elseif t == "bin" then r = anyin(n.l, n.r)
    elseif t == "unop" or t == "spread" or t == "kw" or t == "expr" or t == "rowcond" then r = hasin(n.e)
    elseif t == "list" then for _, x in ipairs(n.items) do if hasin(x) then r = true break end end
    elseif t == "rec" then
      for _, p in ipairs(n.pairs) do
        if (p.t == "spread" and hasin(p.e)) or (p.t ~= "spread" and anyin(p[1], p[2])) then r = true break end
      end
    elseif t == "table" then
      for _, row in ipairs(n.rows) do if hasin(row) then r = true break end end
    elseif t == "interp" then
      for _, p in ipairs(n.parts or {}) do if type(p) == "table" and firsthas(p) then r = true break end end
    elseif t == "range" then r = anyin(n.from, n.step, n.to)
    elseif t == "access" then r = hasin(n.base)
    elseif t == "cmd" then
      r = hasin(n.nameexpr)
      if not r then for _, a in ipairs(n.args or {}) do if anyin(a.e, a.val) then r = true break end end end
    elseif t == "let" then r = n.rhs ~= nil and firsthas({n.rhs})
    elseif t == "assign" then r = hasin(n.target) or firsthas({n.rhs})
    elseif t == "if" then r = hasin(n.cond) or blk(n.thn) or blk(n.els)
    elseif t == "match" then r = hasin(n.subject)
    elseif t == "for" then r = hasin(n.iter) or blk(n.body)
    elseif t == "while" then r = hasin(n.cond) or blk(n.body)
    elseif t == "loop" then r = blk(n.body)
    elseif t == "try" then r = blk(n.body) or blk(n.catch) or blk(n.finally)
    elseif t == "return" then r = hasin(n.e)
    end
    HIN[n] = r
    return r
  end

  -- params of a def or closure: their variables' types
  local function params(ps)
    for _, p in ipairs(ps or {}) do
      if p.var then
        local t
        if p.flag and p.switch then t = BOOL
        elseif p.rest then t = p.ty and list(fromtext(p.ty)) or ANY
        else
          t = fromtext(p.ty)
          if (p.flag or p.opt) and p.default == nil and t.k ~= "any" then t = union(t, NOTHING) end
        end
        VT[p.var] = t
      end
      if p.default then ety(p.default, ANY) end
    end
  end

  -- the type of an expression node; cin: the type of `$in` here
  function ety(n, cin)
    if type(n) ~= "table" then return ANY end
    local t = n.t
    if t == "lit" then
      local v = n.v
      if type(v) == "boolean" then return BOOL end
      if math.type(v) == "integer" then return INT end
      if type(v) == "number" then return FLOAT end
      return ANY
    elseif t == "null" then return NOTHING
    elseif t == "str" then return n.glob and GLOB or STRING
    elseif t == "interp" then
      for _, p in ipairs(n.parts or {}) do if type(p) == "table" and p[1] then block(p, ANY) end end
      return STRING
    elseif t == "dur" then return DUR
    elseif t == "fs" then return FS
    elseif t == "binlit" then return BINARY
    elseif t == "datelit" then return DATE
    elseif t == "var" then
      if n.path and #n.path > 0 then return ANY end
      if n.builtin == "in" then return cin or ANY end
      if n.builtin then return ANY end
      return vty(n.var)
    elseif t == "list" then
      local acc
      for _, it in ipairs(n.items) do
        local it_t = ety(it, ANY)
        if it.t == "spread" then it_t = ANY end
        acc = union(acc, it_t)
      end
      return list(acc or ANY)
    elseif t == "rec" then
      local cols, seen, spread = {}, {}, false
      for _, p in ipairs(n.pairs) do
        if p.t == "spread" then
          ety(p.e, ANY)
          spread = true
        else
          local k, v = p[1], p[2]
          ety(k, ANY)
          local vt = ety(v, ANY)
          if k.t == "str" then
            if seen[k.v] then err("column_defined_twice", "Record field or table column used twice: "..k.v, k.s, nend(k), "field redefined") end
            seen[k.v] = true
            cols[#cols + 1] = {k.v, vt}
          else spread = true end
        end
      end
      if spread then return RECORD end
      return {k="record", cols=cols}
    elseif t == "table" then
      local seen = {}
      for _, c in ipairs(n.cols) do
        if type(c) == "string" then
          if seen[c] then err("column_defined_twice", "Record field or table column used twice: "..c, n.s, nend(n), "field redefined") end
          seen[c] = true
        elseif type(c) == "table" then
          -- a computed column name: a string, or of a type known only at run time
          local ct = ety(c, ANY)
          if ct.k ~= "string" and ct.k ~= "any" then err("error", "Table column name not string", c.s, nend(c), "must be a string") end
        end
      end
      if #n.rows == 0 then err("parse_mismatch", "Parse mismatch: expected table row.", nend(n) - 1, nend(n), "expected table row") end
      local cts = {}
      for _, r in ipairs(n.rows) do
        for i, it in ipairs(r.items or {}) do cts[i] = union(cts[i], ety(it, ANY)) end
      end
      local cols = {}
      for i, c in ipairs(n.cols) do
        if type(c) ~= "string" then return TABLE end
        cols[i] = {c, cts[i] or ANY}
      end
      return {k="table", cols=cols}
    elseif t == "range" then
      local ts = {}
      for _, f in ipairs{"from", "step", "to"} do if n[f] then ts[f] = ety(n[f], ANY) end end
      for _, f in ipairs{"from", "step", "to"} do
        local x = n[f]
        if x and not assignable(ts[f], NUMBER) then
          local tt = tostr(ts[f])
          err("operator_unsupported_type", "The '..' operator does not work on values of type '"..tt.."'.", x.s, nend(x), "does not support '"..tt.."'")
          break
        end
      end
      return RANGE
    elseif t == "bin" then
      local lt, rt = ety(n.l, cin), ety(n.r, cin)
      local r, code, msg, side, help = mathtype(n.op, lt, rt)
      if r then return r end
      local os = n.ops or n.s
      operr(code, msg, side, n.l, n.r, os, os + #(OPNAME[n.op] or n.op), help, lt, rt)
      return ANY
    elseif t == "unop" then
      local ot = ety(n.e, cin)
      if n.op == "not" then return BOOL end
      local r = opcheck(multiply, ANY, ot, INT)
      if r then return r end
      local tt = tostr(ot)
      err("operator_unsupported_type", "The '-' operator does not work on values of type '"..tt.."'.", n.s, nend(n), "does not support '"..tt.."'")
      return ANY
    elseif t == "access" then
      ety(n.base, ANY)
      return ANY
    elseif t == "cp" then return CELLPATH
    elseif t == "closure" then
      closure(n)
      return n.block and BLOCK or CLOSURE
    elseif t == "sub" then
      if n.stmt then
        -- a keyword statement used as a value: it takes the pipeline's input
        return block(n.body, cin, true) or NOTHING
      end
      return block(n.body, ANY, true) or NOTHING
    elseif t == "rowcond" then
      ety(n.e, ANY)
      return BOOL
    elseif t == "spread" then
      ety(n.e, ANY)
      return ANY
    elseif t == "kw" then
      return ety(n.e, cin)
    elseif t == "expr" then
      return ety(n.e, cin)
    elseif t == "garbage" then return ANY
    end
    -- a statement in expression position
    if STMTS[t] then return stmt(n, cin) end
    return ANY
  end

  function closure(n)
    params(n.params)
    block(n.body, ANY)
  end

  -- an argument against the type its parameter's shape asks for (nu: type_mismatch); literals were matched by
  -- shape in the parser, so only computed values are checked here
  local CHECKED = {var=true, sub=true, bin=true, unop=true}
  local function argcheck(a, at, sh, flag)
    if not sh or not CHECKED[a.t] then return end
    if flag and at.k == "nothing" then return end
    local want = fromshape(sh)
    if want.k == "any" or at.k == "any" then return end
    if not assignable(at, want) then
      err("type_mismatch", "Type mismatch.", a.s, nend(a), "expected "..tostr(want)..", found "..tostr(at))
    end
  end

  -- a call's signature: its io pairs (types), its argument signature
  local function callsig(n)
    if n.alias then return nil end
    if n.decl then
      local d = decls[n.decl]
      if not d then return nil end
      if d.kind ~= "def" then return nil, d.sig end
      local io = d.node and d.node.io
      return (io and #io > 0) and iotypes(io) or {{ANY, ANY}}, d.sig
    end
    if n.ext then
      if n.fallback then
        local g = S.get(n.name)
        if g then return iotypes(g.io), nil end
      end
      return nil
    end
    local sig = n.sig
    if not sig then return nil end
    if sig.kind == "runtime" then return nil, sig end
    local g = S.get(sig.name or n.name)
    if not g then return nil, sig end
    return iotypes(g.io), sig
  end

  function cmdcall(n, cin)
    if n.nameexpr then ety(n.nameexpr, ANY) end
    local io, sig = callsig(n)
    for _, a in ipairs(n.args or {}) do
      if a.k == "pos" then
        local at = ety(a.e, ANY)
        if sig and not n.ext then
          local sh
          if a.p == "rest" then sh = sig.rest and sig.rest.shape
          elseif type(a.p) == "number" then sh = sig.positional[a.p] and sig.positional[a.p].shape end
          argcheck(a.e, at, sh, false)
        end
      elseif a.k == "flag" then
        if a.val then
          local at = ety(a.val, ANY)
          local fl = sig and not n.ext and sig.flags and sig.flags[a.name]
          if fl then argcheck(a.val, at, fl.shape, true) end
        end
      elseif a.e then
        ety(a.e, ANY)
      end
    end
    for _, r in ipairs(n.redirs or {}) do if r.target then ety(r.target, ANY) end end
    if not io then return ANY end
    -- nu adds `nothing` to the input here, so a command that can start a pipeline also takes any input
    return outputfor(io, union(cin, NOTHING)) or ANY
  end

  -- the io pairs nu uses for a statement node (they are calls of keywords there)
  local KW = {["let"]="let", ["if"]="if", ["for"]="for", ["while"]="while", loop="loop", ["break"]="break",
    ["continue"]="continue", ["return"]="return", try="try", match="match", def="def", extern="extern", alias="alias"}
  local function kwio(n)
    local name = KW[n.t]
    if n.t == "let" then name = n.kind end
    if not name then return nil end
    local g = S.get(name)
    return g and iotypes(g.io)
  end

  local cev = evaluator(VAL)
  local CONSTCODE = {operator_overflow="nu::shell::operator_overflow", division_by_zero="nu::shell::division_by_zero",
    access_beyond_end="nu::shell::access_beyond_end", column_not_found="nu::shell::column_not_found",
    not_a_constant="nu::shell::not_a_constant"}
  local function consteval(n)
    local rhs = n.rhs
    if not rhs or #rhs.elems ~= 1 then return nil end
    local ok, v = pcall(cev, rhs.elems[1])
    if ok then return v end
    if getmetatable(v) ~= ConstErr then error(v, 0) end
    err("error", "Error: "..CONSTCODE[v.code], rhs.s or n.s, nend(rhs) or nend(n), "Encountered error during parse-time evaluation")
    return nil
  end

  -- a statement (pipeline element); cin: what flows into it. Returns its expression type
  function stmt(n, cin)
    local t = n.t
    if t == "cmd" then return cmdcall(n, cin)
    elseif t == "expr" then return ety(n.e, cin)
    elseif t == "let" then
      local vt
      if n.rhs then
        local rt = pipe(n.rhs, cin)
        flowblock({n.rhs}, ANY)
        if n.ty then
          vt = fromtext(n.ty)
          if not assignable(rt, vt) then
            err("type_mismatch", "Type mismatch.", n.rhs.s, nend(n.rhs), "expected "..tostr(vt)..", found "..tostr(rt))
          end
        else vt = rt end
        if n.kind == "const" then
          local v = consteval(n)
          if v ~= nil then
            n.value = v
            if n.var then VAL[n.var] = v end
          end
        end
      else
        vt = n.ty and fromtext(n.ty) or cin or ANY
      end
      if n.var then VT[n.var] = vt end
      return ANY
    elseif t == "assign" then
      local lt = ety(n.target, ANY)
      local rt = pipe(n.rhs, ANY)
      flowblock({n.rhs}, ANY)
      local tg = n.target
      local opname = (n.op or "").."="
      local ospos = nend(tg) + 1
      if n.op == "" then
        if not assignable(rt, lt) then
          err("operator_incompatible_types", "Types '"..tostr(lt).."' and '"..tostr(rt).."' are not compatible for the '=' operator.",
            tg.s, nend(n.rhs), "does not operate between '"..tostr(lt).."' and '"..tostr(rt).."'")
        end
      else
        local r, code, msg, side, help = mathtype(n.op, lt, rt)
        local rn = n.rhs.elems[1] or n.rhs
        if not r then
          operr(code, msg, side, tg, rn, ospos, ospos + #opname, help, lt, rt)
        elseif not assignable(r, lt) then
          err("operator_incompatible_types", "Types '"..tostr(lt).."' and '"..tostr(rt).."' are not compatible for the '"..opname.."' operator.",
            tg.s, nend(n.rhs), "does not operate between '"..tostr(lt).."' and '"..tostr(rt).."'",
            "The result type of this operation is not compatible with the type of the variable.")
        end
      end
      return NOTHING
    elseif t == "if" then
      ety(n.cond, ANY)
      local a = n.thn and block(n.thn.body, cin) or cin
      if n.els then
        local b
        if n.els.t == "closure" then b = block(n.els.body or {}, cin) or cin
        else b = ety(n.els, cin) end
        return union(a, b)
      end
      return a
    elseif t == "match" then
      ety(n.subject, ANY)
      local acc, wild = nil, false
      for _, arm in ipairs(n.arms or {}) do
        if arm.pat and arm.pat.t == "pany" then wild = true end
        if arm.guard then ety(arm.guard, ANY) end
        local b = arm.body
        local bt
        if b and b.t == "closure" and b.block then bt = block(b.body, ANY) or ANY
        else bt = ety(b, ANY) end
        acc = union(acc or {k="oneof", alts={}}, bt)
      end
      acc = acc or {k="oneof", alts={}}
      if not wild then acc = union(acc, NOTHING) end
      if acc.k == "oneof" and #acc.alts == 0 then return ANY end
      return acc
    elseif t == "for" then
      ety(n.iter, ANY)
      if n.var then VT[n.var] = ANY end
      if n.body then block(n.body.body or {}, ANY) end
      return NOTHING
    elseif t == "while" then
      ety(n.cond, ANY)
      if n.body then block(n.body.body or {}, ANY) end
      return NOTHING
    elseif t == "loop" then
      if n.body then block(n.body.body or {}, ANY) end
      return NOTHING
    elseif t == "try" then
      if n.body then block(n.body.body or {}, ANY) end
      if n.catch then ety(n.catch, ANY) end
      if n.finally then ety(n.finally, ANY) end
      return ANY
    elseif t == "return" then
      if type(n.e) == "table" then ety(n.e, ANY) end
      return ANY
    elseif t == "break" or t == "continue" then return NOTHING
    elseif t == "def" then
      params(n.params)
      local io = n.io and #n.io > 0 and iotypes(n.io) or nil
      local din
      if io then for _, p in ipairs(io) do din = union(din, p[1]) end end
      local body = n.body
      if not body then return NOTHING end
      if body.t == "closure" and not body.block then params(body.params) end
      local bout = block(body.body, din or ANY)
      if io then
        local b = body.body
        for _, p in ipairs(io) do
          -- a body whose pipelines read `$in` first is one collect expression to nu: its type is the body's
          local out
          if #b > 0 and firsthas(b) then out = bout or ANY else out = flowblock(b, p[1]) end
          if not assignable(out, p[2]) then
            local s, e
            local lp = b[#b]
            local le = lp and lp.elems[#lp.elems]
            if le then s, e = le.s, nend(le) else s, e = body.s, nend(body) end
            err("output_type_mismatch", "Command output doesn't match "..tostr(p[2])..".", s, e,
              "expected "..tostr(p[2])..", but command outputs "..typelist(out))
          end
        end
      end
      return NOTHING
    elseif t == "sub" then return ety(n, cin)
    elseif t == "alias" or t == "extern" or t == "garbage" then return ANY
    elseif t == "hide" or t == "unlet" then return NOTHING
    elseif t == "source" or t == "srcenv" or t == "run" or t == "module" or t == "use" or t == "envblk" then return modstmt(n, cin)
    end
    return ety(n, cin)
  end

  -- the module system's statements (parser.lua): another file's statements are checked with that file's spans
  local function infile(f, fn)
    local sv = fid
    if f then fid = f end
    local ok, r = pcall(fn)
    fid = sv
    if not ok then error(r, 0) end
    return r
  end
  function modstmt(n, cin)
    local t = n.t
    if t == "source" then return infile(n.file, function() return block(n.body, cin) or NOTHING end)
    elseif t == "srcenv" then infile(n.file, function() block(n.body, ANY) end) return NOTHING
    elseif t == "envblk" then infile(n.file, function() block(n.body.body, ANY) end) return NOTHING
    elseif t == "run" then
      infile(n.file, function() block(n.body, ANY) end)
      if n.call then return cmdcall(n.call, cin) end
      return ANY
    elseif t == "module" then
      infile(n.file, function()
        for _, p in ipairs(n.body) do pipe(p, ANY) end
        local d = decls[n.decl]
        for _, b in ipairs(d and d.envs or {}) do infile(b.file, function() block(b.body.body, ANY) end) end
      end)
      return NOTHING
    elseif t == "use" then
      if n.mod then modstmt(n.mod, ANY) end
      for _, l in ipairs(n.lets or {}) do stmt(l, ANY) end
      return NOTHING
    end
  end

  -- a pipeline: each element gets the type of the one before; returns the last one's type
  function pipe(p, cin)
    local cur = cin or ANY
    for _, el in ipairs(p.elems or {}) do
      local t = stmt(el, cur) or ANY
      ETY[el] = t
      cur = t
    end
    return cur
  end

  -- a block: the first pipeline gets the block's input, the others `any`; its output type, nil when empty.
  -- Then nu's pipeline check of the block with input `any`, unless nu wraps the block in a collect of `$in`
  -- (a block that is not a subexpression, where the first element of some pipeline reads `$in`)
  function block(body, cin, issub)
    local out
    for i, p in ipairs(body or {}) do out = pipe(p, i == 1 and cin or ANY) end
    if issub or not firsthas(body or {}) then flowblock(body or {}, ANY) end
    if body and #body > 0 then
      local lp = body[#body]
      local le = lp.elems and lp.elems[#lp.elems]
      if le and le.redirs and #le.redirs > 0 then return ANY end
    end
    return out
  end

  -- nu's check_pipeline_type over a block: returns the block's output type
  local function callof(el)
    local x = el
    -- a keyword statement used as a value is still a call of that keyword
    while x.t == "expr" and x.e and x.e.t == "sub" and x.e.stmt and #x.e.body == 1 and #x.e.body[1].elems == 1 do x = x.e.body[1].elems[1] end
    if x.t == "cmd" then
      local io = callsig(x)
      if io then return io, x end
      return nil
    end
    if KW[x.t] or x.t == "let" then
      local io = kwio(x)
      if io then return io, x end
    end
    return nil
  end
  local function flowpipe(p, input)
    local cur = input
    for i, el in ipairs(p.elems or {}) do
      if el.redirs and #el.redirs > 0 then
        cur = ANY
      elseif i > 1 and hasin(el) then
        -- nu wraps an element that reads `$in` in a collect: an expression, not a call
        cur = ETY[el] or ANY
      else
        local io, c = callof(el)
        if io then
          local out = outputfor(io, cur)
          if out then cur = out
          else
            local ts = typelist(cur)
            local hs = c.s
            local he = hs and hs + #(c.name or KW[c.t] or c.kind or "x")
            err("input_type_mismatch", "Command does not support "..ts.." input.", hs, he, "command doesn't support "..ts.." input")
            cur = outputfor(io, ANY) or ANY
          end
        else
          cur = ETY[el] or ANY
        end
      end
    end
    return cur
  end
  function flowblock(body, input)
    if #body == 0 then return input end
    local out
    for i, p in ipairs(body) do out = flowpipe(p, i == 1 and input or NOTHING) end
    return out
  end

  local ok, r = pcall(block, ast.body, ANY)
  if not ok then
    if E.is(r) then errs[#errs + 1] = r else error(r, 0) end
  end
  return errs
end

return C
