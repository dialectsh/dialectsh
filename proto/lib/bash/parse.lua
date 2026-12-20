-- bash/parse.lua - the bash grammar: source -> AST. SPDX-License-Identifier: MIT
-- A port of brush-parser's grammar (peg.rs, word.rs; MIT) to a hand-written recursive descent parser.
-- brush tokenizes words to raw text and parses their pieces later; here the scanner builds the pieces
-- while it reads, so a `$( )` body is parsed by this grammar as it is met (as bash does), and a here
-- document body is read at the newline after its operator.
--
-- AST (Lua tables; t = kind):
--   list            array of and-or items
--   andor           {t="andor",op="&&"|"||",l=,r=}
--   bg              {t="bg",b=item}
--   pipe            {t="pipe",s={cmd...},amp={[i]=true when stage i ends in |&},neg=,time=}
--   simple          {t="simple",as={asg...},ws={word...},rd={redir...}|nil,line=}
--   group subshell  {t=..,body=list,rd=}
--   if              {t="if",arms={{c=list,b=list}...},els=list|nil,rd=}
--   while           {t="while",neg=(until),c=list,b=list,rd=}
--   for select      {t=..,n=name,ws=words|nil,b=list,rd=}
--   arithfor        {t="arithfor",init=,cond=,step= (word pieces),b=list,rd=}
--   case            {t="case",w=word,arms={{ps={word...},b=list,term=";;"|";&"|";;&"}...},rd=}
--   func            {t="func",n=name,b=command,line=}
--   arith           {t="arith",e=word pieces,rd=,line=}
--   cond            {t="cond",e=condexpr,rd=,line=}
--   coproc          {t="coproc",n=name,b=command}
-- word: array of pieces; a piece is
--   {t="lit",s=,q=}  q: quoted (no splitting, no globbing)
--   {t="var",n=name|special|digits,idx=word|"@"|"*"|nil,op=,colon=,w=word,w2=word,ind=,q=}
--   {t="csub",body=list,q=}  {t="arith",parts=word,q=}  {t="psub",dir="<"|">",body=list}
--   {t="bad",q=}  (a malformed ${ } that fails when expanded, as in bash)
-- asg: {n=,idx=word|nil,append=,v=word|nil,arr={{k=word|nil,v=word,append=}...}|nil}
-- redir: {fd=n|nil,fdvar=name|nil,op=,w=word} or here docs {op="<<",parts=word,strip=,quoted=}
local M = {}
local D = require("deparse")
local concat, sub, byte, find, match = table.concat, string.sub, string.byte, string.find, string.match

local RESERVED = {}
for w in ("if then else elif fi do done case esac while until for in { } ! [[ ]] function select time coproc"):gmatch("%S+") do RESERVED[w] = true end
M.RESERVED = RESERVED
local CMDRES = {} for w in pairs(RESERVED) do if w ~= "in" and w ~= "]]" then CMDRES[w] = true end end -- reserved where a command starts

local ANSI = {n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v", e = "\27", E = "\27",
  ["\\"] = "\\", ["'"] = "'", ['"'] = '"', ["?"] = "?"}

-- the text of $'...' decoded (and ${v@E}'s, which takes no \x{...}: braces false); a NUL is kept here
function M.ansidecode(src, braces)
  local o, i = {}, 1
  while i <= #src do
    local k = sub(src, i, i)
    if k ~= "\\" then local j = find(src, "\\", i, true) or #src + 1 o[#o + 1] = sub(src, i, j - 1) i = j
    else
      local d = sub(src, i + 1, i + 1)
      if ANSI[d] then o[#o + 1] = ANSI[d] i = i + 2
      -- (\x{H...}: any number of hex digits, the low byte taken; none is NUL; a closing brace is dropped)
      elseif d == "x" and braces and sub(src, i + 2, i + 2) == "{" then local h = match(src, "^%x*", i + 3)
        local v = 0 for k = 1, #h do v = (v * 16 + tonumber(sub(h, k, k), 16)) & 255 end
        o[#o + 1] = string.char(v) i = i + 3 + #h if sub(src, i, i) == "}" then i = i + 1 end
      elseif d == "x" then local h = match(src, "^%x%x?", i + 2) o[#o + 1] = h and string.char(tonumber(h, 16)) or "\\x" i = i + 2 + #(h or "")
      -- (\u, \U: past U+10FFFF as extended UTF-8, as bash; past 31 bits nothing)
      elseif d == "u" or d == "U" then local h = match(src, d == "u" and "^%x%x?%x?%x?" or "^%x%x?%x?%x?%x?%x?%x?%x?", i + 2)
        if h then local n = tonumber(h, 16)
          -- (a character past ASCII in a locale that is not UTF-8 stays an escape, \u00E9, as bash: M.nomb, the runtime's)
          if n > 127 and M.nomb and M.nomb() then o[#o + 1] = string.format(n <= 0xFFFF and "\\u%04X" or "\\U%08X", n)
          else o[#o + 1] = n <= 0x7FFFFFFF and utf8.char(n) or "" end else o[#o + 1] = "\\" .. d end i = i + 2 + #(h or "")
      -- (\cX: the low five bits, \c? is DEL; \c\\: control-backslash, both backslashes taken; \c at the end stays)
      elseif d == "c" then local c = sub(src, i + 2, i + 2)
        if c == "" then o[#o + 1] = "\\c" i = i + 2 else o[#o + 1] = string.char(c == "?" and 127 or byte(c) & 31) i = i + 3
          if c == "\\" and sub(src, i, i) == "\\" then i = i + 1 end end
      elseif match(d, "[0-7]") then local h = match(src, "^[0-7][0-7]?[0-7]?", i + 1) o[#o + 1] = string.char(tonumber(h, 8) & 255) i = i + 1 + #h
      elseif d == "" then o[#o + 1] = "\\" i = i + 1
      else o[#o + 1] = "\\" .. d i = i + 2 end
    end
  end
  return concat(o)
end
local function syntax(m, line, eof) error({k = "syntax", m = m, line = line, eof = eof}, 0) end

function M.new(src, opts)
  opts = opts or {}
  -- (orig: the text as it was read, before aliases and backslash-newlines changed it: a syntax error quotes its line)
  local P = {src = src, orig = src, i = 1, line = opts.line or 1, here = {}, cond = false, cpos = true, hdfix = opts.hdfix, dqall = opts.dq, zsh = opts.zsh}
  local tok -- one token of lookahead
  local list, command, compound, pipeline, andor, readword, dollar, word_until, sub_list

  local function eofsyntax(pre, preline) -- (pre: what bash says first, on line preline)
    local o = P.open and P.open[#P.open]
    error({k = "syntax", m = "syntax error: unexpected end of file" .. (o and (" from `" .. o[1] .. "' command on line " .. o[2]) or ""),
      line = P.line, eof = true, pre = pre, preline = preline}, 0)
  end
  local function err(m)
    if tok and tok.t == "eof" then eofsyntax() end
    local near = tok and (tok.raw or tok.fdraw or tok.op or tok.t) or "?"
    if near == "nl" then near = "newline" end
    syntax(m or ("syntax error near unexpected token `" .. near .. "'"), tok and tok.line or P.line)
  end

  -- a backslash-newline outside quotes vanishes: splice it out of the text
  -- input read as it is needed (opts.more() -> the next line, or nil at the end): a script on standard input is
  -- parsed a command at a time, and where the text ends inside a construct the next line is asked for
  -- The interactive reader uses the enclosing quote or here-document for history expansion.
  -- Keep any unread lines of a paste with this parser so a syntax error drops them too.
  local function more(context)
    if not opts.more then return false end
    local m
    m, P.pending = opts.more(P.fresh, context, P.pending)
    if not m or m == "" then return false end
    src = src .. m P.src = src P.app = (P.app or 0) + #m P.orig = P.orig .. m return true
  end
  -- does a newline at i count as a line? not inside an alias's text (bash numbers its commands as the alias's line);
  -- P.alo: where the outermost pending alias text ends, as text after it (unchanged by edits before it)
  local function nlc(i) local a = P.alo if a and #src - i + 1 - (P.app or 0) > a then return 0 end return 1 end
  local function cont(i)
    i = i or P.i
    while sub(src, i, i + 1) == "\\\n" do src = sub(src, 1, i - 1) .. sub(src, i + 2) P.src = src P.line = P.line + 1
      if i > #src then more() end end -- (on standard input: the line it continues on)
  end
  local function ch(o) local j = P.i + (o or 0) return sub(src, j, j) end
  local function at(s) return sub(src, P.i, P.i + #s - 1) == s end
  local function name_at(i) cont(i) local m = match(src, "^[%a_][%w_]*", i) if not m then return nil end
    while sub(src, i + #m, i + #m + 1) == "\\\n" do cont(i + #m) m = match(src, "^[%a_][%w_]*", i) end return m end

  -- quoted text ----------------------------------------------------------------
  local function ansi(parts)  -- at $'
    -- the end first (a backslash takes the character after it, a line read on when needed), then M.ansidecode
    local i = P.i + 2
    local l0 = P.line -- an unterminated quote is reported where it opened
    while true do
      local k = sub(src, i, i)
      if k == "" then if not more("$'") then syntax("unexpected EOF while looking for matching `''", l0, true) end
      elseif k == "'" then break
      elseif k == "\\" then if sub(src, i + 1, i + 1) == "" then more("$'") end i = i + 2
      else i = i + 1 end
    end
    local body = sub(src, P.i + 2, i - 1)
    local _, nl = body:gsub("\n", "") P.line = P.line + nl
    local o = {M.ansidecode(body, true)}
    local s0 = P.i P.i = i + 1
    local s = concat(o) if not P.zsh then s = match(s, "^[^%z]*") end -- a NUL ends the text (\0, \000, \x00 ...), not in zsh
    parts[#parts + 1] = {t = "lit", s = s, q = true, ansi = true, s0 = s0, s1 = i} -- (s0, s1: for the deparser)
  end
  local function squote(parts)
    local e = find(src, "'", P.i + 1, true)
    while not e and more("'") do e = find(src, "'", P.i + 1, true) end
    if not e then syntax("unexpected EOF while looking for matching `''", P.line, true) end
    local s = sub(src, P.i + 1, e - 1)
    for _ in s:gmatch("\n") do P.line = P.line + 1 end
    parts[#parts + 1] = {t = "lit", s = s, q = true}
    P.i = e + 1
  end
  -- the body of "..." (P.i after the opening quote); term nil: a here document body to the end
  local function dquote(parts, term, anyesc, tobrace)
    local lit = {} local n0 = #parts
    local l0 = P.line
    local function fl() if #lit > 0 then parts[#parts + 1] = {t = "lit", s = concat(lit), q = true} lit = {} end end
    while true do ::again::
      local c = ch()
      if c == "" then if term == nil then break end if not more('"') then syntax("unexpected EOF while looking for matching `\"'", l0, true) end goto again end
      if c == term then P.i = P.i + 1 break end
      if tobrace and c == "}" then break end
      if c == "\\" then
        local d = ch(1)
        if d == "\n" then cont() goto again -- spliced out (as outside quotes): the text of the command has none
        elseif d == "$" or d == "`" or d == "\\" or (d == '"' and (term == '"' or term == nil and P.dqall)) or (anyesc and d ~= "") then lit[#lit + 1] = d
        else lit[#lit + 1] = "\\" .. d end
        P.i = P.i + 2
      elseif c == "$" then fl() dollar(parts, true)
      elseif c == "`" then fl() P.bq(parts, true, term == nil)
      else if c == "\n" and not P.hdfix then P.line = P.line + 1 end lit[#lit + 1] = c P.i = P.i + 1 end
    end
    fl()
    if #parts == n0 then parts[#parts + 1] = {t = "lit", s = "", q = true} end
    -- ("...": its pieces are one group when one is an expansion: "$@" of no words with the rest empty is no word, bash)
    if term == '"' and #parts > n0 + 1 then local v = false for k = n0 + 1, #parts do if parts[k].t == "var" then v = true end end
      if v then P.atg = (P.atg or 0) + 1 for k = n0 + 1, #parts do parts[k].atg = P.atg end end end
  end
  P.dquote = dquote

  -- backquotes: the text with \$ \` \\ (and \" inside "...") unescaped, parsed on its own
  -- keepdq: \" stays (a ${ } word, a here-document), though the result is quoted
  function P.bq(parts, q, keepdq)
    local line = P.line
    P.i = P.i + 1 local b = {}
    while true do
      local c = ch()
      if c == "" then -- the next line of the script is read; the scan goes on from its first character
        if not more() then syntax("unexpected EOF while looking for matching ``'", line, true) end
        c = ch() end
      if c == "`" then P.i = P.i + 1 break end
      if c == "\\" then local d = ch(1)
        if d == "`" or d == "\\" or d == "$" or (q and not keepdq and d == '"') then b[#b + 1] = d
        elseif d == "\n" then P.line = P.line + 1
        else b[#b + 1] = "\\" .. d end
        P.i = P.i + 2
      else if c == "\n" then P.line = P.line + 1 end b[#b + 1] = c P.i = P.i + 1 end
    end
    local p = M.new(concat(b), {line = line, aliases = opts.aliases, extglob = opts.extglob, extquote = opts.extquote, posix = opts.posix, zsh = opts.zsh})
    local okb, body = pcall(p.whole)
    if not okb then
      if type(body) ~= "table" or body.k ~= "syntax" then error(body, 0) end
      body = {{t = "bqbad", src = concat(b), line = line}}
    end
    -- (cmt: no commands, but a comment: it runs, bash; $? is then 0)
    parts[#parts + 1] = {t = "csub", body = body, q = q, bq = true, l0 = line, cmt = #body == 0 and find(concat(b), "%S") and true or nil}
  end

  -- arithmetic text up to the closing "))" (or "]" for $[ ]): pieces as in double quotes, quotes dropped
  -- returns pieces, or nil (P.i unchanged) when the parentheses do not balance before "))"
  local function arith_text(close)
    local st, line = P.i, P.line
    local parts, lit, d = {}, {}, 0
    local dq = false
    local function fl() if #lit > 0 then parts[#parts + 1] = {t = "lit", s = concat(lit), q = true, dqt = dq or nil} lit = {} end end
    while true do ::again::
      cont()
      local k = ch()
      if k == "" then if more() then goto again end
        -- (told at the line it starts on; read as a quoted text is, qeof)
        if close == "))" then error({k = "syntax", m = "unexpected EOF while looking for matching `" .. (dq and '"' or ")") .. "'", line = line, eof = true, qeof = true}, 0) end
        P.i, P.line = st, line return nil end
      if k == "$" then fl() cont(P.i + 1)
        -- ($'...' decoded, its quotes kept (an associative key loses them, aqmark), and $"...", as bash: $((a[$'\x61'])),
        -- $(( $"2" + 1 )))
        if not dq and ch(1) == "'" then ansi(parts) parts[#parts].s = "'" .. parts[#parts].s .. "'" elseif not dq and ch(1) == '"' then P.i = P.i + 2 dquote(parts, '"') else dollar(parts, true) end
      elseif k == "`" then fl() P.bq(parts, true)
      elseif k == '"' and close == "))" then fl() dq = not dq P.i = P.i + 1
      elseif dq and k ~= "\\" then if k == "\n" then P.line = P.line + 1 end lit[#lit + 1] = k P.i = P.i + 1
      elseif close == "))" and k == ")" and d == 0 then
        cont(P.i + 1)
        if ch(1) == ")" then P.i = P.i + 2 break end
        P.i, P.line = st, line return nil
      elseif close == "]" and k == "]" and d == 0 then P.i = P.i + 1 break
      elseif k == "'" and close == "]" then fl() squote(parts)
      elseif k == "'" and close == "))" and find(src, "'", P.i + 1, true) then -- '...' hides parentheses (bash scans quote-aware); the quotes stay for the evaluator to reject
        local e = find(src, "'", P.i + 1, true) local t = sub(src, P.i, e) for _ in t:gmatch("\n") do P.line = P.line + 1 end fl() parts[#parts + 1] = {t = "lit", s = t, q = true, dqt = true} P.i = e + 1
      else
        -- (in $(( )) only parentheses nest: a[1 is the evaluator's bad subscript, not an unclosed construct)
        if k == "(" or k == "[" and close ~= "))" then d = d + 1 elseif k == ")" or k == "]" and close ~= "))" then d = d - 1 end
        -- (a backslash quotes only what it quotes inside double quotes; before another character it stays)
        if k == "\\" then local c1 = ch(1) lit[#lit + 1] = (match(c1, '^[%$`"\\]$') and "" or "\\") .. c1 P.i = P.i + 2
        else if k == "\n" then P.line = P.line + 1 end if k ~= '"' then lit[#lit + 1] = k end P.i = P.i + 1 end
      end
    end
    fl()
    return parts
  end
  P.arith_text = arith_text

  -- the word of ${x op word}: up to an unquoted term character at nesting level 0
  -- inq: inside "...": single quotes are text (as for - = ? +); stops: a set of characters
  function word_until(stops, inq)
    local parts, lit = {}, {}
    local function fl() if #lit > 0 then parts[#parts + 1] = {t = "lit", s = concat(lit), q = inq or false} lit = {} end end
    local depth = 0
    -- in double quotes a single quote is text, but bash finds the end with it as a quote: between two, a } is text
    -- and a " is dropped (it starts nothing)
    local sq = false
    -- (and a double quote that a name goes on past is dropped, bash: "${x:-"$a"_b}" is $a_b; between two, a } is
    -- text; what is read between them is marked xdq)
    local dqt, dq0 = false, nil
    while true do ::again::
      cont()
      local c = ch()
      if c == "" then if not more() then syntax("unexpected EOF while looking for matching `" .. (sq and "'" or "}") .. "'", P.bline or P.line, true) end goto again end
      if stops[c] and depth == 0 and not sq and not dqt then break end
      -- (in a single-quoted span there, \' is a backslash and the quote that ends the span, bash)
      if c == "\\" and inq and sq and ch(1) == "'" then lit[#lit + 1] = "\\" P.i = P.i + 1
      elseif c == "\\" then
        local d = ch(1)
        if inq and not match(d, "[%$`\"\\}]") then lit[#lit + 1] = "\\" .. d
        else fl() parts[#parts + 1] = {t = "lit", s = d, q = true} end
        P.i = P.i + 2
      elseif c == "'" and not inq then fl() squote(parts)
      elseif c == "'" then if not (opts.posix and opts.posix()) then sq = not sq end lit[#lit + 1] = c P.i = P.i + 1 -- (posix: text only)
      elseif c == '"' and sq then P.i = P.i + 1
      elseif c == "$" and ch(1) == "'" and not inq then fl() ansi(parts)
      elseif c == "$" and ch(1) == "'" and not sq then -- (in double quotes: decoded under extquote as it is when parsed, else text; posix: text)
        fl() local i0 = P.i ansi(parts)
        if P.hdfix and (P.csdepth or 0) == 0 or P.dqall or opts.extquote and not opts.extquote() then parts[#parts] = {t = "lit", s = sub(src, i0, P.i - 1), q = true} else parts[#parts].xq = true end -- (a here-document: text)
      elseif c == '"' and inq and (dqt or find(src, '^"%$[%a_][%w_]*"+[%w_]', P.i)) then fl() P.i = P.i + 1
        if dqt then for k = dq0 + 1, #parts do parts[k].xdq = true end end
        dqt = not dqt dq0 = #parts
      elseif c == '"' then fl() P.i = P.i + 1 local n0 = #parts dquote(parts, '"', inq)
        for k = n0 + 1, #parts do parts[k].xdq = true end
      elseif c == "$" and ch(1) == '"' and inq then fl() P.i = P.i + 2 dquote(parts, '"', true)
      elseif (c == "<" or c == ">") and ch(1) == "(" and not inq and not sq then fl() local s0 = P.i P.i = P.i + 2 local body = sub_list() parts[#parts + 1] = {t = "psub", dir = c, body = body, s0 = s0, s1 = P.i - 1}
      -- (zsh: <-> and <a-b> are numbers in a pattern, its > starts no process substitution: ${x:#<->(a|)})
      elseif c == "<" and P.zsh and match(src, "^<%d*%-%d*>", P.i) then local m = match(src, "^<%d*%-%d*>", P.i) lit[#lit + 1] = m P.i = P.i + #m
      elseif c == "$" then fl() P.dqdrop = inq and not sq dollar(parts, inq) P.dqdrop = nil
        local f = P.dqflips P.dqflips = nil
        if f and f % 2 == 1 then if dqt then for k = dq0 + 1, #parts do parts[k].xdq = true end end dqt = not dqt dq0 = #parts end
      elseif c == "`" then fl() P.bq(parts, inq, true)
      else
        if c == "\n" then P.line = P.line + 1 end
        -- (zsh: braces in the word pair up outside double quotes, ${x:-%F{green}})
        if P.zsh and stops["}"] and not sq and not inq then if c == "{" then depth = depth + 1 elseif c == "}" then depth = depth - 1 end end
        lit[#lit + 1] = c P.i = P.i + 1
      end
    end
    fl()
    return parts
  end

  -- an array index: text up to the matching "]", as pieces in double quotes
  local function index_text()
    local parts, lit, d = {}, {}, 0
    local i0 = P.i
    local function fl() if #lit > 0 then parts[#parts + 1] = {t = "lit", s = concat(lit), q = true} lit = {} end end
    while true do ::again::
      cont()
      local c = ch()
      if c == "" then if not more() then return nil end goto again end
      if c == "]" and d == 0 then P.i = P.i + 1 break end
      if c == "[" then d = d + 1 elseif c == "]" then d = d - 1 end
      -- ($'...' in a subscript decoded, its quotes marked (\1: an associative key loses them, X.aindex), and $"...", as
      -- bash: ${a[$'\141']})
      if c == "$" then fl() cont(P.i + 1)
        if ch(1) == "'" then ansi(parts) parts[#parts].s = "\1" .. parts[#parts].s .. "\1" elseif ch(1) == '"' then P.i = P.i + 2 dquote(parts, '"') else dollar(parts, true) end
      elseif c == "`" then fl() P.bq(parts, true)
      elseif c == "'" then fl() squote(parts)
      elseif c == '"' then fl() P.i = P.i + 1 dquote(parts, '"')
      elseif c == "\\" then lit[#lit + 1] = ch(1) P.i = P.i + 2
      else if c == "\n" then P.line = P.line + 1 end lit[#lit + 1] = c P.i = P.i + 1 end
    end
    fl()
    if #parts == 0 then parts[1] = {t = "lit", s = "", q = true} end
    parts.raw = sub(src, i0, P.i - 2) -- (the text as written: an indexed array's subscript is arithmetic text)
    return parts
  end

  -- ${ ... } (P.i after "${"): a port of word.rs parameter_expression
  local function braced(parts, q)
    local start = P.i
    P.bline = P.line -- where an unterminated ${ is reported
    local function skipbad()  -- a malformed expansion: up to the matching brace, failing when expanded
      local d = 0
      while true do local c = ch()
        if c == "" and not more() then syntax("unexpected EOF while looking for matching `}'", P.bline or P.line, true) end
        if c == "{" then d = d + 1 elseif c == "}" then if d == 0 then break end d = d - 1
        elseif c == "\\" then P.i = P.i + 1 elseif c == "\n" then P.line = P.line + 1 end
        P.i = P.i + 1 end
      P.i = P.i + 1
      parts[#parts + 1] = {t = "bad", q = q, text = sub(src, start - 2, P.i - 1), ctx = P.bctx}
    end
    local function param()  -- name, positional or special; optional [index]
      cont()
      local n = name_at(P.i)
      if n then P.i = P.i + #n
        if ch() == "[" then
          local s = P.i P.i = P.i + 1
          if (ch() == "@" or ch() == "*") and ch(1) == "]" then local k = ch() P.i = P.i + 2 return {n = n, idx = k} end
          local ix = index_text()
          if not ix then P.i = s return {n = n} end
          if ix.raw == "" then P.i = s return nil end -- (${a[]}: a bad substitution)
          return {n = n, idx = ix}
        end
        return {n = n}
      end
      n = match(src, "^%d+", P.i)
      if n then while sub(src, P.i + #n, P.i + #n + 1) == "\\\n" do cont(P.i + #n) n = match(src, "^%d+", P.i) end P.i = P.i + #n return {n = n} end
      n = match(src, "^[@%*#%?%-%$!0]", P.i) if n then P.i = P.i + 1 return {n = n} end
      return nil
    end
    cont()
    -- ${#...}: length, unless # is the parameter itself followed by an operator
    if ch() == "#" then
      local s, l = P.i, P.line
      P.i = P.i + 1
      local p = param()
      if p and ch() == "}" then P.i = P.i + 1 p.op = "len" p.t = "var" p.q = q parts[#parts + 1] = p return end
      P.i, P.line = s, l
      if match(ch(1), "^[%^,~]$") then return skipbad() end -- (${#^...}: no parameter is named so; bash refuses it)
    end
    local ind = false
    if ch() == "!" and ch(1) ~= "}" and not match(ch(1), "^[%-=%+:/%%%^,]$") then
      -- ${!name[@]} keys, ${!prefix*} names, else indirection
      local s = P.i P.i = P.i + 1
      local n = name_at(P.i)
      if n then
        local after = sub(src, P.i + #n, P.i + #n + 3)
        if after == "[@]}" or after == "[*]}" then P.i = P.i + #n + 4 parts[#parts + 1] = {t = "var", n = n, op = "keys", star = sub(after, 2, 2) == "*", q = q} return end
        local a1 = sub(src, P.i + #n, P.i + #n + 1)
        if a1 == "*}" or a1 == "@}" then P.i = P.i + #n + 2 parts[#parts + 1] = {t = "var", n = n, op = "names", star = a1 == "*}", q = q} return end
      end
      P.i = s + 1 ind = true
    end
    local p = param()
    if not p or ind and (p.n == "!" or p.n == "$") then skipbad() return end
    p.t, p.q, p.ind = "var", q, ind or nil
    cont()
    local c = ch()
    -- (${!#-word}: the indirection of # with a default; ${!#word} and ${!?word}: $! with an operator)
    if ind and (p.n == "#" or p.n == "?") and not p.idx and c ~= "}" and c ~= "" and not (p.n == "#" and match(c, "^[%-=%+:]$")) then
      local op = p.n
      if op == "#" and c == "#" then P.i = P.i + 1 op = "##" end
      p.n, p.ind, p.op = "!", nil, op
      p.w = word_until({["}"] = true}, op == "?" and q or false) P.i = P.i + 1
      p.ponly = sub(src, start - 2, P.i - 1)
      parts[#parts + 1] = p return
    end
    if c == "}" then P.i = P.i + 1 parts[#parts + 1] = p return end
    if c == ":" then cont(P.i + 1) end
    if c == ":" and match(ch(1), "[%-=%?%+]") then p.colon = true P.i = P.i + 1 c = ch() end
    if match(c, "^[%-=%?%+]$") then
      P.i = P.i + 1 p.op = c
      p.w = word_until({["}"] = true}, q) P.i = P.i + 1
      parts[#parts + 1] = p return
    end
    if c == ":" then  -- substring: offset and length are arithmetic
      P.i = P.i + 1
      -- a ':' that closes a pending '?' (a ternary) belongs to the expression, not to the length
      local function upto(stops)
        local w = word_until(stops, true)
        -- (a ":" goes on the offset while a ?: is open, or a parenthesis: -(h[a:b]))
        local function pend() local n, k = 0, 0 for _, f in ipairs(w) do if f.t == "lit" then local _, a = f.s:gsub("%?", "") local _, b = f.s:gsub(":", "") n = n + a - b
          local _, c = f.s:gsub("%(", "") local _, d = f.s:gsub("%)", "") k = k + c - d end end return n > 0 and n or k end
        while stops[":"] and ch() == ":" and pend() > 0 do
          P.i = P.i + 1 w[#w + 1] = {t = "lit", s = ":"}
          for _, f in ipairs(word_until(stops, true)) do w[#w + 1] = f end
        end
        return w
      end
      p.op = "sub" p.off = upto({[":"] = true, ["}"] = true})
      if ch() == ":" then P.i = P.i + 1 p.len = upto({["}"] = true})
      elseif #p.off == 0 and not p.idx then P.i = P.i + 1 parts[#parts + 1] = {t = "bad", text = "${" .. (p.ind and "!" or "") .. p.n .. ":}"} return end
      P.i = P.i + 1
      parts[#parts + 1] = p return
    end
    if c == "#" or c == "%" then
      P.i = P.i + 1 p.op = c
      cont()
      if ch() == c then P.i = P.i + 1 p.op = c .. c end
      p.w = word_until({["}"] = true}, false) P.i = P.i + 1
      parts[#parts + 1] = p return
    end
    if c == "/" then
      P.i = P.i + 1 p.op = "/"
      cont()
      local d = ch()
      if d == "/" or d == "#" or d == "%" then p.op = "/" .. d P.i = P.i + 1 end
      -- (after //, a / is the pattern's first character, not the end of an empty one, bash)
      local lead = p.op == "//" and ch() == "/" if lead then P.i = P.i + 1 end
      p.w = word_until({["/"] = true, ["}"] = true}, false)
      if lead then table.insert(p.w, 1, {t = "lit", s = "/", q = false}) end
      if ch() == "/" then P.i = P.i + 1 p.w2 = word_until({["}"] = true}, false) p.rep = true end
      P.i = P.i + 1
      parts[#parts + 1] = p return
    end
    if c == "^" or c == "," or c == "~" then
      P.i = P.i + 1 p.op = c
      cont()
      if ch() == c then P.i = P.i + 1 p.op = c .. c end
      p.w = word_until({["}"] = true}, false) P.i = P.i + 1
      parts[#parts + 1] = p return
    end
    if c == "@" then cont(P.i + 1) cont(P.i + 2) end
    if c == "@" and match(ch(1), "[UuLQEPAKak]") and ch(2) == "}" then
      p.op = "@" p.x = ch(1) P.i = P.i + 3
      parts[#parts + 1] = p return
    end
    skipbad()
  end

  -- zsh (opts.zsh): ${(flags)name[sub]op word}, nested ${${x}}, $name[sub], $name:mods, $+name, $#name ----------
  -- the piece: {t="zvar",q=,n=name|inner=piece|innerw=word,fl={{c,args...}...},len=,plus=,split=,glob=,
  --   subs={word...},op=,colon=,w=,w2=,mods={{c,...}...}}
  local ZCLOSE = {["("] = ")", ["["] = "]", ["{"] = "}", ["<"] = ">"}
  local ZFARGS = {j = 1, s = 1, l = 3, r = 3, Z = 1, _ = 1, I = 1, g = 1}
  local function zbad(m) syntax(m or "bad substitution", P.line) end
  local function zdelim()
    local d = ch() if d == "" then zbad() end
    local close = ZCLOSE[d] or d
    local e = find(src, close, P.i + 1, true) if not e then zbad() end
    local a = sub(src, P.i + 1, e - 1) P.i = e + 1
    return a, d
  end
  local function zflags()
    P.i = P.i + 1
    local fl = {}
    while true do
      local c = ch()
      if c == "" then zbad() end
      if c == ")" then P.i = P.i + 1 break end
      P.i = P.i + 1
      local f = {c}
      if ZFARGS[c] then
        local a, d = zdelim() f[2] = a
        if ZFARGS[c] == 3 then while #f < 4 and ch() == d do local b = zdelim() f[#f + 1] = b end end
      end
      fl[#fl + 1] = f
    end
    return fl
  end
  -- modifiers after a colon: h t r e a A P l u q Q x c and s/l/r/, gs/l/r/ (letters, as zsh reads them)
  local ZMOD = "^[htreaAPluqQxc]$"
  -- (f before a modifier repeats it until the value stops changing, :fs/a/b/)
  -- (braced: :& too, the last :s done again; after a bare $name, :& is a colon and an &)
  local function zmodsok(braced) local k = ch(1) == "f" and 1 or 0 return ch() == ":" and (match(ch(1 + k), ZMOD) or braced and (ch(1 + k) == "&" or ch(1 + k) == "g" and ch(2 + k) == "&") or (ch(1 + k) == "s" and ch(2 + k) ~= "" and not match(ch(2 + k), "^[%w%s}]$")) or (ch(1 + k) == "g" and ch(2 + k) == "s")) end
  local function zmods(z, braced)
    z.mods = z.mods or {}
    while zmodsok(braced) do
      P.i = P.i + 1
      local g, rep = false, false
      if ch() == "f" then rep = true P.i = P.i + 1 end
      if ch() == "g" then g = true P.i = P.i + 1 end
      local c = ch() P.i = P.i + 1
      if c == "s" then
        local d = ch() P.i = P.i + 1
        -- (a backslash before the delimiter makes it part of the text, :s/\//+/)
        local function del(k) while k <= #src do local x = sub(src, k, k)
          if x == "\\" then k = k + 2 elseif x == d then return k else k = k + 1 end end end
        local function undel(x) return (string.gsub(x, "\\(.)", function(y) if y == d or y == "}" and braced then return y end return "\\" .. y end)) end
        local e1 = del(P.i) if not e1 then zbad() end
        local l = undel(sub(src, P.i, e1 - 1))
        local e2 = del(e1 + 1)
        -- (a backslash quotes a } too, ${x:s/a/\}/})
        local stop = #src + 1
        do local k = e1 + 1 while k <= #src do local x = sub(src, k, k)
          if x == "\\" then k = k + 2 elseif find(x, braced and "}" or "[}%s\"]") then stop = k break else k = k + 1 end end end
        local r
        if e2 and e2 < stop then r = sub(src, e1 + 1, e2 - 1) P.i = e2 + 1 else r = sub(src, e1 + 1, stop - 1) P.i = stop end
        z.mods[#z.mods + 1] = {"s", l, undel(r), g = g, f = rep}
      else
        local n = match(src, "^%d+", P.i) if n and (c == "h" or c == "t") then P.i = P.i + #n else n = nil end
        z.mods[#z.mods + 1] = {c, n and tonumber(n), g = g, f = rep}
      end
    end
  end
  local zbraced
  local function zsubs(z)
    while ch() == "[" do
      P.i = P.i + 1
      local ix = index_text()
      if not ix then zbad() end
      z.subs = z.subs or {} z.subs[#z.subs + 1] = ix
    end
  end
  function zbraced(parts, q)
    local z = {t = "zvar", q = q}
    while true do
      cont()
      local c, d = ch(), ch(1)
      if c == "(" then local f = zflags() z.fl = z.fl or {} for _, x in ipairs(f) do z.fl[#z.fl + 1] = x end
      elseif c == "#" and d ~= "}" and not (match(d, "^[:%-=%?%+]$")) then z.len = true P.i = P.i + 1
      elseif c == "+" and (match(d, "^[%a_]$") or d == "{" or d == "$") then z.plus = true P.i = P.i + 1
      elseif (c == "=" or c == "~" or c == "^") and d ~= "}" then
        local key = c == "=" and "split" or c == "~" and "glob" or "rc"
        if d == c then z[key] = false P.i = P.i + 2 else z[key] = true P.i = P.i + 1 end
      else break end
    end
    local c = ch()
    if c == "$" and ch(1) == "{" then P.i = P.i + 2 local inner = {} zbraced(inner, q) z.inner = inner[1]
    elseif c == "$" then local inner = {} dollar(inner, q) z.inner = inner[1]
    elseif c == '"' then P.i = P.i + 1 local w = {} dquote(w, '"') z.innerw = w
    else
      local n = name_at(P.i) or match(src, "^%d+", P.i) or match(src, "^[@%*#%?%-%$!]", P.i)
      if not n then
        if (ch() == "}" and (z.len or z.fl)) or match(ch(), "^[:%-=%?%+#%%/]$") then n = "" else zbad() end
      end
      P.i = P.i + #n z.n = n
      if n == "" then z.n = nil z.innerw = {{t = "lit", s = "", q = true}} end
    end
    zsubs(z)
    cont()
    c = ch()
    if c == "}" then P.i = P.i + 1 parts[#parts + 1] = z return end
    if c == ":" then
      local d = ch(1)
      if d == ":" and ch(2) == "=" then z.op = "=" z.colon = 2 P.i = P.i + 3
      elseif match(d, "^[%-=%?%+]$") then z.op = d z.colon = true P.i = P.i + 2
      elseif d == "#" then z.op = ":#" P.i = P.i + 2 z.w = word_until({["}"] = true}, false) P.i = P.i + 1 parts[#parts + 1] = z return
      elseif d == "|" or d == "*" or d == "^" then z.op = ":" .. d P.i = P.i + 2 if d == "^" and ch() == "^" then z.op = ":^^" P.i = P.i + 1 end local n = name_at(P.i) if not n then zbad() end z.w2n = n P.i = P.i + #n if ch() ~= "}" then zbad() end P.i = P.i + 1 parts[#parts + 1] = z return
      elseif d == "/" then z.op = "/" z.colon = true P.i = P.i + 1 c = "/"
      elseif zmodsok(true) then zmods(z, true) if ch() ~= "}" then zbad() end P.i = P.i + 1 parts[#parts + 1] = z return
      else
        P.i = P.i + 1 z.op = "sub"
        z.off = word_until({[":"] = true, ["}"] = true}, true)
        if ch() == ":" then P.i = P.i + 1 z.len2 = word_until({["}"] = true}, true) end
        P.i = P.i + 1 parts[#parts + 1] = z return
      end
      if z.op ~= "/" then z.w = word_until({["}"] = true}, q) P.i = P.i + 1 parts[#parts + 1] = z return end
    end
    if match(c, "^[%-=%?%+]$") then
      P.i = P.i + 1 z.op = c
      z.w = word_until({["}"] = true}, q) P.i = P.i + 1
      parts[#parts + 1] = z return
    end
    if c == "#" or c == "%" then
      P.i = P.i + 1 z.op = c
      if ch() == c then P.i = P.i + 1 z.op = c .. c end
      z.w = word_until({["}"] = true}, false) P.i = P.i + 1
      parts[#parts + 1] = z return
    end
    if c == "/" then
      P.i = P.i + 1
      z.op = "/"
      local d = ch()
      if d == "/" or d == "#" or d == "%" then z.op = "/" .. d P.i = P.i + 1 end
      z.w = word_until({["/"] = true, ["}"] = true}, false)
      if ch() == "/" then P.i = P.i + 1 z.w2 = word_until({["}"] = true}, q) end
      P.i = P.i + 1
      parts[#parts + 1] = z return
    end
    zbad()
  end
  -- $name in zsh: a subscript and modifiers may follow; $+name, $#name, $=name, $~name, $^name
  local function zdollar(parts, q)
    local c = ch(1)
    local z = {t = "zvar", q = q}
    local j = P.i + 1
    if (c == "+" or c == "#" or c == "=" or c == "~" or c == "^") and (name_at(P.i + 2) or match(ch(2), "^%d$") or (c == "#" and match(ch(2), "^[@%*]$"))) then
      if c == "+" then z.plus = true elseif c == "#" then z.len = true elseif c == "=" then z.split = true elseif c == "~" then z.glob = true else z.rc = true end
      j = j + 1
    end
    local n = name_at(j) or match(src, "^%d", j) or match(src, "^[@%*#%?%-%$!]", j)
    if not n then return false end
    P.i = j + #n z.n = n
    if match(n, "^[%a_]") or n == "@" or n == "*" then zsubs(z) end
    if zmodsok() then zmods(z) end
    parts[#parts + 1] = z
    return true
  end

  function dollar(parts, q)
    -- (taken at once: what this parses inside, $( ) or ${ }, does not see it)
    local dd = P.dqdrop P.dqdrop = nil
    cont(P.i + 1)
    local c = ch(1)
    if c == "'" and not q then ansi(parts) return end
    -- ($"...": where it starts, on its first piece, for the deparser, which shows it as "...", bash)
    if c == '"' and not q then local n0, s0 = #parts, P.i P.i = P.i + 2 dquote(parts, '"') if parts[n0 + 1] then parts[n0 + 1].loc = s0 end return end
    if c == "(" then
      cont(P.i + 2)
      if ch(2) == "(" then
        local s, l = P.i, P.line
        P.i = P.i + 3
        local a = arith_text("))")
        if a then parts[#parts + 1] = {t = "arith", parts = a, q = q} return end
        P.i, P.line = s, l
      end
      local s0, l0 = P.i, P.line
      P.i = P.i + 2
      local body = sub_list()
      -- (in a here document, its lines count from where it starts, as a ` `'s do, bash)
      parts[#parts + 1] = {t = "csub", body = body, q = q, s0 = s0, s1 = P.i - 1, l0 = opts.hdfix and l0 or nil}
      return
    end
    if c == "[" then
      P.i = P.i + 2
      local a = arith_text("]")
      if not a then syntax("unexpected EOF while looking for matching `]'", P.line, true) end
      parts[#parts + 1] = {t = "arith", parts = a, q = q} return
    end
    if c == "{" and (ch(2) == "|" or ch(2) == " " or ch(2) == "\t" or ch(2) == "\n") then
      local rep = ch(2) == "|"
      P.i = P.i + (rep and 3 or 2)
      local save, h, cd, rx = tok, P.here, P.cond, P.regex
      local cp, cpat, rt, lb = P.cpos, P.casepat, P.rtarget, P.lexbase
      P.cpos = true P.casepat = nil P.rtarget = nil P.lexbase = P.lexd
      tok = nil P.here = {} P.cond = false P.regex = false
      P.csdepth = (P.csdepth or 0) + 1 P.fsdepth = (P.fsdepth or 0) + 1
      local okl, l = pcall(list, {["}"] = true})
      P.csdepth = P.csdepth - 1 P.fsdepth = P.fsdepth - 1
      P.cpos, P.casepat, P.rtarget, P.lexbase = cp, cpat, rt, lb
      if not okl then P.csxfix(l, "}") error(l, 0) end
      if not tok or tok.t ~= "word" or tok.v ~= "}" then
        if tok and tok.t == "eof" then syntax("unexpected EOF while looking for matching `}'", P.line, true) end err() end
      tok = nil
      for k, x in ipairs(P.here) do table.insert(h, k, x) end
      tok = save P.here = h P.cond = cd P.regex = rx
      parts[#parts + 1] = {t = "fsub", body = l, q = q, rep = rep}
      return
    end
    if c == "{" then P.i = P.i + 2 if P.zsh then zbraced(parts, q) else braced(parts, q) end return end
    if P.zsh and zdollar(parts, q) then return end
    local n = name_at(P.i + 1) or match(src, "^[%d@%*#%?%-%$!]", P.i + 1)
    -- (where a double quote is dropped, a name goes on past one: $a"_b" is $a_b; how many were passed is told back)
    if dd and n and match(n, "^[%a_]") then local j, fl = P.i + 1 + #n, 0
      while true do local qs, m = match(src, '^("+)([%w_]+)', j) if not qs then break end n = n .. m fl = fl + #qs j = j + #qs + #m end
      if fl > 0 then P.dqflips = fl parts[#parts + 1] = {t = "var", n = n, q = q, plain = true} P.i = j return end end
    -- (bare: $1, $! unbraced; plain: $name unbraced, whose name brace expansion may go on with the text after it)
    if n then P.i = P.i + 1 + #n parts[#parts + 1] = {t = "var", n = n, q = q, bare = not match(n, "^[%a_]") or nil, plain = match(n, "^[%a_]") and true or nil} return end
    parts[#parts + 1] = {t = "lit", s = "$", q = q}
    P.i = P.i + 1
  end
  P.dollar = dollar

  -- a syntax error inside $( ) or ${ }: the unexpected token is told with what is being looked for (not when it is
  -- that closer itself), and an end of the text inside names the closer, bash
  function P.csxfix(l, cl)
    if type(l) ~= "table" or l.k ~= "syntax" or l.pre or not l.m then return end
    if match(l.m, "^syntax error near unexpected token `.*'$") then
      if l.m ~= "syntax error near unexpected token `" .. cl .. "'" then l.m = l.m .. " while looking for matching `" .. cl .. "'" end
      l.csx = true
    elseif match(l.m, "^syntax error: unexpected end of file") then l.m = "unexpected EOF while looking for matching `" .. cl .. "'" l.line = P.line l.eof = true end
  end
  -- $( list ) or <( list ): parse up to the closing parenthesis with this grammar
  function sub_list()
    local save, h, cd, rx = tok, P.here, P.cond, P.regex
    -- (its first word is in command position: a[1 + 1]=x there is an assignment, whatever the outer word was)
    local cp, cpat, rt, lb = P.cpos, P.casepat, P.rtarget, P.lexbase
    P.cpos = true P.casepat = nil P.rtarget = nil P.lexbase = P.lexd
    tok = nil P.here = {} P.cond = false P.regex = false -- a command inside [[ ]] is lexed as a command
    P.csdepth = (P.csdepth or 0) + 1
    local l0 = P.line
    local okl, l = pcall(list, {[")"] = true})
    P.csdepth = P.csdepth - 1
    -- (in a here-document's body each substitution counts its lines from the body's line again, bash)
    if P.hdfix and P.csdepth == 0 then P.line = l0 end
    if not okl then P.csxfix(l, ")") error(l, 0) end
    if not tok or tok.t ~= ")" then if tok and tok.t == "eof" then syntax("unexpected EOF while looking for matching `)'", P.line, true) end err() end
    -- a here-document still open at the `)`: bash warns and reads its body after the enclosing line
    if #P.here > 0 then
      P.warn = P.warn or {} P.warn[#P.warn + 1] = {line = P.line, m = "command substitution: " .. #P.here .. " unterminated here-document" .. (#P.here > 1 and "s" or "")}
      for k, x in ipairs(P.here) do table.insert(h, k, x) end -- read before the line's own (bash)
    end
    tok = save P.here = h P.cond = cd P.regex = rx
    P.cpos, P.casepat, P.rtarget, P.lexbase = cp, cpat, rt, lb
    return l
  end

  -- words ------------------------------------------------------------------------
  local META = "[ \t\n;&|<>()]"
  -- extended glob: @( ) etc., kept as unquoted text with its pieces
  local function extglob(parts, getlit, fl)
    local d = 0
    local function add(c) local lit = getlit() lit[#lit + 1] = c end
    while true do ::again::
      cont()
      local c = ch()
      if c == "" then if not more() then syntax("unexpected EOF while looking for matching `)'", P.line, true) end goto again end
      if c == "(" then d = d + 1 add(c) P.i = P.i + 1
      elseif c == ")" then d = d - 1 add(c) P.i = P.i + 1 if d == 0 then return end
      elseif c == "\\" then fl() parts[#parts + 1] = {t = "lit", s = ch(1), q = true} P.i = P.i + 2
      elseif c == "'" then fl() squote(parts)
      elseif c == '"' then fl() P.i = P.i + 1 dquote(parts, '"')
      elseif c == "$" then fl() dollar(parts, false)
      elseif c == "`" then fl() P.bq(parts, false)
      else if c == "\n" then P.line = P.line + 1 end add(c) P.i = P.i + 1 end
    end
  end

  -- one word; mode "regex": the right side of =~ in [[ ]], where ( ) | are text
  -- name[sub where an assignment may stand: the word runs to the matching ], blanks, operators and newlines
  -- inside the brackets belonging to it (h[a b]=1), an assignment or not (bash: a[5 + 3] is one word); none before
  -- the end of the input is a syntax error
  local function subend(j)
    local d, k = 1, j + 1
    while true do
      if k > #src then if not more() then syntax("unexpected EOF while looking for matching `]'", P.line, true) end end
      local n = #src
      local c = sub(src, k, k)
      if c == "\\" then k = k + 1
      elseif c == "'" then local e = find(src, "'", k + 1, true) if not e then return nil end k = e
      elseif c == '"' then local e = k + 1 while e <= n and sub(src, e, e) ~= '"' do if sub(src, e, e) == "\\" then e = e + 1 end e = e + 1 end k = e
      elseif c == "[" then d = d + 1
      elseif c == "]" then d = d - 1 if d == 0 then return k end end
      k = k + 1
    end
  end
  function readword(mode, parts)
    parts = parts or {}
    local w0 = P.i
    local zbd = 0
    local lit = {}
    local function fl() if #lit > 0 then parts[#parts + 1] = {t = "lit", s = concat(lit)} lit = {} end end
    local pd = 0
    local bspan
    if not mode and P.cpos and not P.rtarget and #parts == 0 and not P.cond and not P.casepat then
      local nm = match(src, "^[%a_][%w_]*%[", P.i)
      if nm then bspan = subend(P.i + #nm - 1) end
    end
    while true do
      cont()
      local c = ch()
      if c == "" then if not more() then break end goto continue end
      if bspan and P.i < bspan and match(c, "[ \t\n;&|<>()]") then lit[#lit + 1] = c if c == "\n" then P.line = P.line + nlc(P.i) end P.i = P.i + 1 goto continue end -- operators too (a[1<<2]=v)
      if mode == "regex" then
        if c == "(" then pd = pd + 1 lit[#lit + 1] = c P.i = P.i + 1 goto continue
        elseif c == ")" and pd > 0 then pd = pd - 1 lit[#lit + 1] = c P.i = P.i + 1 goto continue
        elseif pd > 0 and (c == " " or c == "\t" or c == "|" or c == "<" or c == ">" or c == ";" or c == "&") then lit[#lit + 1] = c P.i = P.i + 1 goto continue
        -- (a newline in a group too, the line counted, bash)
        elseif pd > 0 and c == "\n" then lit[#lit + 1] = c P.line = P.line + nlc(P.i) P.i = P.i + 1 if #P.here > 0 then P.readhere() end goto continue
        elseif c == "|" then lit[#lit + 1] = c P.i = P.i + 1 goto continue end
      end
      -- <( ) and >( ) anywhere in a word are process substitutions (x<(:)y, 2<(:)), as in bash
      if (c == "<" or c == ">") and ch(1) == "(" and mode ~= "regex" then fl() local s0 = P.i P.i = P.i + 2 local body = sub_list() parts[#parts + 1] = {t = "psub", dir = c, body = body, s0 = s0, s1 = P.i - 1} goto continue end
      -- (zsh: <-> and <a-b> match numbers; a pattern, no redirection)
      if c == "<" and P.zsh and mode ~= "regex" and match(src, "^<%d*%-%d*>", P.i) then local m = match(src, "^<%d*%-%d*>", P.i) lit[#lit + 1] = m P.i = P.i + #m goto continue end
      if match(c, META) then
        -- only under shopt extglob as the text is read (always inside [[ ]]); otherwise ( ends the word, as in bash
        -- (zsh: a parenthesis inside a word is a glob group or qualifiers, *(.), (a|b)*; not name=( nor name())
        if c == "(" and P.zsh and mode ~= "regex" and (#lit > 0 or #parts > 0 or P.zword) and ch(1) ~= ")" and not (#parts == 0 and match(concat(lit), "^[%a_][%w_]*%+?=$")) and not (bspan and match(sub(src, w0, P.i - 1), "^[%a_][%w_]*%b[]%+?=$")) then
          P.zword = nil
          extglob(parts, function() return lit end, fl)
          goto continue
        end
        if c == "(" and #lit > 0 and match(lit[#lit], "[@!%?%+%*]$") and mode ~= "regex" and (P.cond or not opts.extglob or opts.extglob()) then
          extglob(parts, function() return lit end, fl) -- to the matching paren
          goto continue
        end
        break
      end
      if c == "\\" then
        local d = ch(1)
        if d == "" then lit[#lit + 1] = "\\" P.i = P.i + 1
        else fl() parts[#parts + 1] = {t = "lit", s = d, q = true} P.i = P.i + 2 end
      elseif c == "'" then fl() squote(parts)
      elseif c == '"' then fl() P.i = P.i + 1 dquote(parts, '"')
      elseif c == "$" then fl() dollar(parts, false)
      elseif c == "`" then fl() P.bq(parts, false)
      else
        local s = match(src, "^[^ \t\n;&|<>()\\'\"$`]+", P.i)
        -- (zsh, inside { }: a } that closes no { of the word ends it and the group, { print a})
        if P.zsh and (P.zbr or 0) > 0 and not mode and not P.cond and find(s, "}", 1, true) then
          for j = 1, #s do local d = sub(s, j, j)
            if d == "{" then zbd = zbd + 1
            elseif d == "}" then
              if zbd > 0 then zbd = zbd - 1
              elseif j > 1 or #lit > 0 or #parts > 0 then lit[#lit + 1] = sub(s, 1, j - 1) P.i = P.i + j - 1 fl() return parts end
            end
          end
        elseif P.zsh then for _ in s:gmatch("{") do zbd = zbd + 1 end for _ in s:gmatch("}") do if zbd > 0 then zbd = zbd - 1 end end end
        lit[#lit + 1] = s P.i = P.i + #s
      end
      ::continue::
    end
    fl()
    return parts
  end
  -- a bad substitution is told with the text of what holds it, as bash tells it: the word, the double-quoted
  -- string, the word of ${x op word}, the arithmetic text or the here document's body (ctx.text, set when it ends)
  local function holding(f, word, cut)
    return function(...)
      local c, up = {s = P.i, word = word}, P.bctx P.bctx = c
      local ok, r = pcall(f, ...) P.bctx = up
      if not ok then error(r, 0) end
      c.text = sub(src, c.s, P.i - 1 - (cut and cut(...) or 0)) c.s = nil
      return r
    end
  end
  readword = holding(readword, true)
  word_until = holding(word_until)
  dquote = holding(dquote, false, function(_, term) return term and 1 or 0 end)
  arith_text = holding(arith_text, false, function(close) return close and #close or 0 end) P.arith_text = arith_text
  index_text = holding(index_text, false, function() return 1 end)

  -- an assignment word? returns {n=,idx=,append=,v=pieces} built from the word's pieces
  local function assignment(w, raw)
    local f = w[1]
    if not f or f.t ~= "lit" or f.q then return nil end
    local n, rest = match(f.s, "^([%a_][%w_]*)(.*)$")
    -- (zsh: 0=value sets $0)
    if not n and P.zsh then n, rest = match(f.s, "^(0)(=.*)$") end
    -- (zsh: 1=value sets $1, 1+=value appends to it)
    if not n and P.zsh then n, rest = match(f.s, "^([1-9]%d*)(%+?=.*)$") end
    if not n then return nil end
    local a = {n = n}
    local tail -- pieces after the "="
    if sub(rest, 1, 1) == "=" or sub(rest, 1, 2) == "+=" then
      a.append = sub(rest, 1, 1) == "+"
      local r = sub(rest, a.append and 3 or 2)
      tail = {} if r ~= "" then tail[1] = {t = "lit", s = r} end
      for k = 2, #w do tail[#tail + 1] = w[k] end
    elseif sub(rest, 1, 1) == "[" then
      -- name[index]=value: the index runs to the matching "]" across pieces
      local idx, d = {}, 0
      local r = sub(rest, 2)
      local k = 1
      local cur = r
      local found
      while true do
        if cur then
          local j = 1
          while j <= #cur do
            local c = sub(cur, j, j)
            if c == "[" then d = d + 1 elseif c == "]" then if d == 0 then found = j break end d = d - 1 end
            j = j + 1
          end
          if found then
            if found > 1 then idx[#idx + 1] = {t = "lit", s = sub(cur, 1, found - 1), q = true} end
            local after = sub(cur, found + 1)
            if sub(after, 1, 1) == "=" then a.append = false after = sub(after, 2)
            elseif sub(after, 1, 2) == "+=" then a.append = true after = sub(after, 3)
            else return nil end
            tail = {} if after ~= "" then tail[1] = {t = "lit", s = after} end
            for m = k + 1, #w do tail[#tail + 1] = w[m] end
            -- (a.pre: the pieces up to and with the "=", for a word that is expanded as a whole: declare a[i]=v)
            local pre = {} for m = 1, k - 1 do pre[m] = w[m] end
            pre[k] = {t = "lit", s = sub(w[k].s, 1, #w[k].s - #after)} a.pre = pre
            break
          end
          if cur ~= "" then idx[#idx + 1] = {t = "lit", s = cur, q = true} end
        end
        k = k + 1
        local p = w[k]
        if not p then return nil end
        if p.t == "lit" and not p.q then cur = p.s else idx[#idx + 1] = p cur = nil end
      end
      if #idx == 0 then idx[1] = {t = "lit", s = "", q = true} end
      a.idx = idx
      a.lhs = raw and match(raw, "^(.-%])%+?=")
      idx.raw = a.lhs and match(a.lhs, "^[^%[]*%[(.*)%]$") -- (as written: see index_text)
    else return nil end
    a.v = tail
    -- (a bad substitution in the value is told with the value's text)
    if raw then local vr = match(raw, "^[^=]*=(.*)$") for _, p in ipairs(tail) do if p.t == "bad" and p.ctx and p.ctx.word and vr then p.ctx.text = vr end end end
    return a
  end
  M.assignment = assignment

  -- array value ( elements ) after name=: P.i at "("
  local function array_value()
    P.i = P.i + 1
    local l0 = P.line -- (an end before the closing parenthesis is told at the line it starts on)
    local elems, raws, e0 = {}, {}, nil
    while true do ::again::
      -- blanks, newlines, comments
      while true do
        cont()
        local c = ch()
        if c == " " or c == "\t" then P.i = P.i + 1
        elseif c == "\n" then P.line = P.line + nlc(P.i) P.i = P.i + 1 if #P.here > 0 then P.readhere() end
        elseif c == "#" then local e = find(src, "\n", P.i, true) P.i = e or #src + 1
        else break end
      end
      local c = ch()
      -- (arreof: eval gives 1 for it, bash)
      if c == "" then if not more() then error({k = "syntax", m = "unexpected EOF while looking for matching `)'", line = l0, eof = true, arreof = true}, 0) end goto again end
      if c == ")" then P.i = P.i + 1 break end
      e0 = P.i
      -- (zsh: an element may start with a glob group, a=( (#i)*.txt (a|b)* ))
      local zg = P.zsh and c == "(" and sub(src, P.i + 1, P.i + 1) ~= ")"
      if match(c, "[;&|<>(]") and not (match(c, "[<>]") and sub(src, P.i + 1, P.i + 1) == "(") and not zg then
        -- (the whole operator is told: &&, not &)
        local op = c for _, o in ipairs({";;&", "<<<", "<<-", "&&", "||", ";;", ";&", ">>", "<<", "&>", ">&", "<&", "|&", ">|", "<>"}) do if sub(src, P.i, P.i + #o - 1) == o then op = o break end end
        -- (status 1 as an unended list's: arreof; bash goes on after the line, here the shell stops)
        error({k = "syntax", m = "syntax error near unexpected token `" .. op .. "'", line = P.line, arreof = true}, 0) end
      -- [key with blanks] with no = after: one word, its blanks kept, the text after its ] joined to it (bash)
      local function bracketword(key)
        local v = {{t = "lit", s = "[", q = true}} table.move(key, 1, #key, 2, v) v[#v + 1] = {t = "lit", s = "]", q = true}
        if not (match(ch(), "^[%s)]") or ch() == "") then local w = readword() table.move(w, 1, #w, #v + 1, v) end
        elems[#elems + 1] = {v = v}
        raws[#raws + 1] = sub(src, e0, P.i - 1)
      end
      -- [key with blanks]=value: the subscript is read as text up to its bracket
      if c == "[" then
        local d, j = 0, P.i + 1
        while j <= #src do
          local x = sub(src, j, j)
          if x == "[" then d = d + 1 elseif x == "]" then if d == 0 then break end d = d - 1
          elseif x == "\n" or x == "'" or x == '"' or x == "$" or x == "\\" or x == "`" then j = nil break end
          j = j + 1
        end
        if j and j <= #src then
          local key = sub(src, P.i + 1, j - 1)
          local app = sub(src, j + 1, j + 2) == "+="
          -- (or operators, [1<<2]=v, which end a word)
          if find(key, "[ \t;&|<>()]") and (app or sub(src, j + 1, j + 1) == "=") then
            P.i = j + (app and 3 or 2)
            local v = (match(ch(), "^[%s)]") or ch() == "") and {} or readword()
            elems[#elems + 1] = {k = {{t = "lit", s = key, q = true}, raw = sub(key, 1, 1) == "~" and key or nil}, v = v, append = app}
            raws[#raws + 1] = sub(src, e0, P.i - 1)
            goto continue
          elseif find(key, "[ \t;&|<>()]") then
            P.i = j + 1
            bracketword({{t = "lit", s = key, q = true}})
            goto continue
          end
        elseif not j then
          -- (one with an expansion or quotes and blanks, [$i + 1]=v ["a b"$k]=v: read as ${a[...]}'s subscript, bash)
          local si, sl = P.i, P.line
          P.i = P.i + 1
          local ok, key = pcall(index_text)
          local app = ok and key and at("+=")
          if ok and key and find(key.raw, "[ \t]") and (app or at("=")) then
            P.i = P.i + (app and 2 or 1)
            key.raw = sub(key.raw, 1, 1) == "~" and key.raw or nil
            local v = (match(ch(), "^[%s)]") or ch() == "") and {} or readword()
            elems[#elems + 1] = {k = key, v = v, append = app}
            raws[#raws + 1] = sub(src, e0, P.i - 1)
            goto continue
          elseif ok and key and find(key.raw, "[ \t]") then
            key.raw = nil
            bracketword(key)
            goto continue
          end
          P.i, P.line = si, sl
        end
      end
      P.zword = zg or nil
      local w = readword()
      P.zword = nil
      local e = {v = w}
      -- [key]=value
      local f = w[1]
      if f and f.t == "lit" and not f.q and sub(f.s, 1, 1) == "[" then
        local key = {} local d = 0 local found
        local cur, k = sub(f.s, 2), 1
        while true do
          if cur then
            for j = 1, #cur do local x = sub(cur, j, j)
              if x == "[" then d = d + 1 elseif x == "]" then if d == 0 then found = j break end d = d - 1 end end
            if found then
              if found > 1 then key[#key + 1] = {t = "lit", s = sub(cur, 1, found - 1), q = true} end
              local after = sub(cur, found + 1)
              local app = false
              if sub(after, 1, 1) == "=" then after = sub(after, 2)
              elseif sub(after, 1, 2) == "+=" then app = true after = sub(after, 3)
              else found = nil break end
              local v = {} if after ~= "" then v[1] = {t = "lit", s = after} end
              for m = k + 1, #w do v[#v + 1] = w[m] end
              e = {k = key, v = v, append = app}
              -- (a leading tilde, unquoted: the text it starts, for an associative array's key, see fe_bash ixtilde)
              if sub(f.s, 2, 2) == "~" then key.raw = sub(f.s, 2) end
              break
            end
            if cur ~= "" then key[#key + 1] = {t = "lit", s = cur, q = true} end
          end
          k = k + 1
          local p = w[k]
          if not p then break end
          if p.t == "lit" and not p.q then cur = p.s else key[#key + 1] = p cur = nil end
        end
      end
      elems[#elems + 1] = e
      raws[#raws + 1] = sub(src, e0, P.i - 1)
      ::continue::
    end
    return elems, raws
  end

  -- here documents: bodies start on the line after their operator
  function P.readhere()
    P.readhere1()
    if P.fnq and #P.here == 0 then local q = P.fnq P.fnq = nil for _, f in ipairs(q) do f.src, f.esrc = D.fbody(f), D.fbody(f, true) end end
    -- (a command's text with its here-documents, once their bodies are in: $BASH_COMMAND shows them, bash)
    if P.txq and #P.here == 0 then local q = P.txq P.txq = nil for _, c in ipairs(q) do c.text = D.cmd(c, true) end end
  end
  function P.readhere1()
    local hs = P.here P.here = {}
    for _, h in ipairs(hs) do
      local b = {}
      local line0 = P.line
      local hl = math.max(line0 - 1, h.line or 0) -- (the line before its body; at least the line of its <<)
      local lastl -- the line the last line of the body ended on
      while true do
        if P.i > #src and not more("here") then
          -- bash warns and takes the text to the end of input
          P.warn = P.warn or {} P.warn[#P.warn + 1] = {line = lastl or hl, m = "here-document at line " .. hl .. " delimited by end-of-file (wanted `" .. tostring(h.delim) .. "')"}
          break end
        local e = find(src, "\n", P.i, true) or #src + 1
        local l = sub(src, P.i, e - 1)
        local t = l
        if h.strip then t = t:gsub("^\t+", "") end
        local joined = 0
        if not h.quoted then
          -- an escaped newline joins lines; the joined line is what is compared with the delimiter (bash)
          while #(match(t, "\\*$")) % 2 == 1 do
            if e >= #src and not more("here") then
              if e == #src then t = sub(t, 1, -2) e = #src + 1 joined = joined + 1 end -- (the last newline escaped)
              break end
            local e2 = find(src, "\n", e + 1, true) or #src + 1
            local nx = sub(src, e + 1, e2 - 1) -- (<<-: a continued line keeps its tabs, as in bash)
            t = sub(t, 1, -2) .. nx e = e2 joined = joined + 1
          end
        end
        if joined > 0 and h.strip then t = t:gsub("^\t+", "") end
        P.line = P.line + joined
        if (P.csdepth or 0) > 0 and joined == 0 and sub(t, 1, #h.delim) == h.delim and sub(t, #h.delim + 1, #h.delim + 1) == ")" then
          P.warn = P.warn or {} P.warn[#P.warn + 1] = {line = P.line, m = "here-document at line " .. hl .. " delimited by end-of-file (wanted `" .. tostring(h.delim) .. "')"}
          P.i = P.i + (#l - #t) + #h.delim break end
        if t == h.delim or h.strip and t == (h.delim:gsub("^\t+", "")) then P.i = e + 1 P.line = P.line + 1 break end
        b[#b + 1] = t .. "\n" lastl = P.line
        P.i = e + 1 P.line = P.line + 1
      end
      local body = concat(b)
      h.raw = body
      if h.quoted then h.parts = {{t = "lit", s = body, q = true}}
      -- (bash expands the body at the line of the command it belongs to: its own lines are not counted)
      else
        -- a body that does not parse fails its command when it is expanded, as bash parses it only then
        local okp, ps = pcall(function() return M.new(body, {line = h.line or line0 - 1, hdfix = true, aliases = opts.aliases, extglob = opts.extglob, extquote = opts.extquote, posix = opts.posix, zsh = opts.zsh}).heredoc() end)
        if not okp and not (type(ps) == "table" and ps.k == "syntax") then error(ps, 0) end
        if okp then h.parts = ps
        else local m = tostring(ps.m)
          if find(m, "matching `}'", 1, true) then m = body .. ": bad substitution"
          elseif find(body, "$((", 1, true) and find(m, "matching `)'", 1, true) then m = "bad substitution: no closing `)' in " .. body
          elseif find(body, "$[", 1, true) and find(m, "`]'", 1, true) then m = "bad substitution: no closing `]' in " .. body
          else m = "command substitution: " .. m end
          h.parts = {{t = "hdbad", m = m}} end
      end
      if not h.quoted and h.parts[1].t ~= "hdbad" then
        -- (bash: $* there is split and joined as unquoted, by IFS's first character)
        -- (how is told as it is expanded: its plain $* and $@ are marked)
        local function star(l) for _, x in ipairs(l) do if x.t == "var" then if (x.n == "*" or x.n == "@") and not x.op and not x.idx and not x.ind then x.hdstar = true end if x.w then star(x.w) end end end end
        star(h.parts) end
    end
  end

  -- tokens -----------------------------------------------------------------------
  local OPS3 = {[";;&"] = true, ["<<-"] = true, ["<<<"] = true, ["&>>"] = true}
  local OPS2 = {["&&"] = true, ["||"] = true, [";;"] = true, [";&"] = true, ["|&"] = true, ["<<"] = true, [">>"] = true,
    ["<&"] = true, [">&"] = true, [">|"] = true, ["<>"] = true, ["&>"] = true}
  local REDIR = {["<"] = true, [">"] = true, ["<<"] = true, [">>"] = true, ["<&"] = true, [">&"] = true, [">|"] = true,
    ["<>"] = true, ["&>"] = true, ["&>>"] = true, ["<<<"] = true, ["<<-"] = true}

  local lex
  local function lex0()
    while true do
      cont()
      local c = ch()
      if c == " " or c == "\t" then P.i = P.i + 1
      elseif c == "#" and not P.zinpat then local e = find(src, "\n", P.i, true) P.i = e or #src + 1
      else break end
    end
    if P.lexd <= 1 then P.ts0 = P.i end
    local line = P.line
    local c = ch()
    if c == "" then if more() then return lex0() end return {t = "eof", line = line} end
    if c == "\n" then
      P.line = P.line + nlc(P.i) P.i = P.i + 1
      if #P.here > 0 then P.readhere() end
      return {t = "nl", line = line}
    end
    if P.cond then
      -- inside [[ ]]: < > compare strings; ( ) group; && || ! combine
      if c == "&" or c == "|" then cont(P.i + 1) end
      local two = sub(src, P.i, P.i + 1)
      if two == "&&" or two == "||" then P.i = P.i + 2 return {t = two, line = line} end
      if (c == "(" and not P.regex) or c == ")" then P.i = P.i + 1 return {t = c, line = line, s0 = P.zsh and c == "(" and P.lexd > 1 and P.i - 1 or nil} end
      -- (<( ) is a word; so is zsh's <-> pattern)
      if (c == "<" or c == ">") and ch(1) ~= "(" and not (P.zsh and c == "<" and match(src, "^<%d*%-%d*>", P.i)) then P.i = P.i + 1 return {t = "word", w = {{t = "lit", s = c}}, v = c, raw = c, line = line, op = true} end
      if c == ";" or c == "&" or (c == "|" and not P.regex) then P.i = P.i + 1 return {t = c, line = line} end
    else
      if c == "<" or c == ">" then cont(P.i + 1) end
      if P.zsh and c == "<" and match(src, "^<%d*%-%d*>", P.i) then goto word end
      if (c == "<" or c == ">") and ch(1) == "(" then
        -- process substitution starts a word
        local a = P.i
        local parts = {}
        P.i = P.i + 2
        local body = sub_list() parts[1] = {t = "psub", dir = c, body = body, s0 = a, s1 = P.i - 1}
        readword(nil, parts)
        parts.raw, parts.a = sub(src, a, P.i - 1), a
        return {t = "word", w = parts, raw = parts.raw, line = line, a = a}
      end
      -- an operator may continue over a backslash-newline; look past one only from an operator character
      -- (elsewhere, e.g. at a quote, the text ahead is not yet known to be outside quotes)
      if match(c, "[;&|()<>]") then cont(P.i + 1) if match(ch(1), "[;&|()<>-]") then cont(P.i + 2) end end
      local three, two = sub(src, P.i, P.i + 2), sub(src, P.i, P.i + 1)
      -- (zsh: >>| and >>! append, >! clobbers, whatever NO_CLOBBER says)
      if P.zsh and (three == ">>|" or three == ">>!") then P.i = P.i + 3 return {t = "redir", op = ">>", line = line} end
      if P.zsh and two == ">!" then P.i = P.i + 2 return {t = "redir", op = ">|", line = line} end
      -- (zsh: ;| ends a case arm and goes on testing the patterns after it, as ;;& does)
      if P.zsh and two == ";|" then P.i = P.i + 2 return {t = ";;&", line = line} end
      if OPS3[three] then P.i = P.i + 3 if REDIR[three] then return {t = "redir", op = three, line = line} end return {t = three, line = line} end
      if (two == "<&" or two == ">&") and ch(2) == "-" and not match(ch(3), "^[%s;&|()<>]?$") then
        P.i = P.i + 3 return {t = "redir", op = two, dash = true, line = line} end
      if OPS2[two] then P.i = P.i + 2 if REDIR[two] then return {t = "redir", op = two, line = line} end return {t = two, line = line} end
      if c == "<" or c == ">" then P.i = P.i + 1 return {t = "redir", op = c, line = line} end
      -- (zsh: &| and &! run in the background, disowned)
      if P.zsh and c == "&" and (ch(1) == "|" or ch(1) == "!") then
        P.i = P.i + 2
        -- (a ; may follow: cmd &|; next)
        local j = P.i while sub(src, j, j) == " " or sub(src, j, j) == "\t" do j = j + 1 end
        if sub(src, j, j) == ";" and sub(src, j + 1, j + 1) ~= ";" then P.i = j + 1 end
        return {t = "&", line = line}
      end
      -- (zsh: a ( knows where it stands also inside $( ), where a glob group is read again from there)
      if match(c, "[;&|()]") then P.i = P.i + 1 return {t = c, line = line, s0 = P.zsh and c == "(" and P.lexd > 1 and P.i - 1 or nil} end
    end
    ::word::
    -- inside ${ list; }: a `}' is a word of its own, also when more follows (`}"' in quotes, `}}' nested)
    -- (a ${ } ends at a } where a command could start; an argument }abc is a word, bash)
    if c == "}" and (P.fsdepth or 0) > 0 and not P.cond and P.cpos then P.i = P.i + 1 return {t = "word", w = {{t = "lit", s = "}"}}, v = "}", raw = "}", line = line, a = P.i - 1} end
    -- (zsh: where a command starts, { opens a group even when a word follows it at once, {echo a}; } likewise
    -- (P.zbr) closes one at the start of a word)
    if P.zsh and P.cpos and not P.zin and not P.cond and not P.casepat and (c == "{" or c == "}" and (P.zbr or 0) > 0) and match(ch(1), "^[^%s;&|<>()]") then
      P.i = P.i + 1 return {t = "word", w = {{t = "lit", s = c}}, v = c, raw = c, line = line, a = P.i - 1}
    end
    -- a word; digits right before < or > are a descriptor; {name} right before them names one
    local a = P.i
    local w = readword(P.regex and "regex" or nil)
    if P.i == a then P.i = P.i + 1 syntax("syntax error near unexpected token `" .. c .. "'", line) end
    local raw = sub(src, a, P.i - 1)
    local nc = ch()
    -- (not the target of >& or <&: 2>&1>file, the 1 is the target; after another operator it is a descriptor, bash)
    if not P.cond and not (P.rtarget == ">&" or P.rtarget == "<&") and (nc == "<" or nc == ">") and ch(1) ~= "(" then
      -- (digits beyond an int are no descriptor: the word stays a word, as in bash)
      if match(raw, "^%d+$") and (#raw < 10 or #raw == 10 and raw <= "2147483647") then
        local ts = P.ts0 local t = lex0() P.ts0 = ts if t.t ~= "redir" then error("internal: redirection expected", 0) end
        t.fd = tonumber(raw) t.fdraw = raw t.line = line return t
      end
      -- {var} or {arr[sub]} (brackets in the subscript paired, bash)
      local fv = match(raw, "^{([%a_][%w_]*)}$")
      if not fv then local a, b = match(raw, "^{([%a_][%w_]*)(%b[])}$") if a and #b > 2 then fv = a .. b end end
      if fv then
        local ts = P.ts0 local t = lex0() P.ts0 = ts if t.t ~= "redir" then error("internal: redirection expected", 0) end
        t.fdvar = fv t.line = line return t
      end
    end
    local t = {t = "word", w = w, raw = raw, line = line, a = a, l1 = P.line}
    w.raw, w.a = raw, a -- the source text, for bash's text of the command (deparse)
    if #w == 1 and w[1].t == "lit" and not w[1].q then t.v = w[1].s end
    -- name=( ... ): a compound value
    if not P.cond and ch() == "(" then
      local asg = assignment(w, raw)
      if asg and #asg.v == 0 then
        local p0 = P.i
        local raws asg.arr, raws = array_value()
        asg.v = nil
        t.asg = asg t.v = nil t.raw = sub(src, a, p0 - 1) .. "(" .. table.concat(raws, " ") .. ")" w.raw = t.raw asg.raw = t.raw t.l1 = P.line
        -- anything glued after the closing paren is an error in bash
        if not match(ch(), "^[ \t\n;&|)<>]?$") and ch() ~= "" then syntax("syntax error near unexpected token `" .. ch() .. "'", P.line) end
      end
    end
    return t
  end

  -- every token knows where its text starts (s0) and ends (e0)
  P.lexd = 0
  function lex()
    P.lexd = P.lexd + 1
    local ok, t = pcall(lex0)
    P.lexd = P.lexd - 1
    if not ok then error(t, 0) end
    if P.lexd == 0 then t.s0 = P.ts0 t.e0 = P.i - 1 end
    -- command position (for name[sub]= words): at the start, after an operator, a reserved word or an assignment;
    -- tracked for the list being read, the one inside $( ) or ${ } too (lexbase: the depth it is read at)
    if P.lexd == (P.lexbase or 0) then
      if t.t == "word" then
        if P.rtarget then P.rtarget = nil
        else local r = t.raw or "" P.zin = t.v == "in" or t.v == "function" P.cpos = (t.v and RESERVED[t.v] and t.v ~= "case") or match(r, "^[%a_][%w_]*%+?=") ~= nil or match(r, "^[%a_][%w_]*%[.*%]%+?=") ~= nil end
      elseif t.t == "redir" then P.rtarget = t.op or true
      else P.cpos = true end
    end
    return t
  end
  -- the source text from position a to the end of the last token taken
  local function textfrom(a)
    local e = tok and (tok.s0 or P.i) - 1 or P.i - 1
    return (string.gsub(sub(src, a, e), "[ \t\n;]+$", ""))
  end
  P.textfrom = textfrom
  local function peek() if not tok then tok = lex() end return tok end
  -- aliases (opts.aliases() -> table, when expand_aliases is on): the alias text replaces the word in the source and is
  -- read again; an alias is not expanded inside its own text; one ending in a blank makes the next word a candidate too
  local active, anext = {}, {}
  local function left(i) return #src - i + 1 - (P.app or 0) end -- the text after i, as it was before later lines came
  local function expand(t)
    local A = opts.aliases and opts.aliases()
    if not A or t.t ~= "word" or not t.v or t.asg or not t.a then return false end
    local al = A[t.v] if not al then return false end
    for n, tail in pairs(active) do if left(P.i) < tail then active[n] = nil end end
    if active[t.v] then return false end
    local rest = sub(src, P.i) active[t.v] = left(P.i)
    -- (the alias's last token ends with its text: alias p='echo 2' then p>&2 is no 2>&2)
    local sep = (match(rest, "^[<>]") and not match(al, "[ \t\n]$") and al ~= "") and " " or ""
    src = sub(src, 1, t.a - 1) .. al .. sep .. rest P.src = src P.i = t.a tok = nil
    if match(al, "[ \t]$") then anext[#anext + 1] = left(t.a + #al) end
    if find(al, "\n", 1, true) then local e = left(t.a + #al) P.alo = P.alo and math.min(P.alo, e) or e end
    return true
  end
  local function nextt() local t = peek() tok = nil return t end
  -- a word after an alias that ends in a blank, where the grammar wants a name or a keyword: it is expanded too
  -- is t the word after an alias that ended in a blank? (the positions it answers are taken)
  local function takenext(t)
    if not t.a or #anext == 0 then return false end
    local l, hit, k = left(t.a), false, {}
    for _, x in ipairs(anext) do if l <= x then hit = true else k[#k + 1] = x end end
    anext = k return hit
  end
  P.clearnext = function() anext = {} end
  local function aliascand()
    local chain -- what an alias expanded to: its first word is looked at again
    while true do local t = peek()
      if not (t.t == "word" and t.a and ((chain and t.a >= chain) or takenext(t))) then return end
      if not expand(t) then return end chain = t.a end
  end
  local function skipnl() while peek().t == "nl" do tok = nil end end
  local function kw(k) local t = peek() return t.t == "word" and t.v == k end
  local function expect(k)
    if not kw(k) then
      if peek().t == "eof" then eofsyntax() end
      err()
    end
    tok = nil
  end
  P.peek, P.nextt = peek, nextt

  -- redirections -------------------------------------------------------------------
  -- quote removal alone (a here-document's delimiter word)
  local function unquote(s)
    local o, i, dq = {}, 1, false
    while i <= #s do
      local c = sub(s, i, i)
      if c == "$" and not dq and sub(s, i + 1, i + 1) == "'" then
        local j = i + 2 while j <= #s and sub(s, j, j) ~= "'" do if sub(s, j, j) == "\\" then j = j + 1 end j = j + 1 end
        o[#o + 1] = match(concat({M.ansidecode(sub(s, i + 2, j - 1), true)}), "^[^%z]*") i = j
      elseif c == "$" and not dq and sub(s, i + 1, i + 1) == '"' then
      elseif c == '"' then dq = not dq
      elseif c == "'" and not dq then local e = find(s, "'", i + 1, true) or #s + 1 o[#o + 1] = sub(s, i + 1, e - 1) i = e
      elseif c == "\\" and (not dq or find("$`\"\\\n", sub(s, i + 1, i + 1), 1, true)) and i < #s then o[#o + 1] = sub(s, i + 1, i + 1) i = i + 1
      else o[#o + 1] = c end
      i = i + 1
    end
    return concat(o)
  end
  local function lits(w) local o = {} for i, p in ipairs(w) do if p.t ~= "lit" then return nil end o[i] = p.s end return concat(o) end
  local function redir()
    local r = nextt()
    if r.dash then return {fd = r.fd, fdvar = r.fdvar, op = r.op, w = {{t = "lit", s = "-"}}, raw = "-", line = r.line} end
    local t = nextt()
    if t.t == "eof" then tok = {t = "nl", line = r.line} err() end -- the end of the text ends the line (eval 'echo >')
    if t.t ~= "word" then tok = t err() end
    -- (a name=( ) list is no target: : >a=(1), bash)
    if t.asg then syntax("syntax error near unexpected token `('", t.line) end
    -- (the target, a word read, ends what an alias ending in a blank opened unless it is quoted: bash)
    if t.a and not find(t.raw or "", "[\"'\\]") then takenext(t) end
    local x = {fd = r.fd, fdvar = r.fdvar, op = r.op, w = t.w, raw = t.raw, line = r.line}
    if r.op == "<<" or r.op == "<<-" then
      x.op = "<<" x.strip = r.op == "<<-"
      local q = false
      for _, p in ipairs(t.w) do if p.q then q = true end end
      x.delim = lits(t.w) or (q and unquote(t.raw)) or t.raw
      x.quoted = q
      P.here[#P.here + 1] = x
    end
    return x
  end
  local function redirs()
    local l
    do local t = peek() while t.t == "word" and expand(t) do t = peek() end end
    -- (rline: the line they start on, where the command ends: bash expands them with LINENO there)
    while peek().t == "redir" do if not l then l = {rline = peek().line} end l[#l + 1] = redir() end
    return l
  end

  -- [[ expression ]] ---------------------------------------------------------------
  -- port of peg.rs extended_test_expression: || over && over ! over ( ) / binary / unary / word
  local UNARY = {}
  for o in ("-a -b -c -d -e -f -g -h -k -p -r -s -t -u -w -x -G -L -N -O -S -z -n -o -v -R"):gmatch("%S+") do UNARY[o] = true end
  local BINARY = {}
  for o in ("== = != < > -eq -ne -lt -le -gt -ge -ef -nt -ot =~"):gmatch("%S+") do BINARY[o] = true end
  -- an error inside [[ ]]: what bash says about it, then where
  -- (2>: told by its descriptor, bash)
  local function tokname(n) local x = n.v or n.raw or n.fdraw or n.op or n.t if x == "nl" then x = "newline" end return x end
  local function cerr(pre, n, near)
    if n.t == "eof" then eofsyntax() end
    error({k = "syntax", pre = pre, m = "syntax error near `" .. (near or tokname(n)) .. "'", line = n.line or P.line}, 0)
  end
  P.cerr = cerr
  local function cond_parse()
    -- (condll: the line of the last token before newlines, where bash says it met the end)
    local function cskip() if peek().t == "nl" then P.condll = peek().line end while peek().t == "nl" do tok = nil end end
    local orx
    local function cword()
      local t = peek()
      if t.t ~= "word" then err() end
      tok = nil return t
    end
    local function primary()
      cskip()
      local t = peek()
      if t.t == "word" and t.v == "!" and not t.op then tok = nil return {t = "not", e = primary()} end
      if t.t == "(" then
        tok = nil
        local e = orx()
        cskip()
        if peek().t ~= ")" then cerr("unexpected token `" .. tokname(peek()) .. "', expected `)'", peek()) end
        tok = nil
        e.paren = (e.paren or 0) + 1
        return e
      end
      if t.t == "eof" then eofsyntax("unexpected token `EOF' in conditional command", t.line or P.line) end
      if t.t ~= "word" then err() end
      if t.v == "]]" then error({k = "syntax", m = "syntax error near `]]'", line = t.line or P.line}, 0) end
      -- (zsh: the completion system's conditions, -prefix [n] str, -suffix, -after, -between: parsed, so that the
      -- file loads; refused when one is tested, as compinit is)
      if P.zsh and t.v and (t.v == "-prefix" or t.v == "-suffix" or t.v == "-after" or t.v == "-between") then
        tok = nil local ws = {}
        while #ws < 2 and peek().t == "word" and peek().v ~= "]]" do ws[#ws + 1] = peek().w tok = nil end
        return {t = "zcomp", op = t.v, ws = ws}
      end
      -- unary operator: the next word is its operand, whatever it is (-n ==); an operator, or ]], is an error (bash 5.3)
      if t.v and UNARY[t.v] then
        tok = nil
        local n = peek()
        if n.t == "word" and n.v ~= "]]" and n.v ~= "<" and n.v ~= ">" then
          tok = nil
          return {t = "un", op = t.v, w = n.w}
        end
        local x = n.v or n.raw or n.op or n.t
        if x == "nl" then x = "newline" end
        local near = x == "newline" and t.v or x
        if x == "&&" or x == "||" then near = sub(x, 1, 1)
        elseif x == "]]" then local c = match(src, "^[ \t]*(.)", P.i) if c and c ~= "\n" then near = c end end
        error({k = "syntax", pre = "unexpected argument `" .. x .. "' to conditional unary operator", m = "syntax error near `" .. near .. "'", line = n.line or P.line}, 0)
      end
      tok = nil
      local l = t
      local o = peek()
      if o.t == "word" and o.v and BINARY[o.v] and o.v ~= "]]" then
        tok = nil
        local rhs
        if o.v == "=~" then
          P.regex = true
          local r = peek()
          P.regex = false
          if r.t ~= "word" and r.t ~= "nl" then cerr("syntax error in conditional expression: unexpected token `" .. tokname(r) .. "'", r) end
          if r.t ~= "word" or r.v == "]]" then cerr("unexpected argument `" .. (r.t == "nl" and "newline" or tokname(r)) .. "' to conditional binary operator", r, r.t == "nl" and o.v) end
          tok = nil rhs = r.w
        else
          local r = peek()
          -- (zsh: a pattern may start with a group, [[ $x == (a|b)* ]])
          if P.zsh and r.t == "(" and r.s0 then tok = nil P.i = r.s0 P.zword = true local w = readword() P.zword = nil r = {t = "word", w = w} end
          if r.t ~= "word" or r.v == "]]" or r.op then cerr("unexpected argument `" .. tokname(r) .. "' to conditional binary operator", r, r.t == "nl" and o.v) end
          tok = nil rhs = r.w
        end
        return {t = "bin", op = o.v, l = l.w, r = rhs}
      end
      if not (o.t == "&&" or o.t == "||" or o.t == ")" or o.t == "word" and o.v == "]]") then
        local x = (o.t == "nl" or o.t == "eof") and "newline" or tokname(o)
        error({k = "syntax", pre = "unexpected token `" .. x .. "', conditional binary operator expected",
          m = "syntax error near `" .. (x == "newline" and tokname(l) or x) .. "'", line = l.line or P.line}, 0)
      end
      return {t = "word", w = l.w}
    end
    local function andx()
      local l = primary()
      if peek().t == "nl" then P.condll = peek().line end
      while true do
        cskip()
        if peek().t ~= "&&" then return l end
        tok = nil
        cskip()
        l = {t = "and", l = l, r = primary()}
      end
    end
    function orx()
      local l = andx()
      while true do
        cskip()
        if peek().t ~= "||" then return l end
        tok = nil
        cskip()
        l = {t = "or", l = l, r = andx()}
      end
    end
    return orx()
  end

  -- commands -----------------------------------------------------------------------
  local function group(stop)
    -- (zsh: inside { }, a } word ends the command before it, { print a })
    local zb = P.zsh and stop and stop["}"]
    -- (zsh: a semicolon may follow the keyword before the body, then; do; else;)
    if P.zsh then while peek().t == ";" or peek().t == "nl" do tok = nil end end
    if zb then P.zbr = (P.zbr or 0) + 1 end
    local ok, l = pcall(list, stop)
    if zb then P.zbr = P.zbr - 1 end
    if not ok then error(l, 0) end
    -- (zsh: a body may be empty, f() { }, or hold only comments)
    if #l == 0 and not P.zsh then err() end
    return l
  end

  -- (( expression )) as a command; P.i just after the first "(" token. nil if it is a nested subshell
  local function try_arith_cmd()
    if ch() ~= "(" then return nil end
    local s, l = P.i, P.line
    P.i = P.i + 1
    local a = arith_text("))")
    if a then return a end
    P.i, P.line = s, l
    return nil
  end

  local function words_until_list_end()
    local ws, raw = {}, {}
    -- (each word after an alias ending in a blank is a candidate as well, bash)
    while (aliascand() or true) and (peek().t == "word" or P.zsh and peek().t == "(" and peek().s0) do local t = nextt()
      -- (zsh: a word may start with a glob group, for f in (#i)*.txt (a|b)*)
      if t.t == "(" then local s0 = t.s0 P.i = s0 P.zword = true local w = readword() P.zword = nil if P.i == s0 then tok = t err() end t = {t = "word", w = w, raw = sub(src, s0, P.i - 1)} end
      if t.asg then syntax("syntax error near unexpected token `('", t.line) end -- name=( ) is no word here
      ws[#ws + 1] = t.w raw[#raw + 1] = t.raw end
    return ws, table.concat(raw, " ")
  end

  local compound0
  -- constructs still open, innermost last: an unexpected end names it
  local OPENS = {["[["] = true, ["{"] = true, ["if"] = true, ["while"] = true, ["until"] = true, ["for"] = true, ["case"] = true, ["select"] = true}
  P.open = {}
  function compound()
    local t = peek()
    local a = t.s0
    local k = t.t == "(" and "(" or (t.t == "word" and OPENS[t.v] and t.v)
    local d = #P.open
    if k then P.open[d + 1] = {k, t.line} end
    local n = compound0()
    P.open[d + 1] = nil
    if n and a and not n.text and n.t == "arith" then n.text = textfrom(a) end
    if n and not n.text and (n.t == "subshell" or n.t == "cond") then n.text = D.cmd(n) end
    return n
  end
  function compound0()
    local t = peek()
    local line = t.line
    if t.t == "(" then
      tok = nil
      local s0 = P.i
      -- (zsh: () { body } args, an anonymous function called at once)
      if P.zsh and match(src, "^[ \t]*%)", P.i) then P.i = find(src, ")", P.i, true) + 1 return P.zanon(line) end
      local a = try_arith_cmd()
      if a then local raw = match(sub(src, s0 + 1, P.i - 3), "^%s*(.-)%s*$") return {t = "arith", e = a, raw = raw, src = sub(src, s0 + 1, P.i - 3), line = P.line, rd = redirs()} end -- (bash: at the line it ends on)
      local l = group({[")"] = true})
      if peek().t ~= ")" then err() end
      local eline = peek().line -- where it ends: the line bash reports a command killed in it at
      tok = nil
      return {t = "subshell", body = l, rd = redirs(), line = line, eline = eline}
    end
    if t.t ~= "word" then return nil end
    local k = t.v
    if k == "{" then
      tok = nil
      local l = group({["}"] = true})
      expect("}")
      -- (zsh: { list } always { list })
      if P.zsh and kw("always") then tok = nil
        if not kw("{") then err() end
        tok = nil
        local l2 = group({["}"] = true})
        expect("}")
        return {t = "always", body = l, fin = l2, rd = redirs(), line = line}
      end
      return {t = "group", body = l, rd = redirs(), line = line}
    end
    if k == "[[" then
      tok = nil
      P.cond = true P.condll = nil
      local ok, e = pcall(cond_parse)
      if not ok then P.cond = false error(e, 0) end
      -- the closing ]]
      local ll = P.condll or peek().line
      while peek().t == "nl" do tok = nil end
      local endl = peek().line
      if not kw("]]") then P.cond = false local n = peek()
        if n.t == "eof" then eofsyntax("unexpected EOF while looking for `]]'", ll) end
        if n.t == "nl" then err() end
        P.cerr("syntax error in conditional expression: unexpected token `" .. tokname(n) .. "'", n) end
      P.cond = false
      tok = nil
      -- (bash: at the line it ends on, as (( )))
      -- (its DEBUG and ERR traps see the line it starts on: sline)
      return {t = "cond", e = e, line = endl or line, sline = line, rd = redirs()}
    end
    if k == "if" then
      tok = nil
      local n = {t = "if", arms = {}, line = line}
      -- (zsh: the short forms, if cond { list } elif cond { list } else { list } and if cond command, no fi)
      local cstop = P.zsh and {["then"] = true, [0] = true} or {["then"] = true}
      local short = false
      local function body(a)
        if P.zsh and kw("{") then tok = nil a.b = group({["}"] = true}) expect("}") short = true
        elseif P.zsh and not kw("then") and peek().t == "word" then a.b = {command()} short = true
        else expect("then") a.b = group({["else"] = true, ["elif"] = true, fi = true}) short = false end
      end
      n.arms[1] = {c = group(cstop)}
      body(n.arms[1])
      while kw("elif") do
        tok = nil
        local a = {c = group(cstop)}
        body(a)
        n.arms[#n.arms + 1] = a
      end
      if kw("else") then tok = nil
        if short and kw("{") then tok = nil n.els = group({["}"] = true}) expect("}")
        else n.els = group({fi = true}) short = false end
      end
      if not short then expect("fi") end
      n.rd = redirs()
      return n
    end
    -- (zsh: repeat N do list done, repeat N { list }, repeat N command)
    -- (zsh: foreach name (words) ... end, the csh form: refused, with the form to write instead)
    if P.zsh and k == "foreach" then syntax("foreach ... end is not supported in zsh script mode: write for x in words; do ...; done", line) end
    if P.zsh and k == "repeat" then
      tok = nil
      local w = nextt() if w.t ~= "word" then tok = w err() end
      if peek().t == ";" then tok = nil end
      skipnl()
      local b
      if kw("do") then tok = nil b = group({done = true}) expect("done")
      elseif kw("{") then tok = nil b = group({["}"] = true}) expect("}")
      else b = {command()} end
      return {t = "repeat", w = w.w, b = b, rd = redirs(), line = line}
    end
    if k == "while" or k == "until" then
      tok = nil
      local c = group(P.zsh and {["do"] = true, [0] = true} or {["do"] = true})
      local b
      -- (zsh: while cond { list })
      if P.zsh and kw("{") then tok = nil b = group({["}"] = true}) expect("}")
      else
      expect("do")
      b = group({done = true})
      expect("done")
      end
      return {t = "while", neg = k == "until", c = c, b = b, rd = redirs(), line = line}
    end
    if k == "for" or k == "select" then
      tok = nil
      -- for (( init; cond; step ))
      if k == "for" and peek().t == "(" and ch() == "(" then
        tok = nil
        P.i = P.i + 1
        local s0 = P.i
        local a = arith_text("))")
        if not a then err() end
        -- (the raw text of each part, split at ; outside quotes)
        -- (and outside $( ), ${ }: their own ; stay theirs)
        local raws = {} do local t, cur0, q0, dp = sub(src, s0, P.i - 3), {}, nil, 0
          for c in t:gmatch(".") do
            if q0 then cur0[#cur0 + 1] = c if c == q0 then q0 = nil end
            elseif c == '"' or c == "'" then q0 = c cur0[#cur0 + 1] = c
            elseif c == "(" or c == "{" then dp = dp + 1 cur0[#cur0 + 1] = c
            elseif c == ")" or c == "}" then dp = dp - 1 cur0[#cur0 + 1] = c
            elseif c == ";" and dp <= 0 then raws[#raws + 1] = concat(cur0) cur0 = {}
            else cur0[#cur0 + 1] = c end end
          raws[#raws + 1] = concat(cur0) end
        -- split the pieces at top-level ';'
        local segs, cur = {}, {}
        for _, p in ipairs(a) do
          -- (a quoted ; is no separator: $'\x3b', ';')
          if p.t == "lit" and not p.dqt and not p.ansi and not match(p.s, "^\1.*\1$") then
            local s = p.s local st = 1
            while true do
              local j = find(s, ";", st, true)
              if not j then if st <= #s then cur[#cur + 1] = {t = "lit", s = sub(s, st), q = true} end break end
              if j > st then cur[#cur + 1] = {t = "lit", s = sub(s, st, j - 1), q = true} end
              segs[#segs + 1] = cur cur = {} st = j + 1
            end
          else cur[#cur + 1] = p end
        end
        segs[#segs + 1] = cur
        -- (bash: more than three parts is a ; unexpected, fewer no expression; the header is quoted, not the line)
        if #segs ~= 3 then error({k = "syntax", m = #segs > 3 and "syntax error: `;' unexpected" or "syntax error: arithmetic expression required",
          line = line, qline = "syntax error: `((" .. sub(src, s0, P.i - 3) .. "))'"}, 0) end
        skipnl()
        if peek().t == ";" then tok = nil end
        skipnl()
        local b
        if kw("{") then tok = nil b = group({["}"] = true}) expect("}")
        else expect("do") b = group({done = true}) expect("done") end
        return {t = "arithfor", init = segs[1], cond = segs[2], step = segs[3], raws = raws, b = b, rd = redirs(), line = line}
      end
      aliascand() -- (alias a='for ': the name is a candidate too)
      local n = nextt()
      if n.t ~= "word" then tok = n err() end -- (no name: the token is unexpected)
      if n.asg then syntax("syntax error near unexpected token `('", n.line) end
      -- (a word that is no name: refused when the loop runs; zsh takes a number, a positional parameter)
      local bad = not match(n.v or "", "^[%a_][%w_]*$") and not (P.zsh and match(n.v or "", "^%d+$")) and n.raw or nil
      local ws, wraw
      aliascand()
      -- (zsh: for k v in ..., and for x (words) body)
      local ns
      if P.zsh and k == "for" then
        while peek().t == "word" and (match(peek().v or "", "^[%a_][%w_]*$") or match(peek().v or "", "^%d+$")) and not kw("in") and not kw("do") do
          ns = ns or {} ns[#ns + 1] = peek().v tok = nil
        end
        if peek().t == "(" then
          tok = nil ws = {} wraw = {}
          while true do
            skipnl()
            local t = peek()
            if t.t == ")" then tok = nil break end
            if t.t ~= "word" then err() end
            ws[#ws + 1] = t.w wraw[#wraw + 1] = t.raw tok = nil
          end
          local b
          skipnl()
          if peek().t == ";" then tok = nil skipnl() end
          if kw("{") then tok = nil b = group({["}"] = true}) expect("}")
          elseif kw("do") then tok = nil b = group({done = true}) expect("done")
          else b = {{t = "group", body = {command()}, line = line}} end
          return {t = k, n = n.v, ns = ns, bad = bad, ws = ws, wraw = wraw, b = b, rd = redirs(), line = line}
        end
      end
      local sepd = peek().t == "nl"
      skipnl()
      if kw("in") then
        tok = nil
        aliascand() -- (in from an alias ending in a blank: the first word may be one too)
        ws, wraw = words_until_list_end()
        if peek().t == ";" then tok = nil elseif peek().t ~= "nl" then err() end
        sepd = true
      elseif peek().t == ";" then if sepd then err() end tok = nil sepd = true end -- (for x, a newline, then ; is refused, bash)
      if peek().t == "nl" then sepd = true end
      skipnl()
      local b
      if kw("{") and not sepd then err() end
      if kw("{") then tok = nil b = group({["}"] = true}) expect("}")
      -- (zsh: a single command as the body, for x in a b; print $x)
      elseif P.zsh and k == "for" and not kw("do") and peek().t == "word" then b = {{t = "group", body = {command()}, line = line}}
      else expect("do") b = group({done = true}) expect("done") end
      return {t = k, n = n.v, ns = ns, bad = bad, ws = ws, wraw = wraw, b = b, rd = redirs(), line = line}
    end
    if k == "case" then
      tok = nil
      aliascand()
      local w = nextt()
      -- (zsh: a word in parentheses, case ($x) in, is that text, the parentheses too)
      if P.zsh and w.t == "(" and w.s0 then P.i = w.s0 P.zword = true w = {t = "word", w = readword()} P.zword = nil end
      if w.t ~= "word" then tok = w err() end
      if w.asg then syntax("syntax error near unexpected token `('", w.line) end
      -- (zsh: semicolons may stand before in and after it, case x; in; ...)
      local function zskip() if P.zsh then while peek().t == ";" or peek().t == "nl" do tok = nil end else skipnl() end end
      zskip()
      expect("in")
      -- (a pattern is no command word: name[ there needs no closing ], bash; casepat says so to readword)
      local cp0 = P.casepat P.casepat = true
      zskip()
      local n = {t = "case", w = w.w, wraw = w.raw, arms = {}, line = line}
      while not kw("esac") do
        local zfirst
        if peek().t == "(" then
          local t = peek()
          -- (zsh: (a|b)*) starts with a glob group, not the optional opener: more pattern follows its closing paren)
          if P.zsh and t.s0 then
            local d, j = 0, t.s0
            while j <= #src do
              local c = sub(src, j, j)
              if c == "\\" then j = j + 1 elseif c == "(" then d = d + 1 elseif c == ")" then d = d - 1 if d == 0 then break end elseif c == "\n" then break end
              j = j + 1
            end
            -- ((a|b)) and (a|b)): the group is the pattern, the paren after it ends it)
            local nx = sub(src, j + 1, j + 1)
            if d == 0 and (nx == ")" or not match(nx, "^[%s|]?$")) then
              tok = nil P.i = t.s0 P.zword = true zfirst = {t = "word", w = readword()} P.zword = nil
            end
          end
          if not zfirst then tok = nil end
        end
        local ps = {}
        -- (zsh: in a pattern a # is no comment, (#* | x))
        P.zinpat = P.zsh
        -- (zsh: a pattern that is a group, ((a|b)), and an empty alternative, |a)
        local function zpat()
          if not P.zsh then return nil end
          local t = peek()
          if t.t == "(" and t.s0 then tok = nil P.i = t.s0 P.zword = true local w = readword() P.zword = nil return {t = "word", w = w} end
          if t.t == "|" or t.t == ")" and #ps > 0 then return {t = "word", w = {{t = "lit", s = "", q = true}}} end
        end
        while true do
          local p = zfirst or zpat() or nextt() zfirst = nil
          if p.t ~= "word" then tok = p err() end
          if p.asg then syntax("syntax error near unexpected token `('", p.line) end
          ps[#ps + 1] = p.w
          -- (zsh: words of a pattern apart by blanks are one pattern, a space between them, (x *))
          while P.zsh and peek().t == "word" do
            local w2 = nextt().w
            local jw = {} for _, x in ipairs(p.w) do jw[#jw + 1] = x end
            jw[#jw + 1] = {t = "lit", s = " ", q = true}
            for _, x in ipairs(w2) do jw[#jw + 1] = x end
            p = {t = "word", w = jw} ps[#ps] = jw
          end
          if peek().t == "|" then tok = nil else break end
        end
        if peek().t ~= ")" then err() end
        P.zinpat = nil
        P.casepat = cp0 tok = nil
        local b = list({[";;"] = true, [";&"] = true, [";;&"] = true, esac = true})
        local a = {ps = ps, b = b, term = ";;"}
        n.arms[#n.arms + 1] = a
        local tt = peek().t
        if tt == ";;" or tt == ";&" or tt == ";;&" then tok = nil a.term = tt P.casepat = true skipnl() else break end
      end
      P.casepat = cp0
      expect("esac")
      n.rd = redirs()
      return n
    end
    return nil
  end

  local function funcbody(name, line)
    skipnl()
    -- (the body's first word is where a command starts: an alias there is expanded, alias begin='{')
    while peek().t == "word" and expand(peek()) do skipnl() end
    local a, bl = peek().s0, peek().line
    local b
    -- (zsh: {} is an empty body)
    if P.zsh and peek().t == "word" and peek().v == "{}" then tok = nil b = {t = "group", body = {}, line = bl}
    else b = compound() end
    -- (zsh: a simple command as the body, f() print x)
    if not b and P.zsh then local c = command() b = {t = "group", body = {c}, line = bl} end
    if not b then err() end
    local f = {t = "func", n = name, b = b, line = line, bline = bl, eline = peek().line or P.line} -- (eline: where it ends, as bash reports errors defining it)
    -- its text as declare -f shows it and as export -f puts it in the environment; with here-documents still to be
    -- read on this line, once their bodies are in
    if #P.here > 0 then P.fnq = P.fnq or {} P.fnq[#P.fnq + 1] = f else f.src, f.esrc = D.fbody(f), D.fbody(f, true) end
    return f
  end

  -- zsh's anonymous function: its body, then the words it is called with
  function P.zanon(line)
    local f = funcbody("(anon)", line)
    local ws, rd = {}, nil
    while true do local t = peek()
      if t.t == "word" then tok = nil ws[#ws + 1] = t.w
      -- (a glob group as an argument, () { } (a|b)*)
      elseif t.t == "(" and t.s0 and #ws > 0 or t.t == "(" and t.s0 and not match(src, "^%(%s*%)", t.s0) then tok = nil P.i = t.s0 P.zword = true local zw = readword() P.zword = nil if P.i == t.s0 then tok = t err() end ws[#ws + 1] = zw
      elseif t.t == "redir" then rd = rd or {} rd[#rd + 1] = redir()
      else break end end
    return {t = "anon", f = f, ws = ws, rd = rd, line = line}
  end
  local function simple()
    local t = peek()
    local n = {t = "simple", as = {}, ws = {}, line = t.line}
    local a0 = t.s0
    -- (a command's line is where its first word ends: v="a<newline>b" f is called from the second line, bash)
    if t.t == "word" and t.l1 then n.line = t.l1 end
    local chain -- where an argument's alias text starts: its first word is a candidate as well
    while true do
      t = peek()
      if t.t == "redir" then
        if #n.ws == 0 and #n.as > 0 then n.noal = true end
        n.rd = n.rd or {}
        n.rd[#n.rd + 1] = redir()
      elseif t.t == "word" and P.zsh and (P.zbr or 0) > 0 and (#n.ws > 0 or #n.as > 0 or n.rd) and t.v == "}" then break
      elseif t.t == "word" then
        local asg = #n.ws == 0 and (t.asg or assignment(t.w, t.raw))
        if not asg and ((#n.ws == 0 and (#n.as > 0 or n.rd) and not n.noal) or (#n.ws > 0 and ((chain and t.a >= chain) or (not find(t.raw or "", "[\"'\\]") and takenext(t))))) then
          if expand(t) then if #n.ws > 0 then chain = t.a end goto again end
        end
        chain = nil
        if asg then
          tok = nil
          asg.raw = asg.raw or t.raw
          if not t.asg then asg.w = t.w end -- (the word as written: deparse lays out its $( ) again)
          n.as[#n.as + 1] = asg
        else
          tok = nil
          n.ws[#n.ws + 1] = t.w
          -- a word after the command name may be a compound assignment of a declaration builtin
          if t.asg then -- only declaration builtins take name=( ) as an argument (bash decides when parsing)
            local c = n.ws[1] and #n.ws[1] == 1 and n.ws[1][1].t == "lit" and not n.ws[1][1].q and n.ws[1][1].s
            if not (c == "declare" or c == "typeset" or c == "local" or c == "export" or c == "readonly" or c == "eval" or c == "alias") then
              syntax("syntax error near unexpected token `('", t.line) end
            n.wasg = n.wasg or {} n.wasg[#n.ws] = t.asg
          elseif #n.ws > 1 then local ka = assignment(t.w) if ka and not ka.idx then ka.raw = t.raw n.kw = n.kw or {} n.kw[#n.ws] = ka end end
          -- (zsh: a b c () body defines each name, MULTI_FUNC_DEF)
          if P.zsh and #n.ws > 1 and #n.as == 0 and not n.rd and peek().t == "(" and peek().s0 and match(src, "^%(%s*%)", peek().s0) then
            local names = {}
            for _, w in ipairs(n.ws) do if not (#w == 1 and w[1].t == "lit" and not w[1].q) then names = nil break end names[#names + 1] = w[1].s end
            if names then
              tok = nil tok = nil
              if peek().t ~= ")" then err() end
              tok = nil
              local f = funcbody(names[1], t.line)
              local body = {f}
              for k = 2, #names do local g = {} for x, y in pairs(f) do g[x] = y end g.n = names[k] body[#body + 1] = g end
              return {t = "group", body = body, line = t.line}
            end
          end
          if #n.ws == 1 and #n.as == 0 and not n.rd and peek().t == "(" then
            -- name ( ) compound-command
            tok = nil
            if peek().t ~= ")" then err() end
            tok = nil
            local fname = t.raw
            -- (zsh: ${n}() { }, as function ${n} { }: the name is what the word expands to)
            if P.zsh and not t.v and find(fname, "$", 1, true) then local f = funcbody(fname, t.line) f.zdyn = t.w return f end
            if match(fname, "[$`\"'=\\]") and not t.v then local f = funcbody(fname, t.line) f.badname = true return f end
            return funcbody(t.v or fname, t.line)
          end
        end
      -- (zsh: an argument may start with a glob group, (a|b).txt)
      elseif t.t == "(" and #n.ws > 0 and P.zsh and t.s0 then tok = nil P.i = t.s0 P.zword = true local zw = readword() P.zword = nil if P.i == t.s0 then tok = t err() end n.ws[#n.ws + 1] = zw
      elseif t.t == "(" and #n.ws > 0 then err()
      else break end
      ::again::
    end
    if #n.ws == 0 and #n.as == 0 and not n.rd then err() end
    anext = {} -- (an alias that ended the command leaves nothing for the next one)
    n.text = D.cmd(n)
    -- (its here-documents' bodies: read already when the lookahead took the newline, else queued until they are)
    if n.rd then for _, r in ipairs(n.rd) do if r.op == "<<" then
      if #P.here > 0 then P.txq = P.txq or {} P.txq[#P.txq + 1] = n else n.text = D.cmd(n, true) end break end end end
    return n
  end

  function command()
    local t = peek()
    local ex
    -- (reserved words too: bash expands before it recognises them; posix mode recognises them first)
    while t.t == "word" and not (opts.posix and opts.posix() and t.v and CMDRES[t.v]) and expand(t) do ex = true t = peek() end
    if ex and t.t == "nl" then skipnl() return command() end
    if t.t == "word" and not t.asg then
      local k = t.v
      if k == "function" then
        tok = nil
        local nm = nextt()
        if P.zsh and nm.t == "word" and nm.v == "{" then tok = nm return P.zanon(t.line) end
        -- (zsh: function () { body } args, an anonymous function as () { } is)
        if P.zsh and nm.t == "(" and match(src, "^[ \t]*%)", P.i) then P.i = find(src, ")", P.i, true) + 1 return P.zanon(t.line) end
        if nm.t ~= "word" then tok = nm err() end
        if peek().t == "(" then local t1, i1, l1 = tok, P.i, P.line tok = nil
          if peek().t ~= ")" then tok, P.i, P.line = t1, i1, l1 else tok = nil nm.parens = true end end
        -- (zsh: function ${=names} { }: the names are the words the expansion gives, when it runs)
        if P.zsh and not nm.v and find(nm.raw, "$", 1, true) then local f = funcbody(nm.raw, nm.line) f.zdyn = nm.w return f end
        if not nm.v and match(nm.raw, "[$`\"'=\\]") then local f = funcbody(nm.raw, nm.line) f.badname = true return f end
        -- (zsh: function a b c { ... } defines each name)
        local more
        while P.zsh and not nm.parens and peek().t == "word" and peek().v and sub(peek().v, 1, 1) ~= "{" and not RESERVED[peek().v] do more = more or {} more[#more + 1] = peek().v tok = nil end
        if more then
          if peek().t == "(" then local t1, i1, l1 = tok, P.i, P.line tok = nil
            if peek().t ~= ")" then tok, P.i, P.line = t1, i1, l1 else tok = nil end end
          local f = funcbody(nm.v or nm.raw, nm.line)
          local body = {f}
          for _, m in ipairs(more) do local g = {} for k, v in pairs(f) do g[k] = v end g.n = m body[#body + 1] = g end
          return {t = "group", body = body, line = nm.line}
        end
        return funcbody(nm.v or nm.raw, nm.line)
      end
      if k == "coproc" then
        tok = nil
        local nx = peek()
        local name = "COPROC"
        -- (bash: any word before a compound command names it; one that is no name is refused when it runs. A word
        -- with quotes or expansions is not taken as a name here)
        if nx.t == "word" and not (nx.v and RESERVED[nx.v]) and nx.a then
          -- coproc NAME compound | coproc simple-command
          local save_i, save_line = P.i, P.line
          tok = nil
          local after = peek()
          if after.t == "word" and (after.v == "{" or after.v == "while" or after.v == "until" or after.v == "if" or after.v == "for" or after.v == "select" or after.v == "case" or after.v == "[[") or after.t == "(" then
            name = nx.v or nx.raw
            local b = compound() return {t = "coproc", n = name, nw = not nx.v and nx.w or nil, b = b, line = t.line, text = "coproc " .. name .. " " .. D.cmd(b)}
          end
          -- not followed by a compound command: a simple command starting with that word
          tok = nil P.i, P.line = nx.a, nx.line
          local b = simple() return {t = "coproc", n = name, b = b, line = t.line, text = "coproc " .. D.cmd(b)}
        end
        local cb = compound() local b = cb or simple()
        return {t = "coproc", n = name, b = b, line = t.line, text = "coproc " .. (cb and name .. " " or "") .. D.cmd(b)} -- bash's job text
      end
      if k and RESERVED[k] and k ~= "{" and k ~= "[[" and k ~= "if" and k ~= "while" and k ~= "until" and k ~= "for" and k ~= "select" and k ~= "case" then
        err()
      end
    end
    local c = compound()
    if c then return c end
    if t.t ~= "word" and t.t ~= "redir" then err() end
    return simple()
  end

  function pipeline()
    local line = peek().line
    local neg, time, bang = false, nil, false
    while true do
      -- (a command word's alias first: one for ! or time is that word, after ; too)
      -- (an alias whose text starts with a newline: the command is after it)
      do local t = peek() while t.t == "word" and not (opts.posix and opts.posix() and t.v and CMDRES[t.v]) and expand(t) do skipnl() t = peek() end end
      if kw("!") then tok = nil neg = not neg bang = true
      elseif kw("time") then tok = nil time = {line = line}
        if kw("-p") then tok = nil time.p = true end
        if kw("--") then tok = nil end -- (the end of its options, bash: once, after -p or alone)
      else break end
    end
    -- (! or time before the end of the command: an empty pipeline, its status 0 or, negated, 1)
    if (time or bang) and (peek().t == "nl" or peek().t == ";" or peek().t == "eof" or peek().t == "&") then
      return {t = "pipe", s = {}, neg = neg, time = time, line = line}
    end
    local s = {command()}
    local amp
    while peek().t == "|" or peek().t == "|&" do
      -- `|&` is `2>&1 |` with the 2>&1 after the command's own redirections (bash rewrites it so: `type` shows it);
      -- a function definition or coproc has no redirections of its own to add it to: its stage gets it
      if nextt().t == "|&" then local c = s[#s]
        if c.t == "func" or c.t == "coproc" then amp = amp or {} amp[#s] = true
        else c.rd = c.rd or {} c.rd[#c.rd + 1] = {fd = 2, op = ">&", w = {{t = "lit", s = "1"}}, line = c.line} end end
      skipnl()
      s[#s + 1] = command()
    end
    if #s == 1 and not neg and not time then return s[1] end
    return {t = "pipe", s = s, neg = neg, time = time, amp = amp, line = line}
  end

  function andor()
    local l = pipeline()
    while peek().t == "&&" or peek().t == "||" do
      local o = nextt().t
      skipnl()
      l = {t = "andor", op = o, l = l, r = pipeline()}
    end
    return l
  end

  local function stopped(stop)
    local t = peek()
    while stop and t.t == "word" and not (opts.posix and opts.posix() and t.v and (stop[t.v] or CMDRES[t.v])) and expand(t) do
      t = peek() if t.t == "nl" then skipnl() t = peek() end end
    if t.t == "eof" then return true end
    if stop then if t.t == "word" then return t.v and stop[t.v] else return stop[t.t] end end
  end

  function list(stop)
    local l = {}
    skipnl()
    while not stopped(stop) do
      local a0 = peek().s0
      local a = andor()
      local t = peek().t
      if t == "&" then a = {t = "bg", b = a, text = D.job(a)} tok = nil
      elseif t == ";" then tok = nil
      elseif t ~= "nl" and not stopped(stop) then
        -- (zsh: the condition of a short if or while ends where a word follows a complete command, if [[ x ]] print y)
        if stop and stop[0] and t == "word" then l[#l + 1] = a break end
        err() end
      l[#l + 1] = a
      skipnl()
    end
    return l
  end

  -- the next complete command (one line's worth): what runs before the next is parsed
  function P.one()
    P.fresh = true -- (until the command's first word: what more text comes starts a command)
    while true do skipnl() local t = peek()
      if not (t.t == "word" and not (opts.posix and opts.posix() and t.v and CMDRES[t.v]) and expand(t)) then break end end
    P.fresh = nil
    if peek().t == "eof" then return nil end
    local l = {}
    while true do
      local a0 = peek().s0
      l[#l + 1] = andor()
      local t = peek().t
      if t == "&" then l[#l] = {t = "bg", b = l[#l], text = D.job(l[#l])} tok = nil
      elseif t == ";" then tok = nil
      elseif t ~= "nl" and t ~= "eof" then err() end
      if peek().t == "nl" then tok = nil break
      elseif peek().t == "eof" then if #P.here > 0 then P.readhere() end break end
    end
    return l
  end
  function P.whole()
    local l = list(nil)
    if peek().t ~= "eof" then err() end
    return l
  end
  function P.heredoc() local parts = {} dquote(parts, nil) return parts end
  function P.index() return index_text() end -- the text is a subscript followed by its ]
  function P.word() return readword() end
  -- a whole text that is an array value "( ... )" (declare -a x='(1 2)')
  function P.arrayvalue() if sub(src, 1, 1) ~= "(" then return nil end P.i = 1 local e = array_value() if P.i <= #src then err() end return e end
  return P
end

return M
