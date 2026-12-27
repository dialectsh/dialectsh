-- fe_bash.lua - bash frontend: source -> AST (bash/parse.lua) -> Lua text. SPDX-License-Identifier: MIT
-- Generated code uses the dialect-neutral ABI (R.simple, R.pipeline, R.with, fragments) and R.bx, the bash runtime
-- (rt/bash.lua). Fragments: {1,lit} unquoted text; {2,text} unquoted expansion; {3,text} quoted; {4,list} "$@";
-- {5,list} unquoted list; {6,frags} nested.
local fe = {}
local parse = require("parse")
local brace = require("brace")
fe.ansidecode = parse.ansidecode -- (the runtime's ${v@E})
fe.setnomb = function(f) parse.nomb = f end -- (the runtime tells the parser when the locale is not UTF-8: $'\u00e9')
local concat, match, find, sub = table.concat, string.match, string.find, string.sub
local D = require("deparse")
local longlists = require("longlists")
-- the header of a loop or case as $BASH_COMMAND names it while the DEBUG trap runs for it
-- (the words of a for or select as written, $'...' shown decoded and quoted, as xtrace shows them, bash)
local function hwords(n) local ws = {} for i, w in ipairs(n.ws or {}) do ws[i] = D.word(w) end return concat(ws, " ") end
local function header(k, n)
  if k == "case" then return k .. " " .. D.word(n.w) .. " in " end
  local ws = {} for i, w in ipairs(n.ws or {}) do ws[i] = D.word(w) end
  return k .. " " .. n.n .. " in " .. (n.ws and concat(ws, " ") or '"$@"')
end
fe.program = false
fe.parse = parse -- the parser itself (the runtime checks imported function texts with it)

local HOLES = false -- set while the code of a word with holes is made (brace.expand)
local q
function q(s)
  if type(s) == "string" and not find(s, '[%c"\\]') then return '"' .. s .. '"' end
  if HOLES and brace.holes(s) then return brace.holed(s, q) end
  local quoted = string.format("%q", s)
  if not find(quoted, "[\n\r%z]") then return quoted end
  return (quoted:gsub("\\\n", "\\n"):gsub("\r", "\\r"):gsub("%z", "\\0"))
end
local function fn(b) return "function(S) " .. b .. " end" end
-- K(code): the value of code made once in each state, found by its text (fe_sh.lua K, runtime.lua GENV.K): a literal
-- fragment, a list of them, a closure that uses only those. Not for zsh (rt/zsh_glob.lua changes fragments).
local function K(code) return "K[" .. q(code) .. "]" end

local gen, one, frags, strx, rdtarget, pestr, bracelist
local LINES = {ofr = setmetatable({}, {__mode = "k"})}
local tailmark

-- ZSH: the text being compiled is zsh (opts.zsh, the zsh dialect of rt/zsh.lua): $name pieces are zvar
local ZSH = false
local ASG = false -- set while the value of an assignment is generated: the words of ${x-word} in it are one too
-- the commands of $( ) or <( ): no assignment's context reaches them
local function plaingen(body, notail)
  local o = ASG ASG = false
  local ok, r = pcall(function() return gen(notail and body or tailmark(body)) end)
  ASG = o
  if not ok then error(r, 0) end
  return r
end
local T = require("tilde")
local function tilde(w, assign) return T.word(w, assign, ZSH) end
local argtilde = T.argument
fe.tilde = tilde

-- a subscript's leading tilde, written unquoted: the parts with it expanded (the parser marks a subscript's text
-- quoted), or nil
local function ixtilde(idx)
  local raw, f = idx.raw, idx[1]
  local u = raw and match(raw, "^~([^/]*)")
  if not (u and f and f.t == "lit" and not find(u, "[\\'\"$`]")) then return nil end
  local c = {} for k, v in pairs(idx) do c[k] = v end c[1] = {t = "lit", s = f.s}
  local t = tilde(c) return t ~= c and t or nil
end
-- a subscript: its expanded text (an associative array's key). Bash evaluates an indexed array's subscript as the
-- text of $(( )): where that differs (single quotes, backslashes stay), or has a key of its own in it, v[m[$k]], that
-- text is offered too, with its marks (S.ixraw: the key, the text, the marks; lib/bash/marks.lua)
local marks = require("marks")
local idxcode0
-- a parameter's plain value, $k or ${k}
local function scalar(p)
  return p.t == "var" and not p.op and not p.idx and not p.ind and p.n ~= "@" and p.n ~= "*"
end
-- the runs of a text (lib/bash/marks.lua) as the arguments of the runtime's functions: a string, or the fragments of one,
-- for each, and their kinds, a digit each
local function marklists(list, kinds)
  local lists = {}
  for i, run in ipairs(list) do
    local plain = marks.constant({run}) or not ZSH and #run == 1 and scalar(run[1])
    lists[i] = plain and strx(run) or frags(run)
  end
  return "{" .. concat(lists, ",") .. "}," .. q(concat(kinds))
end
-- (one with an expansion: its text as written is kept too (S.ixsrc), for an unbound variable's message, bash)
local function idxcode(idx)
  local c = idxcode0(idx)
  local raw = type(idx) == "table" and idx.raw
  if raw and find(raw, "[$`]") then return "function(S) local s = (" .. c .. ")(S) S.ixsrc = {s, " .. q(raw) .. "} return s end" end
  return c
end
function idxcode0(idx)
  if idx == "@" or idx == "*" then return q(idx) end
  local raw = idx.raw
  if raw and find(raw, "[][\\'\"]") and not ixtilde(idx) then
    if marks.dynamic(idx) then
      -- (expanded once, for both texts)
      return fn("return R.bx.ixmarked(S," .. marklists(marks.index(idx)) .. ")")
    elseif find(raw, "[\\'\"]") then
      local w = parse.new("$((" .. raw .. "))", {}).word()
      local a = w and #w == 1 and w[1].t == "arith" and w[1].parts
      if a and not marks.dynamic(a) then
        return "function(S) local s = R.str(S," .. frags(idx) .. ") S.ixraw = {s, R.str(S," .. frags(a) .. ")} return s end"
      end
    end
  end
  -- (a leading tilde: expanded in an associative array's key, not in an indexed one's arithmetic, bash; that
  -- text is offered too (S.ixtl))
  local t = ixtilde(idx)
  if t then return "function(S) local s = R.str(S," .. frags(idx) .. ") S.ixtl = {s, " .. fn("return R.str(S," .. frags(t) .. ")") .. "} return s end" end
  return fn("return R.str(S," .. frags(idx) .. ")")
end

-- Only associative arrays need the distinction between a literal slice and an expanded key.
local function assignmentindex(a)
  if not a.idx then return "nil" end
  local code = idxcode(a.idx)
  local raw = a.idx.raw
  if ZSH and raw and (raw == "*" or raw == "@" or match(raw, "^%([erRiIkK]+%)") or find(raw, "\\", 1, true)) then
    return fn("return R.bx.Z.assignmentkey(S," .. q(a.n) .. "," .. q(raw) .. ",(" .. code .. ")(S))")
  end
  return code
end

local SIMPLEVAR = {}  -- names R.sv cannot answer: computed by the bash runtime
-- (in double quotes, a pattern's bare $@, ${a[@]} or ${a[*]} is quoted text; $* and ones with an operator are not, bash)
local function dqlists(w)
  local o = {} for k, v in pairs(w) do if type(k) ~= "number" then o[k] = v end end
  for i, x in ipairs(w) do o[i] = x
    if x.t == "var" and not x.q and not x.op and not x.ind and (x.n == "@" and not x.idx or x.idx == "@" or x.idx == "*") then
      local c = {} for k, v in pairs(x) do c[k] = v end c.q = true o[i] = c end end
  return o
end
-- The text of (( )), $(( )), a slice's offset or an operand of [[ -eq ]] (word): what its subscripts quote and what an
-- expansion gave them is told beside the text (lib/bash/marks.lua). The code gives the text and, when there are any,
-- those marks: a constant for a text without expansions.
local function atext(parts, word)
  local list, kinds = marks.kinds(parts, word and "word" or "arith", ZSH)
  if not list then return "R.str(S," .. frags(parts) .. ")" end
  if marks.constant(list) then
    return q(marks.text(list)) .. "," .. marks.places(list, kinds), true
  end
  -- (m[$k] alone: without lists)
  if concat(kinds) == "020" and marks.constant({list[1], list[3]}) and #list[2] == 1 and scalar(list[2][1]) then
    return "R.bx.amark(" .. q(marks.text({list[1]})) .. "," .. strx(list[2]) .. "," .. q(marks.text({list[3]})) .. ")", true
  end
  return "R.bx.atext(S," .. marklists(list, kinds) .. ")", true
end
local sublines = require("sublines")
local function subgen(p)
  sublines(p, LINES.base)
  local lb, fr = LINES.base, LINES.frame
  local r = plaingen(p.body)
  LINES.base, LINES.frame = lb, fr
  if ZSH then
    local kind = p.t == "csub" and "cmdsubst" or p.dir == "<" and "outsubst" or "insubst"
    r = "R.bx.Z.subcontext(S," .. q(kind) .. ") " .. r
  end
  return r
end
-- A literal arithmetic expression needs no fragments to reconstruct its text.
local function arithx(p)
  local parts = p.parts
  local text, marked = atext(parts)
  if not marked then text = #parts == 1 and parts[1].t == "lit" and q(parts[1].s) or frags(parts) end
  return "R.bx.arithx(S," .. text .. ")"
end

-- Only plain decimal constants fit here. Leading zeroes select octal,
-- and long constants need the shell's integer overflow rules.
local function decimal(w)
  if ZSH or #w ~= 1 or w[1].t ~= "lit" then return end
  local s = w[1].s
  if s == "0" or #s <= 9 and match(s, "^[1-9][0-9]*$") then return s end
end

local zfrag
-- (kfn: a closure kept in K when its body is constant)
local function kfn(b, const) if const and not ZSH then return K(fn(b)) end return fn(b) end
-- (kret(pre, parts, post, ctx, fresh): the closure "return pre..frags(parts)..post", kept when constant)
local function kret(pre, parts, post, ctx, fresh)
  local f, const = frags(parts, ctx, fresh)
  return kfn("return " .. pre .. f .. post, const)
end
-- frag(p, ctx) -> one table constructor; for a literal (not zsh), its K slot and the constructor itself
local function frag(p, ctx)
  if p.t == "zvar" then return zfrag(p, ctx) end
  if p.t == "zansi" then
    return "{3,R.bx.Z.ansi(S," .. q(p.s) .. "," .. tostring(p.unicode) .. ")}"
  end
  if p.t == "zbrace" then
    local alts = {}
    for i, s in ipairs(p.steps) do
      if not s.word then return "{brace=" .. bracelist(p.steps, frags) .. "}" end
      alts[i] = frags(s.word)
    end
    return "{brace={" .. concat(alts, ",") .. "}}"
  end
  local tag = p.q and 3 or 2
  if p.t == "lit" then
    local c = "{" .. (p.q and 3 or ((ctx == "w" or ctx == "wsplit") and 2 or 1)) .. "," .. q(p.s) .. "}"
    if ZSH or HOLES and brace.holes(p.s) then return c end
    return K(c), c
  end
  if p.t == "arith" then return "{" .. tag .. "," .. arithx(p) .. "}" end
  if p.t == "fsub" then return "{" .. tag .. ",R.bx.fsub(S," .. fn(plaingen(p.body, true)) .. "," .. tostring(p.rep or false) .. ")}" end
  if p.t == "csub" then
    -- $(< file): the file's text
    local b = p.body
    local c = #b == 1 and b[1]
    if c and c.t == "pipe" and #c.s == 1 and not c.neg and not c.time then c = c.s[1] end
    if c and c.t == "simple" and #c.ws == 0 and #c.as == 0 and c.rd and #c.rd == 1 and c.rd[1].op == "<" and (not c.rd[1].fd or tonumber(c.rd[1].fd) == 0) and not c.rd[1].fdvar then
      local sa = ASG ASG = false -- (its word's ${x-word} is no assignment's, bash)
      local ok, e = pcall(rdtarget, c.rd[1].w) ASG = sa if not ok then error(e, 0) end
      return "{" .. tag .. ",R.bx.slurp(S," .. e .. ")}"
    end
    -- (an empty one runs nothing: $? stays, bash)
    if #b == 0 and not p.cmt then return "{" .. tag .. ",''}" end
    return "{" .. tag .. ",R.bx.csub(S," .. fn(subgen(p)) .. ")}"
  end
  -- (one of no commands is nothing, an unquoted empty expansion; it starts nothing, bash)
  if p.t == "psub" and #p.body == 0 then return "{2,''}" end
  if p.t == "psub" then return "{3,R.bx.psub(S," .. q(p.dir) .. "," .. fn(subgen(p)) .. ")}" end
  if p.t == "bad" then return "{3,R.bx.bad(S," .. q(p.ctx and p.ctx.text or p.text or "${}") .. ")}" end
  if p.t == "zequals" then return "{3,R.bx.Z.equals(S," .. q(p.s) .. ",true)}" end
  if p.t == "tilde" then return "{3,R.tilde(S," .. q(p.u) .. (p.arg and ",true" or "") .. ")}" end
  if p.t ~= "var" then error("internal: piece " .. tostring(p.t), 0) end
  -- plain $name, $1, $@, $*
  if not p.op and not p.idx and not p.ind then
    if ctx == "arg" and p.plain then return "R.bx.argvar(S," .. q(p.n) .. ",nil," .. tag .. ")" end
    if p.n == "@" and p.hdstar then return "{4,R.bx.hdpos(S)}" end
    if p.n == "@" then return p.q and "{4,R.pos(S)}" or "{5,R.pos(S)}" end
    if p.n == "*" and p.hdstar then return "{3,R.bx.hdstar(S)}" end
    if p.n == "*" then return p.q and "{3,R.bx.star(S)}" or "{5,R.pos(S),true}" end
    return "{" .. tag .. ",R.bx.sv(S," .. q(p.n) .. (p.bare and ",true" or "") .. ")}"
  end
  local flags = (p.q and 1 or 0) | (p.colon and 2 or 0) | (p.ind and 4 or 0) | (p.star and 8 or 0)
  local a = {q(p.n), p.op and q(p.op) or "nil", tostring(flags), p.idx and idxcode(p.idx) or "nil"}
  local op = p.op
  if op == "-" or op == "=" or op == "?" or op == "+" then
    local w = p.q and p.w or tilde(p.w, ASG and op ~= "=" and "asgop" or "op")
    if op == "?" then -- (the message: what expansions give is split, the text is not; in double quotes too)
      local w2 = {} for i, x in ipairs(w) do if x.t ~= "lit" and p.q and not x.xdq then local c = {} for k, v in pairs(x) do c[k] = v end c.q = false w2[i] = c else w2[i] = x end end
      a[5] = kret("", w2, "", nil, true)
    else
      -- (R.bx.pe adds to the list the word gives, or changes its lists: a new list each time)
      a[5] = kret("", w, "", "w", true)
    end
  elseif op == "#" or op == "##" or op == "%" or op == "%%" or op == "^" or op == "^^" or op == "," or op == ",," or op == "~" or op == "~~" then
    local sa = ASG ASG = false
    if p.q then p.w = dqlists(p.w) end
    a[5] = (#p.w == 0 and (op == "^" or op == "^^" or op == "," or op == ",," or op == "~" or op == "~~")) and "nil"
      or kret("R.pat(S,", (op == "#" or op == "##" or op == "%" or op == "%%") and tilde(p.w) or p.w, ")")
    ASG = sa
  elseif op == "/" or op == "//" or op == "/#" or op == "/%" then
    local sa = ASG ASG = false
    if p.q then p.w = dqlists(p.w) end
    a[5] = kret("R.pat(S,", (op == "/#" or op == "/%") and p.w or tilde(p.w), ")")
    a[6] = p.rep and kret("R.rep(S,", tilde(p.w2), ")") or "nil"
    ASG = sa
  elseif op == "sub" then
    local off, marked = atext(p.off)
    a[5] = decimal(p.off) or marked and fn("return " .. off) or kret("R.str(S,", p.off, ")")
    a[6] = "nil"
    if p.len then
      local len, lmarked = atext(p.len)
      a[6] = decimal(p.len) or lmarked and fn("local s,m=" .. len .. " return s," .. q(p.len.raw) .. ",m")
        or kret("R.str(S,", p.len, ")," .. q(p.len.raw))
    end
  elseif op == "@" then
    a[5] = q(p.x)
  end
  local r = "{6,R.bx.pe(S," .. concat(a, ",") .. ")}"
  if p.ponly then return "(S.opts.posix and " .. r .. " or {3,R.bx.bad(S," .. q(p.ponly) .. ")})" end
  return r
end
-- frags(parts, ctx, fresh) -> the list's constructor, and true when every part is a literal; such a list is a K
-- slot unless fresh (its user changes it) or zsh
function frags(parts, ctx, fresh)
  local o, lits, const = {}, {}, true
  local i = 1
  while i <= #parts do local p = parts[i]
    if p.atg then local g = {} local j = i while j <= #parts and parts[j].atg == p.atg do g[#g + 1] = frag(parts[j], ctx) j = j + 1 end
      o[#o + 1] = "{6,{" .. concat(g, ",") .. "},true}" i = j const = false
    else
      local c, l = frag(p, ctx)
      o[#o + 1] = c lits[#o] = l const = const and l ~= nil
      i = i + 1
    end
  end
  if const and not ZSH and not fresh then return K("{" .. concat(lits, ",") .. "}"), true end
  return "{" .. concat(o, ",") .. "}", const and not ZSH
end

-- zsh: ${(flags)name[sub]op word} as a spec table for R.bx.Z.pe (rt/zsh.lua)
local function zspec(p)
  local o = {}
  if p.n then o[#o + 1] = "n=" .. q(p.n) end
  if p.inner then
    local i = p.inner
    if i.t == "zvar" then o[#o + 1] = "inner=" .. fn("return R.bx.Z.val(S,{" .. zspec(i) .. "}," .. tostring(i.q or false) .. ",true)")
    else o[#o + 1] = "inner=" .. fn("return R.str(S,{" .. frag(i) .. "})") if i.t == "csub" then o[#o + 1] = "csub=true" end end
  end
  if p.innerw then o[#o + 1] = "inner=" .. fn("return R.str(S," .. frags(p.innerw) .. ")") end
  if p.fl then local f = {} for i, x in ipairs(p.fl) do local a = {} for j, y in ipairs(x) do a[j] = q(y) end f[i] = "{" .. concat(a, ",") .. "}" end o[#o + 1] = "fl={" .. concat(f, ",") .. "}" end
  for _, k in ipairs{"len", "plus", "split", "glob", "rc"} do if p[k] ~= nil then o[#o + 1] = k .. "=" .. tostring(p[k]) end end
  if p.subs then
    local f = {}
    for i, x in ipairs(p.subs) do
      f[i] = fn("return R.str(S," .. frags(x) .. ")," .. q(x.raw or ""))
    end
    o[#o + 1] = "subs={" .. concat(f, ",") .. "}"
  end
  if p.op then o[#o + 1] = "op=" .. q(p.op) end
  if p.colon then o[#o + 1] = "colon=" .. tostring(p.colon) end
  if p.w then
    if p.op == "#" or p.op == "##" or p.op == "%" or p.op == "%%" or p.op == ":#" or p.op:sub(1, 1) == "/" then
      local extended = ""
      for _, flag in ipairs(p.fl or {}) do
        if flag[1] == "*" then extended = ",nil,true" end
      end
      o[#o + 1] = "w=" .. fn("return R.bx.Z.pat(S," .. frags(tilde(p.w)) .. extended .. ")")
    else
      local ctx = p.split and not p.q and "wsplit" or "w"
      o[#o + 1] = "w=" .. fn("return " .. frags(p.q and p.w or tilde(p.w, "op"), ctx))
    end
  end
  if p.w2 then o[#o + 1] = "w2=" .. fn("return R.str(S," .. frags(p.w2) .. ")") end
  if p.w2n then o[#o + 1] = "w2n=" .. q(p.w2n) end
  if p.off then o[#o + 1] = "off=" .. fn("return R.str(S," .. frags(p.off) .. ")") end
  if p.len2 then o[#o + 1] = "len2=" .. fn("return R.str(S," .. frags(p.len2) .. ")") end
  if p.mods then
    local f = {}
    for i, x in ipairs(p.mods) do
      local a = type(x[2]) == "string" and q(x[2]) or tostring(x[2])
      local rep = type(x.f) == "string" and q(x.f) or tostring(x.f)
      f[i] = "{" .. q(x[1]) .. "," .. a .. "," .. (x[3] and q(x[3]) or "nil") .. ",g=" .. tostring(x.g or false) .. ",f=" .. rep .. "}"
    end
    o[#o + 1] = "mods={" .. concat(f, ",") .. "}"
  end
  return concat(o, ",")
end
function zfrag(p, ctx)
  local spec = zspec(p)
  if ctx == "zassign" then spec = spec .. ",assign=true" end
  if ctx == "wsplit" and not p.q and p.split == nil then spec = spec .. ",split=true" end
  return "{6,R.bx.Z.pe(S,{" .. spec .. "}," .. tostring(p.q or false) .. ")}"
end

-- pestr(p, to): ${name op word} of the operators rt/bash_pestr.lua takes, as R.bx.pestr(S,to,...), or nil
local PESTR = {["#"] = true, ["##"] = true, ["%"] = true, ["%%"] = true, ["//"] = true, len = true, sub = true,
  ["^^"] = true, [",,"] = true, ["-"] = true, ["+"] = true}
function pestr(p, to)
  local op = p.op
  if ZSH or p.t ~= "var" or not PESTR[op] or p.idx or p.ind or p.ponly or p.n == "@" or p.n == "*" then return nil end
  if op == "sub" and not (decimal(p.off) and p.len and decimal(p.len)) then return nil end
  if (op == "^^" or op == ",,") and #p.w > 0 then return nil end
  local head, rest = match(frag(p), '^{6,R%.bx%.pe%(S,("[%w_]+","[^"]+",%d+),nil(.*)%)}$')
  if not head then return nil end
  return "R.bx.pestr(S," .. to .. "," .. head .. rest .. ")"
end
-- catx(w, to, field): a word of several parts as one Lua concatenation, what R.str (to "false") or R.astr (to
-- "true") makes of its list, or nil. Each part gives a string: a literal, an expansion of kind 2 or 3, R.bx.pestr,
-- or R.str/R.astr of R.bx.pe's list. field: the word is one argument, as R.fields would make it: a part quoted, no
-- unquoted part an expansion or a pattern character, no list of R.bx.pe; the names of its variables come second (a
-- name reference to name[@] gives several words: R.bx.noref). Not for zsh.
local function catx(w, to, field)
  if ZSH or #w < 2 or #w > 40 then return nil end
  local o, quoted, names = {}, false, {}
  for i, p in ipairs(w) do
    if p.t == "lit" then
      if p.q then quoted = true elseif field and find(p.s, "[%*%?%[%]%(%)+@!~\\{}]") then return nil end
      o[i] = q(p.s)
    else
      if field and not p.q then return nil end
      quoted = quoted or p.q
      if p.t == "var" then names[#names + 1] = q(p.n) end
      local e = not field and pestr(p, to)
      if not e then
        local c = frag(p)
        e = match(c, "^{[23],(.*)}$")
        if not e and not field then e = match(c, "^{6,(R%.bx%.pe%(.*%))}$") e = e and (to == "true" and "R.astr(S," or "R.str(S,") .. e .. ")" end
      end
      if not e then return nil end
      o[i] = "(" .. e .. ")"
    end
  end
  if field and not quoted then return nil end
  return concat(o, ".."), concat(names, ",")
end
-- one word as a string (no splitting, no globbing)
local strx1
function strx(w, assign)
  if not assign then return strx1(w) end
  local o = ASG ASG = true
  local ok, r = pcall(strx1, w, assign)
  ASG = o
  if not ok then error(r, 0) end
  return r
end
local function equalsword(w)
  local first = w[1]
  return first and first.t == "lit" and not first.q and sub(first.s, 1, 1) == "="
end
function strx1(w, assign)
  if ZSH and assign and equalsword(w) then
    return "R.bx.Z.equals(S,R.astr(S," .. frags(w) .. "),false," .. tostring(#w > 1) .. ")"
  end
  w = tilde(w, assign)
  if #w == 0 then return '""' end
  if #w == 1 and w[1].t == "lit" then return q(w[1].s) end
  if #w == 1 and w[1].t == "arith" and not ZSH then return arithx(w[1]) end
  if #w == 1 and scalar(w[1]) then
    return "R.bx.sv(S," .. q(w[1].n) .. (w[1].bare and ",true" or "") .. ")" end
  local pe = #w == 1 and pestr(w[1], tostring(assign and true or false))
  if pe then return pe end
  local cat = catx(w, tostring(assign and true or false))
  if cat then return cat end
  -- (R.str and R.astr of {{6,list}} are those of the list: one ${...} without the outer tables)
  if #w == 1 and not ZSH and w[1].t == "var" then
    local e = match(frag(w[1]), "^{6,(R%.bx%.pe%(.*%))}$")
    if e then return (assign and "R.astr(S," or "R.str(S,") .. e .. ")" end
  end
  return (assign and "R.astr(S," or "R.str(S,") .. frags(w, ZSH and assign and "zassign") .. ")"
end
fe.strx = strx

-- Only plain literals may be evaluated early for redirections. Even
-- single-field variables can depend on preceding descriptor assignments.
local function singlelit(w)
  if #w ~= 1 or w[1].t ~= "lit" then return nil end
  local s = w[1].s
  if w[1].q then return s end
  if find(s, "[%*%?%[~]") or find(s, "[+@!]%(") then return nil end
  if ZSH and (find(s, "[(^#{=]") or find(s, "<%d*%-%d*>")) then return nil end
  return s
end

-- under array_expand_once printf -v, read and wait -p take the subscript of a word written name[...] as it is once
-- expanded, whatever is in it: where the builtin's own name is written plainly, and the ] of that [ ends the word (bash)
local ELEMS = {printf = true, read = true, wait = true}
local function elemcmd(ws)
  local i, name = 0, nil
  repeat
    i = i + 1
    local w = ws[i]
    name = w and #w == 1 and w[1].t == "lit" and not w[1].q and w[1].s
  until name ~= "command"
  return not ZSH and ELEMS[name]
end
local function wholeelem(w, assignment)
  local o = {}
  for i, p in ipairs(w) do o[i] = p.t == "lit" and not p.q and p.s or "x" end
  local text = concat(o)
  return find(text, assignment and "^[%a_][%w_]*%b[]%+?=" or "^[%a_][%w_]*%b[]$") ~= nil and not find(text, "^[%w_]*%[%]")
end

-- words of a command: brace expansion, then the fields of each
-- (gen: a word brace expansion made, which is no assignment: a ~ after = or : in it stays, bash)
local wone
-- (nocat: not as one concatenation, catx; elem: of a command for which a word name[...] is an element, elemcmd)
function wone(w, gen, nocat, elem)
  if ZSH and equalsword(w) then
    return "a[#a+1]=R.bx.Z.equals(S,R.str(S," .. frags(w) .. "),false," .. tostring(#w > 1) .. ")"
  end
  local literal = singlelit(w)
  if literal then return "a[#a+1]=" .. q(literal) end
  -- (zsh: its globbing, qualifiers and NOMATCH, rt/zsh.lua)
  if ZSH then
    local equal = ""
    for _, piece in ipairs(w) do
      if piece.t == "lit" and find(piece.s, "=", 1, true) then equal = ",true" break end
    end
    return "R.bx.Z.fields(S,a," .. frags(T.zargument(w)) .. equal .. ")"
  end
  local f = w[1]
  if #w == 1 and f.q and f.plain then return "R.bx.argvar(S," .. q(f.n) .. ",a)" end
  if #w == 1 and f.q and scalar(f) then return "a[#a+1]=" .. strx1(w) end
  if #w == 1 and f.q then local pe = pestr(f, "a") if pe then return pe end end
  local cat, names
  if not nocat then cat, names = catx(w, "false", true) end
  if cat and names == "" then return "a[#a+1]=" .. cat end
  if cat then return "if R.bx.noref(S," .. names .. ") then a[#a+1]=" .. cat .. " else " .. wone(w, gen, true) .. " end" end
  -- Adjacent literal pieces (often backslash-quoted spaces) form one
  -- argument if none of the unquoted pieces can start a glob or tilde.
  -- (a word without any expansion or quote only when it is one element's name, or an assignment to one: unset A[a]b])
  -- (no f: an empty word, which {,x} makes)
  local key = f and f.t == "lit" and not f.q and match(brace.sample(f.s), "^[%a_][%w_]*%[")
    and (#w > 1 or wholeelem(w) or wholeelem(w, true))
  if #w > 1 and f.t == "lit" and not key then
    local pieces = {}
    for i, p in ipairs(w) do
      if p.t ~= "lit" or not p.q and find(p.s, "[%*%?%[~+@!]") then break end
      pieces[i] = p.s
    end
    if #pieces == #w then return "a[#a+1]=" .. q(concat(pieces)) end
  end
  -- (an unquoted plain $name, or [ alone: added as R.fields would, without the fragment tables when they need no
  -- splitting or globbing, rt/bash_b.lua)
  if #w == 1 and not ZSH and f.t == "var" and not f.q and f.plain and not f.op and not f.idx and not f.ind then
    return "R.bx.field1v(S,a," .. q(f.n) .. ")"
  end
  if #w == 1 and not ZSH and f.t == "lit" and not f.q and f.s == "[" then return "R.bx.field1(S,a,1,\"[\")" end
  local fields = "R.fields"
  if key then
    fields = "R.bx.keyfields"
  end
  local element = ""
  if key and not gen and not ZSH then
    element = elem and wholeelem(w) and ",true" or wholeelem(w, true) and ',"="' or ""
  end
  return fields .. "(S,a," .. frags(gen and tilde(w) or argtilde(w), "arg") .. element .. ")"
end
local function woneelem(w, gen) return wone(w, gen, nil, true) end
-- brace expansion is done here, at compile time, as loops where a word makes many (lib/bash/brace.lua); set +B
-- (braceexpand off) takes the word as it is, so a word that expands gets both forms, chosen when it runs
-- (a word that would make more words than brace.lua's limits stops the script when it runs, R.bx.bracemax)
local function bracesoff()
  if ZSH then return "S.zo and S.zo.ignorebraces" end
  return "S.optoff and S.optoff.braceexpand"
end
-- the code for the words of an expansion, each(word) for one; the words hold holes meanwhile
local function bracecode(steps, each)
  local outer = HOLES
  HOLES = true
  local ok, c = pcall(brace.code, steps, each, q, K)
  HOLES = outer
  if not ok then error(c, 0) end
  return c
end
local function genword(w) return wone(w, true) end
function bracelist(steps, each)
  return "(function() local b={} " .. bracecode(steps, function(w) return "b[#b+1]=" .. each(w) end) .. " return b end)()"
end
local function braces(w, one)
  local x, big = brace.expand(w, ZSH)
  if big then return "if " .. bracesoff() .. " then " .. one(w) .. " else R.bx.bracemax(S," .. q(big) .. ") end" end
  if not x then return one(w) end
  local parts = ZSH and brace.zparts(w)
  local all = parts and one(parts, true) or bracecode(x, function(y) return one(y, true) end)
  return "if " .. bracesoff() .. " then " .. one(w) .. " else " .. all .. " end"
end
-- the words of a for that counts through one sequence, {1..N} with text around it: made one by one as the loop takes
-- them (rt/bash_brace.lua); else nil
local function counted(ws)
  local h, w = brace.counted(#ws == 1 and brace.expand(ws[1], ZSH, true) or nil)
  local value = h and bracecode({{word = w}}, genword)
  if not value or sub(value, 1, 8) ~= "a[#a+1]=" then return nil end
  local number = brace.number
  return "if " .. bracesoff() .. " then " .. wone(ws[1]) .. " else a=R.bx.bracecount(" .. number(h.from) .. "," ..
    number(h.to) .. "," .. h.step .. "," .. (h.width or "nil") .. ",function(" .. h.name .. ") return " .. sub(value, 9) .. " end) end"
end
fe.braces = braces
local function wlist(ws, fixed, want)
  local o = {}
  local one = elemcmd(ws) and woneelem or wone
  for i, w in ipairs(ws) do
    local c = braces(w, one)
    o[i] = c
    if fixed and c:sub(1, 8) ~= "a[#a+1]=" then fixed = false end
  end
  if fixed then
    local literal = true
    for i, c in ipairs(o) do
      o[i] = c:sub(9)
      if ws[i][1].t ~= "lit" then literal = false end
    end
    return "", "{" .. concat(o, ",") .. "}", literal
  end
  if ZSH then o[#o + 1] = "if a.csh~=nil then R.bx.Z.checkglob(S,a) end" end
  -- (want: the words before the first that may give other than one field as the table's first elements, the code
  -- for the rest and that constructor)
  if want then
    local k = 0
    while o[k + 1] and o[k + 1]:sub(1, 8) == "a[#a+1]=" do k = k + 1 end
    local head = {}
    for i = 1, k do head[i] = o[i]:sub(9) end
    -- (the last in parentheses: one value even from a call)
    if k > 0 then head[k] = "(" .. head[k] .. ")" end
    return concat(o, " ", k + 1), nil, nil, "{" .. concat(head, ",") .. "}"
  end
  return concat(o, " ")
end
fe.wlist = wlist

local DECL = {declare = true, typeset = true, ["local"] = true, export = true, readonly = true}
-- the arguments of a declaration builtin: name=value words are single strings, name=( ) arrays go to the runtime
local function declargs(n)
  local o = {}
  for i, w in ipairs(n.ws) do
    local asg = n.wasg and n.wasg[i]
    if ZSH and asg and asg.idx then
      local name = q(asg.n .. "[") .. "..(" .. idxcode(asg.idx) .. ")(S)..']'"
      o[#o + 1] = "a[#a+1]=R.bx.darr(S," .. name .. "," .. tostring(asg.append or false) .. "," .. fe.arrfn(asg.arr) .. ",a)"
    elseif asg and asg.idx then
      o[#o + 1] = "R.bx.listmember(S," .. q(asg.n .. "[" .. (type(asg.idx) == "string" and asg.idx or asg.idx.raw or "") .. "]") .. ")"
    elseif asg then
      o[#o + 1] = "a[#a+1]=R.bx.darr(S," .. q(asg.n) .. "," .. tostring(asg.append or false) .. "," .. fe.arrfn(asg.arr, true) .. ",a)"
    else
      local a = i > 1 and parse.assignment(w)
      local x, big
      if a and not a.arr then x, big = brace.expand(w, ZSH) end
      local o0
      -- (the words brace expansion makes are words as any command's: split, globbed, no assignment's ~, bash)
      if x or big then -- (set +B: the word as it is, below)
        o0 = o
        o = {big and "R.bx.bracemax(S," .. q(big) .. ")" or bracecode(x, genword)}
        o0[#o0 + 1] = "if not (" .. bracesoff() .. ") then " .. concat(o, " ") .. " else" o = o0
      end
      if a and not a.arr then
        local name = a.n
        if a.idx then name = nil end
        if name then
          o[#o + 1] = "a[#a+1]=" .. q(a.n .. (a.append and "+=" or "=")) .. ".." .. strx(a.v, true)
        elseif a.pre then -- (name[i]=value: the value as an assignment's, a tilde after the = too)
          if ZSH then
            o[#o + 1] = "a.written=a.written or {} a.written[#a+1]=true" -- (an = in its key ends no name)
          else
            o[#o + 1] = "if S.shopt.array_expand_once then a.literalKeys=a.literalKeys or {} a.literalKeys[#a+1]=true end"
          end
          o[#o + 1] = "a[#a+1]=" .. strx(a.pre) .. ".." .. strx(a.v, true)
        else
          o[#o + 1] = "a[#a+1]=" .. strx(w, true)
        end
      else
        o[#o + 1] = braces(w, wone)
      end
      if o0 then o[#o + 1] = "end" end
    end
  end
  return concat(o, " ")
end

-- array value: function(S) returning {value | {key,value,append}...}
function fe.arrfn(elems, declaration)
  local o = {}
  -- (a first word that begins with [: an associative array's list is one of [key]=value then, and a word that is none
  -- is refused as it is written, its expansions not done, bash)
  local first = elems[1]
  local keyed = not ZSH and not declaration and first and (first.k or first.raw and sub(first.raw, 1, 1) == "[")
  for _, e in ipairs(elems) do
    if e.k then local t = ixtilde(e.k) -- (a fourth: the key with its tilde expanded, for an associative array)
      -- (its value: tildes as in an assignment's, but not in posix mode; ${x-word} in it is no assignment's, bash)
      local v = tilde(e.v, true)
      if v ~= e.v then for i, x in ipairs(v) do if x.t == "tilde" then v[i] = {t = "tilde", u = x.u, arg = true} end end end
      local sa = ASG ASG = false
      local ok, vc = pcall(strx1, v) ASG = sa if not ok then error(vc, 0) end
      o[#o + 1] = "e[#e+1]={R.str(S," .. frags(e.k) .. ")," .. vc .. "," .. tostring(e.append or false) .. (t and ",R.str(S," .. frags(t) .. ")" or "") .. "}"
    elseif ZSH then
      -- (zsh: an associative array's words are expanded as any array's, then taken in pairs)
      o[#o + 1] = braces(e.v, function(x) return "R.bx.Z.fields(S,e," .. frags(tilde(x)) .. ")" end)
    else
      local words = braces(e.v, function(x) return "R.fields(S,e," .. frags(tilde(x)) .. ")" end)
      local raw = not declaration and e.raw and "e.raw=e.raw or {} e.raw[#e+1]=" .. q(e.raw) .. " " or ""
      local word = "e[#e+1]=R.astr(S," .. frags(tilde(e.v)) .. ")"
      if keyed and e.raw then word = e == first and "e.unkeyed=true do return e end" or "e[#e+1]=''" end
      o[#o + 1] = "if S.akv then " .. raw .. word .. " else " .. words .. " end"
    end
  end
  if ZSH then o[#o + 1] = "if e.csh~=nil then R.bx.Z.checkglob(S,e) end" end
  return "function(S) local e={} " .. concat(o, " ") .. " return e end"
end

local function lazy(e, lit) if lit then return e end return "function(S) return " .. e .. " end" end
-- a redirection's file word: expanded as a command word (braces, splitting, globbing) and it must give one field,
-- else it is an ambiguous redirect (bash). A plain literal stays a string.
function rdtarget(w)
  local x, big = brace.expand(w, ZSH)
  if big then return "function(S) if not (" .. bracesoff() .. ") then R.bx.bracemax(S," .. q(big) .. ") end " ..
    "return R.str(S," .. frags(w) .. ") end", true end
  -- Only literal targets can be evaluated before earlier redirections.
  if not x and #w == 1 and w[1].t == "lit" then
    local c = wone(w)
    if c:sub(1, 8) == "a[#a+1]=" then return c:sub(9), true end
  end
  -- posix mode (bash, not interactive): no field splitting or pathname expansion there
  local px = ""
  -- (a "$@" there still gives its fields: none is an ambiguous redirect, several are joined by spaces)
  local at = false for _, p in ipairs(w) do if p.t == "var" and (p.n == "@" or p.idx == "@") and not p.op then at = true end end
  if not x and at then px = "if S.opts.posix and not S.inter then local a={} local ng=S.opts.noglob S.opts.noglob=true local okw,ew=pcall(function() " .. wlist({w}) .. " end) S.opts.noglob=ng if not okw then error(ew,0) end return R.bx.rdwordp(S,a," .. q(w.raw or D.word(w)) .. ") end "
  elseif not x then local quoted = false for _, p in ipairs(w) do if p.q then quoted = true end end
    px = "if S.opts.posix and not S.inter then return R.bx.rdword1(S," .. strx(w) .. "," .. q(w.raw or D.word(w)) .. "," .. tostring(quoted) .. ") end " end
  return "function(S) " .. px .. "local a={} " .. wlist({w}) .. " return R.bx.rdword(S,a," .. q(w.raw or D.word(w)) .. ") end", true
end
local function rdl(rd)
  local o = {}
  for _, r in ipairs(rd) do
    local fd = r.fd or ((r.op:sub(1, 1) == "<") and 0 or 1)
    local fdc = r.fdvar and q("{" .. r.fdvar .. "}") or tostring(fd)
    if r.op == "<<" then
      r.parts = r.parts or {}
      local lit = #r.parts == 1 and r.parts[1].t == "lit"
      local bad = r.parts[1]
      if bad and bad.t == "hdbad" then
        local fail = "return nil," .. q(bad.m)
        if bad.csline then
          fail = "return R.bx.hdsyntax(S," .. bad.csline .. "," .. q(bad.m) .. ")"
        end
        o[#o + 1] = "{" .. fdc .. ",'<<',function(S) " .. fail .. " end}"
        goto nextrd
      end
      o[#o + 1] = "{" .. fdc .. ",'<<'," .. lazy(lit and q(r.parts[1].s) or "R.bx.hd(S,function() return R.str(S," .. frags(r.parts) .. ") end)", lit) .. "}"
    elseif r.op == "<<<" then
      -- (its word as an assignment's value: a tilde after a : in it, in a ${x-word} in it too, bash)
      local hx = strx(r.w, true)
      o[#o + 1] = "{" .. fdc .. ",'<<',function(S) local v, e = R.bx.hs(S, function() return " .. hx .. " end) if v == nil then return nil, e end return v .. '\\n' end}"
    elseif r.op == "&>" or r.op == "&>>" or r.op == "&>|" or r.op == "&>>|" then
      o[#o + 1] = "{1," .. q(sub(r.op, 2)) .. "," .. lazy(rdtarget(r.w)) .. "}"
      o[#o + 1] = "{2,'>&','1'}"
    elseif ZSH and (r.op == ">&" or r.op == "<&") and #r.w == 1 and r.w[1].t == "lit" and r.w[1].s == "p" then
      o[#o + 1] = "{" .. fdc .. "," .. q(r.op) .. ",'p'}"
    elseif r.op == ">&" and (not r.fd or r.fd == 1) and not r.fdvar and not (#r.w == 1 and r.w[1].t == "lit" and (r.w[1].s:match("^%d+%-?$") or r.w[1].s == "-")) then
      -- >&word (1>&word): a descriptor when the expanded word is a number or -, else both outputs to that file
      local lit = #r.w == 1 and r.w[1].t == "lit" and r.w[1].s ~= ""
      o[#o + 1] = "{1," .. (lit and "'>&>'" or "'>&?'") .. "," .. (lit and lazy(strx(r.w)) or lazy(rdtarget(r.w))) .. ((not lit and r.raw) and "," .. q(r.raw) or "") .. "}"
    elseif r.op == ">&" or r.op == "<&" then -- a descriptor number or `-`: one string
      local lit = #r.w == 1 and r.w[1].t == "lit"
      -- (a word that is not one literal: what it was written as names a bad descriptor)
      -- (one expanded is split as a file's word is: one field it must be, bash)
      o[#o + 1] = "{" .. fdc .. "," .. q(r.op) .. "," .. (lit and lazy(strx(r.w), lit) or lazy(rdtarget(r.w))) .. ((not lit and r.raw) and "," .. q(r.raw) or "") .. "}"
    else
      o[#o + 1] = "{" .. fdc .. "," .. q(r.op) .. "," .. lazy(rdtarget(r.w)) .. "}"
    end
    ::nextrd::
  end
  if rd.pipein then o[#o + 1] = "pipein=true" end
  if rd.pipeout then o[#o + 1] = "pipeout=true" end
  return "{" .. concat(o, ",") .. "}"
end
-- a compound command's redirections; a failure is reported at the command's line. Those of a group, if, while,
-- until, for, select, case or arithmetic for are expanded at the line of the frame around the command, as bash's
-- (the unit's last line, a function's body, the for, select or case it is in), not at their own
local FRAMERD = {group = true, ["if"] = true, ["while"] = true, ["for"] = true, select = true, arithfor = true, case = true}
local function wrap(n, body, child, whole)
  if not n.rd then return body end
  local ln = n.rd.rline or n.line
  if FRAMERD[n.t] and not n.rd.fn and LINES.ofr[n] then ln = LINES.ofr[n] end
  LINES.base = ln
  return (ln and "S.line=" .. ln .. " " or "") .. "R.bx.with(S," .. rdl(n.rd) .. "," .. fn(body) .. (child and "," .. q(child) or whole and ",nil,true" or "") .. ")"
end

-- the frame line bash reports a killed command at: for, case and select set their own line while they run
-- (the unit sets where it ends, a function call where it is defined; rt/bash X.sigreport)
local function framed(n, body)
  assert(sub(body, 1, 3) == "do " and sub(body, -3) == "end")
  return "do local ofl=S.frameline S.frameline=" .. (n.line or 0) .. " " .. sub(body, 4, -4) .. " S.frameline=ofl end"
end
local G = {}
-- the line a command's expansions see (LINES.base) and the frame line around it (LINES.frame), as bash keeps them
-- while it runs: the frame is the unit's last line, a function's body, or the for, select, case or subshell it is in
local FRAMESET = {["for"] = true, select = true, case = true}
local function context(kind, code)
  if not ZSH then return code end
  return "do local ctx <close> = R.bx.Z.promptContext(S," .. q(kind) .. ") " .. code .. " end"
end

function one(n, neg)
  local lb, fr = LINES.base, LINES.frame
  LINES.ofr[n] = fr
  if FRAMESET[n.t] then LINES.frame = n.line or fr
  elseif n.t == "subshell" then LINES.frame = n.eline or n.line or fr
  elseif n.t == "func" then LINES.frame = n.bline or n.line or fr end
  if n.line then LINES.base = n.line end
  local r = G[n.t](n, neg)
  if ZSH and (FRAMESET[n.t] or n.t == "while" or n.t == "repeat") then
    r = context(n.t == "while" and n.neg and "until" or n.t, r)
  end
  LINES.base, LINES.frame = lb, fr
  return r
end
function gen(l)
  local o = {}
  for i, n in ipairs(l) do
    o[i] = one(n)
    if ZSH then
      local first = n
      while first.t == "andor" do first = first.l end
      o[i] = o[i] .. " if S.dbg then R.bx.debug(S,nil," .. (first.line or 0) .. ") end"
    end
  end
  if #o == 0 then return "S.st=0" end
  return concat(o, "\n")
end

local function cmdtext(n)
  if n.zsublist then return "false" end
  if not n.text then return "nil" end
  return q(n.text)
end

local function globword(w)
  for _, part in ipairs(w) do
    if part.t == "lit" and not part.q and find(part.s, "[*?%[(]") then return true end
  end
end
-- NO_EXEC still diagnoses malformed parameter syntax in command words.
-- Leave all other expansions, including errors about unset values, unevaluated.
local function invalidSubstitution(n)
  for _, word in ipairs(n.ws) do
    for _, part in ipairs(word) do
      if part.t == "zvar" and part.op == "bad" then return true end
    end
  end
end

function G.simple(n, neg)
  -- (set -k: the words shaped like assignments move to the assignments; which code runs is decided as it runs)
  if n.kw and not n.wasg then
    local n2 = {} for k, v in pairs(n) do n2[k] = v end n2.kw = nil
    local ws, as = {}, {} for i, a in ipairs(n.as) do as[i] = a end
    for i, w in ipairs(n.ws) do if n.kw[i] then as[#as + 1] = n.kw[i] else ws[#ws + 1] = w end end
    n2.ws, n2.as = ws, as
    local n1 = {} for k, v in pairs(n) do n1[k] = v end n1.kw = nil
    return "if S.opts.keyword then " .. G.simple(n2, neg) .. " else " .. G.simple(n1, neg) .. " end"
  end
  local pre = n.tail and "S.tail=true " or ""
  if ZSH and invalidSubstitution(n) then
    pre = pre .. "if S.opts.noexec then R.bx.Z.val(S,{op='bad'}) end "
  end
  -- A last command bash would exec without a fork, which lowers SHLVL for it.
  if n.tail and not n.rd and not n.stage then pre = pre .. "S.oneshot=true " end
  pre = pre .. "if R.bx.startcmd(S," .. (n.line or 0) .. "," .. cmdtext(n) .. ") then "
  -- assignments only
  if #n.ws == 0 then
    local s = {}
    for _, a in ipairs(n.as) do
      if a.arr and a.idx and ZSH then s[#s + 1] = "R.bx.Z.slicearr(S," .. q(a.n) .. "," .. idxcode(a.idx) .. "," .. tostring(a.append or false) .. "," .. fe.arrfn(a.arr) .. ")"
      -- (n[i]=( ): an element takes no list; bash refuses it and the rest of the line)
      elseif a.arr and a.idx then
        s[#s + 1] = "R.bx.listmember(S," .. q(a.n .. "[" .. (type(a.idx) == "string" and a.idx or a.idx.raw or "") .. "]") .. ")"
      elseif a.arr then s[#s + 1] = "R.bx.tsetarr(S," .. q(a.n) .. "," .. tostring(a.append or false) .. "," .. fe.arrfn(a.arr) .. "," .. (a.raw and q(a.raw) or (#n.as == 1 and n.text and not n.rd) and q(n.text) or "nil") .. ")"
      elseif ZSH and not a.idx and not a.append and globword(a.v) then
        s[#s + 1] = "R.bx.Z.assignword(S," .. q(a.n) .. "," .. frags(tilde(a.v, true)) .. ")"
      else s[#s + 1] = "R.bx.tassign(S," .. q(a.n) .. "," .. assignmentindex(a) .. "," .. tostring(a.append or false) .. "," .. strx(a.v, true) ..
        (a.idx and a.idx ~= "@" and a.idx ~= "*" and a.idx.raw and "," .. q(a.idx.raw) or "") .. ")" end
    end
    -- the assignments come first (their expansions see none of the redirections; they stay when one fails), then the
    -- redirections are made and undone (bash)
    -- (its status: the last command substitution's, also one in a redirection; 0 when one redirects the input, which
    -- bash makes in a child)
    -- (a {var} redirection too, bash)
    -- (zsh: the redirections first, then the assignments in them: the error of one, readonly, goes where 2> says)
    if n.rd and ZSH and #n.as == 0 then
      local input = #n.rd == 1 and n.rd[1].op == "<"
      return pre .. "R.bx.simple(S,R.bx.Z.nullcmd(S," .. tostring(input) .. "),nil," .. rdl(n.rd) .. "," .. (n.line or 0) .. ") end"
    end
    if n.rd and ZSH then
      return pre .. "do R.bx.with(S," .. rdl(n.rd) .. ",function(S) S.inasg=true local ok,e=pcall(function(S) "
        .. concat(s, " ") .. " end,S) S.inasg=nil if not ok then error(e,0) end S.st=0 end,'asg')"
        .. " if S.st==0 then R.bx.astatus(S) end end end"
    end
    -- With no words, $_ is empty before an ERR trap, which leaves its own value.
    if n.rd then
      local in0 = false
      for _, r in ipairs(n.rd) do
        if r.fdvar or (r.fd or (r.op:sub(1, 1) == "<" and 0 or 1)) == 0 then in0 = true end
      end
      return pre .. "do S.inasg=true local ok,e=pcall(function(S) " .. concat(s, " ")
        .. " end,S) S.inasg=nil if not ok then error(e,0) end R.bx.with(S," .. rdl(n.rd)
        .. ",function(S) S.st=0 end,'asg') if S.st==0 then " .. (in0 and "S.csubst=nil " or "")
        .. "R.bx.astatus(S) end end end"
    end
    -- (posix mode: $? there is the previous command's until the assignments are done)
    -- (no substitution in them that looks at S.inasg: they run as they are, without a closure and a pcall)
    local body = concat(s, " ")
    if not (find(body, "csub", 1, true) or find(body, "fsub", 1, true) or find(body, "slurp", 1, true)
          or find(body, "R.bx.eval", 1, true)) then
      return pre .. "do " .. body .. " R.bx.astatus(S) end end"
    end
    return pre .. "R.bx.assigncmd(S," .. fn(body) .. ") end"
  end
  local as = "nil"
  if #n.as > 0 then
    local o = {}
    for i, a in ipairs(n.as) do
      if a.idx then o[i] = "{" .. q(a.n) .. ",''," .. q(a.lhs or a.n .. "[]") .. "}" -- an element cannot go to a command's environment: refused
      -- (an array value: the command's environment gets the text of it, its elements expanded as strings)
      elseif a.arr then
        local es = {}
        for _, e in ipairs(a.arr) do
          if e.k then es[#es + 1] = '"["..R.str(S,' .. frags(e.k) .. ')..' .. q(e.append and "]+=" or "]=") .. '..' .. strx(e.v, true)
          else es[#es + 1] = strx(e.v, true) end
        end
        o[i] = "{" .. q(a.n) .. "," .. lazy('"("..' .. (#es > 0 and concat(es, '.." "..') or '""') .. '..")"') .. "}"
      elseif a.append then o[i] = "{" .. q(a.n) .. "," .. lazy("R.bx.pfxapp(S," .. q(a.n) .. "," .. strx(a.v, true) .. ")") .. "}"
      else o[i] = "{" .. q(a.n) .. "," .. lazy(strx(a.v, true), #a.v == 0 or (#a.v == 1 and a.v[1].t == "lit" and not find(a.v[1].s, "~", 1, true))) .. "}" end
    end
    as = "{" .. concat(o, ",") .. "}"
  end
  local h = n.ws[1] and #n.ws[1] == 1 and n.ws[1][1].t == "lit" and not n.ws[1][1].q and n.ws[1][1].s
  local args, argv, literal, head
  if ZSH and h == "typeset" and not n.ztypesetbuiltin then
    args = "a.reserved=true " .. declargs(n)
  elseif ZSH and (h == "typeset" or h == "builtin" and n.ws[2] and #n.ws[2] == 1 and n.ws[2][1].s == "typeset") then
    args = "if R.bx.Z.opt(S,'kshtypeset') then " .. declargs(n) .. " else " .. wlist(n.ws) .. " end"
  elseif h and (DECL[h] or ZSH and (h == "integer" or h == "float")) then args = declargs(n)
  elseif n.wasg then
    -- eval and alias: name=( ) is a word, its text for eval, its name for alias (which then has no such alias)
    local o = {} for i, w in ipairs(n.ws) do local g = n.wasg[i]
      -- (eval: the elements expanded, joined by spaces, bash)
      if g and h == "eval" and not g.idx then o[i] = "a[#a+1]=R.bx.evalarr(S," .. q(g.n) .. "," .. tostring(g.append or false) .. "," .. fe.arrfn(g.arr) .. ")"
      else o[i] = g and ("a[#a+1]=" .. q(h == "alias" and g.n or w.raw)) or braces(w, wone) end end
    args = concat(o, " ")
  elseif h == "command" then
    -- command [command ...] export v=$x: assignment arguments in posix mode only (bash); builtin never
    local k = 2
    local function lw(i) local w = n.ws[i] return w and #w == 1 and w[1].t == "lit" and not w[1].q and w[1].s end
    while lw(k) == "command" do k = k + 1 end
    if lw(k) and DECL[lw(k)] then args = "if S.opts.posix then " .. declargs(n) .. " else " .. wlist(n.ws) .. " end"
    else args = wlist(n.ws) end
  elseif h == "noglob" and ZSH and #n.ws > 1 then
    -- (zsh's precommand modifier: the words after it are not globbed; noglob itself is no word of the command)
    local rest = table.move(n.ws, 2, #n.ws, 1, {})
    while #rest > 1 and #rest[1] == 1 and rest[1][1].t == "lit" and not rest[1][1].q and rest[1][1].s == "noglob" do table.remove(rest, 1) end
    args = "local ng0=S.opts.noglob S.opts.noglob=true local okn,en=pcall(function() " .. wlist(rest)
      .. " end) S.opts.noglob=ng0 if not okn then error(en,0) end"
  else args, argv, literal, head = wlist(n.ws, not ZSH, not ZSH) end
  if literal and not n.tail and not n.rd and #n.as == 0 then
    return "R.bx.literalcmd(S," .. (n.line or 0) .. "," .. cmdtext(n) .. "," .. argv .. (neg and ",true" or "") .. ")"
  end
  local rd = n.rd and rdl(n.rd) or "nil"
  -- The null command only opens its outputs. Each brace alternative can
  -- use a normal redirect, without a pipe to duplicate a stream.
  if ZSH and h == ":" and n.rd and #n.rd == 1 then
    local r = n.rd[1]
    if not r.fdvar and (r.op == ">" or r.op == ">>") then
      local words = brace.list(r.w, true)
      if words and #words > 1 then
        local redirects = {}
        for i, w in ipairs(words) do
          redirects[i] = {fd = r.fd, op = r.op, w = w}
        end
        rd = "((" .. bracesoff() .. ") and " .. rd .. " or " .. rdl(redirects) .. ")"
      end
    end
  end
  if not argv then
    pre = pre .. "local a=" .. (head or "{}") .. " " .. args .. " "
    argv = "a"
  end
  return pre .. "R.bx.simple(S," .. argv .. "," .. as .. "," .. rd .. "," .. (n.line or 0) .. (neg and ",true" or "") .. ") end"
end

-- stage: a simple command that is a pipeline stage, which bash runs in its own fork (its SHLVL stays)
function tailmark(l, stage)
  local n = l[#l]
  local t
  if n and (n.t == "simple" or n.t == "pipe") and not n.neg and not n.time then
    t = {} for k, v in pairs(n) do t[k] = v end t.tail = true t.stage = stage
  elseif n and n.t == "andor" then -- the last command of a && / || chain is last too
    local r = tailmark({n.r})[1] if r ~= n.r then t = {} for k, v in pairs(n) do t[k] = v end t.r = r end
  end
  if not t then return l end
  local c = {} for i, x in ipairs(l) do c[i] = x end c[#l] = t
  return c
end

local function strandbody(n, stage)
  if n.t == "simple" then n = tailmark({n}, stage)[1]
  elseif n.t == "subshell" and not n.rd then return gen(tailmark(n.body))
  elseif n.t == "subshell" then return wrap(n, gen(tailmark(n.body))) end
  return one(n)
end

function G.pipe(n)
  local body
  -- (time ( ): the child times itself and reports as it ends, with its TIMEFORMAT and its descriptors, bash)
  local ctime = n.time and #n.s == 1 and n.s[1].t == "subshell" and n.s[1].body and not n.s[1].ctime
  if ctime then n.s[1].ctime = n.time end
  if #n.s == 0 then body = n.neg and "S.st=1" or "S.st=0"
  elseif #n.s == 1 then
    if n.neg then body = "S.noerr=S.noerr+1 local ok,e=pcall(function(S) " .. one(n.s[1], true) .. " end,S) S.noerr=S.noerr-1 if not ok then if type(e)=='table' and (e.k=='break' or e.k=='cont') then S.st=S.st==0 and 1 or 0 end error(e,0) end R.bx.negstatus(S)"
    else body = one(n.s[1]) end
  else
    local o = {}
    local ctext -- BASH_COMMAND after the pipeline: the last simple or ( ) stage, as bash sets it while starting them
    local texts = {} -- each stage as bash shows it when the pipeline is killed
    local simple = {} -- the simple commands among them: the DEBUG trap runs (in the shell) before each
    local lastsub -- a ( ) at the end, for its ERR trap
    local lines = {} -- where each stage starts: its DEBUG trap there, the pipeline's status at the last one's (bash)
    for i, s in ipairs(n.s) do
      texts[i] = q(s.text or "")
      lines[i] = tostring(s.line or n.line or 0)
      if (s.t == "simple" or s.t == "subshell") and s.text then ctext = s.text end
      if ZSH and s.rd then
        s.rd.pipein, s.rd.pipeout = i > 1, i < #n.s
      end
      local b = strandbody(s, true)
      -- a simple command as a pipeline element: its failure is the pipeline's (no ERR trap in the element)
      -- (a lastpipe stage run by the shell itself has its own ERR trap, as in bash)
      -- (eval or . as such a stage: set -e holds in what it runs even when the pipeline is tested: evalee, bash)
      if s.t == "simple" then b = "if not S.inlast then S.noerrt=S.depth S.skipdbg=true S.evalee=S.depth end " .. b simple[#simple + 1] = i
      -- (a compound command run by a child of a trap is no trap's: $BASH_COMMAND is its commands', bash)
      else b = "if not S.inlast then S.trapping=nil end " .. b end
      -- a ( ) at the end: run by the shell itself under lastpipe it is still a subshell (its exit ends only it)
      if s.t == "subshell" and i == #n.s then b = "if S.inlast then S.lastnoerr=S.noerr S.noerr=S.noerr+1 local ok,e=pcall(function(S) " .. one(s) .. " end,S) S.noerr=S.noerr-1 if not ok then error(e,0) end R.bx.lastsub(S,function() end) else " .. b .. " end"
        lastsub = not n.neg end
      if n.amp and n.amp[i] then b = "R.bx.with(S,{{2,'>&','1'}}," .. fn(b) .. ")" end
      o[i] = fn(b)
    end
    local ln = n.line or (n.s[1] and n.s[1].line)
    body = (ln and "S.line=" .. ln .. " " or "") .. (n.tail and "S.tail=true " or "") .. "R.bx.pipeline(S,{" .. concat(o, ",") .. "}," .. tostring(n.neg) .. "," .. (ctext and q(ctext) or "nil") .. ",{" .. concat(texts, ",") .. "},{" .. concat(simple, ",") .. "}," .. tostring(lastsub or false) .. ",{" .. concat(lines, ",") .. "})"
  end
  if n.neg and #n.s > 1 then body = "S.noerr=S.noerr+1 local ok,e=pcall(function(S) " .. body .. " end,S) S.noerr=S.noerr-1 if not ok then error(e,0) end" end
  if n.time and not ctime then return "R.bx.time(S," .. fn(body) .. "," .. tostring(n.time.p or false) .. ")" end
  return body
end

function G.andor(n)
  -- A zsh DEBUG trap sees a complete && / || list before its first command.
  if ZSH and not n.zsublist then
    local left = n
    while left.t == "andor" do
      left.zsublist, left.r.zsublist = true, true
      left = left.l
    end
    left.zsublist = true
    local start = "R.bx.startcmd(S," .. (left.line or 0) .. "," .. q(D.cmd(n)) .. ")"
    return "if not S.dbg or " .. start .. " then " .. G.andor(n) .. " end"
  end
  return longlists.andor(n, one, fn)
end

-- the words of a background command that runs alone (or alone in ( )) and has only plain literal words: its strand is
-- named so from the launch, as a forked shell is once it execs (ps sees it at once, not when the strand gets there)
local function execwords(b)
  if b.t == "subshell" and not b.rd and #b.body == 1 then b = b.body[1] end
  if b.t ~= "simple" or #b.ws == 0 or (b.as and #b.as > 0) or b.rd then return nil end
  local o = {}
  for i, w in ipairs(b.ws) do
    local t = {} for j, p in ipairs(w) do if p.t ~= "lit" then return nil end t[j] = p.s end
    t = table.concat(t) if not t:match("^[%w%%+,%-%./:=@_]+$") then return nil end o[i] = q(t)
  end
  return "{" .. table.concat(o, ",") .. "}"
end
-- A background pipeline inherits standard input. A single command needs its own redirection.
local function own0(n)
  if not n then return false end
  for _, r in ipairs(n.rd or {}) do if not r.fdvar and (r.fd or ((r.op:sub(1, 1) == "<") and 0 or 1)) == 0 then return true end end
  if n.t == "pipe" then return #n.s > 1 or own0(n.s[1]) end
  return false
end
function G.bg(n)
  -- (! before an asynchronous list: its status is not inverted, but set -e is off in it, bash)
  local neg = n.b.t == "pipe" and n.b.neg
  if neg then local c = {} for k, v in pairs(n.b) do c[k] = v end c.neg = nil n = {t = n.t, b = c, text = n.text} end
  local ew = execwords(n.b)
  -- A redirected compound job owns its input. Parentheses keep the subshell's redirection scope.
  -- With time or !, the single stage carries the redirections.
  local cmd = n.b.t == "pipe" and #n.b.s == 1 and n.b.s[1] or n.b
  local top = cmd.rd and cmd.t ~= "simple" and cmd.t ~= "subshell" and own0(cmd) and "true"
  if not ZSH and n.b.rd and (n.b.t == "group" or n.b.t == "subshell") then top = q(n.b.t) end
  return "R.bx.bg(S," .. fn((neg and "S.noerr=(S.noerr or 0)+1 " or "") .. (n.b.t == "simple" and "S.noerrt=S.depth " or "S.trapping=nil ") .. (n.b.t == "pipe" and #n.b.s > 1 and "S.bgpipe=true " or "") .. (top and "S.bgtop=" .. top .. " " or "") .. strandbody(n.b)) .. "," .. (n.text and q(n.text) or "nil") .. "," .. (ew or "nil") .. "," .. tostring(own0(n.b)) .. "," .. tostring(n.b.t == "simple") .. ")"
end
function G.group(n) return wrap(n, "do " .. gen(n.body) .. " end") end
local function settext(n) return n.text and ("if not S.trapping then S.bashcmd=" .. q(n.text) .. " end ") or "" end
function G.subshell(n)
  -- ( (list) ): the inner subshell is the outer one's last and only command; bash runs it in the same process
  local b, k = n.body, 1
  while #b == 1 and b[1].t == "subshell" and not b[1].rd do b = b[1].body k = k + 1 end
  -- in it, a killed command is reported at the line the subshell ends on (bash's forked child has that line)
  local fl = n.eline and "S.frameline=" .. n.eline .. "\n" or ""
  -- (timed: it reports after its last command, so it does not become that)
  local inner = gen(n.ctime and b or tailmark(b))
  if n.ctime then inner = "R.bx.time(S," .. fn(inner) .. "," .. tostring(n.ctime.p or false) .. ")" end
  return wrap(n, "S.line=" .. (n.line or 0) .. " " .. settext(n) .. "R.bx.subshell(S," .. fn("S.rd0=" .. (own0(n) and "1" or "nil") .. " " .. fl .. inner) .. "," .. k .. (n.eline and "," .. n.eline or "") .. ")", "sub")
end
G["if"] = function(n)
  local o = {}
  for i, a in ipairs(n.arms) do
    local condition = context(i > 1 and "elif" or "if", gen(a.c))
    o[i] = {"R.cond(S," .. fn(condition) .. ")", context("then", gen(a.b))}
  end
  local els = n.els and context("else", gen(n.els)) or "S.pipestatus=S.pipestatus or {S.st} S.st=0"
  return wrap(n, longlists.arms(o, els))
end
-- (break in a while's condition: the loop's status is break's; in an until's, the body's last, bash)
G["while"] = function(n)
  return wrap(n, "R.whilel(S," .. fn(gen(n.c)) .. "," .. fn(gen(n.b)) .. "," .. (n.neg and "true" or "false") .. ",true)")
end
-- a for or select whose name is no name fails when it runs, before its words are expanded (status 1; fatal in
-- posix mode)
local function badloop(n) return wrap(n, "S.line=" .. (n.line or 0) .. " R.bx.badloop(S," .. q(n.bad) .. ")") end
-- (zsh: for k v in ...: the other names take the next words, empty past the end)
local function formore(n)
  local o = {}
  for k, nm in ipairs(n.ns or {}) do o[#o + 1] = "R.bx.forset(S," .. q(nm) .. ",a[i+" .. k .. "] or \"\") " end
  return table.concat(o)
end
G["for"] = function(n)
  if n.bad then return badloop(n) end
  local ws
  -- (the words are expanded inside the loop, bash: break in a $( ) there ends the $( ))
  if n.ws then ws = "S.loops=(S.loops or 0)+1 local okw,ea=pcall(R.bx.strict,S,function() local a={} " ..
    (not n.ns and counted(n.ws) or wlist(n.ws)) .. " return a end) S.loops=S.loops-1 if not okw then error(ea,0) end local a=ea" ..
    -- (a break or continue in a same-shell ${ } there: made now, for this loop, before its body runs; continue goes
    -- on past the first word, bash)
    " if S.pendjump then local j=S.pendjump S.pendjump=nil if R.loop(S,function() error(j,0) end) then a={} else table.remove(a,1) end end"
  else ws = "local a=table.move(S.pos,1,#S.pos,1,{})" end
  -- (process substitutions in the words live until the loop is done: its body's commands are a level further in)
  return wrap(n, framed(n, "do local Lf=S.clev or 0 S.clev=Lf+1 S.line=" .. (n.line or 0) .. " " .. ws ..
    " S.clev=Lf+2 S.csubst=nil if #a==0 then R.bx.keepps0(S) S.st=0 end local lb=" .. fn(gen(n.b)) ..
    " for i=1,#a," .. (1 + #(n.ns or {})) .. " do S.line=" .. (n.line or 0) .. " if S.dbg then R.bx.debug(S," .. q(header("for", n)) .. ") end if S.opts.xtrace then R.bx.xt(S," .. q("for " .. n.n .. (n.ws and " in " .. hwords(n) or " in \"$@\"")) .. ") end if R.bx.forset(S," .. q(n.n) .. ",a[i])==false then break end " .. formore(n) .. "if R.loop(S,lb) then break end end S.clev=Lf if S.psubs then R.bx.psubclose(S,Lf+1) end end"))
end
G.select = function(n)
  if n.bad then return badloop(n) end
  local ws
  -- (its words expanded strictly, as a for's)
  if n.ws then ws = "local a=R.bx.strict(S,function() local a={} " .. wlist(n.ws) .. " return a end) " else ws = "local a=table.move(S.pos,1,#S.pos,1,{})" end
  -- (its header traced before its words are expanded, at its line, bash)
  return wrap(n, framed(n, "do if not S.trapping then S.bashcmd=" .. q(header("select", n)) .. " end S.line=" .. (n.line or 0) .. " if S.opts.xtrace then R.bx.xt(S," .. q("select " .. n.n .. (n.ws and " in " .. hwords(n) or " in \"$@\"")) .. ") end " .. ws .. " while (function() S.line=" .. (n.line or 0) .. " end)() or (not S.dbg or R.bx.debug(S," .. q(header("select", n)) .. ") or true) and R.bx.select(S," .. q(n.n) .. ",a) do S.line=" .. (n.line or 0) .. " if R.loop(S," .. fn(gen(n.b)) .. ") then break end end end"))
end
G.arithfor = function(n)
  -- (a part that is blanks as written is absent: ((;;)) loops; one that expands to nothing is 0: ((;$c;)) with c empty)
  -- (blanks are spaces and tabs: one of a newline is there, and 0, bash)
  local function e(w, i) local raw = n.raws and n.raws[i]
    if raw and match(raw, "^[ \t]*$") or not raw and #w == 0 then return "nil" end
    if #w == 0 then return fn("return ''") end
    local code, marked = atext(w)
    if not ZSH and not marked and #w == 1 and w[1].t == "lit" then return q(w[1].s) end
    return fn("return " .. code) end
  local t = {} for i = 1, 3 do local r = match(n.raws and n.raws[i] or "", "^%s*(.-)$") t[i] = q("((" .. (r == "" and "1" or r) .. "))") end -- DEBUG: each part as $BASH_COMMAND
  return wrap(n, "do S.line=" .. (n.line or 0) .. " R.bx.afor(S," .. e(n.init, 1) .. "," .. e(n.cond, 2) .. "," .. e(n.step, 3) .. "," .. fn(gen(n.b)) .. ",{" .. concat(t, ",") .. "}) end")
end
function G.case(n)
  local simple = true
  for _, a in ipairs(n.arms) do
    if a.term == ";&" or a.term == ";;&" then simple = false end
  end
  local o = {
    "do R.bx.casehead(S," .. (n.line or 0) .. "," .. q(header("case", n)) .. ") ",
    "local w=R.bx.strict(S,function() return " .. strx(argtilde(n.w)) .. " end) R.bx.jumpnow(S) ",
    simple and "repeat " or "local f=false local m=false local e=false local ast repeat "
  }
  for _, a in ipairs(n.arms) do
    local c = {}
    for i, p in ipairs(a.ps) do
      local w = argtilde(p)
      local pat
      if not ZSH and #w == 1 and w[1].t == "lit" and not w[1].q then
        pat = q(w[1].s)
      else
        local f, const = frags(w)
        local expand = (ZSH and "R.bx.Z.pat(S," or "R.pat(S,") .. f .. ",true)"
        -- (a constant pattern raises nothing: no strict guard)
        pat = const and expand or "R.bx.strict(S,function() return " .. expand .. " end)"
      end
      c[i] = "R.bx.match(S,w," .. pat .. ")"
    end
    if simple then
      -- A matching arm exits immediately. Only empty bodies and misses reset status.
      local body = a.b and #a.b > 0 and gen(a.b) or "R.bx.keepps0(S) S.st=0"
      o[#o + 1] = "if " .. longlists.join(c, "or") .. " then " .. body .. " break end "
    else
      local after
      if a.term == ";&" then after = "f=true"
      elseif a.term == ";;&" then after = "f=false S.line=" .. (n.line or 0)
      else after = "break" end
      -- An empty body preserves $? for the next arm but leaves the case status zero.
      local body = a.b and #a.b > 0 and (gen(a.b) .. " e=false ast=S.st") or "e=true"
      o[#o + 1] = "if f or " .. longlists.join(c, "or") .. " then m=true f=false " .. body .. " " .. after .. " end "
    end
  end
  if simple then
    o[#o + 1] = "R.bx.keepps0(S) S.st=0 until true end"
  else
    o[#o + 1] = "until true if not m or e then R.bx.keepps0(S) S.st=0 elseif ast then S.st=ast end end"
  end
  return wrap(n, framed(n, concat(o)))
end
function G.bqbad(n) return "R.bx.eval(S," .. q(n.src) .. ",\"command substitution\"," .. (n.line or 0) .. ")" end
function G.func(n)
  if n.badname then return "R.bx.badfn(S," .. q(n.n) .. "," .. (n.eline or n.line or 0) .. ")" end
  if n.b.rd then n.b.rd.rline = n.line n.b.rd.fn = true end -- (a function's redirections: LINENO is where it is defined)
  local tail = "," .. (n.eline or n.line or 0) .. "," .. (n.bline or n.line or 0) .. (n.ztrace and ",true)" or ")")
  local body = fn(one(n.b)) .. "," .. (n.line or 0)
    .. "," .. (n.src and q(n.src) or "nil") .. "," .. (n.esrc and q(n.esrc) or "nil") .. tail
  -- (zsh: function {a,b}_x() { } defines a_x and b_x; the name is brace-expanded as the word it is)
  if ZSH and not n.zdyn and n.n:find("{[^{}]*[,.][^{}]*}") then n.zdyn = {{t = "lit", s = n.n}} end
  if n.zdyn then
    return "do local a={} " .. wlist({n.zdyn}) .. " for _,nm in ipairs(a) do R.bx.defun(S,nm,"
      .. body .. " end end"
  end
  return "R.bx.defun(S," .. q(n.n) .. "," .. body
end
function G.arith(n)
  local code, marked = atext(n.e)
  if not ZSH and not marked and #n.e == 1 and n.e[1].t == "lit" then
    return wrap(n, "R.bx.arithlit(S," .. q(n.e[1].s) .. "," .. (n.line or 0) .. "," .. cmdtext(n) .. ")", nil, true)
  end
  local expr = fn("return " .. code)
  return wrap(n, "R.bx.arithcmd(S," .. expr .. "," .. (n.line or 0) .. "," .. cmdtext(n) .. ")", nil, true)
end
-- zsh: { list } always { list }; repeat N; () { body } args
function G.always(n) return wrap(n, "R.bx.Z.always(S," .. fn(gen(n.body)) .. "," .. fn(gen(n.fin)) .. ")") end
G["repeat"] = function(n)
  return wrap(n, "do local nr=R.bx.Z.count(S," .. strx(n.w) .. ") S.st=0 for _=1,nr do if R.loop(S," .. fn(gen(n.b)) .. ") then break end end end")
end
function G.anon(n)
  return wrap(n, "S.line=" .. (n.line or 0) .. " R.bx.Z.anon(S," .. fn(G.func(n.f)) .. "," .. fn("local a={} " .. wlist(n.ws) .. " return a") .. ")")
end
function G.coproc(n)
  return "S.line=" .. (n.line or 0) .. " R.bx.coproc(S," .. (n.nw and strx(n.nw) or q(n.n)) .. "," .. fn(strandbody(n.b)) .. "," .. (n.text and q(n.text) or "nil") .. (n.b.t == "subshell" and ",true" or "") .. ")"
end

-- [[ ]] --------------------------------------------------------------------------------
local function condstr(w)
  local last = w[#w]
  if ZSH and last and last.t == "lit" and not last.q and match(last.s, "%(#q[^()]*%)$") then
    return "R.bx.Z.condstr(S," .. frags(tilde(w)) .. ")"
  end
  return strx(w)
end
local function condx(e, neg)
  if e.t == "and" or e.t == "or" then
    -- (a && b && c: one pair of parentheses, however long; the parser's tree is as deep as the list is long)
    local kind, back = e.t, {}
    while e.t == kind do
      back[#back + 1] = condx(e.r)
      e = e.l
    end
    local o = {condx(e)}
    for i = #back, 1, -1 do o[#o + 1] = back[i] end
    return "(" .. longlists.join(o, kind) .. ")"
  end
  if e.t == "not" then
    -- ! primary: traced as one
    if e.e.t == "un" or e.e.t == "bin" or e.e.t == "word" then return "(not " .. condx(e.e, "! ") .. ")" end
    return "(not " .. condx(e.e) .. ")"
  end
  local ng = q(neg or "")
  if e.unknown then return "R.bx.Z.unknowncondition(S," .. q(e.op) .. ")" end
  if e.t == "zcomp" then return "R.bx.Z.refuse(S," .. q("[[ " .. e.op .. " ]] (a condition of the completion system)") .. ")" end
  if e.t == "word" then return "(R.bx.ct1(S," .. ng .. ",'-n'," .. condstr(e.w) .. ")~=\"\")" end
  -- (-v: a word with no expansion has its subscript expanded; one with any, as it expanded to, not again; one that
  -- starts with an expansion, $ref, has the subscript of what it expanded to expanded, bash)
  if e.t == "un" then
    -- Quoting inside an open subscript protects its contents. Quoting the
    -- whole reference instead leaves a subscript expression to evaluate.
    local lit, bracket = true, false
    for _, p in ipairs(e.w) do
      if p.t ~= "lit" then lit = false break end
      if e.op == "-v" and not ZSH then
        if bracket and p.q then lit = false break end
        if not p.q and find(p.s, "[", 1, true) then bracket = true end
      end
    end
    local f = e.w[1] local asref = f and f.t ~= "lit"
    local extra = e.op == "-v" and (lit or asref) and ",true" or ""
    return "R.bx.test1(S," .. q(e.op) .. ",R.bx.ct1(S," .. ng .. "," .. q(e.op) .. "," .. condstr(e.w) .. ")" .. extra .. ")"
  end
  local op = e.op
  if op == "==" or op == "=" or op == "!=" then
    local pat = (ZSH and "R.bx.Z.pat(S," or "R.pat(S,") .. frags(argtilde(e.r)) .. ")"
    local m = "R.bx.cmatch(S," .. ng .. "," .. q(op) .. "," .. condstr(argtilde(e.l)) .. "," .. pat .. ")"
    if op == "!=" then return "(not " .. m .. ")" end
    return m
  end
  -- (zsh: the right side is a regular expression however it is quoted)
  if op == "=~" and ZSH then return "R.bx.cregex(S," .. ng .. "," .. condstr(argtilde(e.l)) .. ",R.str(S," .. frags(argtilde(e.r)) .. "))" end
  if op == "=~" then return "R.bx.cregex(S," .. ng .. "," .. strx(argtilde(e.l)) .. ",R.bx.rpat(S," .. frags(argtilde(e.r)) .. "))" end
  if not ZSH and (op == "-eq" or op == "-ne" or op == "-lt" or op == "-le" or op == "-gt" or op == "-ge") then
    local l, lmarked = atext(tilde(e.l), true)
    local r, rmarked = atext(tilde(e.r), true)
    -- (one side with marks: its two values come last, when the other one's turn does not matter)
    if rmarked and not lmarked then
      return "R.bx.ct2right(S," .. ng .. "," .. q(op) .. "," .. l .. "," .. r .. ")"
    elseif lmarked and not rmarked and marks.constant({e.r}) then
      return "R.bx.ct2left(S," .. ng .. "," .. q(op) .. "," .. r .. "," .. l .. ")"
    elseif lmarked or rmarked then
      return "(function() local l,lm=" .. l .. " local r,rm=" .. r
        .. " return R.bx.ct2(S," .. ng .. "," .. q(op) .. ",l,r,lm,rm) end)()"
    end
  end
  return "R.bx.ct2(S," .. ng .. "," .. q(op) .. "," .. condstr(e.l) .. "," .. condstr(e.r) .. ")"
end
function G.cond(n)
  local l, sl = n.line or 0, n.sline or n.line or 0
  local expr = fn("return " .. condx(n.e))
  return wrap(n, "R.bx.condcmd(S," .. expr .. "," .. sl .. "," .. l .. "," .. cmdtext(n) .. ")", nil, true)
end

function fe.gen(l)
  LINES.base, LINES.frame = nil, nil
  return "return function(S)\n" .. gen(l) .. "\nend"
end

function fe.units(src, o)
  o = o or {}
  local z = o.zsh and true or false
  local p = parse.new(src, {line = o.line, aliases = o.aliases, extglob = o.extglob, extquote = o.extquote, posix = o.posix, more = o.more,
    zsh = z, zoption = o.zoption, zname = o.zname})
  return function()
    local i0 = p.i
    ZSH = z
    brace.reset()
    local okp, l = pcall(p.one)
    if not okp then
      if type(l) == "table" and l.k == "syntax" then
        if o.more then l.src = l.src or p.orig end -- (stdin: the text read so far, for the message)
        l.warn = p.warn p.warn = nil -- (warnings given before the error are said before it)
      end
      error(l, 0)
    end
    if not l then return nil end
    local w = "" -- parse-time warnings, said when the unit runs (bash says them as it reads it)
    if p.warn then
      local o = {}
      for k, x in ipairs(p.warn) do o[k] = "R.bx.pwarn(S," .. (x.line or 0) .. "," .. q(x.m) .. ") " end
      w = concat(o)
      p.warn = nil
    end
    -- where the unit ends (its last line, here documents included): the line bash reports a killed command at
    local last = p.line - (sub(p.src, p.i - 1, p.i - 1) == "\n" and 1 or 0)
    -- the last unit of a -c string (nothing but blanks and comments after it): its last command is the shell's last
    -- (bash looks no further than one newline: a blank line or a comment after it makes it fork)
    if o.tailend then local rest = sub(p.src, p.i) if rest == "" or rest == "\n" and sub(p.src, p.i - 1, p.i - 1) ~= "\n" then l = tailmark(l) end end
    -- (and the text it was read from: set -v shows it; the warnings alone come second, for -n, which runs nothing)
    LINES.frame, LINES.base, LINES.ofr = last, nil, setmetatable({}, {__mode = "k"})
    local hook = z and o.notify and o.zoption and o.zoption("preexechook") and D.preexec(l, q) or ""
    return "return function(S)\nS.frameline=" .. last .. " " .. (o.notify and "R.bx.bgnote(S) " or "") .. w .. hook .. gen(l) .. "\nend" ..
      (w ~= "" and ", function(S) " .. w .. "end" or ""), sub(p.src, i0, p.i - 1)
  end
end
-- the line and the count of the first command of a text whose brace expansion makes too many words; nil: none, as far
-- as the text can be read
function fe.bracerefused(src, o)
  local p = parse.new(src, {line = o.line, aliases = o.aliases, extglob = o.extglob, extquote = o.extquote, posix = o.posix,
    zsh = o.zsh, zoption = o.zoption, zname = o.zname})
  ZSH = o.zsh and true or false
  LINES.base, LINES.frame, LINES.ofr = nil, nil, setmetatable({}, {__mode = "k"})
  while true do
    brace.reset()
    local ok, l = pcall(p.one)
    if not ok or not l or not pcall(gen, l) then return nil end
    if brace.refused then return p.line - (sub(p.src, p.i - 1, p.i - 1) == "\n" and 1 or 0), brace.refused end
  end
end
-- an array value given as text: "return function(S) -> elements" (rt/bash_b: X.compoundfn)
function fe.compound(txt)
  ZSH = false
  LINES.base, LINES.frame = nil, nil
  brace.reset()
  local e = parse.new(txt, {}).arrayvalue()
  return e and "return " .. fe.arrfn(e)
end
-- a here document or prompt body: one double-quoted word
function fe.word(txt, o)
  ZSH = o and o.zsh or false
  LINES.base, LINES.frame = nil, nil
  local p = parse.new(txt, {dq = o and o.dq, zsh = ZSH, aliases = o and o.aliases})
  local parts = p.heredoc()
  if o and o.zfields then
    for _, part in ipairs(parts) do
      if part.t == "csub" or part.t == "zvar" then part.q = false end
    end
    return "return function(S) return " .. frags(parts) .. " end"
  end
  return "return function(S) return R.str(S," .. frags(parts) .. ") end"
end
-- an array subscript given as text (h[$k] reached through ${!p} or a nameref): expanded as bash expands it there
-- assoc: an associative array's key (a leading tilde expanded, bash); plain: quotes and backslashes are text (zsh)
-- quoted: an indexed array's, whose arithmetic keeps the quotes of $'...'
-- a subscript given as text at run time; for an indexed array's arithmetic the code gives its marks too
function fe.subscript(txt, assoc, plain, indexed)
  ZSH = false
  LINES.base, LINES.frame = nil, nil
  local parts = parse.new(txt .. "]", {}).index(plain)
  if parts and indexed and marks.dynamic(parts) then
    return "return function(S) local key, text, marks = R.bx.marktext(S," .. marklists(marks.index(parts, true)) .. ") return text or key, marks end"
  end
  if parts and assoc then parts = ixtilde(parts) or parts end
  return parts and "return function(S) return R.str(S," .. frags(parts) .. ") end"
end
function fe.message(e)
  local where = (e.name or e.file or "bash") .. ": "
  if e.line then where = where .. "line " .. e.line .. ": " end
  return where .. tostring(e.m) .. "\n"
end
return fe
